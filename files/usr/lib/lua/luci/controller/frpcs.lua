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

local CFG = "/etc/config/frpcs"
local DIR = "/etc/frpcs"

local function esc(s)
	return tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")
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

local function xfrpc_path()
	return uci_get("main", "xfrpc_path", "/usr/bin/xfrpc")
end

local function inst_list()
	local rv = {}
	local c = luci.model.uci.cursor()
	c:foreach("frpcs", "instance", function(s)
		local name = s.name or s[".name"]
		rv[#rv+1] = {
			name = name,
			section = s[".name"],
			enabled = s.enabled == "1",
			hasfile = nixio.fs.access(DIR .. "/" .. name .. ".toml") and true or false,
		}
	end)
	return rv
end

local function url(...) return luci.dispatcher.build_url("admin/services/frpcs", ...) end
local function redirect() luci.http.redirect(url()) end

local function head(title)
	return "<style>" ..
	".fm h2{margin:8px 0 14px}.fm h3{margin:18px 0 8px}.fm table{border-collapse:collapse;max-width:100%}" ..
	".fm th,.fm td{padding:6px 12px;border:1px solid #ddd;text-align:left}" ..
	".fm textarea{width:100%;height:320px;font-family:monospace;font-size:12px}" ..
	".fm pre{background:#f5f5f5;padding:10px;max-height:400px;overflow:auto}" ..
	".fm a{margin-right:8px}.fm input[type=text]{width:min(560px,90%)}" ..
	".fm .ok{color:green}.fm .bad{color:red}.fm .warn{color:orange}" ..
	"</style><div class='fm'><h2>" .. esc(title) .. "</h2>"
end

function action_main()
	local o = { head("多frpc — xfrpc 多实例管理") }
	local xp = xfrpc_path()
	local installed = nixio.fs.access(xp) and true or false
	local ver = ""
	if installed then
		local p = io.popen(xp .. " -v 2>&1 | head -1")
		if p then ver = p:read("*l") or ""; p:close() end
	end

	o[#o+1] = "<p>xfrpc 状态: "
	if installed then
		o[#o+1] = "<span class='ok'>已安装</span> (" .. esc(xp) .. ") " .. esc(ver) .. " "
		o[#o+1] = "<a href='" .. url("remove") .. "'>删除</a>"
	else
		o[#o+1] = "<span class='bad'>未安装</span> — 请先在下方下载 xfrpc 二进制"
	end
	o[#o+1] = " | <a href='" .. url("setting") .. "'>下载设置</a></p>"

	o[#o+1] = "<table><tr><th>实例</th><th>启用</th><th>配置</th><th>操作</th></tr>"
	for _, ins in ipairs(inst_list()) do
		o[#o+1] = "<tr><td><b>" .. esc(ins.name) .. "</b></td>"
		o[#o+1] = "<td>" .. (ins.enabled and "是" or "否") .. "</td>"
		o[#o+1] = "<td>" .. (ins.hasfile and "已配置" or "<span class='warn'>缺少</span>") .. "</td><td>"
		o[#o+1] = "<a href='" .. url("edit", ins.name) .. "'>编辑</a>"
		o[#o+1] = "<a href='" .. url("toggle", ins.section, ins.enabled and "0" or "1") .. "'>" .. (ins.enabled and "停用" or "启用") .. "</a>"
		o[#o+1] = "<a href='" .. url("restart") .. "'>重启服务</a>"
		o[#o+1] = "<a href='" .. url("log") .. "'>日志</a>"
		o[#o+1] = "<a href='" .. url("delete", ins.section) .. "'>删除</a>"
		o[#o+1] = "</td></tr>"
	end
	o[#o+1] = "</table><h3>新建实例</h3>"
	o[#o+1] = "<form method='post' action='" .. url("add") .. "'>名称: <input type='text' name='name' placeholder='例如 office' /> "
	o[#o+1] = "<input type='submit' value='添加' /></form>"

	if not installed then
		o[#o+1] = "<h3>下载 xfrpc</h3><p>从下列地址下载静态二进制到 <code>" .. esc(xp) .. "</code>：</p>"
		o[#o+1] = "<form method='post' action='" .. url("install") .. "'>"
		o[#o+1] = "URL: <input type='text' name='download_url' value='" .. esc(uci_get("main", "download_url", "")) .. "' /> "
		o[#o+1] = "<input type='submit' value='下载并安装' /></form>"
	end
	o[#o+1] = "<p><a href='" .. url("log") .. "'>查看日志</a></p></div>"
	luci.http.write(table.concat(o))
end

function action_setting()
	local o = { head("下载设置") }
	o[#o+1] = "<form method='post' action='" .. url("setting_save") .. "'>"
	o[#o+1] = "xfrpc 安装路径:<br><input type='text' name='xfrpc_path' value='" .. esc(xfrpc_path()) .. "' /><br><br>"
	o[#o+1] = "下载 URL:<br><input type='text' name='download_url' value='" .. esc(uci_get("main", "download_url", "")) .. "' /><br><br>"
	o[#o+1] = "SHA256 URL (可选):<br><input type='text' name='sha256_url' value='" .. esc(uci_get("main", "sha256_url", "")) .. "' /><br><br>"
	o[#o+1] = "<input type='submit' value='保存' /> <a href='" .. url() .. "'>返回</a></form></div>"
	luci.http.write(table.concat(o))
end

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
	local xp = xfrpc_path()
	local dir = xp:match("^(.*)/[^/]+$") or "/usr/bin"
	if not nixio.fs.stat(dir) then nixio.fs.mkdirr(dir) end
	local tmp = "/tmp/xfrpc.download"
	local cmd = "wget -q -O '" .. tmp .. "' '" .. dl:gsub("'", "") .. "' 2>&1"
	local ok = luci.sys.call(cmd) == 0
	local msg
	if ok and nixio.fs.access(tmp) then
		local sz = nixio.fs.stat(tmp).size or 0
		if sz > 10000 then
			luci.sys.call("chmod 0755 '" .. tmp .. "' && mv '" .. tmp .. "' '" .. xp .. "'")
			msg = "<span class='ok'>下载成功</span>，已安装到 " .. esc(xp)
		else
			msg = "<span class='bad'>下载文件过小(" .. sz .. "字节)，可能不是有效二进制</span>"
		end
	else
		msg = "<span class='bad'>下载失败，请检查 URL 和网络连接</span>"
	end
	luci.http.write(head("下载 xfrpc") .. "<p>" .. msg .. "</p><a href='" .. url() .. "'>返回</a></div>")
end

function action_remove()
	local xp = xfrpc_path()
	luci.sys.call("/etc/init.d/frpcs stop >/dev/null 2>&1")
	luci.sys.call("rm -f '" .. xp .. "'")
	redirect()
end

function action_edit()
	local name = arg[1] or ""
	local found = false
	for _, ins in ipairs(inst_list()) do if ins.name == name then found = true end end
	if not found then luci.http.write("实例不存在: " .. esc(name)); return end
	local path = DIR .. "/" .. name .. ".toml"
	local content = ""
	local f = io.open(path, "r")
	if f then content = f:read("*a") or ""; f:close() end
	local o = { head("编辑 " .. esc(name)) }
	o[#o+1] = "<form method='post' action='" .. url("save") .. "'>"
	o[#o+1] = "<input type='hidden' name='name' value='" .. esc(name) .. "'>"
	o[#o+1] = "<textarea name='content' spellcheck='false'>" .. esc(content) .. "</textarea>"
	o[#o+1] = "<p><input type='submit' value='保存并重载'> <a href='" .. url() .. "'>返回</a></p></form></div>"
	luci.http.write(table.concat(o))
end

function action_save()
	local name = luci.http.formvalue("name") or ""
	local content = luci.http.formvalue("content") or ""
	if not name:match("^[%w_]+$") then luci.http.write("非法实例名"); return end
	if not nixio.fs.stat(DIR) then nixio.fs.mkdirr(DIR) end
	local f = io.open(DIR .. "/" .. name .. ".toml", "w")
	if f then f:write(content); f:close() end
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")
	redirect()
end

function action_toggle()
	local section, val = arg[1] or "", arg[2]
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
	if name:match("^[%w_]+$") then
		local c = luci.model.uci.cursor()
		local names = {}
		c:foreach("frpcs", "instance", function(s) names[s.name or s[".name"]] = true end)
		if not names[name] then
			local s = c:add("frpcs", "instance")
			c:set("frpcs", s, "name", name)
			c:set("frpcs", s, "enabled", "0")
			c:commit("frpcs")
			if not nixio.fs.stat(DIR) then nixio.fs.mkdirr(DIR) end
			local seed = io.open(DIR .. "/" .. name .. ".toml", "w")
			if seed then
				seed:write("# " .. name .. " xfrpc config\nserverAddr = \"\"\nserverPort = 7000\n\n[[proxies]]\nname = \"proxy\"\ntype = \"tcp\"\nlocalIP = \"127.0.0.1\"\nlocalPort = 22\nremotePort = 0\n")
				seed:close()
			end
		end
	end
	redirect()
end

function action_delete()
	local section = arg[1] or ""
	local c = luci.model.uci.cursor()
	local name = c:get("frpcs", section, "name") or section
	c:delete("frpcs", section)
	c:commit("frpcs")
	luci.sys.call("rm -f '" .. DIR .. "/" .. name .. ".toml'")
	luci.sys.call("/etc/init.d/frpcs reload >/dev/null 2>&1")
	redirect()
end

function action_log()
	local p = io.popen("logread -e xfrpc | tail -200")
	local log = p and p:read("*a") or ""
	if p then p:close() end
	luci.http.write(head("日志") .. "<pre>" .. esc(log) .. "</pre><a href='" .. url() .. "'>返回</a></div>")
end
