# luci-app-frpcs（多frpc）

OpenWrt LuCI app for managing **multiple xfrpc instances**, with a **decoupled** design:

- The LuCI package contains **only the management UI + init service** — no binary bundled.
- The **xfrpc binary is downloaded/deleted from the LuCI page**, at a configurable path.
- Auto-detects **legacy Lua-controller LuCI** vs **new menu.d + JS-view LuCI** at install time and keeps only the matching UI files. Works on BleachWrt / Lean / Lede and stock OpenWrt 21.02+.

## Components

| Repo | Purpose |
|---|---|
| `lunone/frpcs-openwrt` (this repo) | LuCI app + GitHub Actions that builds the xfrpc static binary |

The xfrpc static binary is published in Releases of this repo (tag `xfrpc-5.11.1004`), built from [liudf0716/xfrpc](https://github.com/liudf0716/xfrpc) with Alpine musl.

## Install

```sh
opkg install luci-app-frpcs_1.0.0_all.ipk
```

Menu: **服务 → 多frpc**. Then on the page: download xfrpc (URL pre-filled), add instances, paste TOML configs, enable.

> v1.0.1: the UI now renders through LuCI template views (`view/frpcs/*.htm` with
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
