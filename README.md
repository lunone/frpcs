# luci-app-frpcs（多frpc）

OpenWrt LuCI app for managing **multiple instances of the official [fatedier/frp](https://github.com/fatedier/frp) `frpc` client**.

The package contains **only the management UI + procd init service**. No binary is bundled: `frpc` is downloaded from the official GitHub release from the LuCI page, and its path is configurable. This replaces the earlier `xfrpc` variant, whose download path is no longer usable.

## Features

- Multiple `frpc` instances, each with its own TOML config at `/etc/frpcs/<name>.toml`.
- Per-instance enable/disable, process + TCP connection status, restart and logs.
- Automatic architecture detection (`uname -m` → official release asset name), with optional custom download URL.
- Version check (warns when `frpc` < 0.72.0, required by Sakura Frp).
- Theme-aware UI: uses LuCI CSS variables instead of hardcoded colors, so it renders correctly with both light and dark themes.

## Install

```sh
./build.sh            # produces out/luci-app-frpcs_1.1.0_all.ipk
opkg install luci-app-frpcs_1.1.0_all.ipk
```

Menu: **服务 → 多frpc**. On the page: set the `frpc` path and version, download the binary, then add instances and paste TOML configs.

`/etc/config/frpcs` is declared as a conffile, so upgrading the ipk keeps your instances and binary path. Old `xfrpc_path` values are migrated to `frpc_path` on install.

## Configuration

```
config general 'main'
	option frpc_path '/usr/lib/frpcs/frpc'
	option frpc_version '0.72.0'

config instance
	option name 'example'
	option enabled '1'
```

Each enabled instance runs as its own procd service with respawn. Config format is the official frp TOML format (see the [frp docs](https://github.com/fatedier/frp)).

## LuCI compatibility

The UI uses legacy Lua template views (`view/frpcs/*.htm` with `<%+header%>` / `<%+footer%>`) and LuCI's native `cbi-map` / `table` / `btn cbi-button` classes, so it is wrapped in the router's standard navigation like built-in plugins. Verified on BleachWrt / OpenWrt 25.12 with Lua compatibility mode and the bootstrap theme.
