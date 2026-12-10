#!/bin/sh
# Build luci-app-frpcs ipk — pure management UI, no xfrpc binary bundled.
# The xfrpc binary is downloaded from LuCI at runtime.
# Usage: ./build.sh [version]
set -e

VERSION="${1:-1.0.0}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/out"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$OUT"

# ---- data.tar.gz (install tree) ----
DATA="$WORK/data"
mkdir -p "$DATA"
cp -a "$ROOT/files/." "$DATA/"
chmod 0755 "$DATA/etc/init.d/frpcs" 2>/dev/null || true
chmod 0755 "$DATA/etc/uci-defaults/99-frpcs-luci" 2>/dev/null || true

tar -C "$DATA" --numeric-owner -czf "$WORK/data.tar.gz" .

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
Description: LuCI for xfrpc multi-instance (多frpc)
 Decoupled management UI for xfrpc. Downloads/deletes the xfrpc binary
 from LuCI, supports custom install path and multiple TOML instances.
 Auto-detects legacy Lua controller or new menu.d LuCI at install time.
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
rm -f /tmp/luci-modulecache/6C7563692E636F6E74726F6C6C65722E6672706373
exit 0
POSTEOF
chmod 0755 "$CTRL/postinst"

tar -C "$CTRL" --numeric-owner -czf "$WORK/control.tar.gz" .

# ---- ipk (ar archive) ----
echo "2.0" > "$WORK/debian-binary"
cd "$WORK"
ar rcs "$OUT/luci-app-frpcs_${VERSION}_all.ipk" debian-binary control.tar.gz data.tar.gz

echo "Built: $OUT/luci-app-frpcs_${VERSION}_all.ipk"
ls -lh "$OUT/luci-app-frpcs_${VERSION}_all.ipk"
