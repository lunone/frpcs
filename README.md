# luci-app-frpcs（多frpc）

OpenWrt LuCI app for managing **multiple xfrpc instances**, with a **decoupled** design:

- The LuCI package contains **only the management UI + init service** — no binary bundled.
- The **xfrpc binary is downloaded/deleted from the LuCI page**, at a configurable path.
- Auto-detects **legacy Lua-controller LuCI** vs **new menu.d + JS-view LuCI** at install time and keeps only the matching UI files. Works on BleachWrt / Lean / Lede and stock OpenWrt 21.02+.

## Components

| Repo | Purpose |
|---|---|
| `lunone/frpcs` (this repo) | LuCI app + prebuilt xfrpc binary in `bin/` + GitHub Actions |

The **prebuilt xfrpc binary lives in this repo** at the root as `xfrpc` (~471 KB, dynamic build with OpenSSL), so the default download URL is a short raw link:

```
https://raw.githubusercontent.com/lunone/frpcs/main/xfrpc
```

It is built by GitHub Actions (`.github/workflows/build.yml`) from [liudf0716/xfrpc](https://github.com/liudf0716/xfrpc) tag `5.11.1004` with Alpine musl, dynamically linked, and committed back into the repo root. A matching `xfrpc.sha256` is provided.

> This is the **dynamic OpenSSL** variant (~471 KB), not the static one (~5 MB). It needs these packages on the router: `libevent2`, `libevent2-openssl`, `libjson-c`, `zlib`, `libopenssl` (all present on standard OpenWrt 24.10 x86_64 images).

## Install

```sh
opkg install luci-app-frpcs_1.0.2_all.ipk
```

Menu: **服务 → 多frpc**. Then on the page: download xfrpc (URL pre-filled), add instances, paste TOML configs, enable.

> v1.0.1: the UI renders through LuCI template views (`view/frpcs/*.htm` with
> `<%+header%>` / `<%+footer%>`), so it is wrapped in the router's standard
> top nav + left sidebar and uses the theme's native `cbi-map` / `table` /
> `btn cbi-button` styles — matching built-in plugins instead of raw HTML.

## Multi-instance

- UCI: `/etc/config/frpcs` — `config general 'main'` holds binary path + download URL; each `config instance` section maps to `/etc/frpcs/<name>.toml`.
- Each enabled instance runs as its own procd service with respawn.
- Config files: xfrpc TOML format (see liudf0716/xfrpc docs).

## LuCI compatibility

`99-frpcs-luci` uci-default checks `dispatcher.lua` for `module("luci.dispatcher"`:
- Legacy → keeps `controller/frpcs.lua`, removes menu.d/JS files.
- New → keeps `menu.d/*.json` + JS view + ACL, removes legacy controller.
