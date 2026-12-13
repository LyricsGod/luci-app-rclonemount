# luci-app-rclonemount

OpenWrt / iStoreOS 上的 LuCI 网盘挂载管理界面。

把「网盘 → Alist/OpenList(WebDAV) → rclone mount → Jellyfin」这条链路做成可视化管理：
挂载点、WebDAV 地址、缓存、并发、重试等参数全部在界面里改，不用再手敲命令、不用手动改 `rclone.conf`。

## 功能

**运行状态页**（状态 → 网盘挂载 → 运行状态）

- 挂载状态、文件系统、读写模式、allow_other、PID、进程内存、已运行时长
- 当前生效的配置（挂载点、WebDAV 地址、缓存上限、目录缓存时间、请求上限）
- 缓存占用、磁盘剩余、日志大小、挂载点顶层目录
- OpenList / Jellyfin 容器 / 定时任务状态
- 最近 6 条日志

**四个操作按钮**

| 按钮 | 作用 |
|---|---|
| 按层级刷新 | 通过 rclone rc 的 `vfs/refresh` 刷新根目录 + 到第 N 层（默认 2）的所有目录，不递归。适合网盘顶层有新增时快速同步 |
| 按路径刷新 | 递归刷新指定目录及其所有子目录，支持多路径。三级及更深的剧集目录必须用这个 |
| 重新挂载 | 重新挂载让配置生效，完成后自动重启 Jellyfin 容器 |
| 重启容器 | 修复容器内 `Transport endpoint is not connected` |
| 卸载 | 只卸载不删数据 |

**看门狗**

每 10 分钟检查一次，挂载掉了自动挂回去。主动执行 `rclonemount stop` 或界面点「卸载」
会留下标记，不会被自动挂回 —— 只有崩溃、重启后没挂上这类情况才自愈。

**关于「刷新目录缓存」为什么走 rc 而不是 SIGHUP**

早期版本靠 `kill -HUP` 让 rclone 清缓存，实际经常点了没反应。原因是 rclone 收到 SIGHUP
走的是 `Dir.ForgetAll()`，它有两个硬限制：

1. 目录里存在 virtual entry（曾通过挂载点建过目录、上传过文件）时，`ForgetAll` 会**跳过**
   清空该目录的 `items`，缓存根本清不掉；
2. SIGHUP 只清 rclone 进程内的目录缓存，**完全不碰内核 FUSE 缓存**，配了较大的
   `--attr-timeout` 时内核还会继续返回旧结果。

因此现在改为：挂载时加 `--rc`，刷新时调用 `vfs/refresh` 强制重读，逐个刷新
「根 + 一级 + 二级目录」。不使用 `recursive=true` —— 那会全盘重扫，网盘大时能卡住数分钟。
rc 不可用时才回退到 SIGHUP，并在界面提示该回退可能无效。

> 注意：`--rc` 与 rclone 自带的 `--daemon` 不能同时用（父子进程会抢同一个 rc 端口，
> 直接 `bind: address already in use` 起不来），所以挂载改用 `setsid` 自行后台化。

**两种刷新方式**

操作区提供两个独立按钮，对应两种策略：

| 按钮 | 覆盖范围 | 实测耗时 |
|---|---|---|
| **按层级刷新** | 根目录 + 到第 N 层的所有目录（不递归），默认 N=2 | 2 层 18 个目录约 2 秒；3 层 168 个约 34 秒 |
| **按路径刷新** | 勾选保存的路径，递归刷新该目录及全部子目录 | 单个剧集目录约 2 秒，「夸克云盘/动漫」约 14 秒 |

网盘的实际结构通常是 `夸克云盘/动漫/FX战士久留美/xx.mkv` —— 剧集文件在**第三层**。
按层级刷新默认只到 2 层，所以刷不到新集；这时用**按路径刷新**。

**常用刷新路径可保存**

路径不必每次手输。到「配置 → 常用刷新路径」里添加，像 DNS 转发那样一条一条加：

| 字段 | 说明 |
|---|---|
| 路径 | 相对挂载点，例如 `夸克云盘/动漫` |
| 层级 | `0` = 递归刷新该目录下所有层级（推荐）；`1`~`6` = 只刷到该层，不递归，更快 |
| 启用 | 关掉后这条仍保留，但不参与刷新 |

保存后，状态页的「按路径刷新」会列出这些条目，每条带复选框：

- 勾选若干条 → 点「刷新勾选的路径」，只刷选中的
- 全选或不选 → 刷新全部启用的条目

状态页还保留了「临时刷新其它路径（不保存）」折叠区，偶尔刷一次别的目录用。

命令行等价写法：

```sh
# 按层级，默认 2 层
/usr/bin/rclonemount refresh-depth 2

# 刷新所有已保存的路径
/usr/bin/rclonemount refresh-saved

# 只刷第 1、3 条保存的路径（按列表顺序）
/usr/bin/rclonemount refresh-saved '1,3'

# 临时刷指定路径，不保存
/usr/bin/rclonemount refresh-path '夸克云盘/动漫,夸克云盘/剧集'

# 兼容旧写法，等同于 refresh-depth 2
/usr/bin/rclonemount refresh
```

> **关于「本机储存」**：如果某个顶层挂载把整个路由器根文件系统映射进来
> （例如 OpenList 的 Local 存储挂在 `/`），按层级刷新会递归枚举到 `/proc`、`/sys`，
> 极慢且刷出大量 `file does not exist` 报错。默认已在
> 「按层级刷新时跳过的顶层目录」里排除它，需要时可在配置页调整。
> 按路径刷新不受此限制。

**定时刷新（默认关闭，可自定义）**

到「配置 → 定时刷新」里开启并设置，保存后立即写入 crontab，无需手动改 crontab：

| 周期 | 可设置 |
|---|---|
| 每天 | 小时、分钟 |
| 每周 | 星期几、小时、分钟 |
| 每隔 N 小时 | 间隔 1~24 小时、分钟 |
| 自定义 cron | 标准 5 段表达式，如 `30 4 * * 1,3,5` |

关闭开关后对应 crontab 行会被移除，不影响日志轮转和看门狗等其它定时任务。
如果开启时还没配置常用路径，会自动回退到按层级刷新 depth=3，不会空跑。

命令行也可手动同步：`/usr/bin/rclonemount cron-sync`。

> 为什么不干脆默认全盘递归：实测 800 个三级目录逐个刷要 158 秒，
> 而「逐个二级目录递归刷」超过 5 分钟仍未完成，对路由器负载和 OpenList 的
> 请求量都不划算。按路径指定是最快最准的做法。

**配置页**（状态 → 网盘挂载 → 配置）

| 分组 | 可改项 |
|---|---|
| 基础设置 | 启用、Remote 名称、**挂载点路径**、缓存目录、日志文件、rclone 配置文件、OpenList 根地址、**rclone 控制端口**、**按层级刷新时跳过的顶层目录** |
| WebDAV 设置 | 是否自动同步、**WebDAV 地址**、后端类型、用户名、密码 |
| 缓存与读取 | 缓存上限、最小保留空间、有效期、预读、缓冲区、分块大小与上限、目录缓存、属性缓存 |
| 并发与重试 | 并发传输/检查数、每秒请求上限与突发、超时、重试次数与间隔、底层重试、日志级别 |
| 挂载选项 | 只读、allow_other、允许非空目录、mmap、清空 Referer |
| Jellyfin 集成 | 启用、容器名、挂载后是否重启容器 |

改完保存后点「重新挂载」生效。

## 安装

### 两种方式怎么选

| 格式 | 适用 | 说明 |
|---|---|---|
| **ipk** | OpenWrt 24.10 及更早、iStoreOS（opkg 体系） | 用 `opkg install`，大多数设备现在是这个 |
| **apk** | OpenWrt 24.10+ 开启 APK 支持、25.x 起默认 | 用 `apk add`，是新格式 |

每个 Release 都同时提供两种，按自己系统的包管理器挑。

> apk 包由官方 `abuild` 在 Alpine 容器里构建，格式标准；
> 由于是 CI 临时环境构建，没有可信签名，安装时加 `--allow-untrusted`。

```sh
# opkg 体系
opkg install luci-app-rclonemount_1.3.0-1_all.ipk

# APK 体系
apk add --allow-untrusted luci-app-rclonemount-1.3.0-r0.apk
```

### 方式一：免编译（推荐先试这个）

把整个目录拷到路由器上，然后：

```sh
sh install.sh
```

卸载：

```sh
sh install.sh uninstall
```

### 方式二：用 OpenWrt SDK 编译 ipk

```sh
# 把本目录放到 SDK 的 package/ 下
cp -r luci-app-rclonemount ~/openwrt-sdk/package/
cd ~/openwrt-sdk
make package/luci-app-rclonemount/compile V=s
# 产物在 bin/packages/*/luci/
```

作为 feed 使用时，把目录放进 `feeds/luci/applications/`，Makefile 里的
`include ../../luci.mk` 就正确；放在自建 feed 则要改成
`include $(TOPDIR)/feeds/luci/luci.mk`。

## 目录结构

```
luci-app-rclonemount/
├── Makefile                              # OpenWrt 包定义（luci.mk）
├── README.md
├── LICENSE
├── install.sh                            # 免编译安装
├── luasrc/                               # → /usr/lib/lua/luci/
│   ├── controller/rclonemount.lua        # 菜单与动作
│   ├── model/cbi/rclonemount.lua         # 配置表单
│   └── view/rclonemount/status.htm       # 状态页
├── apk/                                  # APK 格式构建材料
│   ├── APKBUILD                          # abuild 构建脚本（noarch）
│   ├── luci-app-rclonemount.post-install
│   └── luci-app-rclonemount.pre-deinstall
└── root/                                 # → 文件系统根
    ├── etc/
    │   ├── config/rclonemount            # UCI 默认配置
    │   ├── init.d/rclonemount            # 服务脚本
    │   └── uci-defaults/zzz-rclonemount  # 首次启动：enable + 加定时任务
    └── usr/bin/rclonemount               # 挂载控制脚本
```

## 命令行

```sh
rclonemount start      # 挂载（会先同步 WebDAV 配置、等 OpenList 就绪）
rclonemount stop       # 卸载
rclonemount restart    # 重新挂载
rclonemount refresh-depth 2              # 按层级刷新，默认 2 层
rclonemount refresh-saved                # 刷新所有已保存的常用路径
rclonemount refresh-saved 1,3            # 只刷第 1、3 条
rclonemount refresh-path 夸克云盘/动漫     # 临时刷指定路径（不保存）
rclonemount status     # 看状态
rclonemount sync       # 只把 WebDAV 配置同步到 rclone.conf

/etc/init.d/rclonemount {start|stop|restart|reload|status|enable|disable}
```

配置文件 `/etc/config/rclonemount`：

```sh
uci set rclonemount.main.mountpoint='/mnt/nvme0n1p5/Alist'
uci set rclonemount.webdav.url='http://127.0.0.1:5244/dav'
uci commit rclonemount
/etc/init.d/rclonemount restart
```

## 依赖

- `rclone` 与 `luci-base`（必需）
- 内核 FUSE 支持（`kmod-fuse`）+ `fuse3-utils` —— 一般系统已自带，可先确认
  `ls /dev/fuse && opkg list-installed | grep fuse`
- Alist 或 OpenList（提供 WebDAV）
- Docker + Jellyfin（可选，用于「挂载后重启容器」）

> 注意：依赖里**不要**声明 `fuse-utils`（fuse 2.x 的旧包），现在系统基本都是 fuse3，
> 声明它反而会因为源索引校验失败导致装不上。

## 几个设计上的坑

开发过程中踩到并已在代码里规避的问题，改代码时注意：

1. **WebDAV 密码千万别二次混淆**：`rclone.conf` 里的 `pass` 存的**就是混淆后的密文**。
   界面密码留空时要原样写回，如果再跑一次 `rclone obscure`，会变成「密文的密文」，
   表现是挂载成功但一读就 `401 Unauthorized`，紧接着疯狂重试把网盘打到 `429`。
   （这个坑作者踩过，代码里已注释警告。）
2. **探测 OpenList 要打根地址**：`/dav/` 对 GET/HEAD 回 401/405，会被误判成服务没起来。
   同理 busybox 的 `nc` 不带 `-z`，`wget --spider` 也不可靠。
3. **不能对挂载点做 `df`**：量到的是 rclone 挂载本身（会显示 1.0P），
   必须用物理分区上的路径（代码里用的是缓存目录）。
4. **挂载后必须重启 Jellyfin 容器**：容器通常比挂载脚本更早启动，
   容器内绑定的是挂载前的旧实例，不重启就会报 `Transport endpoint is not connected`。
5. **rclone 早期版本没有 `--log-file-max-size`**：日志轮转靠 cron 做
   （先 cp 备份一份再截断），不要加那两个参数，否则挂载直接失败。
6. **LuCI 里 `string.gsub` 返回两个值**：直接 `tonumber(sh(...))` 会把替换次数
   当成进制基数报错，`sh()` 里用外层括号截断成单值。

## 排障：WebDAV 全部返回 429，但 OpenList 网页能正常访问

现象：rclone 挂载读不到任何内容，日志刷 `429 Too Many Requests`，
可 OpenList 网页端浏览网盘却一切正常 —— 看起来像网盘被限流，其实不是。

**一条命令就能区分**，用错误密码访问 WebDAV：

```sh
curl -u 用户名:故意写错的密码 -X PROPFIND -H 'Depth: 1' http://127.0.0.1:5244/dav/
```

- 返回 **429** → 请求在认证之前就被拦了，是 OpenList 对 `/dav/` 的限流，跟网盘无关
- 返回 **401** → 认证链路正常，问题在别处

也可以直接看 OpenList 日志，对比来源 IP：

```
429 | 127.0.0.1     | PROPFIND "/dav/"   ← rclone 走的，被限流
207 | 192.168.2.170 | PROPFIND "/dav/"   ← 浏览器走的，正常
```

**原因**：OpenList 对 `/dav/` 有按 IP 的限流钩子，rclone 的高频请求触发后，
计数不会自动恢复，于是所有来自该 IP 的 WebDAV 请求（连错误密码的也是）一律 429。

**解决**：

```sh
/etc/init.d/openlist restart   # 重启 OpenList 重置限流
```

同时把 `network.tpslimit` 调低（默认 8，遇到限流可降到 5 或 3），减少触发概率。
必要时去 OpenList 后台调整或关闭 WebDAV 限流。

## 关于 Jellyfin

光有挂载不够，刮削慢的元凶常在 Jellyfin 这边，建议：

- 关闭「提取章节图片」和「缩略图/Trickplay 提取」——这两项会把整个视频文件从头读到尾
- 关闭「启用实时监听」，改用定时扫描
- 元数据不要存到媒体所在文件夹（网盘是只读挂载，写会失败）
- 开启硬件转码

媒体库路径填容器内的路径，例如 `/Alist/夸克云盘/电影`。

## 许可证

MIT
