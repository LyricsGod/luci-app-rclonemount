--[[
LuCI - Lua Configuration Interface
Rclone 网盘挂载 - 配置页面
]]--

local m, s, o

m = Map("rclonemount", translate("Rclone 网盘挂载"),
	translate("配置网盘挂载参数。保存后需要「重新挂载」才会生效 —— 可到「运行状态」页点按钮，或执行 /etc/init.d/rclonemount restart。"))

-- ============================ 基础设置 ============================
s = m:section(NamedSection, "main", "rclonemount", translate("基础设置"))
s.addremove = false
s.anonymous = false

o = s:option(Flag, "enabled", translate("启用挂载"))
o.default = "1"
o.rmempty = false

o = s:option(Value, "remote", translate("Remote 名称"))
o.default = "alist:"
o.rmempty = false
o.description = translate("rclone 配置里的 remote 名。若网盘挂在子目录，写成 alist:/子目录")

o = s:option(Value, "mountpoint", translate("挂载点路径"))
o.default = "/mnt/nvme0n1p5/Alist"
o.rmempty = false
o.description = translate("网盘挂载到本地哪个目录，Jellyfin 的媒体库就填这个目录下的路径")

o = s:option(Value, "cachedir", translate("缓存目录"))
o.default = "/mnt/nvme0n1p5/Caches/Rclone"
o.description = translate("必须放在本地磁盘上，别放 /tmp（内存盘）。建议与挂载点同一块盘")

o = s:option(Value, "logfile", translate("日志文件"))
o.default = "/mnt/nvme0n1p5/Logs/rclone-alist.log"
o.description = translate("别放 /var/log，那是内存盘。日志会持续增长，靠定时任务轮转")

o = s:option(Value, "rclone_config", translate("rclone 配置文件"))
o.default = "/root/.config/rclone/rclone.conf"

o = s:option(Value, "alist_url", translate("OpenList 根地址"))
o.default = "http://127.0.0.1:5244"
o.description = translate("启动时探测服务是否就绪用，填根地址（不带 /dav）。同机务必用 127.0.0.1")

o = s:option(Value, "rc_addr", translate("rclone 控制端口"))
o.default = "127.0.0.1:5574"
o.datatype = "hostport"
o.description = translate(
	"「刷新目录缓存」通过这个端口让 rclone 重新读目录，必须固定且不被占用。" ..
	"默认 5574 是为了避开 5572（部分固件用它跑 rclone rcd）和 5573。" ..
	"改完需要「重新挂载」才生效")

o = s:option(Value, "depth_skip", translate("按层级刷新时跳过的顶层目录"))
o.default = "本机储存"
o.description = translate(
	"空格分隔。按层级刷新会递归枚举挂载点下的目录，像「本机储存」这种把整个" ..
	"路由器根文件系统映射进来的挂载，枚举会一路走到 /proc、/sys，极慢且刷大量报错。" ..
	"列在这里的顶层目录会被跳过。路径刷新不受此限制")

-- ============================ WebDAV ============================
s = m:section(NamedSection, "webdav", "webdav", translate("WebDAV 设置"))
s.addremove = false
s.anonymous = false

o = s:option(Flag, "sync", translate("启动时同步到 rclone.conf"))
o.default = "1"
o.description = translate("开启后，每次挂载前会把下面填的地址账号写回 rclone.conf，改这里就够了")

o = s:option(Value, "url", translate("WebDAV 地址"))
o.default = "http://127.0.0.1:5244/dav"
o.description = translate("Alist/OpenList 的 WebDAV 地址，同机用 127.0.0.1 比走局域网 IP 快")

o = s:option(ListValue, "vendor", translate("后端类型"))
o.default = "other"
o:value("other", translate("标准 WebDAV（Alist/OpenList 选这个）"))
o:value("rclone", "rclone")
o:value("owncloud", "ownCloud")
o:value("nextcloud", "Nextcloud")
o:value("sharepoint", "SharePoint")

o = s:option(Value, "user", translate("用户名"))
o = s:option(Value, "pass", translate("密码"))
o.password = true
o.description = translate("留空则保持原密码不变，不填也能正常挂载")

-- ============================ 缓存与读取 ============================
s = m:section(NamedSection, "cache", "cache", translate("缓存与读取"))
s.addremove = false
s.anonymous = false

o = s:option(Value, "max_size", translate("缓存上限"))
o.default = "20G"
o.description = translate("按磁盘剩余空间量力而行，别把盘撑满")

o = s:option(Value, "min_free", translate("最小保留空间"))
o.default = "5G"
o.description = translate("磁盘剩余低于此值就自动清理缓存")

o = s:option(Value, "max_age", translate("缓存有效期"))
o.default = "72h"

o = s:option(Value, "read_ahead", translate("预读大小"))
o.default = "128M"
o.description = translate("每个打开文件的预读量。调大起播更快但拖动进度条时浪费的流量也更多")

o = s:option(Value, "buffer_size", translate("缓冲区大小"))
o.default = "32M"

o = s:option(Value, "chunk_size", translate("分块大小"))
o.default = "32M"
o.description = translate("单次向网盘请求的字节数。太大会拖慢起播，太小请求数暴涨")

o = s:option(Value, "chunk_limit", translate("分块上限"))
o.default = "128M"
o.description = translate("顺序读时分块逐步放大到这个上限。设太大容易触发超时重传")

o = s:option(Value, "dir_cache_time", translate("目录缓存时间"))
o.default = "72h"
o.description = translate("调大能大幅减少刮削时的目录请求。新片要用「刷新目录缓存」才会出现")

o = s:option(Value, "attr_timeout", translate("属性缓存时间"))
o.default = "1h"

o = s:option(Value, "poll_interval", translate("缓存巡检间隔"))
o.default = "1m"
o.description = translate("rclone 检查并清理缓存的间隔。日志级别为 INFO 时，这个间隔决定了「vfs cache: cleaned」报告刷屏的频率，嫌吵就调大或把日志级别改成 NOTICE")

-- ============================ 并发与重试 ============================
s = m:section(NamedSection, "network", "network", translate("并发与重试"))
s.addremove = false
s.anonymous = false

o = s:option(Value, "transfers", translate("并发传输数"))
o.default = "4"
o.datatype = "uinteger"

o = s:option(Value, "checkers", translate("并发检查数"))
o.default = "8"
o.datatype = "uinteger"

o = s:option(Value, "tpslimit", translate("每秒请求上限"))
o.default = "8"
o.datatype = "uinteger"
o.description = translate("网盘最容易在这里被限流。出现大量 429 就往下调")

o = s:option(Value, "tpslimit_burst", translate("突发请求上限"))
o.default = "16"
o.datatype = "uinteger"

o = s:option(Value, "timeout", translate("IO 空闲超时"))
o.default = "5m"
o.description = translate("不是总时长。设太短网络一抖就断连重来，反而更慢")

o = s:option(Value, "retries", translate("整体重试次数"))
o.default = "3"
o.datatype = "uinteger"

o = s:option(Value, "retries_sleep", translate("重试间隔"))
o.default = "3s"
o.description = translate("避免失败后疯狂重试把自己打进限流名单")

o = s:option(Value, "low_level_retries", translate("底层重试次数"))
o.default = "10"
o.datatype = "uinteger"

o = s:option(ListValue, "log_level", translate("日志级别"))
o.default = "INFO"
o:value("DEBUG")
o:value("INFO")
o:value("NOTICE")
o:value("ERROR")
o.description = translate("DEBUG 会产生海量日志，只在排障时临时开")

-- ============================ 挂载选项 ============================
s = m:section(NamedSection, "mountopts", "mountopts", translate("挂载选项"))
s.addremove = false
s.anonymous = false

o = s:option(Flag, "read_only", translate("只读挂载"))
o.default = "1"
o.description = translate("省掉大量写入探测，也防止 Jellyfin 误删网盘文件")

o = s:option(Flag, "allow_other", translate("允许其他用户访问"))
o.default = "1"
o.description = translate("Jellyfin 与 rclone 不是同一用户时必须开启，否则读不到文件")

o = s:option(Flag, "allow_non_empty", translate("允许挂载到非空目录"))
o.default = "1"

o = s:option(Flag, "use_mmap", translate("使用 mmap"))
o.default = "1"

o = s:option(Flag, "no_referer", translate("清空 Referer 头"))
o.default = "1"
o.description = translate("配合 OpenList 的 302 重定向策略绕过直链防盗链；用本地代理时可关")

-- ============================ Jellyfin ============================
s = m:section(NamedSection, "jellyfin", "jellyfin", translate("Jellyfin 集成"))
s.addremove = false
s.anonymous = false

o = s:option(Flag, "enabled", translate("启用"))
o.default = "1"

o = s:option(Value, "container", translate("容器名称"))
o.default = "jellyfin"
o.description = translate("docker ps 里看到的容器名；Jellyfin 不是跑在 Docker 里就留空")

o = s:option(Flag, "restart_after_mount", translate("挂载后重启容器"))
o.default = "1"
o.description = translate("容器通常比本脚本更早启动，绑的是挂载前的旧实例。不重启的话容器内访问网盘会报 Transport endpoint is not connected")

-- ============================ 刷新路径 ============================
-- 可增删的路径列表，仿 DNS 转发那种形式：点「添加」加一条，点「删除」去掉。
-- 状态页的「按路径刷新」会默认带上这里保存的路径，不用每次重填。
s = m:section(TypedSection, "refresh_path", translate("常用刷新路径"),
	translate("这里保存的路径会出现在「运行状态 → 按路径刷新」的列表里，勾选即可刷新，不用每次手输。"))
s.anonymous = true
s.addremove = true
s.template = "cbi/tblsection"
s.extedit = nil

o = s:option(Value, "path", translate("路径"))
o.rmempty = false
o.width = "50%"
o.placeholder = "夸克云盘/动漫"
o.description = translate("相对挂载点，例如 夸克云盘/动漫。不要带挂载点前缀")

o = s:option(Value, "depth", translate("层级"))
o.datatype = "range(0,6)"
o.default = "0"
o.width = "6em"
o.description = translate("0 = 递归刷新该目录下所有层级（推荐）；1~6 = 只刷到该层，不递归，更快")

o = s:option(Flag, "enabled", translate("启用"))
o.default = "1"
o.rmempty = false
o.description = translate("关掉后这条仍保留在列表里，但不参与「全部刷新」")

-- ============================ 定时刷新 ============================
s = m:section(NamedSection, "cron", "cron", translate("定时刷新"),
	translate("默认关闭。开启后按指定周期自动刷新「常用刷新路径」，保存后立即写入 crontab。"))
s.addremove = false
s.anonymous = false

o = s:option(Flag, "enabled", translate("启用定时刷新"))
o.default = "0"
-- 不能设 rmempty=false：那样取消勾选时提交空值，LuCI 会保留旧值 1，
-- 导致界面关不掉。默认 rmempty=true 才能让未勾选正确写入 0。
o.rmempty = true

o = s:option(ListValue, "period", translate("周期"))
o:value("daily",  translate("每天"))
o:value("weekly", translate("每周"))
o:value("interval", translate("每隔 N 小时"))
o:value("custom", translate("自定义 cron 表达式"))
o.default = "daily"

o = s:option(Value, "hour", translate("小时"))
o.datatype = "range(0,23)"
o.default = "4"
o:depends("period", "daily")
o:depends("period", "weekly")

o = s:option(Value, "minute", translate("分钟"))
o.datatype = "range(0,59)"
o.default = "0"
o:depends("period", "daily")
o:depends("period", "weekly")
o:depends("period", "interval")

o = s:option(ListValue, "weekday", translate("星期几"))
o:value("0", translate("周日"))
o:value("1", translate("周一"))
o:value("2", translate("周二"))
o:value("3", translate("周三"))
o:value("4", translate("周四"))
o:value("5", translate("周五"))
o:value("6", translate("周六"))
o.default = "1"
o:depends("period", "weekly")

o = s:option(Value, "every", translate("每隔几小时"))
o.datatype = "range(1,24)"
o.default = "6"
o:depends("period", "interval")

o = s:option(Value, "expr", translate("cron 表达式"))
o.default = "30 4 * * 1,3,5"
o.description = translate("标准 5 段 cron：分 时 日 月 周。例：30 4 * * 1,3,5 表示每周一三五 4:30")
o:depends("period", "custom")

-- 保存后立即把配置写入 crontab。
-- 同时挂在 on_save 和 on_after_commit：前者覆盖「保存」按钮，
-- 后者覆盖「保存并应用」。两份钩子都幂等，重复执行一次没有副作用。
local function apply_cron()
	luci.util.exec("/usr/bin/rclonemount cron-sync >/dev/null 2>&1 </dev/null")
end
m.on_after_save = apply_cron
m.on_after_commit = apply_cron

return m
