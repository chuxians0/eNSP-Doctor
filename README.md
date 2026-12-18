# eNSP-Doctor

**Windows 更新后 eNSP 启动设备报「错误 40」？先自查、再无人值守自修复。**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-blue.svg)](#快速开始)
[![.NET](https://img.shields.io/badge/.NET-8.0-purple.svg)](#构建方法)
[![Version](https://img.shields.io/badge/Version-v7.4.1-orange.svg)](#已验证--未验证如实)

eNSP 已多年停更，Windows 11 每次大更新都可能让它启动不了设备（AR 报错误 40 最常见）。eNSP-Doctor 把排查经验做成一个程序：**逐项自查**你的电脑卡在哪一步，给出三档结论；能自动修的**一键无人值守修复**，需重启的明确告知并在重启后自动续跑，修不了的给出明确的手动步骤。不用再翻论坛逐个试。

![eNSP-Doctor 主界面](docs/images/main-ui.png)

*主界面示意（v7.4.1 布局）：一档结论、通过/警告/阻断/未知统计、逐项自查列表、原版/垫片路线切换。*

## 实测效果

在 Windows 11 26H2（build 26340）真机上修复后，双 AR2220 拓扑连线、AR1 启动进命令行并进入 system-view：

![双 AR2220 拓扑](docs/images/ensp-ar-running.png)

![AR1 命令行](docs/images/ensp-cli.png)

## 功能亮点

- **一键自查，三档结论**：Windows 版本 / BIOS 虚拟化 / VBS / HVCI / eNSP 与 VirtualBox / Wireshark / WinPcap / Npcap 版本矩阵 / Host-Only 网卡名与 IP / 各 `*_Base` 绑定名一致性 / 残留进程 / 端口占用 / VBox 日志错误签名，逐项给出状态（通过 / 警告 / 可自动修 / 需重启 / 需下载安装 / 需手动）与结论——**一档可直接用 / 二档可修复后用 / 三档暂不可用**，并生成 HTML/JSON 报告。
- **无人值守一键修复**：点「一键修复」只弹一次总确认（列清将自动执行的事项、自动重启与续跑、回滚方式），点开始后全程不用再点。修复分 L1–L4 四级：
  - **L1 自动修**：创建 Host-Only 网卡并设 `192.168.56.1/24`、IP 设回、备份后改 `.vbox` 绑定名适配 `#2` 后缀网卡、结束孤儿残留进程（端口占用只报告、不杀未知进程）。
  - **L2 需重启**：备份后关闭 VBS / HVCI，60 秒倒计时自动重启（`shutdown /a` 可取消），重启登录后自动续跑完成剩余修复。
  - **L3 需下载安装**：组件版本不对时给出目标版本与官方下载，确认后安装；绝不捆绑来路不明的包。
  - **L4 需手动**：BIOS 开虚拟化、幽灵网卡实例清理等，无人值守时跳过并在报告中列明，不假装修好。
- **双路线，写清楚再选**：原版老版本组合（默认）与 VirtualBox 7.2 + 垫片的新版路线，版本矩阵、适用人群、代价、切换方法在 EXE 内和 [docs/路线说明.md](docs/路线说明.md) 都有。垫片只给说明和风险、**不自动装**。
- **蓝屏历史检测**：自查读取近 30 天系统 BugCheck 记录，有蓝屏橙色警告（次数 + 最近停止代码），不降档、不误报。原版路线老驱动的蓝屏风险提前说清，见下文。

安全底线：不关防火墙、不关 UAC、不卸载任何软件；每步有备份可回滚（恢复 VBS、还原绑定名都有现成脚本）。

## 快速开始

1. 从 [Releases](https://github.com/chuxians0/eNSP-Doctor/releases) 下载单文件 EXE（无需预装 .NET），放到英文路径，例如 `D:\eNSP-Doctor\`。
2. 双击运行（会请求管理员权限，原因见 FAQ），点 **「开始自查」**。
3. 一档可直接用就不用修；二档点 **「一键修复」**，看清总确认后点开始，之后无人值守，需要重启会自动重启并续跑。
4. 修完自动复查。**最终以开 eNSP 放单台 AR2220 进命令行（出现 `<Huawei>` 提示符）+ 两台互联 ping 为准。**

不想用 GUI 也可以跑脚本版：`scripts\eNSP自查自修复.bat`（与 GUI 内嵌同一套逻辑），参数 `-Route Original|Shim|Auto`、`-CheckOnly`、`-Unattended` 等见 `scripts/README-修复步骤.md`。报告、日志、备份写在 `%ProgramData%\eNSP-Doctor\` 下。

## 安装包下载

还没装 eNSP、或组件版本对不上？原版路线的标准组合安装包在百度网盘：**[打开网盘](https://pan.baidu.com/s/1yFaNZYeE5IARGsPz2vSmaw?pwd=wsqj)**，提取码 `wsqj`（手机扫码见官网 [安装包下载](https://chuxians0.github.io/eNSP-Doctor/#downloads) 板块）。

| 文件 | 大小 | 下不下 | 说明 |
| --- | --- | --- | --- |
| VirtualBox-5.2.44-139111-Win.exe | 105 MB | **必下** | 原版路线虚拟机，版本不能换 |
| WinPcap_4_1_3.exe | 894 KB | **必下** | 抓包驱动真版 |
| Wireshark-win64-2.6.6.exe | 57 MB | **必下** | 与 WinPcap 配套的抓包工具 |
| eNSP_Setup.exe | 542 MB | **必下** | eNSP 1.3.00.100 本体，最后装 |
| windows11.0-kb5053656-….msu | 773 MB | 按需 | 微软补丁，**仅 Windows 11 24H2 特定 build 适用**，新系统不要硬装，自查会判定要不要 |
| GeekUninstaller1.5.10.161.exe | 2.3 MB | 可选 | 卸载旧版组件用，装错版本时先卸干净 |
| dgreadiness_v3.6.zip | 32 KB | 可选 | Device Guard 就绪检查工具，一般用不上 |

- **安装顺序**：先装三个插件（WinPcap → Wireshark → VirtualBox），**eNSP 最后装**；装完打开 eNSP-Doctor 点「开始自查」，一档再开 eNSP 放单台 AR 实测。
- **不要装 Npcap**，它会顶掉 WinPcap，原版路线抓包就废了。
- 走**垫片路线**（VirtualBox 7.2 + Npcap）的不要下这套老组合，版本矩阵见下方双路线对比。
- 装 WinPcap 若提示已装更新版本，先跑 eNSP-Doctor 自查+一键修复（L1 自动改名冲突 packet.dll）再重装；装 VirtualBox 弹 Python/win32api 错可忽略。
- 网盘链接失效时，VirtualBox / Wireshark 去各自官网下载对应旧版本（5.2.44 / 2.6.6），不要下最新版凑数。

## 两条路线对比

原版 eNSP 用按版本锁死的 DLL（`tools\VBox52.dll` 等，最高到 VirtualBox 5.2）控制虚拟机，VirtualBox 6/7 接口已变、原版直接报不支持。所以只有两条路，**组件不要混装**，新版组件不是原版直接支持：

| | 原版路线（默认） | 垫片路线（可选后路） |
| --- | --- | --- |
| VirtualBox | **5.2.44** | **7.2.x** + ensp-vbox-shim 垫片 |
| Wireshark | **2.6.6** | **5.0.0**（自带 Npcap） |
| 抓包驱动 | **WinPcap 4.1.3 真版，不装 Npcap** | **Npcap 1.90**，不需要 WinPcap |
| VBS / Hyper-V | **需关闭**（关期间 WSL2 / Docker / 沙盒不能用） | 可保留，WSL2 照常用 |
| 代价 | 老驱动偶发蓝屏（见下）；关 VBS 降安全防护 | 第三方垫片改 eNSP 的 DLL；设备启动慢（单台 AR 3–5 分钟） |
| 适合 | 只想把 eNSP 用起来、不依赖 WSL2 的人 | 必须保留 WSL2 / Hyper-V 的人 |

安装顺序（原版）：WinPcap → Wireshark → VirtualBox → **eNSP 最后**。版本矩阵的官方下载地址、静默安装参数、垫片手动步骤与风险，见 [docs/路线说明.md](docs/路线说明.md)；EXE 内「版本矩阵与路线说明」页签有同样的双路线卡，可一键切换判定路线。

## ⚠️ 蓝屏风险（如实说明）

原版路线的 VirtualBox 5.2 驱动是 2019 年的，在新版 Windows 11 上**无官方支持**，有兼容性蓝屏风险。真机已实锤一次：AR 运行中蓝屏，停止代码 **d1**（DRIVER_IRQL_NOT_LESS_OR_EQUAL），崩溃时 VBoxHeadless / eNSP_VBoxServer 在运行、内核加载着 VBoxDrv / VBoxNetAdp6 / VBoxNetLwf / VBoxUSBMon 四个老驱动。这不是修复没修好，是原版路线的固有代价。

- 不用 AR 时及时关设备，重要文件勤保存；
- 自查的「蓝屏历史（近30天）」会提前警告，有记录就心里有数；
- 一周内反复蓝屏，就别硬扛原版，考虑垫片路线（VirtualBox 7.2 新驱动）。

## 常见坑（真机实锤）

- **改完设置没重启就试**：关 VBS 的改动重启前不生效，`msinfo32` 里「基于虚拟化的安全性」仍是「正在运行」时 AR 照样错误 40。
- **Host-Only 网卡名带 `#2` 后缀**：eNSP 的 `*_Base` 硬编码引用无后缀名，VirtualBox 认的是驱动实例名（InterfaceDescription），**改 Windows 连接名无效**；删掉重建还是 `#2` 多半是幽灵设备实例占着无后缀名。L1 修复是备份后把各 `.vbox` 绑定名改成实际后缀名并把 IP 设回 `192.168.56.1/24`（可逆）；根治是 L4 逐个清幽灵实例。
- **24H2 的 KB5053656 不要往新 build 硬装**：该补丁只适用于 26100 线，26H2（26340 线）不适用。
- **WinPcap 提示已装更新版本**：Npcap 的 packet.dll 冒充，见 FAQ；软件 L1 可自动改名备份冲突 DLL。
- **VirtualBox Python Core/win32api 报错**：无 pywin32 时的绑定组件报错，可忽略；软件静默安装已跳过该组件。
- **VBoxSVC 常驻不是残留**：它是 VirtualBox 正常后台服务，关 eNSP 后单独存在无害，不要结束它。

## FAQ

**为什么一打开就要管理员权限？**
自查要读部分系统信息，修复要关 VBS、建网卡、装组件，都需要提权。程序开源，代码都在本仓库，不放心可以先看源码或用脚本版逐步手动执行。

**关 VBS 有什么影响？能恢复吗？**
关期间 WSL2、Docker、Windows 沙盒、Hyper-V 虚拟机不能用，Windows 安全防护也会降低。修复前会自动备份，恢复用 `scripts\03-回滚恢复VBS` 后重启即可。介意的话走垫片路线，可保留 VBS。

**自动重启能取消吗？**
能。无人值守修复需重启时是 60 秒倒计时，运行 `shutdown /a` 即可取消；取消后状态保留，下次运行会接着续跑。总确认框里也会提前写明，请先保存手头工作。

**垫片为什么不自动装？**
垫片是第三方开源项目，要改 eNSP 的 DLL 文件，属于不可逆风险较高的操作，本程序只给说明、链接和风险提示，由你自己决定并手动安装。垫片路线也未经本项目真机验证。

**自查一档了，AR 还是起不来？**
静态自查无阻断不等于实测通过。开 eNSP 单台 AR 看报错，把 `%ProgramData%\eNSP-Doctor\` 里的报告和日志、以及 eNSP 的 `vboxserver\log\VBoxManage.log` 留好，到 Issues 反馈。

**装 VirtualBox 弹 Python Core / win32api 错误？**
装了 Python 但没 pywin32 时，VirtualBox 的 Python 绑定组件找不到 win32api 就会弹这个错，**不影响 VirtualBox 与 eNSP 运行**，手动装点确定/忽略装完即可。本软件 L3 静默安装已用 `ADDLOCAL=VBoxApplication,VBoxUSB,VBoxNetwork` 排除 VBoxPython 组件，不会弹；自查「Python 环境」项也会提前警告（不降档）。想消掉可 `pip install pywin32`。

**装 WinPcap 提示已装更新版本、装不上？eNSP 也提示未装 WinPcap？**
多半装过 Npcap（WinPcap 兼容模式）：`C:\Windows\SysWOW64\packet.dll` 是 Npcap 的（内部版本如 5.1.60.1129），WinPcap 4.1.3 安装器误判已装更新版而中止。**本软件自查「WinPcap 安装冲突」会检出，一键修复 L1 自动把冲突 packet.dll/wpcap.dll 改名备份为 `.old-时间戳`**（报告记录还原方法：改回原名），之后重装 WinPcap 4.1.3、再装 eNSP。手动处理同理改名。装 WinPcap 时报 `npf.sys` Error opening file for writing 是驱动文件被占用：关 Wireshark/eNSP、重启后以管理员重装。

## 构建方法

需要 .NET 8 SDK（WinForms 仅支持 Windows）：

```powershell
dotnet publish src/eNSP-Doctor -c Release -r win-x64 --self-contained -p:PublishSingleFile=true
```

产物为自包含单文件 EXE。CI（`.github/workflows/build-windows.yml`）在 `windows-latest` 上同样构建，推送 `v*` tag 自动创建 Release 并附 EXE。

脚本自测（纯函数断言，不碰本机设置）：`scripts\Run-SelfTest.bat`，当前 Doctor 70 项、AutoFix 100 项。

## 已验证 / 未验证（如实）

一台电脑修好不代表所有电脑都能用，以下按实际验证情况写：

**已真机验证**

- Windows 11 26H2（build 26340.9502）一台真机：关 VBS 重启生效 + Host-Only `#2` 网卡 IP 设回 `192.168.56.1/24` + 10 个 `.vbox` 绑定名改 `#2` 后，**AR 可启动**，双 AR2220 拓扑与 AR1 命令行（system-view）实测如上图；开 / 关 eNSP 两种状态自查均为一档（未知 0 项）。
- 自查误判修正经真机复查：WinPcap 不再误报 Npcap、`#2` 网卡绑定一致判通过、eNSP 使用中不判残留、VBoxSVC 单独存在判正常。
- 脚本自测 Doctor 70 / AutoFix 100 纯函数断言全过（PowerShell 实跑，exit 均为 0）。
- 原版路线蓝屏 d1 一次已记录并分析（见上文），蓝屏历史检测即由此而来。

**未真机验证**

- 无人值守修复端到端（尤其 L2 自动重启 + 登录续跑、L3 下载安装）尚未真机完整跑通；真机走通的是分步手动路线。
- 垫片路线、新版 Wireshark / Npcap 抓包、冒烟测试，均未经真机验证。
- Windows 11 26H2 上原版组合无官方支持；驱动、组策略、杀毒、硬件差异都可能让结果不同，公司策略也可能把 VBS 重新打开。

欢迎在 Issues 附自查报告（HTML/JSON）与日志反馈你的机器情况；提 PR 前请看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 支持一下 ☕

这个工具帮你把 eNSP 救回来了的话，可以请作者喝杯咖啡，多少都是心意。点个 Star ⭐ 也是很大的支持。

> ⚠️ **防骗提示：**本产品**完全开源、完全免费**，官网与 GitHub 是唯一发布渠道。若有人向你收取费用售卖本工具，**一律都是骗子，不可靠**，请勿付款。当然，如果你愿意，也可以自愿给我赞助一个鸡腿 🍗！

<p align="center">
  <img src="docs/images/wechat-pay.jpg" alt="微信支付" width="260">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/images/alipay.jpg" alt="支付宝" width="260">
</p>

## 卸载说明

eNSP-Doctor 是单文件便携程序，没有安装器，不写「已安装的应用」列表。卸载就是删文件，但请注意：**删掉程序不会自动撤销它已经做过的系统修改**（关 VBS、改绑定名等），想恢复请先按下面顺序回滚再删。

1. **先回滚系统修改（如需）**：恢复 VBS 用 `scripts\03-回滚恢复VBS.bat`（管理员运行、输入 `YES`、手动重启）；还原 `.vbox` 绑定名用 `scripts\05-还原Base绑定名.bat`；被改名的冲突 `packet.dll` / `wpcap.dll` 按报告里记录的 `.old-时间戳` 文件名改回原名；L1 创建的 Host-Only 网卡如不再需要，在 VirtualBox「主机网络管理器」里删除。更彻底的回滚可用修复前创建的系统还原点。
2. **删程序文件**：删除下载的 `eNSP-Doctor-vX.Y.Z.exe`（及同名 zip，如有）。
3. **删本地数据**：删除 `%ProgramData%\eNSP-Doctor\` 整个文件夹（自查报告、日志、备份、释放的脚本与续跑状态都在这里）。删之前请确认备份不再需要——回滚脚本依赖这里的备份，删了就无法再靠它恢复。
4. **清续跑残留（如有）**：正常情况下修复完成或取消后，登录续跑计划任务 `eNSP-Doctor-Resume`（或 RunOnce 同名项）会自动移除；若中途删了程序导致残留，在「任务计划程序」里删掉该任务即可。
5. 本工具通过 L3 下载安装的第三方组件（VirtualBox / Wireshark / WinPcap / Npcap）是独立软件，不随本工具卸载；如需移除，在 Windows「设置 → 应用」里逐个卸载。

## Code signing policy

> **Status: applying.** This project is applying for free code signing through the SignPath Foundation program and has **not been approved yet**. Current release binaries are **unsigned**; nothing in this section should be read as a claim that existing downloads are signed. This section will be updated when the application is decided.

Planned statement upon approval: "Free code signing provided by SignPath.io, certificate by SignPath Foundation" ([SignPath.io](https://about.signpath.io) / [SignPath Foundation](https://signpath.org)).

**Team roles** (single-maintainer project; one person currently holds all three roles):

- **Authors**: [chuxians0](https://github.com/chuxians0) — trusted to modify the source code in this repository without additional review.
- **Reviewers**: [chuxians0](https://github.com/chuxians0) — reviews every change proposed by people who are not committers (pull requests).
- **Approvers**: [chuxians0](https://github.com/chuxians0) — approves each signing request and decides whether a release may be code signed.

All team members are required to use multi-factor authentication for both GitHub and SignPath access. Release binaries are built from this repository's source code by GitHub Actions (`.github/workflows/build-windows.yml`); signing, once approved, will only cover this project's own EXE built that way — never third-party installers (VirtualBox, Wireshark, WinPcap, Npcap, eNSP), which remain their vendors' responsibility.

**Privacy policy**: This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it. In particular: check reports, logs, backups and resume state are written only to the local `%ProgramData%\eNSP-Doctor\` folder and are never uploaded; there is no telemetry and no account. The only network access is the optional L3 repair step, which downloads component installers from their official sources (Oracle / VirtualBox, Wireshark, WinPcap, Npcap) **only after explicit user confirmation** in the confirmation dialog, and only for the components the user approved. System changes (disabling VBS/HVCI, network adapter and binding changes) are announced in that same confirmation before anything is executed, are backed up first, and can be rolled back — see the uninstallation section above.

## 免责声明

本工具是社区开源项目，**非华为官方工具，与华为、eNSP 无任何隶属或授权关系**；eNSP、VirtualBox、Wireshark、WinPcap、Npcap 等名称与商标归各自权利人所有。本仓库不包含、不分发 eNSP 本体及上述软件安装包。

本工具会修改系统设置（关闭 VBS / HVCI、改 hypervisor 启动类型、创建 / 修改 Host-Only 网卡、改 eNSP 的 `.vbox` 绑定名等），关闭 VBS 会降低 Windows 安全防护。**使用风险自担**，建议先创建系统还原点并备份重要数据；每步设计为可回滚，但不构成对数据安全或系统稳定的保证。作者不对使用本工具造成的损失负责（见许可证无担保条款）。

## 许可证

[MIT](LICENSE) © 2026 eNSP-Doctor contributors
