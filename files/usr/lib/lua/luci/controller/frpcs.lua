module("luci.controller.frpcs", package.seeall)

function index()
	if not nixio.fs.access("/etc/config/frpcs") then return end
	-- The main page is a LuCI JS view (see www/luci-static/resources/view/frpcs/main.js),
	-- registered through menu.d.  Only the AJAX data source and the action endpoints
	-- are declared here as traditional call() nodes.
	entry({"admin", "services", "frpcs", "data"}, call("action_data")).leaf = true
	entry({"admin", "services", "frpcs", "edit"}, call("action_edit")).leaf = true
	entry({"admin", "services", "frpcs", "save"}, call("action_save")).leaf = true
	entry({"admin", "services", "frpcs", "toggle"}, call("action_toggle")).leaf = true
	entry({"admin", "services", "frpcs", "restart"}, call("action_restart")).leaf = true
	entry({"admin", "services", "frpcs", "add"}, call("action_add")).leaf = true
	entry({"admin", "services", "frpcs", "delete"}, call("action_delete")).leaf = true
	entry({"admin", "services", "frpcs", "log"}, call("action_log")).leaf = true
	entry({"admin", "services", "frpcs", "install"}, call("action_install")).leaf = true
	entry({"admin", "services", "frpcs", "install_status"}, call("action_install_status")).leaf = true
	entry({"admin", "services", "frpcs", "remove"}, call("action_remove")).leaf = true
	entry({"admin", "services", "frpcs", "setting"}, call("action_setting")).leaf = true
	entry({"admin", "services", "frpcs", "setting_save"}, call("action_setting_save")).leaf = true
end

local DIR = "/etc/frpcs"
local DEFAULT_BIN = "/usr/lib/frpcs/frpc"
local DEFAULT_VER = "0.72.0"
local RC_FILE = "/tmp/frpc-install.rc"
local LOG_FILE = "/tmp/frpc-install.log"
local DL_TMP = "/tmp/frpc-dl.bin"

-- 探测常见 frpc 位置，供「路径设置」页选择（路径存在即列出，不在这里做兼容性判断）
local CANDIDATES = {
	"/usr/lib/frpcs/frpc", "/usr/bin/frpc", "/usr/sbin/frpc",
	"/usr/local/bin/frpc", "/opt/bin/frpc", "/opt/usr/bin/frpc",
}

-- 路径可用性判断：存在 + 能执行 + 打得出形如 x.y 的版本号，才算可用的 frpc
local function probe(path)
	if not path or path == "" then return false, "" end
	if not nixio.fs.access(path) then return false, "" end
	local f = io.popen("'" .. path .. "' -v 2>&1 | head -n 1")
	local v = f and (f:read("*l") or "") or ""
	if f then f:close() end
	v = (v:gsub("%s+$", ""))
	if v:match("%d+%.%d+") then return true, v end
	return false, v
end

-- 表单里的路径：支持单选已探测路径，或 "__custom__" + 手填路径
local function form_path()
	local fp = luci.http.formvalue("frpc_path")
	if fp == "__custom__" or fp == nil or fp == "" then
		local cu = luci.http.formvalue("frpc_path_custom")
		if cu and cu:match("%S") then fp = cu end
	end
	if fp == "__custom__" then return nil end
	if fp then fp = fp:gsub("^%s+", ""):gsub("%s+$", "") end
	if not fp or fp == "" then return nil end
	return fp
end

local function uci_get(section, opt, default)
	local v = luci.model.uci.cursor():get("frpcs", section, opt)
	return (v ~= nil and v ~= "") and v or default
end
local function uci_set(section, opt, val)
	local c = luci.model.uci.cursor()
	c:set("frpcs", section, opt, val)
	c:commit("frpcs")
end

-- 二进制路径：优先 frpc_path；兼容老版本(只写过 xfrpc_path)的配置
local function client_path()
	local c = luci.model.uci.cursor()
	local p = c:get("frpcs", "main", "frpc_path")
	if not p or p == "" then p = c:get("frpcs", "main", "xfrpc_path") end
	return (p ~= nil and p ~= "") and p or DEFAULT_BIN
end

-- 本机架构 -> 官方 release 的架构名 (frp_<ver>_linux_<arch>.tar.gz)
local function detect_arch()
	local f = io.popen("uname -m 2>/dev/null")
	local m = f and (f:read("*l") or "") or ""
	if f then f:close() end
	m = (m:gsub("%s+$", ""))
	local map = {
		x86_64 = "amd64", amd64 = "amd64",
		i386 = "386", i486 = "386", i586 = "386", i686 = "386",
		aarch64 = "arm64", arm64 = "arm64",
		armv7l = "arm", armv7 = "arm", armv6l = "arm", armv6 = "arm", armv5tel = "arm",
		mips = "mips", mipsel = "mipsle",
		mips64 = "mips64", mips64el = "mips64le",
		riscv64 = "riscv64", loongarch64 = "loong64",
	}
	return map[m] or "", m
end

-- 官方下载地址（GitHub release 资产是 tar.gz，安装时会自动解包取 frpc）
local function official_url(ver)
	local arch = detect_arch()
	if arch == "" then return "" end
	return string.format("https://github.com/fatedier/frp/releases/download/v%s/frp_%s_linux_%s.tar.gz", ver, ver, arch)
end

local function frpc_version(path)
	local _, v = probe(path)
	return v
end

-- 只允许删除本插件自己下载的文件，避免误删系统 frpc 包提供的 /usr/bin/frpc
local function is_owned(path) return path and path:match("^/usr/lib/frpcs/") ~= nil end

-- 合法实例名：非空，允许中文/字母/数字/下划线/连字符，排除路径穿越与 URL 危险字符
local function valid_name(name)
	if not name or name == "" then return false end
	if name:match("^%s") or name:match("%s$") then return false end
	if name:match("[%c/\\%.%?%&%=%%#]") then return false end
	return true
end

local function inst_list()
	local rv = {}
	luci.model.uci.cursor():foreach("frpcs", "instance", function(s)
		local name = s.name or s[".name"]
		rv[#rv+1] = {
			name = name, section = s[".name"], enabled = s.enabled == "1",
			hasfile = nixio.fs.access(DIR .. "/" .. name .. ".toml") and true or false,
		}
	end)
	return rv
end

local function find_inst(name)
	for _, ins in ipairs(inst_list()) do if ins.name == name then return ins end end
	return nil
end

-- 实例的实际运行状态。
-- 判断依据：进程 + TCP 连接，而不是日志（日志会滚动、重连时还留着旧的 login success，
-- 用来判断“现在起来了没有”不可靠）。每个实例用各自的 -c 配置路径区分进程。
--   conn   进程在，且已与 frps 建立 TCP 连接
--   noconn 进程在，但还没有 established 连接（配置错 / 正在重连）
--   run    进程在，但系统 netstat 不报 PID，无法判断连接
--   down   已启用但进程不在
--   nofile 已启用但缺 toml 配置
--   off    未启用
local function scan_instances()
	local insts = inst_list()
	table.sort(insts, function(a, b) return a.name < b.name end)

	local pid_of, conn_pid = {}, {}
	local netstat_pids = false
	do
		local p = io.popen("ps w 2>/dev/null")
		if p then
			for line in p:lines() do
				local pid = line:match("^%s*(%d+)")
				local cfg = line:match("/etc/frpcs/([^%s]+)%.toml")
				if pid and cfg then pid_of[cfg] = pid end
			end
			p:close()
		end
		local n = io.popen("(netstat -anp 2>/dev/null || ss -tnp 2>/dev/null)")
		if n then
			for line in n:lines() do
				if line:find("%d+/") or line:match("pid=%d+") then netstat_pids = true end
				if (line:lower()):find("estab", 1, true) then
					for pid in line:gmatch("(%d+)/") do conn_pid[pid] = true end
					for pid in line:gmatch("pid=(%d+)") do conn_pid[pid] = true end
				end
			end
			n:close()
		end
	end

	for _, ins in ipairs(insts) do
		local pid = pid_of[ins.name]
		ins.pid = pid
		if not ins.enabled then
			ins.state = "off"
		elseif not ins.hasfile then
			ins.state = "nofile"
		elseif not pid then
			ins.state = "down"
		elseif not netstat_pids then
			ins.state = "run"
		elseif conn_pid[pid] then
			ins.state = "conn"
		else
			ins.state = "noconn"
		end
	end
	return insts
end

local function url(...) return luci.dispatcher.build_url("admin/services/frpcs", ...) end
local function redirect() luci.http.redirect(url()) end

-- 规范化从浏览器粘贴进来的 TOML：
-- 1) 浏览器表单会把换行提交成 CRLF，部分 TOML 解析器不接受 \r；
-- 2) 从 Web 面板复制的配置常把长字符串(如 auth.token)折行，闭合引号掉到下一行。
local function normalize_toml(s)
	s = s:gsub("\r\n", "\n"):gsub("\r", "\n")
	local out, pending = {}, nil
	for line in (s .. "\n"):gmatch("([^\n]*)\n") do
		local trimmed = line:match("^%s*(.-)%s*$")
		if pending then
			-- 上一行字符串未闭合，本行应以引号开头（即被折行的闭合引号）
			if trimmed:sub(1, 1) == '"' then
				out[#out+1] = pending .. '"' .. trimmed:sub(2)
			else
				out[#out+1] = pending
				out[#out+1] = line
			end
			pending = nil
		elseif trimmed:sub(1, 1) ~= "#" then
			-- 统计未转义双引号数：奇数为字符串未闭合
			local q, i = 0, 1
			while i <= #line do
				local ch = line:sub(i, i)
				if ch == "\\" then i = i + 2
				elseif ch == '"' then q = q + 1; i = i + 1
				else i = i + 1 end
			end
			if q % 2 == 1 then pending = line else out[#out+1] = line end
		else
			out[#out+1] = line
		end
	end
	if pending then out[#out+1] = pending end
	return table.concat(out, "\n")
end

-- JSON data source for the LuCI JS view (frpcs/main.js).
-- The view builds the page with E() and LuCI standard classes; this endpoint
-- only supplies state, exactly like honk keeps its RPC layer separate.
function action_data()
	local path = client_path()
	local exists = nixio.fs.access(path) and true or false
	local installed, ver = probe(path)
	local owned = is_owned(path)
	local lowver = false
	do
		local a, b = ver:match("^(%d+)%.(%d+)")
		if a and b and (tonumber(a) * 100 + tonumber(b)) < 72 then lowver = true end
	end
	local insts = scan_instances()
	local running_n = 0
	for _, ins in ipairs(insts) do
		if ins.state == "conn" or ins.state == "run" or ins.state == "noconn" then
			running_n = running_n + 1
		end
	end
	luci.http.prepare_content("application/json")
	luci.http.write_json({
		path = path, exists = exists, installed = installed, version = ver,
		owned = owned, lowver = lowver, insts = insts, running_n = running_n,
	})
end

function action_setting() luci.template.render("frpcs/setting") end

function action_edit(name, ...)
	-- 老式 LuCI 通过函数参数传递 URL 段；兼容 arg 表
	name = name or arg[1] or ""
	if not find_inst(name) then
		luci.template.render("frpcs/result", { title = "错误", ok = false, msg = "实例不存在: " .. name })
		return
	end
	local path = DIR .. "/" .. name .. ".toml"
	local content = ""
	local f = io.open(path, "r")
	if f then content = f:read("*a") or ""; f:close() end
	luci.template.render("frpcs/edit", { name = name, content = content })
end

function action_log()
	-- 每个实例分别看：进程在不在、有没有连上 frps
	local insts = scan_instances()
	local up = 0
	for _, ins in ipairs(insts) do
		if ins.state == "conn" or ins.state == "run" or ins.state == "noconn" then up = up + 1 end
	end

	-- 近期日志：只取最近若干行，避免历史错误刷屏
	local tail = io.popen("logread 2>/dev/null | grep -i 'frpc' | tail -n 20")
	local log = tail and tail:read("*a") or ""
	if tail then tail:close() end
	if log == "" then log = "(近期无 frpc 日志)" end
	luci.template.render("frpcs/log", { log = log, insts = insts, up = up })
end

-- POST 动作：保持 call()，处理完跳转
function action_setting_save()
	local fp = form_path()
	if fp then
		-- 只允许绝对路径，避免写出奇怪的东西
		if fp:sub(1, 1) == "/" and not fp:match("/$") then uci_set("main", "frpc_path", fp) end
	end
	local ver = luci.http.formvalue("frpc_version") or DEFAULT_VER
	uci_set("main", "frpc_version", (ver:gsub("[^%w%.%-]", "")))
	uci_set("main", "download_url", luci.http.formvalue("download_url") or "")
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")
	redirect()
end

-- 下载安装：支持官方 release 的 .tar.gz（自动解包取 frpc）以及裸二进制
function action_install()
	-- 「路径设置」页的“保存并下载安装”会把整套设置一起提交过来
	local fp = form_path()
	if fp and fp:sub(1, 1) == "/" and not fp:match("/$") then uci_set("main", "frpc_path", fp) end

	local ver = luci.http.formvalue("version")
	if not ver or ver == "" then ver = luci.http.formvalue("frpc_version") end
	if ver and ver ~= "" then uci_set("main", "frpc_version", (ver:gsub("[^%w%.%-]", ""))) end
	ver = uci_get("main", "frpc_version", DEFAULT_VER)

	local dl = luci.http.formvalue("download_url")
	if dl and dl ~= "" then uci_set("main", "download_url", dl) end
	dl = uci_get("main", "download_url", "")
	local auto = false
	if dl == "" then dl = official_url(ver); auto = true end
	if dl == "" then
		luci.template.render("frpcs/result", { title = "下载 frpc", ok = false,
			msg = "无法识别本机架构，请在「路径设置」里手动填写下载地址" })
		return
	end

	local target = client_path()
	local dir = target:match("^(.*)/[^/]+$") or "/usr/bin"
	if not nixio.fs.stat(dir) then nixio.fs.mkdirr(dir) end

	-- 目标路径已有可用 frpc 就不重复下载（除非显式 force=1）
	local force = luci.http.formvalue("force") == "1"
	local ok_target, cur = probe(target)
	if not force and ok_target then
		luci.template.render("frpcs/result", { title = "下载 frpc", ok = true,
			msg = "目标路径已有可用的 frpc，已跳过下载：\n" .. target .. "\n版本：" .. cur ..
				"\n\n如需换一个位置，请到「路径设置」修改路径；如需重装，请先删除，或访问 " ..
				url("install") .. "?force=1" })
		return
	end

	-- 用独立脚本安装，避免 URL / 路径里的特殊字符被 shell 误解析
	local script = "/tmp/frpc-install.sh"
	local sf = io.open(script, "w")
	if not sf then
		luci.template.render("frpcs/result", { title = "下载 frpc", ok = false, msg = "无法写入 /tmp，安装脚本创建失败" })
		return
	end
	sf:write([==[
#!/bin/sh
# $1 = 下载地址, $2 = 目标路径
URL="$1"
TGT="$2"
D="/tmp/frpc-dl.$$"
W="/tmp/frpc-dl.bin"
rm -rf "$D"; rm -f "$W"
mkdir -p "$D" || exit 10

if command -v wget >/dev/null 2>&1; then
	wget -q -O "$W" "$URL" >/dev/null 2>&1 || \
	wget -q --no-check-certificate -O "$W" "$URL" >/dev/null 2>&1 || exit 20
elif command -v uclient-fetch >/dev/null 2>&1; then
	uclient-fetch -q -O "$W" "$URL" >/dev/null 2>&1 || \
	uclient-fetch -q --no-check-certificate -O "$W" "$URL" >/dev/null 2>&1 || exit 20
elif command -v curl >/dev/null 2>&1; then
	curl -fsSL -o "$W" "$URL" >/dev/null 2>&1 || \
	curl -fksSL -o "$W" "$URL" >/dev/null 2>&1 || exit 20
else
	exit 21
fi

[ -s "$W" ] || exit 22
SZ=$(wc -c < "$W" 2>/dev/null)
[ "${SZ:-0}" -gt 1000000 ] || exit 23

SRC="$W"
if tar -tzf "$W" >/dev/null 2>&1; then
	tar -xzf "$W" -C "$D" >/dev/null 2>&1 || exit 24
	SRC=$(find "$D" -type f -name frpc 2>/dev/null | head -n 1)
	[ -n "$SRC" ] || exit 25
fi

chmod 0755 "$SRC" 2>/dev/null
V=$("$SRC" -v 2>&1 | head -n 1)
case "$V" in
	*[0-9].[0-9]*) ;;
	*) exit 26 ;;
esac

cp "$SRC" "$TGT.new" 2>/dev/null || exit 27
chmod 0755 "$TGT.new" 2>/dev/null
mv -f "$TGT.new" "$TGT" 2>/dev/null || exit 28
rm -rf "$D" "$W"
echo "$V"
exit 0
]==])
	sf:close()

	local clean = dl:gsub("[%s'\"`$\\]", "")
	-- 后台安装：14MB 从 GitHub 拉取可能几分钟，同步执行会撞上反代超时（502）
	os.remove(RC_FILE)
	os.remove(LOG_FILE)
	os.remove(DL_TMP)
	local runner = "/bin/sh " .. script .. " '" .. clean .. "' '" .. target .. "' >" .. LOG_FILE .. " 2>&1; "
		.. "echo $? >" .. RC_FILE .. "; /etc/init.d/frpcs reload >/dev/null 2>&1"
	luci.sys.call("(setsid " .. runner .. ") </dev/null >/dev/null 2>&1 &")
	luci.sys.call("(nohup " .. runner .. ") </dev/null >/dev/null 2>&1 &")
	luci.http.redirect(url("install_status"))
end

local INSTALL_MSGS = {
	[10] = "无法创建临时目录 /tmp",
	[20] = "下载失败：网络不通或地址无效",
	[21] = "系统缺少 wget / curl，无法下载",
	[22] = "下载得到的文件为空",
	[23] = "文件过小，可能下载到了错误页面（404 或版本不存在）",
	[24] = "压缩包解包失败",
	[25] = "压缩包里没有找到 frpc 可执行文件",
	[26] = "下载的文件不是可用的 frpc（无法运行）",
	[27] = "无法写入目标路径，请检查目录权限",
	[28] = "安装到目标路径失败",
}

-- 进度/结果页：后台脚本把退出码写到 RC_FILE
function action_install_status()
	local rc, log, size = nil, "", 0
	local f = io.open(RC_FILE)
	if f then
		rc = tonumber((f:read("*l") or ""):gsub("%s+$", ""))
		f:close()
	end
	local lf = io.open(LOG_FILE)
	if lf then log = lf:read("*a") or ""; lf:close() end
	local st = nixio.fs.stat(DL_TMP)
	if st and st.size then size = st.size end

	if rc == nil then
		luci.template.render("frpcs/install", { size = size, log = (log:gsub("%s+$", "")) })
		return
	end
	local target = client_path()
	if rc == 0 then
		local v = frpc_version(target)
		luci.template.render("frpcs/result", { title = "下载 frpc", ok = true,
			msg = "安装成功：" .. target .. "\n版本：" .. v .. (log ~= "" and ("\n" .. log:gsub("%s+$", "")) or "") })
	else
		luci.template.render("frpcs/result", { title = "下载 frpc", ok = false,
			msg = (INSTALL_MSGS[rc] or ("安装失败（错误码 " .. tostring(rc) .. "）")) ..
				(log ~= "" and ("\n\n" .. log:gsub("%s+$", "")) or "") })
	end
end

-- 删除：只删本插件自己下到 /usr/lib/frpcs/ 的文件
function action_remove()
	local xp = client_path()
	if not is_owned(xp) then
		luci.template.render("frpcs/result", { title = "删除 frpc", ok = false,
			msg = "该文件不是本插件下载的，可能由系统 frpc 包提供，为避免破坏其他服务，这里不删除：\n" .. xp ..
				"\n\n如需改用别的程序，请在「路径设置」里换一个路径。" })
		return
	end
	luci.sys.call("/etc/init.d/frpcs stop >/dev/null 2>&1")
	luci.sys.call("rm -f '" .. xp .. "'")
	redirect()
end

function action_save()
	local name = luci.http.formvalue("name") or ""
	local content = luci.http.formvalue("content") or ""
	if not valid_name(name) then
		luci.template.render("frpcs/result", { title = "错误", ok = false, msg = "非法实例名" }); return
	end
	content = normalize_toml(content)
	if not nixio.fs.stat(DIR) then nixio.fs.mkdirr(DIR) end
	local path = DIR .. "/" .. name .. ".toml"
	local f = io.open(path, "w")
	if f then f:write(content); f:close() end

	-- 保存后让 frpc 自检一遍：语法错误当场报出来，别等到服务起不来才发现
	local bin = client_path()
	local chk = nil
	if nixio.fs.access(bin) then
		local p = io.popen("'" .. bin .. "' verify -c '" .. path .. "' 2>&1")
		if p then
			local out = p:read("*a") or ""
			-- 注意：这版 Lua 的 popen close() 返回 boolean，不是退出码
			local closed = p:close()
			if closed == false or closed == nil or out:match("[Ee]rror") or out:match("invalid") then
				chk = out
			end
		end
	end
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")

	if chk then
		luci.template.render("frpcs/result", { title = "配置已保存，但自检未通过", ok = false,
			msg = "文件已写入 " .. path .. "，但 frpc 校验失败：\n\n" .. (chk:gsub("%s+$", "")) ..
				"\n\n请回到编辑页修正后再次保存。" })
		return
	end
	redirect()
end

function action_toggle(section, val, ...)
	section = section or arg[1] or ""
	val = val or arg[2]
	local c = luci.model.uci.cursor()
	c:set("frpcs", section, "enabled", val == "1" and "1" or "0")
	c:commit("frpcs")
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")
	redirect()
end

function action_restart()
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")
	redirect()
end

function action_add()
	local name = luci.http.formvalue("name") or ""
	if not valid_name(name) then
		luci.template.render("frpcs/result", { title = "添加实例", ok = false,
			msg = "实例名无效：请使用中文、字母、数字、下划线或连字符，不要包含空格、点、斜杠等特殊字符" })
		return
	end
	local c = luci.model.uci.cursor()
	local names = {}
	c:foreach("frpcs", "instance", function(s) names[s.name or s[".name"]] = true end)
	if names[name] then
		luci.template.render("frpcs/result", { title = "添加实例", ok = false, msg = "实例已存在：" .. name })
		return
	end
	local s = c:add("frpcs", "instance")
	c:set("frpcs", s, "name", name)
	c:set("frpcs", s, "enabled", "0")
	local ok, err = c:commit("frpcs")
	if not ok then
		luci.template.render("frpcs/result", { title = "添加实例", ok = false, msg = "保存配置失败：" .. tostring(err) })
		return
	end
	if not nixio.fs.stat(DIR) then nixio.fs.mkdirr(DIR) end
	local seed = io.open(DIR .. "/" .. name .. ".toml", "w")
	if seed then
		seed:write("# " .. name .. " — 官方 frpc (fatedier/frp) 配置，TOML 格式\n" .. [==[
# 版本要求：Sakura Frp 需要 frpc >= 0.72.0，且 tcpMux / TLS 都要开启
# 被代理的服务可以是任意 frpc 可访问的地址：
#   localIP = "127.0.0.1"      -> 路由器本机
#   localIP = "192.168.63.50"  -> 局域网其它设备 (NAS / 摄像头 / 服务器等)
serverAddr = ""
serverPort = 7000

# Sakura Frp：user 填隧道用户名(s-xxxx)，auth.token 填访问密钥
# user = "s-xxxxxxxxxxxx"
auth.method = "token"
auth.token = ""

# Sakura Frp：必须开启 tcpMux + TLS（关掉 TLS 会被服务端直接断开，一直未上线）
transport.tcpMux = true
transport.tls.enable = true

[[proxies]]
name = "proxy"
type = "tcp"
localIP = "127.0.0.1"
localPort = 22
remotePort = 0
]==])
		seed:close()
	end
	redirect()
end

function action_delete(section, ...)
	section = section or arg[1] or ""
	local c = luci.model.uci.cursor()
	local name = c:get("frpcs", section, "name") or section
	c:delete("frpcs", section)
	c:commit("frpcs")
	luci.sys.call("rm -f '" .. DIR .. "/" .. name .. ".toml'")
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")
	redirect()
end
