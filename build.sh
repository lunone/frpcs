#!/bin/sh
# Build luci-app-frpcs ipk — pure management UI, no frpc binary bundled.
# The official frpc binary is downloaded from LuCI at runtime.
# Usage: ./build.sh [version]
set -e

VERSION="${1:-1.1.0}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/out"
WORK="$(mktemp -d)"
# Normalize paths like C:\Users\... to /c/Users\... so GNU tar does not treat
# them as "host:path" on Windows shells.
WORK="$(cd "$WORK" && pwd)"
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)" "$WORK" 2>/dev/null || rm -rf "$WORK"' EXIT

mkdir -p "$OUT"

# ---- data.tar.gz (install tree) ----
DATA="$WORK/data"
mkdir -p "$DATA"
cp -a "$ROOT/files/." "$DATA/"
# Never ship /etc/config/frpcs: upgrades must not wipe the user's instances.
# The uci-defaults script creates sane defaults when the config is missing.
python3 -c "import os,sys; p=os.path.join(sys.argv[1],'etc/config/frpcs'); os.path.exists(p) and os.remove(p)" "$DATA"
# Normalize CRLF -> LF: busybox ash cannot run scripts whose shebang ends in \r.
python3 - "$DATA" <<'PY'
import os, sys
root = sys.argv[1]
for dp, _, files in os.walk(root):
    for name in files:
        path = os.path.join(dp, name)
        with open(path, 'rb') as f:
            data = f.read()
        fixed = data.replace(b'\r\n', b'\n')
        if fixed != data:
            with open(path, 'wb') as f:
                f.write(fixed)
PY
chmod 0755 "$DATA/etc/init.d/frpcs" 2>/dev/null || true
chmod 0755 "$DATA/etc/uci-defaults/99-frpcs-luci" 2>/dev/null || true

(cd "$DATA" && tar --numeric-owner -czf ../data.tar.gz .)

# ---- control.tar.gz ----
CTRL="$WORK/control"
mkdir -p "$CTRL"
cat > "$CTRL/control" <<EOF
Package: luci-app-frpcs
Version: $VERSION
Depends: libc, luci-base
Section: net
Priority: optional
Architecture: all
Maintainer: lunone
Description: LuCI for official frpc multi-instance (多frpc)
 Management UI for fatedier/frp frpc. Downloads the official frpc binary
 from GitHub releases, supports custom binary path and multiple TOML
 instances with per-instance status and logs.
EOF
# Preserve user config across upgrades — critical: without this, opkg overwrites
# /etc/config/frpcs (and the user's instances) on every ipk upgrade.
echo "/etc/config/frpcs" > "$CTRL/conffiles"

# Clear LuCI bytecode cache on install/upgrade: ccache.lua ignores mtime and
# loads cached bytecode whenever it exists, so an upgraded controller would
# otherwise stay stale until the cache is removed manually.
cat > "$CTRL/postinst" <<'POSTEOF'
#!/bin/sh
rm -f /tmp/luci-indexcache
rm -rf /tmp/luci-modulecache
exit 0
POSTEOF
chmod 0755 "$CTRL/postinst"

(cd "$CTRL" && tar --numeric-owner -czf ../control.tar.gz .)

# ---- ipk (ar archive) ----
echo "2.0" > "$WORK/debian-binary"
cd "$WORK"
IPK="$OUT/luci-app-frpcs_${VERSION}_all.ipk"
if command -v ar >/dev/null 2>&1; then
	ar rcs "$IPK" debian-binary control.tar.gz data.tar.gz
elif command -v python3 >/dev/null 2>&1; then
	# Fallback for hosts without binutils (e.g. Git Bash on Windows)
	python3 - "$WORK" "$IPK" <<'PY'
import os, sys
work, out = sys.argv[1], sys.argv[2]
with open(out, 'wb') as f:
	f.write(b'!<arch>\n')
	for name in ('debian-binary', 'control.tar.gz', 'data.tar.gz'):
		data = open(os.path.join(work, name), 'rb').read()
		header = (name.ljust(16) + '0'.ljust(12) + '0'.ljust(6) + '0'.ljust(6) +
		          '100644'.ljust(8) + str(len(data)).ljust(10) + '`\n').encode('ascii')
		f.write(header)
		f.write(data)
		if len(data) % 2:
			f.write(b'\n')
PY
else
	echo "ERROR: neither ar nor python3 is available" >&2
	exit 1
fi

echo "Built: $IPK"
ls -lh "$IPK"
