--[[
LuCI - Lua Configuration Interface
Rclone 网盘挂载：运行状态 / 参数配置 / 刷新、重挂、卸载动作
]]--

module("luci.controller.rclonemount", package.seeall)

local util = require "luci.util"
local http = require "luci.http"
local dsp  = require "luci.dispatcher"

local CTRL = "/usr/bin/rclonemount"
local UCI  = "rclonemount"

-- gsub 会返回 (结果串, 替换次数) 两个值，必须用外层括号截断成单值，
-- 否则在 tonumber(sh(...)) 这类调用里第二个返回值会被当成进制基数。
local function sh(cmd)
	return ((util.exec(cmd) or ""):gsub("^%s*(.-)%s*$", "%1"))
end

local function uci_get(section, option, default)
	local ok, c = pcall(require, "luci.model.uci")
	if not ok or not c then return default end
	-- cursor:get() 在「没有权限 / ubus 出错」时会返回 false + 错误串，
	-- 老代码只判了 nil，false 一路传下去，后面拼字符串就炸成
	-- "attempt to concatenate field 'mountpoint' (a boolean value)"，整页 500。
	local ok2, v = pcall(function() return c.cursor():get(UCI, section, option) end)
	if not ok2 or v == nil or v == false or v == "" then return default end
	return tostring(v)
end

local function human_secs(s)
	if not s or s < 0 then return "-" end
	return string.format("%d天%d小时%d分",
		math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60))
end

local function collect()
	local d = {}

	-- 先取配置，状态采集要用配置的路径
	d.remote     = uci_get("main", "remote", "alist:")
	d.mountpoint = uci_get("main", "mountpoint", "/mnt/nvme0n1p5/Alist")
	d.cachedir   = uci_get("main", "cachedir", "/mnt/nvme0n1p5/Caches/Rclone")
	d.logfile    = uci_get("main", "logfile", "/mnt/nvme0n1p5/Logs/rclone-alist.log")
	d.alist_url  = uci_get("main", "alist_url", "http://127.0.0.1:5244")
	d.wdurl      = uci_get("webdav", "url", "-")
	d.wdsync     = uci_get("webdav", "sync", "0")
	d.cachemax   = uci_get("cache", "max_size", "20G")
	d.dircache   = uci_get("cache", "dir_cache_time", "72h")
	d.tpslimit   = uci_get("network", "tpslimit", "8")
	d.jf_on      = uci_get("jellyfin", "enabled", "0")
	d.jf_cont    = uci_get("jellyfin", "container", "")
	d.enabled    = uci_get("main", "enabled", "1")

	-- 直接读 /proc/mounts，不依赖 mount 命令（LuCI 执行环境 PATH 未必齐全）
	local line = sh([[awk '$2=="]] .. d.mountpoint .. [["{print $3"|"$4; exit}' /proc/mounts 2>/dev/null]])
	d.mounted, d.fstype, d.opts = false, "-", ""
	if line ~= "" then
		local ft, op = line:match("^(.-)|(.*)$")
		if ft then
			d.mounted = true
			d.fstype  = (ft ~= "") and ft or "-"
			d.opts    = op or ""
		end
	end
	d.ro         = (d.opts:match("^ro,") ~= nil) or (d.opts:match(",ro,") ~= nil) or (d.opts:match(",ro$") ~= nil)
	d.allowother = d.opts:match("allow_other") ~= nil

	d.pid = sh([[cat /var/run/rclonemount.pid 2>/dev/null | tr -d '\n']])
	if not d.pid:match("^%d+$") then d.pid = "" end
	if d.pid ~= "" then
		local up = tonumber(sh([[awk '{printf "%d", $1}' /proc/uptime 2>/dev/null]]))
		local st = tonumber(sh([[awk '{printf "%d", $22}' /proc/]] .. d.pid .. [[/stat 2>/dev/null]]))
		if up and st then
			d.runtime = human_secs(up - math.floor(st / 100))
		else
			d.runtime = "-"
		end
		d.mem = sh([[awk '/VmRSS/{printf "%d MB", $2/1024}' /proc/]] .. d.pid .. [[/status 2>/dev/null]])
		if d.mem == "" then d.mem = "-" end
	else
		d.runtime, d.mem = "-", "-"
	end

	d.cache = sh([[du -sh ]] .. d.cachedir .. [[ 2>/dev/null | awk '{print $1}']])
	if d.cache == "" then d.cache = "-" end
	-- 对挂载点本身 df 会量到 rclone 挂载（1.0P），必须用物理分区上的路径
	d.diskfree = sh([[df -h ]] .. d.cachedir .. [[ 2>/dev/null | tail -1 | awk '{print $4 " / " $2}']])
	d.logsize  = sh([[ls -lh ]] .. d.logfile .. [[ 2>/dev/null | awk '{print $5}']])
	d.logupd   = sh([[date -r ]] .. d.logfile .. [[ '+%m-%d %H:%M' 2>/dev/null]])
	d.openlist = sh([[pgrep -f 'openlist server' >/dev/null 2>&1 && echo 在线 || echo 未运行]])
	d.jellyfin = sh([[docker ps --format '{{.Names}}|{{.Status}}' 2>/dev/null | grep '^jellyfin|' | cut -d'|' -f2]])
	if d.jellyfin == "" then d.jellyfin = "未运行" end
	d.topdirs  = sh([[ls -1 ]] .. d.mountpoint .. [[ 2>/dev/null | tr '\n' ' ']])
	if d.topdirs == "" then d.topdirs = "-" end
	d.logtail  = util.exec([[tail -6 ]] .. d.logfile .. [[ 2>/dev/null]])
	d.cron     = (sh([[grep -c 'rclonemount' /etc/crontabs/root 2>/dev/null]]) ~= "0")

	return d
end

function index()
	local page = node("admin", "status", "rclonemount")
	page.target   = firstchild()
	page.title    = _("网盘挂载")
	page.order    = 60
	page.dependent = true

	entry({"admin", "status", "rclonemount", "status"},
		call("action_status"), _("运行状态"), 10).leaf = true
	entry({"admin", "status", "rclonemount", "config"},
		cbi("rclonemount"), _("配置"), 20).leaf = true

	entry({"admin", "status", "rclonemount", "refresh"},  post("action_refresh")).leaf  = true
	entry({"admin", "status", "rclonemount", "refresh_depth"},
		post("action_refresh_depth")).leaf = true
	entry({"admin", "status", "rclonemount", "refresh_path"},
		post("action_refresh_path")).leaf = true
	entry({"admin", "status", "rclonemount", "refresh_saved"},
		post("action_refresh_saved")).leaf = true
	entry({"admin", "status", "rclonemount", "remount"},  post("action_remount")).leaf  = true
	entry({"admin", "status", "rclonemount", "umount"},   post("action_umount")).leaf   = true
	entry({"admin", "status", "rclonemount", "jellyfin"}, post("action_jellyfin")).leaf = true
end

local function back()
	http.redirect(dsp.build_url("admin/status/rclonemount/status"))
end

-- 把一次性提示暂存到「按会话区分的小文件」，跳到状态页后由页面取走显示。
-- 以前这里用 2>/dev/null 把输出全吞了，刷新失败时界面毫无反馈，
-- 用户只会以为「点了没反应」。
--
-- 注意：新版 LuCI（ucode dispatcher）已经删掉了 luci.http.getsession()，
-- 继续调用会抛 "attempt to call field 'getsession' (a nil value)"，
-- 整个 /admin/status/rclonemount/status 直接 500，页面就打不开了。
-- 这里改用文件暂存，只依赖 dispatcher.context.authsession，版本无关。
local FLASH_TTL = 300

local function flash_path()
	local sid = tostring(dsp.context.authsession or "")
	sid = sid:gsub("[^%w]", "")
	if sid == "" then sid = "anon" end
	return "/tmp/rclonemount-flash." .. sid
end

local function flash(msg, kind)
	local p = flash_path()
	local fh = io.open(p, "w")
	if not fh then return end
	fh:write((kind == "error") and "e" or "i", "\n", msg or "")
	fh:close()
end

local function flash_take()
	local p = flash_path()
	local fh = io.open(p, "r")
	if not fh then return nil, nil end
	local body = fh:read("*a") or ""
	fh:close()
	os.remove(p)
	local kind, msg = body:match("^(%a)\n(.*)$")
	if not kind then return nil, nil end
	return msg, (kind == "e") and "error" or "info"
end

-- 顺手清理过期提示文件，避免 /tmp 里越攒越多。
-- nixio 在某些固件上缺 fs 模块，取不到时间就按文件名里的会话 id 兜底删掉，
-- 任何一步出错都只跳过清理，绝不能让状态页 500。
local function flash_sweep()
	local now = os.time()
	local ok, p = pcall(io.popen, "ls -1 /tmp/rclonemount-flash.* 2>/dev/null")
	if not ok or not p then return end
	local okfs, fs = pcall(require, "nixio.fs")
	for f in p:lines() do
		local mt = nil
		if okfs and fs and fs.stat then
			local oks, st = pcall(fs.stat, f)
			if oks and st then mt = st.mtime end
		end
		if not mt or (now - mt) > FLASH_TTL then
			pcall(os.remove, f)
		end
	end
	p:close()
end

-- 读取 uci 里保存的常用刷新路径，供状态页渲染勾选列表。
-- 返回 { {idx=序号, path=路径, depth=层级, enabled=布尔}, ... }
local function get_saved_paths()
	local out = {}
	local c = require("luci.model.uci").cursor()
	local i = 0
	c:foreach("rclonemount", "refresh_path", function(sec)
		local path = sec.path
		if path and path ~= "" then
			i = i + 1
			local depth = tonumber(sec.depth) or 0
			out[#out + 1] = {
				idx = i,
				path = path,
				depth = depth,
				enabled = (sec.enabled ~= "0")
			}
		end
	end)
	return out
end

function action_status()
	flash_sweep()
	local flash_msg, flash_kind = flash_take()
	luci.template.render("rclonemount/status", {
		info  = collect(),
		token = dsp.context.authtoken or "",
		flash = flash_msg,
		flash_kind = flash_kind,
		saved_paths = get_saved_paths()
	})
end

-- 校验并归一化用户填的路径。返回 (ok, 错误信息或nil)
-- 路径会拼进 shell 命令，必须白名单校验。
-- Lua 5.1 没有 \u{} 转义，中文按 UTF-8 字节判断（>=0x80 一律放行）。
local function check_path(path)
	for i = 1, #path do
		local b = path:byte(i)
		local c = string.char(b)
		if not (c:match("[%w]") or c == "_" or c == "."
			or c == "-" or c == "/" or c == " " or c == ":" or b >= 128) then
			return false, "路径包含不允许的字符，只支持字母、数字、中文、空格和 _ . - / :"
		end
	end
	return true
end

-- 去掉首尾空白
local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- 执行命令并把结果以提示条形式显示
local function run_and_flash(cmd, ok_default)
	local out = util.exec(cmd .. " 2>&1") or ""
	out = out:gsub("%s+$", "")
	if out == "" then out = ok_default or "已刷新目录缓存" end
	if out:find("失败") or out:find("未找到挂载进程") then
		flash(out, "error")
	else
		flash(out, "info")
	end
	back()
end

-- 按保存的路径刷新：表单里勾选的序号（sel 多值）传给脚本
function action_refresh_saved()
	local sels = http.formvalue("sel")
	local list = {}

	if type(sels) == "table" then
		for _, v in ipairs(sels) do
			if tostring(v):match("^%d+$") then list[#list + 1] = tostring(v) end
		end
	elseif sels and tostring(sels):match("^%d+$") then
		list[1] = tostring(sels)
	end

	local arg = table.concat(list, ",")
	run_and_flash(CTRL .. " refresh-saved" .. (arg ~= "" and (" '" .. arg .. "'") or ""))
end

-- 按层级刷新：刷新根目录 + 到第 N 层的所有目录
function action_refresh_depth()
	local depth = trim(http.formvalue("depth") or "2")
	if not depth:match("^%d+$") then
		flash("层级必须是数字", "error")
		back()
		return
	end
	-- 限制范围，避免误操作把层级设太大导致极慢
	local n = tonumber(depth)
	if n < 1 or n > 6 then
		flash("层级范围是 1 到 6", "error")
		back()
		return
	end
	run_and_flash(CTRL .. " refresh-depth " .. n)
end

-- 按路径刷新：支持多行、逗号、分号分隔，每行可写「路径:层级」
function action_refresh_path()
	local raw = http.formvalue("paths") or ""

	-- 逐行/逐段校验。把逗号、分号也当分隔符统一处理
	local items = {}
	for piece in (raw .. "\n"):gmatch("([^,;\n]*)[,;\n]") do
		local p = trim(piece)
		if p ~= "" then
			local ok, err = check_path(p)
			if not ok then
				flash(err .. "（出错项：" .. p .. "）", "error")
				back()
				return
			end
			items[#items + 1] = p
		end
	end

	if #items == 0 then
		flash("请至少填一个路径", "error")
		back()
		return
	end

	-- 用换行重新拼装后整体用单引号包住传给脚本，
	-- 脚本内部会按行处理，这样多行/逗号两种写法都能工作
	local joined = table.concat(items, "\n")
	joined = joined:gsub("'", "'\\''")
	run_and_flash(CTRL .. " refresh-path '" .. joined .. "'")
end

function action_refresh()
	-- 兼容旧入口：等同于按层级刷新 2 层
	run_and_flash(CTRL .. " refresh")
end

function action_remount()
	util.exec(CTRL .. " restart >/dev/null 2>&1 &")
	back()
end

function action_umount()
	util.exec(CTRL .. " stop 2>/dev/null")
	back()
end

function action_jellyfin()
	local c = uci_get("jellyfin", "container", "jellyfin")
	if c ~= "" then
		util.exec("docker restart " .. c .. " >/dev/null 2>&1 &")
	end
	back()
end
