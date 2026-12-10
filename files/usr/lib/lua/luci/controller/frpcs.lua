module("luci.controller.frpcs", package.seeall)

function index()
	if not nixio.fs.access("/etc/config/frpcs") then return end
	entry({"admin", "services", "frpcs"}, call("action_main"), _("多frpc"), 60).dependent = true
	entry({"admin", "services", "frpcs", "edit"}, call("action_edit")).leaf = true
	entry({"admin", "services", "frpcs", "save"}, call("action_save")).leaf = true
	entry({"admin", "services", "frpcs", "toggle"}, call("action_toggle")).leaf = true
	entry({"admin", "services", "frpcs", "restart"}, call("action_restart")).leaf = true
	entry({"admin", "services", "frpcs", "add"}, call("action_add")).leaf = true
	entry({"admin", "services", "frpcs", "delete"}, call("action_delete")).leaf = true
	entry({"admin", "services", "frpcs", "log"}, call("action_log")).leaf = true
	entry({"admin", "services", "frpcs", "install"}, call("action_install")).leaf = true
	entry({"admin", "services", "frpcs", "remove"}, call("action_remove")).leaf = true
	entry({"admin", "services", "frpcs", "setting"}, call("action_setting")).leaf = true
	entry({"admin", "services", "frpcs", "setting_save"}, call("action_setting_save")).leaf = true
end

local DIR = "/etc/frpcs"

local function uci_get(section, opt, default)
	local v = luci.model.uci.cursor():get("frpcs", section, opt)
	return (v ~= nil and v ~= "") and v or default
end
local function uci_set(section, opt, val)
	local c = luci.model.uci.cursor()
	c:set("frpcs", section, opt, val)
	c:commit("frpcs")
end
local function xfrpc_path() return uci_get("main", "xfrpc_path", "/usr/bin/xfrpc") end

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

local function url(...) return luci.dispatcher.build_url("admin/services/frpcs", ...) end
local function redirect() luci.http.redirect(url()) end

-- 规范化从浏览器粘贴进来的 TOML：
-- 1) 浏览器表单会把换行提交成 CRLF，而 xfrpc 的 TOML 解析器不接受 \r；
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

-- 显示动作：统一用 template 渲染，套用 LuCI 标准框架与样式
function action_main()   luci.template.render("frpcs/main") end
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
	local p = io.popen("logread -e xfrpc | tail -200")
	local log = p and p:read("*a") or ""
	if p then p:close() end
	if log == "" then log = "(暂无 xfrpc 日志)" end
	luci.template.render("frpcs/log", { log = log })
end

-- POST 动作：保持 call()，处理完跳转
function action_setting_save()
	uci_set("main", "xfrpc_path", luci.http.formvalue("xfrpc_path") or "/usr/bin/xfrpc")
	uci_set("main", "download_url", luci.http.formvalue("download_url") or "")
	uci_set("main", "sha256_url", luci.http.formvalue("sha256_url") or "")
	redirect()
end

function action_install()
	local dl = luci.http.formvalue("download_url")
	if dl and dl ~= "" then uci_set("main", "download_url", dl) end
	dl = uci_get("main", "download_url", "")
	if dl == "" then
		luci.template.render("frpcs/result", { title = "下载 xfrpc", ok = false, msg = "请先设置下载 URL" })
		return
	end
	local xp = xfrpc_path()
	local dir = xp:match("^(.*)/[^/]+$") or "/usr/bin"
	if not nixio.fs.stat(dir) then nixio.fs.mkdirr(dir) end
	local tmp = "/tmp/xfrpc.download"
	local cmd = "wget -q -O '" .. tmp .. "' '" .. dl:gsub("'", "") .. "' 2>&1"
	local ok = luci.sys.call(cmd) == 0
	local msg, good
	if ok and nixio.fs.access(tmp) then
		local sz = nixio.fs.stat(tmp).size or 0
		if sz > 10000 then
			luci.sys.call("chmod 0755 '" .. tmp .. "' && mv '" .. tmp .. "' '" .. xp .. "'")
			msg = "下载成功，已安装到 " .. xp .. " (" .. sz .. " 字节)"; good = true
		else
			msg = "下载文件过小(" .. sz .. "字节)，可能不是有效二进制"; good = false
		end
	else
		msg = "下载失败，请检查 URL 和网络连接"; good = false
	end
	luci.template.render("frpcs/result", { title = "下载 xfrpc", ok = good, msg = msg })
end

function action_remove()
	local xp = xfrpc_path()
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
	local f = io.open(DIR .. "/" .. name .. ".toml", "w")
	if f then f:write(content); f:close() end
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")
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
		seed:write("# " .. name .. " xfrpc config\n" .. [==[
# frpc 运行在路由器上，被代理的服务可以是任意 frpc 可访问的地址：
#   localIP = 127.0.0.1      -> 路由器本机
#   localIP = 192.168.63.50  -> 局域网其它设备 (NAS / 摄像头 / 服务器等)
# serverAddr/serverPort 填你的 frps 服务端地址
serverAddr = ""
serverPort = 7000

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
