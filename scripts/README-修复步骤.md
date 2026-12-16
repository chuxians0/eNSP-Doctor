# eNSP 修复包 v5 — 修复步骤

适用情况（浩平真机检测报告 2026-12-16 21:28）：Windows 11 26H2 build 26340.9502，
VBS 正在运行（阻断）、HVCI 未运行、eNSP 1.3.00.100（E:\Network\Huawei\eNSP\）、
VirtualBox 5.2.44、Host-Only 网卡缺失（阻断）、VBoxSup 驱动未找到（未知）。
结论二档：可修复后用。本包不装 KB5053656（只适用于 24H2/26100，不要硬装）。

> v2 修复（真机实锤 2026-12-16 21:37）：VBS 关掉重启后 AR 仍错误40，04 脚本显示已有
> 「VirtualBox Host-Only Ethernet Adapter #2」192.168.56.1/24 并误判无需修复。
> 根因是网卡名带 #2 后缀：eNSP 的 AR_Base 硬编码引用无后缀名
> 「VirtualBox Host-Only Ethernet Adapter」，VBoxManage.log 报
> `Interface ('VirtualBox Host-Only Ethernet Adapter') is not a Host-Only Adapter interface (VERR_INTERNAL_ERROR)`。
> v2 的 04 脚本以 `VBoxManage list hostonlyifs` 为准，只有无后缀名 + 192.168.56.1/24
> 才算通过；只有 #2 时经确认后用 Rename-NetAdapter 改名去后缀并读回验证。
> 检测程序升 v1.2：Get-NetAdapter 加 -IncludeHidden（v1 漏检了这块 #2 网卡），
> 名字带 # 后缀判阻断并给出改名命令，自测增至 23 项。
>
> v3 修复（真机实锤 2026-12-16 21:39）：v2 的 04 脚本拿 VBoxManage 显示的名字
> 「VirtualBox Host-Only Ethernet Adapter #2」去 Rename-NetAdapter，报错
> 「找不到任何 Name 属性等于该值的 MSFT_NetAdapter 对象」。说明 Windows 侧网卡
> Name 根本不是这个（可能叫「以太网 x」或隐藏），VBoxManage 的名字来自驱动/注册表，
> 两边不一致；检测 v1 的 Get-NetAdapter 漏检也印证 Name 不匹配。
> v3 的 04 脚本改名前先诊断输出全部网卡的 Name/InterfaceDescription/Status/
> InterfaceGuid 到日志，再按 InterfaceDescription -like '*VirtualBox Host-Only*'
> 定位候选、用其 Windows 实际 Name 改名为无后缀名；按描述也找不到时，经输入 YES
> 确认后用 `VBoxManage hostonlyif remove "VirtualBox Host-Only Ethernet Adapter #2"`
> 删除再 `hostonlyif create` 重建（只删这一块 VirtualBox 虚拟网卡），创建后名字
> 仍带后缀再按描述改名，全程读回验证无后缀名 + 192.168.56.1/24。
> 检测程序升 v1.3：Host-Only 判定同时看 InterfaceDescription 匹配网卡的实际 Name，
> 实际 Name 带 # 后缀或与无后缀名不一致（NameMismatch）都判阻断，并给出按描述定位
> 的改名命令，自测增至 27 项。
>
> v4 修复（真机实锤 2026-12-16 21:41）：按 v3 方法改名后，Get-NetAdapter 显示
> Name=「VirtualBox Host-Only Ethernet Adapter」（无后缀，改名成功），但
> InterfaceDescription=「VirtualBox Host-Only Ethernet Adapter #2」，AR 仍错误40。
> 结论：VirtualBox list hostonlyifs 认的是驱动实例名/描述，改 Windows 连接名无效；
> 必须删除重建 hostonlyif 让新实例描述无后缀（或改 *_Base 绑定名，本包不走后者）。
> v4 的 04 脚本判定以 VBoxManage 名为准：只要带 # 后缀，哪怕 Windows Name 已无
> 后缀，也判未修好，直接走删除重建——先关 eNSP/VirtualBox，输入 YES 后
> `hostonlyif remove "实际后缀名"` 再 `hostonlyif create`，读回新名；新名无后缀
> 则设 192.168.56.1/24 并验证，Windows 连接名不一致时顺手辅助改名；新名仍带
> 后缀（#3 等）则停下给幽灵设备实例清理步骤（设备管理器显示隐藏设备、删灰色
> VirtualBox Host-Only 实例、重启后再 create），不自动删设备。
> 检测程序升 v1.5：InterfaceDescription 带 # 后缀判阻断（DescriptionSuffix），
> 说明改连接名无效、必须删除重建，自测增至 34 项。

> v5 修复（真机实锤 2026-12-16 21:43）：按 v4 方法 `hostonlyif remove
> "VirtualBox Host-Only Ethernet Adapter #2"` 后 `hostonlyif create`，新网卡仍叫
> 「VirtualBox Host-Only Ethernet Adapter #2」，IP 还变成 192.168.103.1。说明幽灵
> 设备实例占着无后缀名，反复删建没用。v5 的 04 脚本在带后缀时给出两条分支
> （用户选择，默认推荐先 A 快速验证）：
> A 改绑定名（可逆）：备份 eNSP `vboxserver` 下各 *_Base（AR/WLAN_AC/AP/AD/SAP）
> 的 .vbox，把快照与硬件两处 HostOnlyInterface name 改成实际后缀名（如 #2），
> 无 BOM UTF-8 写回，并把该网卡 IP 设回 192.168.56.1/24；05 脚本一键还原备份。
> 若 eNSP 启动时重写 .vbox 把绑定名改回无后缀，A 无效转 B。eNSP 路径从注册表
> 卸载项取，可用 `-EnspPath` 参数指定，不写死盘符。
> B 清幽灵实例（根治）：`pnputil /enum-devices /class Net /disconnected` 列断开的
> VirtualBox Host-Only 实例，逐个展示实例 ID、输入 YES 后
> `pnputil /remove-device` 删除（绝不删 Up 的真实网卡/VMware/WLAN），再
> remove #2 + create，验证新名无后缀并设 192.168.56.1/24。
> 检测程序升 v1.5：描述带后缀时给出 A/B 两路说明，自测增至 34 项。

## 安全承诺

- 每件脚本都要管理员权限、都要手动输入 `YES` 才执行，全程写日志到 `logs/`。
- 不关防火墙、不关 UAC、不卸载任何软件、不自动重启。
- 关 VBS 会降低 Windows 安全防护，WSL2 / Docker / Windows 沙盒 / Hyper-V 暂时不能用；
  VMware、VirtualBox 不受影响。随时可用 03 步回滚。

## 严格顺序（不要跳步）

### 第 0 步：解压
把 zip 解压到一个不含中文和空格的目录（例如 `D:\eNSP-Fix\`）再运行，避免路径问题。

### 第 1 步：备份
右键 `01-备份现状.bat` →「以管理员身份运行」，输入 `YES`。
- 预期：同目录生成 `backup-时间戳/`，内含 DeviceGuard.reg、bcdedit-enum.txt、
  state.json、网卡清单；并尝试创建系统还原点。
- 失败分支：还原点创建失败时按提示手动开启系统保护并创建还原点，建好再继续；
  备份目录没生成就不要做第 2 步（02 脚本也会拦住）。

### 第 2 步：关闭 VBS
右键 `02-关闭VBS修复.bat` → 管理员运行，读完警告后输入 `YES`。
- 预期：bcdedit 与注册表写入成功并读回 0，脚本提示重启（默认不重启，自己手动重启）。
- 失败分支：bcdedit 失败多为组策略/安全启动策略限制，截图 `logs/` 里日志反馈，不要强行改其他设置。

### 第 3 步：重启 + 确认
手动重启电脑。重启后 Win+R 输入 `msinfo32`：
- 预期：「基于虚拟化的安全性」显示「未启用」，且不再提示检测到虚拟机监控程序。
- 失败分支：仍显示「正在运行」，说明 VBS 被策略重新启用或还有其他虚拟化功能在拉起
  hypervisor，先重跑检测程序看 VBS 项证据，再反馈，不要反复乱改。

### 第 4 步：修复 Host-Only 网卡（带后缀选 A 改绑定名 / B 清幽灵实例，改连接名无效）
先关掉 eNSP 和 VirtualBox（包括托盘图标和正在运行的设备），再右键
`04-修复HostOnly网卡.bat` → 管理员运行，输入 `YES`。
- 判定标准（v4）：以 `VBoxManage list hostonlyifs` 的 Name 为准，必须存在名字恰为
  无后缀「VirtualBox Host-Only Ethernet Adapter」且 IP 192.168.56.1/24 才算通过。
  只要 VBoxManage 名带 # 后缀，哪怕 Windows 连接名已无后缀、IP 也对，都不算修好
  ——eNSP 硬编码无后缀名，VirtualBox 认驱动实例名/InterfaceDescription。
- 重要（v4/v5 真机实锤）：改 Windows 连接名去不掉描述后缀；remove+create 重建
  仍带 #2（IP 还会变 192.168.103.1），幽灵设备实例占着无后缀名，不要反复删建。
  04 脚本先诊断全部网卡留档，带后缀时让你选分支（回车默认 A）：
  - A 改绑定名（默认推荐先快速验证，可逆）：关 eNSP/VirtualBox 后备份各 *_Base
    的 .vbox 到 `backup-vbox-时间戳/`，把 HostOnlyInterface name 改成实际后缀名，
    IP 设回 192.168.56.1/24。还原跑 `05-还原Base绑定名.bat`。若 eNSP 重写 .vbox
    把绑定名改回无后缀、AR 仍 40，A 无效转 B。
  - B 清幽灵实例（根治）：pnputil 列断开的 VirtualBox Host-Only 实例，逐个 YES
    确认删除（绝不删 Up 的真实网卡/VMware/WLAN），再 remove 后缀名 + create，
    验证新名无后缀并设 192.168.56.1/24；仍带后缀就停下反馈日志，不要手动乱删。
- 预期：缺失则创建；无后缀但 IP 不对则改 IP；带后缀走 A 或 B 后按各自验证标准
  （A：绑定名=实际后缀名 + IP 对；B：新名无后缀 + IP 对）再单台 AR 验证。
- 说明：VBoxSup 驱动缺失很可能是被 VBS/内存完整性拦下没装上，关 VBS 重启后可能自愈，
  这一步能创建成功就说明驱动已恢复。
- 失败分支：创建失败时按脚本给的下一步走——以管理员对 VirtualBox 5.2.44 安装包选
  「修复」（不要卸载、不要混装 7.x），查杀毒拦截记录，确认
  `C:\Windows\System32\drivers\VBoxSup.sys` 是否出现；仍不行把日志和检测报告一起反馈，
  再议 VirtualBox 7.2 + 垫片路线。

### 第 5 步：重跑检测对照
双击 `Run-eNSP-Doctor.bat`（v1.5，InterfaceDescription 带 # 后缀判阻断，哪怕 Name 已无后缀）。
- 预期：VBS、Host-Only 两项阻断消失；结论升一档或阻断明显减少。
- 自测可先双击 `Run-SelfTest.bat`，应 34 项全 PASS。

### 第 6 步：eNSP 单台验证
打开 eNSP，只放一台 AR2220 启动：
- 预期：设备启动成功、指示灯变绿、双击进入命令行出现 `<Huawei>` 提示符，
  能敲 `display version` 并有输出。
- 失败分支：VBS 已关仍报错误 40 时，先查两件事，不要重装 eNSP：
  1. 网卡名/描述后缀：`VBoxManage list hostonlyifs` 看 Host-Only 网卡名、或
     Get-NetAdapter 看 InterfaceDescription 是不是带 # 后缀；是就回第 4 步跑 v5 的 04 脚本选 A 改绑定名或 B 清幽灵实例（IP 对了、Windows 连接名无后缀都不算数，改连接名无效；remove+create 仍带后缀也别反复删建）。
  2. VBoxManage.log 最新签名：`is not a Host-Only Adapter interface` 就是上面的网卡名问题；
     -5607 才是 26H2 内核兼容问题（原版 5.2 路线可能走不通，转垫片/NetLab）。
  把 VBox.log / VBoxHardening.log（检测程序会定位路径）和检测报告一起反馈。

## 回滚方法

任何时候想恢复：右键 `03-回滚恢复VBS.bat` → 管理员运行 → 输入 `YES` → 手动重启。
它按最新 `backup-*/state.json` 精确恢复注册表（原本没有的值会删掉恢复未设置），
并把 hypervisorlaunchtype 恢复为 auto。重启后 VBS、WSL2、Docker 恢复；
代价是 eNSP 回到修复前状态。Host-Only 网卡不用删，留着无害。
更彻底的回滚可用第 1 步创建的系统还原点。

## 验证清单（逐项打勾再算修好）

- [ ] 01 备份目录存在，还原点创建成功（或已手动创建）
- [ ] 02 执行成功并已重启，msinfo32 显示 VBS「未启用」
- [ ] 04 分支 A：各 *_Base 绑定名已改实际后缀名、备份目录存在、IP 192.168.56.1/24；或分支 B：VBoxManage 名与 InterfaceDescription 都是无后缀且 IP 192.168.56.1/24
- [ ] 重跑检测：VBS 阻断消失（走 A 时 Host-Only 描述后缀项仍会报阻断，以 AR 实测为准）
- [ ] eNSP 单台 AR2220 启动成功并进入命令行，`display version` 有输出
- [ ] 之后再逐步加 S5700、PC 做连通性实验，不要一上来开大拓扑
- [ ] 知道回滚入口（03 脚本 + 还原点），WSL2/Docker 暂时不可用可接受

## 文件清单

| 文件 | 作用 |
|---|---|
| Run-eNSP-Doctor.bat / eNSP-Doctor.ps1 | 只读检测 v1.5（描述带 # 后缀判阻断并给出 A 改绑定名 / B 清幽灵实例两路） |
| Run-SelfTest.bat | 检测程序自测（34 项断言） |
| 01-备份现状.bat/.ps1 | 备份注册表/启动配置/网卡，尝试建还原点 |
| 02-关闭VBS修复.bat/.ps1 | 关 VBS/Hyper-V（需确认、需重启） |
| 03-回滚恢复VBS.bat/.ps1 | 按备份恢复 VBS（需确认、需重启） |
| 04-修复HostOnly网卡.bat/.ps1 | 以 VBoxManage 名为准，带 # 后缀选 A 改 *_Base 绑定名（备份可逆）或 B pnputil 清幽灵实例后重建，改连接名只作辅助 |
| 05-还原Base绑定名.bat/.ps1 | 把 04 分支 A 备份的各 *_Base .vbox 一键拷回原位 |
| README.md | 检测程序说明 |
| README-修复步骤.md | 本文件 |

## v6 一键自查自修复（2026-12-16）

真机已验证关 VBS + 改绑定名在一台 26H2 机器上成功，但不代表所有电脑。v6 新增一键入口 `eNSP自查自修复.bat` + `Invoke-eNSPAutoFix.ps1`：自查逐项状态表（通过/可自动修/需重启/需下载安装/需手动）+ 三档结论 + HTML/JSON 报告；L1 低风险自动修（建网卡/设 IP/改绑定名/清残留，端口只报告）、L2 需重启（关 VBS 前备份、明确告知必须重启与 WSL2/Docker 影响、状态文件 `%ProgramData%\eNSP-Doctor\state.json` + 登录续跑、确认才倒计时重启）、L3 需下载安装（两套版本矩阵：原版 VirtualBox 5.2.44/Wireshark 2.6.6/WinPcap 4.1.3，新版垫片 VirtualBox 7.2.x/Wireshark 5.0.0/Npcap 1.90；官方链接/静默参数/installers 目录识别，垫片只给说明不自动装）、L4 需手动（BIOS/幽灵实例/驱动签名）。修完复查 + 可选 AR_Base 冒烟。分步 01–05 保留。v6 未经真机完整跑通，详见 README.md。

## v6.1 误判修正（2026-12-16 21:51 真机自查）

已修好机器跑 v6 自查判二档，三处误判：① WinPcap 4.1.0.2980 被子串匹配误报为 Npcap——改整词匹配，Npcap 需专属证据（卸载项/`Program Files\Npcap`/注册表/`System32\Npcap`）才报，共存才警告；② Host-Only #2 绑定已适配仍判 L4 阻断——改后缀+绑定一致+IP 正确判通过，仅绑定不一致 L1 改绑定名；③ eNSP 开着三进程判残留——改有 Client=使用中判通过、绝不提议结束，无 Client 孤儿才残留，L1 前 eNSP 在跑整体提示关闭后重跑。检测升 v1.7 同修三处。自测自修复 54 项、检测 40 项。目标：已修好机器复查一档可直接用（26H2 无官方支持只提示不降档），待真机复查确认。

## v6.2 修正（Doctor exit 1 根因）

真机自测 AutoFix 54/54、Doctor exit 1 且无 FAIL：根因是 eNSP-Doctor.ps1 一行修复计划文本用了 C 风格 `\"` 转义，PowerShell 解析整个脚本失败、自测一条没跑。已改单引号字符串，全部 ps1 解析器校验通过，Doctor 40/40、AutoFix 54/54。自测输出改为分段汇总 + 失败项结尾集中重列，exit 码语义写在 Run-SelfTest.bat 输出里。

## v6.3 修正（VBoxSVC 误判，2026-12-16 22:04 真机）

关 eNSP 后仅 VBoxSVC(8288) 常驻被 v6.2 判 L1 残留、结论降二档。VBoxSVC 是 VirtualBox 正常后台服务，无害、会自动重启：AutoFix 与 Doctor v1.7.2 同步改为单独存在判通过（附注正常后台服务）、永不列入结束名单；仅无 Client 的 VBoxHeadless/eNSP_VBoxServer 判残留。自测检测 42 项、自修复 56 项，PowerShell 7 实跑全过，待真机复跑确认一档。
