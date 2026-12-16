# eNSP-Doctor

> eNSP 在新版 Windows 11 上启动设备报**错误 40**？先自查、再分级自修复：能自动修的自动修，需重启的明确告知并在重启后自动续跑，版本不对的给出目标版本与官方下载，修不了的给出图文式手动步骤。
>
> v7.3 新增**蓝屏历史（近30天）检测**：读 System 日志 BugCheck 事件（WER-SystemErrorReporting 1001），有蓝屏只警告（橙色行 + 英雄卡警告统计）不降档、无人值守不处理只在报告列明，读不到日志判未知不误报；背景是真机原版路线 AR 运行中蓝屏 d1（VirtualBox 5.2 老驱动在新版 Windows 11 的已知兼容性风险）。同时包含并复核 v7.2 两处页面优化（英雄卡统计盒不裁切贴边、日志抽屉自查后默认收起且标题摘要不重叠、列表至少 6 行）。
>
> v7.2 优化 GUI 细节（英雄卡统计盒不再裁切、日志抽屉限高且自查后默认收起、版本矩阵页签做成原版/垫片双路线卡），双路线详解见 [docs/路线说明.md](docs/路线说明.md)。v7.1 按确认参考图重做 GUI 界面（卡片式状态列表、路线胶囊切换、日志抽屉），并把「一键修复」改为**无人值守**：只弹一次总确认，之后全程自动执行（含自动重启续跑）。v7.0 把已真机验证的 v6.3 自查自修复脚本封装为 **C# WinForms / .NET 8 单文件 EXE**：GUI 内嵌 PowerShell 脚本资源，运行时释放到 `%ProgramData%\eNSP-Doctor\scripts\`，通过 `-GuiMode` 行协议与脚本交互。也可以不用 GUI，直接跑 `scripts/` 里的 bat / ps1。

![eNSP-Doctor 界面截图](docs/screenshot.png)

<!-- 截图占位：请把真实运行截图放到 docs/screenshot.png（建议 GUI 自查结果页，含逐项状态表与三档结论），放好后删除本行注释。不要放效果图冒充实机截图。 -->

## 功能

- **一键自查**：系统版本 / BIOS 虚拟化 / VBS / HVCI / hypervisor 启动类型 / eNSP / VirtualBox / Wireshark / WinPcap / Npcap 版本矩阵 / Host-Only 网卡名与 IP / 各 `*_Base` 绑定名一致性 / 残留进程 / 端口占用 / VBox 日志错误签名 / **蓝屏历史（近30天，BugCheck 事件次数+最近停止代码）**，逐项给出状态（通过 / 警告 / 可自动修 / 需重启 / 需下载安装 / 需手动）与三档结论（一档可直接用 / 二档可修复后用 / 三档暂不可用），生成 HTML/JSON 报告（`reports\`）与日志（`logs\`）。蓝屏警告不计阻断、不影响档位：原版路线提示老驱动已知风险与垫片出路，垫片路线提示排查其他驱动。
- **分级自修复（L1–L4）**，每级执行前展示将做什么、影响与回滚方式，确认后才执行：
  - **L1 低风险自动修**：Host-Only 网卡缺失则创建并设 `192.168.56.1/24`；IP 不对则设回；绑定名与实际网卡名不一致则备份后改 `.vbox`（可用 `05-还原Base绑定名` 还原）；无 eNSP 客户端时的孤儿残留进程经提示后结束；端口占用只报告、不杀未知进程。
  - **L2 需重启**：备份注册表与 bcdedit 后关闭 VBS / HVCI / `hypervisorlaunchtype=off`，写状态文件 `%ProgramData%\eNSP-Doctor\state.json` 并注册登录续跑（计划任务，失败退 RunOnce），明确告知必须重启及 WSL2 / Docker / 沙盒 / Hyper-V 暂时不能用的影响，确认后才倒计时重启（`shutdown /a` 可取消），选稍后则保留状态、下次自动续。
  - **L3 需下载安装**：版本不在矩阵内时给出目标版本、官方下载链接、静默安装参数与卸载旧版提醒；`installers\` 里放了官方安装包会自动识别；离线时提示把安装包放进 `installers\` 后重跑；绝不捆绑来路不明的包；垫片路线只给说明、不自动装。
  - **L4 需手动**：BIOS 开虚拟化、Host-Only 幽灵设备实例清理（逐个确认）、驱动签名等图文式步骤；蓝屏历史警告同属 L4，无人值守不处理、只在报告列明。
- **重启续跑**：状态文件记录路线、待办与写入时间；工具副本放 `%ProgramData%\eNSP-Doctor\tool\` 防原文件夹被删；程序用系统 LastBootUpTime 与状态写入时间比对判断是否真重启过，未重启只提示、不重复改；续跑完成清除计划任务与状态，防重复执行。
- **修复后复查** + 可选冒烟测试（无头启动 AR_Base 30 秒再 poweroff，需确认）。
- **分步脚本保留**：`01–05`（备份 / 关 VBS / 回滚 / 修 Host-Only / 还原绑定名）可随时改手动，每件需管理员权限并手动输入 `YES` 才执行。
- **自测**：检测与自修复脚本带纯函数断言自测（v7.3：Doctor 56 项、AutoFix 84 项（含 GuiMode 协议、无人值守与蓝屏代码映射/判定断言）），不碰本机设置。

安全底线：不关防火墙、不关 UAC、不卸载任何软件、不自动重启；关 VBS、装软件、删幽灵实例永不静默执行。

## 两条路线与版本矩阵

双路线详解（适用人群、代价、怎么切换）见 [docs/路线说明.md](docs/路线说明.md)；EXE 内「版本矩阵与路线说明」页签有同样的双路线卡。

原版 eNSP 经 `tools\VBox52.dll` 等版本锁定的 VirtualBox DLL 调用虚拟机，VirtualBox 6/7 的 COM 接口形状已变，原版直接报不支持——这不是改个版本号能绕的：要么留在 5.2（原版路线），要么用垫片翻译（垫片路线）。新版组件**不是**原版直接支持，两条路线的组件不要混装。

| 组件 | 原版路线（老版本组合） | 垫片路线（新组件 + 垫片） | 官方下载 | 版本不对怎么修 |
| --- | --- | --- | --- | --- |
| VirtualBox | **5.2.44**（官方配套 4.2.x–5.2.x，Win10/11 用 5.2.x） | **7.2.x**（核对时最新稳定 7.2.24，2026-12-15）+ ensp-vbox-shim 垫片 | 原版：virtualbox.org 旧版本页 `Download_Old_Builds_5_2`；新版：Oracle VirtualBox 下载页 | 卸载现版 → 重启 → 装目标版（静默 `--silent --ignore-reboot`），不要混装；原版机装了 6/7 要么降回 5.2.44 要么改走垫片路线 |
| Wireshark | **2.6.6**（华为官方配套；社区有 3.2.5 可用，未经官方确认） | **5.0.0**（2026-12-02 最新稳定，旧稳定 4.6.10，自带 Npcap 1.89） | wireshark.org/download.html；旧版在 `download/win64/all-versions` 归档 | 换目标版（NSIS 静默 `/S`）；原版装 Wireshark 时 Npcap 页**不要勾** WinPcap API-compatible Mode，否则顶掉真 WinPcap |
| WinPcap | **4.1.3 真版**（2013 年最后版，已停更） | 不需要 | winpcap.org/install | 先装 WinPcap 再装 Wireshark；提示「已有更新版 WinPcap」多半是 Npcap 兼容模式冒充：卸载 Npcap → 重启 → 装 WinPcap → 装 Wireshark 不勾兼容模式 |
| Npcap | **不装**（与 WinPcap 冲突） | **1.90**（2026-10-21 最新；Wireshark 5.0.0 自带 1.89 亦可） | npcap.com/#download | 免费版**无静默安装**（OEM 版才有 `/S`），GUI 手动点；eNSP 内置抓包与 Npcap 配合未经真机验证 |
| eNSP | 1.3（V100R003C00SPC100，华为已停更） | 同左 + 垫片 | 华为已下架，自备可信来源包 | 装序：WinPcap → Wireshark → VirtualBox → **eNSP 最后**（其安装器检查前三者）；本程序不捆绑、不下载 eNSP 包 |
| VBS / Hyper-V | **需关闭**（VBS 正在运行时 VirtualBox 5.2 无法正常启动设备；关后重启生效，WSL2 / Docker 暂时不能用） | 可保留 WSL2 / Hyper-V（代价见下） | — | L2 分级修复处理：先备份、确认、重启后自动续跑；回滚用 `03-回滚恢复VBS` 后重启 |

来源（2026-12-16 核对）：华为 eNSP V100R003C00SPC100 Release Notes / 安装指南（配套 WinPcap 4.1.3、Wireshark 2.6.6、VirtualBox 4.2.X–5.2.X，Win10 用 5.0–5.2）；Oracle VirtualBox 下载页与 7.2 更新日志（7.2.24，2026-12-15）；Wireshark 官网新闻（5.0.0，2026-12-02，自带 Npcap 1.89）；Npcap 官网更新日志（1.90，2026-10-21）；ensp-vbox-shim 开源仓库 README（github.com/lbxaaa/ensp-vbox-shim，面向 VirtualBox 7.2.x）。矩阵为核对时点数据，后续新版请以各官网为准。

### 垫片为什么存在

ensp-vbox-shim 是第三方开源 COM 垫片：放一个 `VBox52.dll` 垫片对 eNSP 假装 VirtualBox 5.2、做注册表版本伪装、给 `VAR_Plugin.dll` 打 28 站点可逆补丁，底层跑真实的 VirtualBox 7.2.x。它存在的理由是：原版 eNSP 锁死 5.2 的接口，而 5.2.44 在新版 Windows 11（如 26H2）上无官方支持、且与 VBS / Hyper-V 冲突；垫片路线可以保留 WSL2 / Hyper-V、用受支持的新版 VirtualBox，代价是 Hyper-V 之上启动明显慢（单台 AR/AC 3–5 分钟属正常，CE/NE 等大镜像更久）。

本程序对垫片路线**只给说明、不自动装**。手动步骤：装官方 VirtualBox 7.2.x + 原版 eNSP → 只从其 GitHub Releases 取整合包并核对说明 → 备份 eNSP 目录 → 双击其 `安装.bat` → 先跑其 `环境检查.bat` 只读诊断 → 单台 AR 验证；还原用其 `卸载.bat`。风险：第三方二进制补丁、非华为 / Oracle 官方、可能被杀毒拦截、后续更新可能失效。**垫片路线未经真机验证**（见「已验证 / 未验证」）。

## 用法

### 方式一：GUI（推荐）

1. 下载 Release 里的单文件 EXE，放到英文路径（例如 `D:\eNSP-Doctor\`）。
2. 双击运行（会请求管理员权限：自查中的部分系统信息与全部修复都需要提权）。
3. 先点自查，看逐项状态表与三档结论；一档可直接用就不用修。
4. 需要修复时点「一键修复」：只弹一次总确认框（列出将自动执行的 L1/L3/L2 事项、自动重启与续跑、回滚方式），点「开始无人值守修复」后全程不再弹窗；需重启时 60 秒倒计时自动重启（`shutdown /a` 可取消），重启登录后自动续跑完成剩余修复并生成报告（GUI 不自动拉起，完成后重新打开自查确认）；L4 需手动项跳过并在报告中列明。
5. 修完自动复查。**最终以开 eNSP 放单台 AR2220 进命令行（出现 `<Huawei>` 提示符、`display version` 有输出）+ 两台互联 ping 为准。**

GUI 首次运行会把内嵌脚本释放到 `%ProgramData%\eNSP-Doctor\scripts\`，报告、日志、备份与状态文件也都写在 `%ProgramData%\eNSP-Doctor\` 下（`reports\`、`logs\`、`backup-*\`、`state.json`），不污染 EXE 所在目录。

### 方式二：bat / PowerShell 脚本

不用 GUI 时，用仓库 `scripts/` 里的脚本（与 GUI 内嵌的是同一套）：

1. 解压 / 克隆到英文路径（例如 `D:\eNSP-Doctor\`）。
2. 双击 **`scripts\eNSP自查自修复.bat`**（自动提权）：自查出逐项状态表 → 生成 HTML/JSON 报告（`reports\`）→ 按 L1 → L3 → L2 → L4 分级修复，每级先展示将做什么、影响、回滚，输入 `YES` 才执行。
3. 只想看不修：`Invoke-eNSPAutoFix.ps1 -CheckOnly`；只跑只读检测：`Run-eNSP-Doctor.bat`；验证脚本逻辑：`Run-SelfTest.bat`（纯函数断言，不碰本机）。
4. 分步手动：`01-备份现状` → `02-关闭VBS修复` → 手动重启 → `04-修复HostOnly网卡` → 重跑检测 → 单台 AR 验证；回滚用 `03-回滚恢复VBS`（后重启）与 `05-还原Base绑定名`。顺序不要跳步，细节见 `scripts/README-修复步骤.md`。

脚本参数：`-Route Original|Shim|Auto`（默认按已装 VirtualBox 自动判定）、`-Auto`（只跳过 L1 低风险确认；关 VBS、装软件、删幽灵实例永不静默）、`-Unattended`（无人值守：L1/L2/L3 确认点自动执行、需重启自动重启续跑、L4 跳过并在报告列明；GUI 总确认一次后传入）、`-EnspPath`、`-SkipDoctor`。

### 常见坑（真机实锤）

- **改完设置没重启就试**：关 VBS 的注册表 / bcdedit 改动重启前不生效，`msinfo32` 里「基于虚拟化的安全性」仍是「正在运行」时 AR 照样错误 40。
- **Host-Only 网卡名带 `#2` 后缀**：eNSP 的 `*_Base` 硬编码引用无后缀名 `VirtualBox Host-Only Ethernet Adapter`，VirtualBox 认的是驱动实例名 / InterfaceDescription，改 Windows 连接名无效；`hostonlyif remove + create` 重建仍带 `#2` 多半是幽灵设备实例占着无后缀名。L1 的做法是备份后把各 `.vbox` 绑定名改成实际后缀名并把 IP 设回 `192.168.56.1/24`（可逆，`05` 还原）；根治是 L4 逐个清幽灵实例。
- **24H2 的 KB5053656 不要往新 build 硬装**：该补丁只适用于 26100 线，26H2（26340 线）不适用。
- **VBoxSVC 常驻不是残留**：它是 VirtualBox 正常后台服务，关 eNSP 后单独存在无害，不要结束它。
- **原版路线偶发蓝屏**：VirtualBox 5.2 老驱动（VBoxDrv/VBoxNetAdp6/VBoxNetLwf/VBoxUSBMon，2019 年）在新版 Windows 11 上有兼容性蓝屏风险，真机已实锤 AR 运行中蓝屏 d1（DRIVER_IRQL_NOT_LESS_OR_EQUAL）。这不是修复没修好，是原版路线的固有代价：不用 AR 时及时关设备、勤保存；一周内反复蓝屏就考虑垫片路线（VirtualBox 7.2 新驱动）或 NetLab。自查「蓝屏历史（近30天）」会提前警告。

## 构建方法

需要 .NET 8 SDK（Windows 上构建与运行；WinForms 仅支持 Windows）。

```powershell
dotnet publish src/eNSP-Doctor -c Release -r win-x64 --self-contained -p:PublishSingleFile=true
```

产物为自包含单文件 EXE（目标机无需预装 .NET 运行时），在 `src/eNSP-Doctor/bin/Release/net8.0-windows/win-x64/publish/` 下。CI（`.github/workflows/build-windows.yml`）在 `windows-latest` 上用同一命令构建并上传 artifact；推送 `v*` tag 时自动创建 GitHub Release 并附 EXE 的 zip。

## 已验证 / 未验证（如实）

一台电脑修好不代表所有电脑都能用。以下按实际验证情况写，不夸大：

**已真机验证**

- 脚本逻辑自测：Doctor 56 项、AutoFix 84 项（含 GuiMode 协议、无人值守与蓝屏判定断言）纯函数断言全过（开发机 PowerShell 7.4.6 实跑 exit 均为 0；其中 v6.3 的 42/56 已真机复跑 exit 均为 0，新增断言待真机复跑）。
- 一台 Windows 11 26H2（build 26340.9502 x64）真机：关 VBS（`hypervisorlaunchtype=off` + `EnableVirtualizationBasedSecurity=0`）重启生效后，Host-Only 网卡为 `#2` 后缀、IP 设回 `192.168.56.1/24`、10 个 `.vbox` 绑定名改 `#2`，**AR 可启动**；此后开 / 关 eNSP 两种状态自查均为一档可直接用（未知 0 项）。
- 自查误判修正经真机复查确认：WinPcap 不再误报 Npcap、`#2` 网卡绑定一致判通过、eNSP 使用中不判残留、VBoxSVC 单独存在判正常后台服务。

**未真机验证**

- **v7.3 GUI 本身**（v7.1 已真机打开自查一档；v7.2 统计盒/日志抽屉/双路线卡、v7.3 蓝屏警告行与警告统计盒待真机确认）：GUI 交互、提权流程、脚本释放与 `-GuiMode` 行协议的实际表现、L2 重启续跑在 GUI 下的表现，均未经真机验证。
- **蓝屏历史检测**：判定逻辑有自测覆盖，但真机读取 BugCheck 事件尚未验证（预期在发生过 d1 蓝屏的机器上检出近 30 天 1 次、最近代码 0x000000d1 且仍判一档）。
- L2 重启续跑的完整链路（计划任务登录续跑）在脚本形态下也未真机完整跑通；真机走通的是分步手动路线（关 VBS + 改绑定名）。
- L3 下载安装（含静默参数实际效果）、垫片路线、新版 Wireshark / Npcap 抓包、冒烟测试直接启动 AR_Base 对快照的影响，均未经真机验证。
- Windows 11 26H2（26340 线）上原版组合**无官方支持**；能在上述一台机器上跑通不保证所有机器（驱动、组策略、杀毒、硬件差异都可能影响结果）。公司策略可能把 VBS 重新打开。
- Npcap 免费版无静默安装；WinPcap / Wireshark 旧版无官方直链，需手动从官方页下载放 `installers\`。

欢迎在 Issues 里附上自查报告（`reports\` 里的 HTML/JSON）与日志反馈你的机器情况；提 PR 前请先看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 免责声明

- 本工具是社区开源项目，**非华为官方工具，与华为、eNSP 无任何隶属或授权关系**；eNSP、VirtualBox、Wireshark、WinPcap、Npcap 等名称与商标归各自权利人所有。本仓库不包含、不分发 eNSP 本体及上述软件的安装包。
- 本工具会修改系统设置（关闭 VBS / HVCI、改 hypervisor 启动类型、创建 / 修改 VirtualBox Host-Only 网卡、改 eNSP 的 `.vbox` 绑定名、结束孤儿残留进程等）。关闭 VBS 会降低 Windows 安全防护，期间 WSL2 / Docker / Windows 沙盒 / Hyper-V 不能用。**使用风险自担**；执行前请阅读每一步的影响说明，建议先创建系统还原点并备份重要数据。
- 每一步都设计为可回滚：VBS 用 `03-回滚恢复VBS` 恢复后重启；绑定名用 `05-还原Base绑定名` 还原；软件换版用控制面板卸载 + 系统还原点；日志与备份目录（`logs\`、`backup-*\`）保留了改动前状态。但回滚能力不构成对数据安全或系统稳定的保证。
- 作者不对使用本工具造成的任何直接或间接损失负责（见许可证中的无担保条款）。

## 许可证

[MIT](LICENSE) © 2026 eNSP-Doctor contributors
