<#
.SYNOPSIS
  eNSP 环境自动检测程序 v1.9.1（只读；v1.8.0 新增蓝屏历史警告检测；v1.9.0 新增 WinPcap 安装冲突 DLL 与 Python 环境检测）
.DESCRIPTION
  默认严格只读：不改注册表/启动项/防火墙/服务，不安装卸载，不启动虚拟机。
  只读取系统、注册表、服务、网卡、端口、进程与已有日志，生成分级结论、
  HTML/JSON 报告和「修复计划」（只生成计划，不自动执行有损修复）。
  唯一写入：报告目录（默认脚本同目录 reports\，可用 -Desktop 改到桌面）。
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\eNSP-Doctor.ps1
.EXAMPLE
  .\eNSP-Doctor.ps1 -EnspPath "D:\Huawei\eNSP" -Desktop
.EXAMPLE
  .\eNSP-Doctor.ps1 -SelfTest
#>
[CmdletBinding()]
param(
    [string]$EnspPath = "",
    [string]$ReportDir = "",
    [string]$LogPath = "",
    [switch]$Desktop,
    [switch]$NoReport,
    [switch]$SelfTest,
    [switch]$Fix
)

$ErrorActionPreference = "Continue"
$script:Version = "1.9.1"
$script:Checks = New-Object System.Collections.ArrayList
$script:Signatures = New-Object System.Collections.ArrayList
$script:Plan = New-Object System.Collections.ArrayList
$script:Facts = @{}

# ---------------------------------------------------------------- 工具函数
function Add-Check {
    param(
        [string]$Id, [string]$Category, [string]$Name,
        [ValidateSet("Pass","Warn","Block","Unknown")][string]$Status,
        [string]$Evidence = "", [string]$Advice = "", [string]$Source = ""
    )
    $null = $script:Checks.Add([PSCustomObject]@{
        Id = $Id; Category = $Category; Name = $Name; Status = $Status
        StatusText = @{ Pass = "通过"; Warn = "警告"; Block = "阻断"; Unknown = "未知" }[$Status]
        Evidence = $Evidence; Advice = $Advice; Source = $Source
    })
}

function Add-PlanStep {
    param(
        [string]$Title, [string]$When, [string[]]$Commands,
        [string]$Risk, [string]$Restart, [string]$Rollback
    )
    $null = $script:Plan.Add([PSCustomObject]@{
        Step = ($script:Plan.Count + 1); Title = $Title; When = $When
        Commands = $Commands; Risk = $Risk; Restart = $Restart; Rollback = $Rollback
    })
}

function Get-RegValue {
    param([string]$Path, [string]$Name)
    try {
        $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop
        return $item.$Name
    } catch { return $null }
}

function Get-FileVersionText {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $v = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        if ($v.FileVersion) { return $v.FileVersion }
        if ($v.ProductVersion) { return $v.ProductVersion }
    } catch { }
    return $null
}

function ConvertTo-VersionParts {
    param([string]$Text)
    if (-not $Text) { return $null }
    if ($Text -match "(\d+)\.(\d+)(?:\.(\d+))?") {
        return [PSCustomObject]@{
            Major = [int]$Matches[1]; Minor = [int]$Matches[2]
            Patch = $(if ($Matches[3]) { [int]$Matches[3] } else { 0 })
            Text = $Matches[0]
        }
    }
    return $null
}

function Limit-Text {
    param([string]$Text, [int]$Max = 300)
    if (-not $Text) { return "" }
    $t = ($Text -replace "\s+", " ").Trim()
    if ($t.Length -gt $Max) { return $t.Substring(0, $Max) + "…" }
    return $t
}

# ------------------------------------------------- KB5053656 适用性判定
# 事实：24H2 早期 build 改了 ntdll.dll SizeOfImage，旧 VirtualBox headless
# 启动报 -5607，eNSP 表现为 AR 错误40；KB5053656（build 26100.3624 起）修复。
# 该补丁包只面向 24H2/26100，不能套到 25H2/26200、26H2/26340 等新 build。
function Get-Kb5053656Advice {
    param([int]$Build, [int]$Revision)
    if ($Build -eq 26100 -and $Revision -lt 3624) {
        return [PSCustomObject]@{
            Verdict = "Applicable"
            Message = "当前是 24H2 build 26100.$Revision，低于修复版 26100.3624。可以装 KB5053656，或直接 Windows Update 到 26100.3624 及以上，重启后再测 eNSP。"
        }
    }
    if ($Build -eq 26100 -and $Revision -ge 3624) {
        return [PSCustomObject]@{
            Verdict = "AlreadyFixed"
            Message = "当前 24H2 build 26100.$Revision 已达到/超过 26100.3624，KB5053656 的修复应已包含在累计更新里，不要重复装旧包；问题在别处，看 VBS/日志签名。"
        }
    }
    if ($Build -gt 26100) {
        return [PSCustomObject]@{
            Verdict = "NotApplicable"
            Message = "当前 build $Build.$Revision 不是 24H2/26100，KB5053656 不适用，不要硬装旧补丁（装不上或装了也无效）。走 Windows Update 最新累计更新、关 VBS 验证、VirtualBox 7.2+垫片或 NetLab 路线。"
        }
    }
    return [PSCustomObject]@{
        Verdict = "Unknown"
        Message = "当前 build $Build.$Revision 低于 24H2，KB5053656 判定不适用；先确认系统版本再决定，不要盲目装补丁。"
    }
}

# ------------------------------------------------- 日志签名分类
function Get-LogSignatures {
    param([string]$Text)
    $found = New-Object System.Collections.ArrayList
    if (-not $Text) { return $found }
    $rules = @(
        @{
            Code = "SizeOfImage-5607"; Severity = "Block"
            Title = "ntdll SizeOfImage 不匹配（VirtualBox 加固校验 -5607）"
            Pattern = "SizeOfImage.*isn.t close enough|supHardenedWinVerifyProcess failed with -5607|Error -5607 in supR3HardNtChildPurify"
            Cause = "Windows 更新改了 ntdll.dll 的 SizeOfImage，旧 VirtualBox 进程加固校验认为系统 DLL 被篡改，虚拟机进程启动阶段就被终止，eNSP 只报错误40。24H2 早期 build 是已知案例，KB5053656（26100.3624）修复；更新的 build 若再现，说明旧 VirtualBox 与新系统 DLL 再次对不上。"
            Fix = "24H2/26100 且低于 3624：装 KB5053656 或 Windows Update 到 26100.3624+。26340/26H2 等新 build：不要装 KB5053656，先 Windows Update 到最新累计更新再测；仍报 -5607 就别在原版 5.2 上耗，考虑 VirtualBox 7.2+垫片或 NetLab，或在更新回退窗口内回退系统更新（有风险，先备份）。"
            Risk = "装累计更新：低，需重启。回退系统更新：中高，可能丢安全补丁。垫片：第三方二进制补丁，中风险，先备份。"
            Rollback = "累计更新一般不回滚；系统更新回退在 设置>系统>恢复>返回（限时）。垫片用其卸载脚本并恢复备份的 eNSP 目录。"
        },
        @{
            Code = "HyperV-RawMode"; Severity = "Block"
            Title = "Hyper-V/VBS 占用 VT-x（VERR_SUPDRV_NO_RAW_MODE_HYPER_V_ROOT）"
            Pattern = "VERR_SUPDRV_NO_RAW_MODE_HYPER_V_ROOT|Raw-mode is unavailable courtesy of Hyper-V|VT-x is not available|VERR_VMX_NO_VMX"
            Cause = "VBS/Hyper-V 的 hypervisor 已常驻并独占 VT-x/AMD-V，VirtualBox 5.2 不支持 WHPX，无法与运行中的 hypervisor 共存，虚拟机开不了机。只关内存完整性不等于关 VBS 本体；系统大更新后 VBS 可能被默认重新启用。"
            Fix = "先备份并记录现状，再按修复计划关内存完整性、hypervisorlaunchtype off、DeviceGuard EnableVirtualizationBasedSecurity=0，整机重启后用 msinfo32 确认「基于虚拟化的安全性：未启用」，再启动 AR 验证。"
            Risk = "中：降低系统安全防护，WSL2/Docker/Windows 沙盒/Hyper-V 虚拟机暂时不能用。需管理员与重启。"
            Rollback = "bcdedit /set hypervisorlaunchtype auto，并把 EnableVirtualizationBasedSecurity 改回 1，重启；内存完整性在 Windows 安全中心重新打开。"
        },
        @{
            Code = "DriverCert-5657"; Severity = "Block"
            Title = "VirtualBox 驱动签名/版本混杂（-5657 NOT_SIGNED_WITH_BUILD_CERT）"
            Pattern = "NOT_SIGNED_WITH_BUILD_CERT|-5657|VERR_SUP_VP_NOT_SIGNED"
            Cause = "VirtualBox 加固要求各组件同版本同证书；系统里残留了另一版本（常见 7.x）的 VBoxSup 驱动，与 eNSP 用的 5.2 组件对不上，被拒绝启动。"
            Fix = "先确认 VBoxSup 驱动文件版本与已装 VirtualBox 版本确实不一致，再走干净路线：卸载 VirtualBox、重启、只装与 eNSP 配套的 5.2.44（原版路线）或只装 7.2.x（垫片路线），不要两个版本混装。删驱动服务是最后手段，见修复计划风险说明。"
            Risk = "中高：删错驱动服务会影响所有 VirtualBox 虚拟机。操作前备份、建还原点。"
            Rollback = "重装对应版本 VirtualBox 即可恢复驱动；还原点可整体回退。"
        },
        @{
            Code = "HostOnly-Interface"; Severity = "Block"
            Title = "Host-Only 网卡引用错误（不是 Host-Only 接口/幽灵网卡）"
            Pattern = "is not a Host-Only Adapter interface|Host-Only.*not found|Failed to open.*Host-Only|VERR_INTNET_FLT_IF_NOT_FOUND"
            Cause = "eNSP 基础镜像引用的 VirtualBox Host-Only 网卡不存在、已损坏或名字对不上（常见多块网卡、带 #2 的幽灵网卡、IP 被改），虚拟机网络建不起来。"
            Fix = "查 Host-Only 网卡名：eNSP 硬编码引用无后缀名「VirtualBox Host-Only Ethernet Adapter」，只有「...Adapter #2」等带后缀名也会报此错。VirtualBox list hostonlyifs 认的是驱动实例名/InterfaceDescription，改 Windows 连接名去不掉描述后缀（v4 真机实锤：Name 已无后缀、InterfaceDescription 仍 #2，AR 仍错误40）；两条分支（跑修复包 v5 的 04 脚本选）：A（默认推荐先快速验证，可逆）改各 *_Base 的 .vbox 绑定名为实际后缀名并设回 192.168.56.1/24，先备份、05 脚本一键还原，若 eNSP 重写 .vbox 则无效转 B；B（根治）pnputil 清断开的 VirtualBox Host-Only 幽灵实例（逐个 YES 确认，绝不删 Up 的真实网卡/VMware/WLAN）后 remove+create 期望新名无后缀。v5 真机实锤：remove #2 后 create 仍叫 #2、IP 变 192.168.103.1，反复删建没用。不要动真实网卡。"
            Risk = "低到中：重建网卡会短暂影响虚拟机网络；删错真实网卡会断网，务必看清名字。"
            Rollback = "在主机网络管理器重新创建 Host-Only 网卡并设回 192.168.56.1/24。"
        },
        @{
            Code = "VMSessionClosed"; Severity = "Warn"
            Title = "虚拟机会话提前关闭（VM session closed / exit code 1）"
            Pattern = "VM session was closed before any attempt to power it on|terminated unexpectedly during startup with exit code 1|Power up failed"
            Cause = "这是结果不是根因：虚拟机进程在开机前就退出。常见叠加原因：vboxserver 目录无写权限（建不出 Logs）、杀毒/防火墙拦截、残留进程、上面几类签名问题。"
            Fix = "结合本报告其他阻断项看；单独出现时先查 eNSP\vboxserver 目录写权限、火绒/Windows 防护拦截记录、残留 VBoxHeadless 进程，重启电脑后只开 eNSP 再试一次。"
            Risk = "低：查权限/白名单可逆。不要长期关防火墙和 UAC。"
            Rollback = "移除白名单/恢复目录权限即可。"
        }
    )
    foreach ($rule in $rules) {
        $m = [regex]::Match($Text, $rule.Pattern, "IgnoreCase")
        if ($m.Success) {
            $line = ""
            foreach ($l in ($Text -split "`r?`n")) {
                if ($l -match $rule.Pattern) { $line = Limit-Text $l 300; break }
            }
            $null = $found.Add([PSCustomObject]@{
                Code = $rule.Code; Severity = $rule.Severity; Title = $rule.Title
                EvidenceLine = $line; Cause = $rule.Cause; Fix = $rule.Fix
                Risk = $rule.Risk; Rollback = $rule.Rollback
            })
        }
    }
    return $found
}


function Get-WindowsDisplayName {
    # 注册表 ProductName 在 Win11 上常残留 "Windows 10 Pro" 旧值，以 build 为准纠正
    param([string]$ProductName, [int]$Build)
    if (-not $ProductName) {
        if ($Build -ge 22000) { return "Windows 11" }
        if ($Build -ge 10240) { return "Windows 10" }
        return "Windows（未知版本）"
    }
    if ($Build -ge 22000) { return ($ProductName -replace "Windows 10", "Windows 11") }
    if ($Build -ge 10240 -and $Build -lt 22000) { return ($ProductName -replace "Windows 11", "Windows 10") }
    return $ProductName
}


# eNSP 的 *_Base.vbox 硬编码 HostOnlyInterface name="VirtualBox Host-Only Ethernet Adapter"（无后缀）。
# 只有「...Adapter #2」等带后缀名时 VirtualBox 报
# "Interface ('VirtualBox Host-Only Ethernet Adapter') is not a Host-Only Adapter interface (VERR_INTERNAL_ERROR)"，
# AR 启动失败错误40。判定必须看名字精确匹配，不能只看 IP。
$script:ExactHostOnlyName = "VirtualBox Host-Only Ethernet Adapter"
function Get-HostOnlyNameVerdict {
    param([string[]]$Names = @())
    $clean = @($Names | Where-Object { $_ -and $_.Trim() } | ForEach-Object { $_.Trim() })
    $exact = @($clean | Where-Object { $_ -eq $script:ExactHostOnlyName })
    $suffix = @($clean | Where-Object { $_ -match "^VirtualBox Host-Only Ethernet Adapter #\d+$" })
    $verdict = "Missing"
    if ($exact.Count -gt 0) { $verdict = "Exact" }
    elseif ($suffix.Count -gt 0) { $verdict = "SuffixOnly" }
    return [PSCustomObject]@{
        Verdict = $verdict
        ExactName = $script:ExactHostOnlyName
        HasExact = ($exact.Count -gt 0)
        SuffixNames = $suffix
    }
}

# 真机实锤（v2 04 脚本，2026-12-16 21:39）：VBoxManage 显示「...Adapter #2」，
# 但 Rename-NetAdapter -Name "...#2" 报找不到 MSFT_NetAdapter 对象——Windows 侧
# 网卡 Name 不是这个（可能叫「以太网 x」），VBoxManage 名来自驱动/注册表。
# 所以判定要同时看 InterfaceDescription 匹配网卡的实际 Name 与描述本身：
# 描述带 # 后缀（DescriptionSuffix）、实际 Name 带 # 后缀、或与无后缀名
# 不一致（NameMismatch），都判阻断。v4 实锤见 Get-HostOnlyAdapterVerdict 内注释。
function Get-HostOnlyAdapterVerdict {
    param($Adapters = @())
    $candidates = @($Adapters | Where-Object {
        $_ -and ($_.InterfaceDescription -like "*VirtualBox Host-Only*" -or $_.Name -like "VirtualBox Host-Only*")
    })
    if ($candidates.Count -eq 0) {
        return [PSCustomObject]@{ Verdict = "Missing"; Candidates = @(); BadNames = @(); BadDescriptions = @() }
    }
    # v4 真机实锤（2026-12-16 21:41）：按描述改名后 Name=无后缀名，但
    # InterfaceDescription 仍是「...Adapter #2」，AR 仍错误40。VirtualBox
    # list hostonlyifs 认驱动实例名/描述，改连接名无效。所以描述带 # 后缀
    # 必须判阻断（DescriptionSuffix），哪怕 Windows Name 已无后缀；只有
    # Name 与 InterfaceDescription 都是无后缀名才算 Exact。
    $exactGood = @($candidates | Where-Object {
        $_.Name -eq $script:ExactHostOnlyName -and $_.InterfaceDescription -eq $script:ExactHostOnlyName
    })
    $descSuffix = @($candidates | Where-Object {
        $_.InterfaceDescription -match "^VirtualBox Host-Only Ethernet Adapter #\d+$"
    })
    $nameSuffix = @($candidates | Where-Object { $_.Name -match "^VirtualBox Host-Only Ethernet Adapter #\d+$" })
    $mismatch = @($candidates | Where-Object {
        $_.Name -ne $script:ExactHostOnlyName -and $_.Name -notmatch "^VirtualBox Host-Only Ethernet Adapter #\d+$"
    })
    $verdict = "NameMismatch"
    if ($exactGood.Count -gt 0) { $verdict = "Exact" }
    elseif ($descSuffix.Count -gt 0) { $verdict = "DescriptionSuffix" }
    elseif ($nameSuffix.Count -gt 0) { $verdict = "SuffixOnly" }
    return [PSCustomObject]@{
        Verdict = $verdict
        Candidates = $candidates
        BadNames = @($nameSuffix + $mismatch | ForEach-Object { $_.Name })
        BadDescriptions = @($descSuffix | ForEach-Object { $_.InterfaceDescription })
    }
}


# v5：描述带后缀时 A/B 两路建议文本（纯函数，自测覆盖）
function Get-SuffixFixAdvice {
    param([string]$BadDesc = "VirtualBox Host-Only Ethernet Adapter #2")
    return "A 改绑定名（默认推荐先快速验证，可逆）：备份各 *_Base 的 .vbox 后把 HostOnlyInterface name 改成实际后缀名「$BadDesc」并设回 192.168.56.1/24，05 脚本一键还原；eNSP 若重写 .vbox 则无效转 B。B 清幽灵实例（根治）：pnputil /enum-devices /class Net /disconnected 列断开的 VirtualBox Host-Only 实例，逐个 YES 确认 pnputil /remove-device 删除（绝不删 Up 的真实网卡/VMware/WLAN），再 hostonlyif remove+create 验证新名无后缀并设 192.168.56.1/24。"
}
function Convert-HostOnlyBinding {
    # 分支 A 的 .vbox 绑定名替换（纯函数）：快照与硬件两处 HostOnlyInterface 都改
    param([string]$Content, [string]$TargetName)
    $pattern = '(<HostOnlyInterface\s+name=")VirtualBox Host-Only Ethernet Adapter(?: #\d+)?(")'
    $count = ([regex]::Matches($Content, $pattern)).Count
    $new = [regex]::Replace($Content, $pattern, ('${1}' + $TargetName + '${2}'))
    return [PSCustomObject]@{ Content = $new; Count = $count }
}


# 卸载项名称整词匹配（纯函数）：-match "Npcap" 子串会误中 WinPcap（v6 真机误判）
function Test-AppDisplayNameMatch {
    param([string]$DisplayName, [string]$AppName)
    if (-not $DisplayName -or -not $AppName) { return $false }
    return ($DisplayName -match ("(?i)(?<![A-Za-z])" + [regex]::Escape($AppName) + "(?![A-Za-z])"))
}
# 进程判定（纯函数）：有 eNSP_Client=使用中；无 Client 的 VBoxHeadless/eNSP_VBoxServer 孤儿才算残留。
# VBoxSVC 是 VirtualBox 正常后台服务，常驻无害，单独存在判干净、永不提议结束
# （v6.2 真机误判实锤 2026-12-16 22:04：关 eNSP 后仅 VBoxSVC 被判残留）。
function Get-ProcessVerdict {
    param([string[]]$Names = @())
    if (@($Names | Where-Object { $_ -eq "eNSP_Client" }).Count -gt 0) { return "InUse" }
    if (@($Names | Where-Object { $_ -in @("VBoxHeadless", "eNSP_VBoxServer") }).Count -gt 0) { return "Residual" }
    return "Clean"
}
# Host-Only 后缀已适配判定（纯函数）：后缀名+绑定名全一致+IP 正确=通过
function Test-SuffixAdapted {
    param([string]$AdapterDesc, [string[]]$BindingNames = @(), [bool]$IpOk)
    if ($AdapterDesc -notmatch "#\d+$") { return $false }
    if (-not $IpOk -or $BindingNames.Count -eq 0) { return $false }
    return (@($BindingNames | Where-Object { $_ -ne $AdapterDesc }).Count -eq 0)
}

# ================================================================ 安装期坑：WinPcap 冲突 DLL / VirtualBox Python 组件（v7.4）
# 坑2：装过 Npcap（WinPcap 兼容模式）后，SysWOW64\packet.dll 是 Npcap 的（内部版本如
# 5.1.60.1129），WinPcap 4.1.3 安装器误判"已装更新版本"直接中止，eNSP 也提示未装
# WinPcap；或 npf.sys 被占用报 Error opening file for writing。解法：把冲突 packet.dll
# （及同目录冲突 wpcap.dll）改名备份为 .old-时间戳 后重装 WinPcap，再装 eNSP。
# 坑1：VirtualBox 安装 Python 绑定找不到 pywin32 报 Python Core/win32api 错误，
# 不影响 eNSP；静默安装用 ADDLOCAL 明确列特性、排除 VBoxPython，从源头不装。
function Compare-VersionText {
    param([string]$A, [string]$B)
    $pa = @([regex]::Matches([string]$A, "\d+") | ForEach-Object { [int]$_.Value })
    $pb = @([regex]::Matches([string]$B, "\d+") | ForEach-Object { [int]$_.Value })
    if ($pa.Count -eq 0 -or $pb.Count -eq 0) { return $null }
    for ($i = 0; $i -lt [Math]::Max($pa.Count, $pb.Count); $i++) {
        $x = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
        $y = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
        if ($x -ne $y) { return [Math]::Sign($x - $y) }
    }
    return 0
}
# 冲突判定（纯函数）：只有 Npcap 特征（公司/产品名为独立词 Npcap）或版本 >4.1.3
# 才算冲突；真 WinPcap（Riverbed/CACE，版本 <=4.1.3，含真机 4.1.0.2980）一律通过。
# 注意 "WinPcap" 含子串 "nPcap"，绝不能用 -match "Npcap" 裸匹配（v7.4.0 真机误判根因）。
function Get-PcapDllVerdict {
    param($Dlls)
    $conflicts = @(); $unknowns = @(); $evidence = @()
    foreach ($d in @($Dlls)) {
        if (-not $d.Exists) { $evidence += "$($d.Path)=无"; continue }
        $verText = if ($d.Version) { [string]$d.Version } else { "版本读不到" }
        $evidence += "$($d.Path) 版本 $verText$(if ($d.Company) { "（$($d.Company)）" })"
        $cmp = Compare-VersionText ([string]$d.Version) "4.1.3"
        $isGenuine = ([string]$d.Company -match "Riverbed|CACE") -and ($null -ne $cmp -and $cmp -le 0)
        $isNpcap = ([string]$d.Company -match "(?<![A-Za-z])Npcap(?![A-Za-z])") -or ([string]$d.Product -match "(?<![A-Za-z])Npcap(?![A-Za-z])")
        if ($isGenuine) { continue }
        if ($isNpcap -or ($null -ne $cmp -and $cmp -gt 0)) { $conflicts += $d }
        elseif ($null -eq $cmp) { $unknowns += $d }
    }
    $verdict = if ($conflicts.Count -gt 0) { "Conflict" } elseif ($unknowns.Count -gt 0) { "Unknown" } else { "Pass" }
    return [PSCustomObject]@{ Verdict = $verdict; Conflicts = $conflicts; Unknowns = $unknowns; Evidence = ($evidence -join "；") }
}
function Get-PcapDllInfo {
    $paths = @(
        "$env:SystemRoot\SysWOW64\packet.dll", "$env:SystemRoot\SysWOW64\wpcap.dll",
        "$env:SystemRoot\System32\packet.dll", "$env:SystemRoot\System32\wpcap.dll")
    $list = @()
    foreach ($p in $paths) {
        $info = [PSCustomObject]@{ Path = $p; Exists = $false; Version = ""; Company = ""; Product = "" }
        if (Test-Path -LiteralPath $p) {
            $info.Exists = $true
            try {
                $v = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($p)
                $info.Version = if ($v.FileVersion) { $v.FileVersion } else { [string]$v.ProductVersion }
                $info.Company = [string]$v.CompanyName; $info.Product = [string]$v.ProductName
            } catch { }
        }
        $list += $info
    }
    return $list
}
function Get-PcapConflictAdvice {
    return "这是 Npcap 兼容模式的 packet.dll 冒充新版 WinPcap：WinPcap 4.1.3 安装器会误判已装更新版本而中止，eNSP 也会提示未装 WinPcap。一键修复（L1）会自动把冲突 DLL 改名备份为 .old-时间戳（报告记录还原方法：改回原名），之后重装 WinPcap 4.1.3、再装 eNSP；手动处理同理。装 WinPcap 时若报 npf.sys Error opening file for writing，是驱动文件被占用：关 Wireshark/eNSP、重启后以管理员重装。"
}
function Get-PcapRenameTarget {
    param([string]$Path, [string]$Stamp)
    return "$Path.old-$Stamp"
}
# VirtualBox 静默参数（纯函数）：ADDLOCAL 只装主程序+USB+网络（VBoxNetwork 含桥接与
# Host-Only），排除 VBoxPython，避免找不到 pywin32 的 Python Core/win32api 报错
function Get-VBoxSilentArgs {
    return "--silent --ignore-reboot -msiparams ADDLOCAL=VBoxApplication,VBoxUSB,VBoxNetwork"
}
# Python 环境判定（纯函数）：没装 Python / 已装 pywin32 = 通过；装了 Python 无 pywin32 = 警告不降档
function Get-PythonEnvVerdict {
    param([bool]$PythonPresent, [bool]$Pywin32Present)
    if ($PythonPresent -and -not $Pywin32Present) { return "Warn" }
    return "Pass"
}
function Get-PythonEnvInfo {
    $pythonDirs = @(); $pywin32 = $false
    foreach ($rootKey in @("HKLM:\SOFTWARE\Python\PythonCore", "HKCU:\SOFTWARE\Python\PythonCore", "HKLM:\SOFTWARE\WOW6432Node\Python\PythonCore")) {
        foreach ($k in @(Get-ChildItem $rootKey -ErrorAction SilentlyContinue)) {
            $ip = Get-RegValue (Join-Path $k.PSPath "InstallPath") ""
            if (-not $ip) { try { $ip = (Get-ItemProperty -LiteralPath (Join-Path $k.PSPath "InstallPath") -ErrorAction Stop).'(default)' } catch { } }
            if ($ip -and (Test-Path (Join-Path $ip "python.exe"))) { $pythonDirs += $ip }
        }
    }
    foreach ($d in @($pythonDirs | Select-Object -Unique)) {
        if ((Test-Path (Join-Path $d "Lib\site-packages\win32api.pyd")) -or
            (Test-Path (Join-Path $d "Lib\site-packages\win32")) -or
            (Test-Path (Join-Path $d "Lib\site-packages\pywin32_system32"))) { $pywin32 = $true }
    }
    return [PSCustomObject]@{ PythonPresent = ($pythonDirs.Count -gt 0); PythonDirs = @($pythonDirs | Select-Object -Unique); Pywin32Present = $pywin32 }
}
function Get-PythonEnvAdvice {
    return "装了 Python 但没 pywin32 时，手动装 VirtualBox 会在 Python 绑定步骤报 Python Core / win32api 找不到——不影响 VirtualBox 与 eNSP 运行，点确定/忽略装完即可。本软件 L3 静默安装已用 ADDLOCAL 排除 VBoxPython 组件，不会弹这个错；想彻底消掉可 pip install pywin32。本项只警告、不降档。"
}

# ================================================================ 蓝屏历史（近30天）
# 背景真机实锤（2026-12-16 22:48）：原版路线 AR 运行中蓝屏 d1
# (DRIVER_IRQL_NOT_LESS_OR_EQUAL)，内核加载 VirtualBox 5.2 老驱动
# VBoxDrv/VBoxNetAdp6/VBoxNetLwf/VBoxUSBMon。原版能跑但老驱动在新版
# Windows 11 上有偶发兼容性蓝屏风险，自查必须提前告知，不能等蓝了才说。
# 数据源：System 日志 Microsoft-Windows-WER-SystemErrorReporting Id 1001
# (BugCheck)。读不到日志判未知，绝不误报无蓝屏；有蓝屏只警告（L4），
# 不计阻断、不影响一档/二档/三档结论，无人值守不处理、只在报告列明。
function Get-BugCheckCodeName {
    param([string]$Code)
    $names = @{
        "0x0000000a" = "a IRQL不小于或等于（IRQL_NOT_LESS_OR_EQUAL）"
        "0x0000001a" = "1a 内存管理（MEMORY_MANAGEMENT）"
        "0x0000001e" = "1e 内核模式异常未处理（KMODE_EXCEPTION_NOT_HANDLED）"
        "0x0000003b" = "3b 系统服务异常（SYSTEM_SERVICE_EXCEPTION）"
        "0x0000004e" = "4e PFN列表损坏（PFN_LIST_CORRUPT）"
        "0x00000050" = "50 非分页区页面错误（PAGE_FAULT_IN_NONPAGED_AREA）"
        "0x00000077" = "77 内核栈换入错误（KERNEL_STACK_INPAGE_ERROR）"
        "0x0000007a" = "7a 内核数据换入错误（KERNEL_DATA_INPAGE_ERROR）"
        "0x0000007e" = "7e 系统线程异常未处理（SYSTEM_THREAD_EXCEPTION_NOT_HANDLED）"
        "0x0000009f" = "9f 驱动电源状态失败（DRIVER_POWER_STATE_FAILURE）"
        "0x000000c2" = "c2 坏池调用方（BAD_POOL_CALLER）"
        "0x000000d1" = "d1 驱动IRQL不小于或等于（DRIVER_IRQL_NOT_LESS_OR_EQUAL）"
        "0x000000ef" = "ef 关键进程死亡（CRITICAL_PROCESS_DIED）"
        "0x000000f4" = "f4 关键对象终止（CRITICAL_OBJECT_TERMINATION）"
        "0x000000fe" = "fe USB驱动错误（BUGCODE_USB_DRIVER）"
        "0x00000101" = "101 时钟看门狗超时（CLOCK_WATCHDOG_TIMEOUT）"
        "0x00000109" = "109 关键结构损坏（CRITICAL_STRUCTURE_CORRUPTION）"
        "0x00000116" = "116 显卡驱动超时（VIDEO_TDR_FAILURE）"
        "0x00000119" = "119 显卡调度内部错误（VIDEO_SCHEDULER_INTERNAL_ERROR）"
        "0x00000124" = "124 硬件不可纠正错误（WHEA_UNCORRECTABLE_ERROR）"
        "0x00000133" = "133 DPC看门狗违规（DPC_WATCHDOG_VIOLATION）"
        "0x00000139" = "139 内核安全检查失败（KERNEL_SECURITY_CHECK_FAILURE）"
    }
    if ($Code -and $names.ContainsKey($Code.ToLowerInvariant())) { return $names[$Code.ToLowerInvariant()] }
    return ""
}
# 从 BugCheck 事件消息/属性文本提取停止代码（纯函数）：中英文消息都含 0x........
function ConvertFrom-BugCheckText {
    param([string]$Text)
    if (-not $Text) { return $null }
    $m = [regex]::Match($Text, "0x[0-9a-fA-F]{1,8}\b")
    if (-not $m.Success) { return $null }
    $hex = $m.Value.Substring(2).ToLowerInvariant().PadLeft(8, "0")
    return "0x$hex"
}
# 蓝屏判定（纯函数）：读不到=未知；0 次=通过；有=警告（不降档）
function Get-BsodVerdict {
    param([bool]$ReadOk, [int]$Count)
    if (-not $ReadOk) { return "Unknown" }
    if ($Count -gt 0) { return "Warn" }
    return "Pass"
}
function Get-BsodAdvice {
    param([string]$RouteName = "")
    if ($RouteName -eq "Shim") {
        return "垫片路线用 VirtualBox 7.2 新驱动，蓝屏更可能来自其他驱动（显卡/网卡/杀毒/远程控制虚拟设备等）。用可靠性监视器（Win+R 输入 perfmon /rel）看技术细节，或分析 C:\Windows\Minidump 转储定位模块，更新或回滚嫌疑驱动。本项为警告（L4），不计阻断、不影响档位结论，无人值守不处理、只在报告列明。"
    }
    if ($RouteName -eq "Original") {
        return "这是原版路线的已知风险：VirtualBox 5.2 老驱动（VBoxDrv/VBoxNetAdp6/VBoxNetLwf/VBoxUSBMon，2019 年）在新版 Windows 11 上偶发兼容性蓝屏（2026-12-16 真机 d1 实锤，崩溃时 AR 正在运行）。不用 AR 时及时关设备、勤保存；一周内反复蓝屏就考虑垫片路线（VirtualBox 7.2 新驱动）或 NetLab。本项为警告（L4），不计阻断、不影响档位结论，无人值守不处理、只在报告列明。"
    }
    return "原版路线（VirtualBox 5.2 老驱动）在新版 Windows 11 上有偶发兼容性蓝屏已知风险（2026-12-16 真机 d1 实锤，崩溃时 AR 正在运行）：不用 AR 时及时关设备、勤保存，反复蓝屏考虑垫片路线（VirtualBox 7.2 新驱动）或 NetLab；垫片路线下蓝屏更可能来自其他驱动，用可靠性监视器 perfmon /rel 或 Minidump 转储定位。本项为警告（L4），不计阻断、不影响档位结论，无人值守不处理、只在报告列明。"
}
# 读近 N 天 BugCheck 事件（只读）。无事件时 Get-WinEvent 抛
# NoMatchingEventsFound，那是「确实 0 次」不是读不到，必须分开判。
function Get-BsodHistory {
    param([int]$Days = 30)
    $result = [PSCustomObject]@{
        ReadOk = $false; Count = 0; LatestTime = $null; LatestCode = $null; Error = ""
    }
    try {
        $events = @(Get-WinEvent -FilterHashtable @{
            LogName = "System"
            ProviderName = "Microsoft-Windows-WER-SystemErrorReporting"
            Id = 1001
            StartTime = (Get-Date).AddDays(-$Days)
        } -ErrorAction Stop)
        $result.ReadOk = $true
        $result.Count = $events.Count
        if ($events.Count -gt 0) {
            $latest = $events | Sort-Object TimeCreated -Descending | Select-Object -First 1
            $result.LatestTime = $latest.TimeCreated
            $code = ConvertFrom-BugCheckText ([string]$latest.Message)
            if (-not $code -and $latest.Properties) {
                foreach ($p in $latest.Properties) {
                    $code = ConvertFrom-BugCheckText ([string]$p.Value)
                    if ($code) { break }
                }
            }
            $result.LatestCode = $code
        }
    } catch {
        if ($_.FullyQualifiedErrorId -match "NoMatchingEventsFound" -or
            $_.Exception.Message -match "No events were found|找不到.*事件|没有.*匹配.*事件") {
            $result.ReadOk = $true
            $result.Count = 0
        } else {
            $result.Error = $_.Exception.Message
        }
    }
    return $result
}
# 蓝屏证据文案（纯函数）：警告计入警告统计、不计阻断、不影响档位
function Format-BsodEvidence {
    param($History, [int]$Days = 30)
    if (-not $History.ReadOk) {
        return "读不到 System 日志 BugCheck 事件（$($History.Error)），不能当无蓝屏"
    }
    if ($History.Count -eq 0) {
        return "近 $Days 天 System 日志无 BugCheck 记录（WER-SystemErrorReporting 1001）"
    }
    $when = if ($History.LatestTime) { ([datetime]$History.LatestTime).ToString("yyyy-MM-dd HH:mm") } else { "时间未知" }
    $codeText = "停止代码未解析"
    if ($History.LatestCode) {
        $name = Get-BugCheckCodeName $History.LatestCode
        $codeText = if ($name) { "停止代码 $($History.LatestCode)（$name）" } else { "停止代码 $($History.LatestCode)" }
    }
    return "近 $Days 天蓝屏 $($History.Count) 次，最近 $when，$codeText；本项计入警告统计，不计阻断、不影响一档结论"
}

# ------------------------------------------------- 自测（合成数据，不碰系统）
function Invoke-SelfTest {
    $pass = 0; $fail = 0
    function Assert-True {
        param([string]$Name, [bool]$Cond)
        if ($Cond) { Write-Host "[PASS] $Name" -ForegroundColor Green; $script:passCount++ }
        else { Write-Host "[FAIL] $Name" -ForegroundColor Red; $script:failCount++; $script:failNames += $Name }
    }
    $script:passCount = 0; $script:failCount = 0; $script:failNames = @()

    $s1 = Get-LogSignatures "Error (rc=-5607): ntdll.dll: SizeOfImage (0x263000) isn't close enough to the mapping size (0x266000)"
    Assert-True "签名 -5607 SizeOfImage" (@($s1 | Where-Object { $_.Code -eq "SizeOfImage-5607" }).Count -eq 1)

    $s2 = Get-LogSignatures "HM: HMR3Init: Falling back to raw-mode: VT-x is not available`nVMSetError: Raw-mode is unavailable courtesy of Hyper-V. Power up failed (vrc=VERR_SUPDRV_NO_RAW_MODE_HYPER_V_ROOT)"
    Assert-True "签名 Hyper-V/VBS 占用 VT-x" (@($s2 | Where-Object { $_.Code -eq "HyperV-RawMode" }).Count -eq 1)

    $s3 = Get-LogSignatures "VERR_SUP_VP_NOT_SIGNED_WITH_BUILD_CERT (-5657)"
    Assert-True "签名 -5657 驱动证书" (@($s3 | Where-Object { $_.Code -eq "DriverCert-5657" }).Count -eq 1)

    $s4 = Get-LogSignatures "Interface 'VirtualBox Host-Only Ethernet Adapter' is not a Host-Only Adapter interface"
    Assert-True "签名 Host-Only 网卡" (@($s4 | Where-Object { $_.Code -eq "HostOnly-Interface" }).Count -eq 1)

    $s5 = Get-LogSignatures "The VM session was closed before any attempt to power it on."
    Assert-True "签名 VM session closed" (@($s5 | Where-Object { $_.Code -eq "VMSessionClosed" }).Count -eq 1)

    $s6 = Get-LogSignatures "normal boot log, nothing wrong here"
    Assert-True "正常日志无误报" ($s6.Count -eq 0)

    $s7 = Get-LogSignatures "SizeOfImage isn't close enough`nVT-x is not available"
    Assert-True "多签名叠加可同时检出" ($s7.Count -eq 2)

    Assert-True "KB 判定 26100.3000 可装" ((Get-Kb5053656Advice 26100 3000).Verdict -eq "Applicable")
    Assert-True "KB 判定 26100.3624 已修复" ((Get-Kb5053656Advice 26100 3624).Verdict -eq "AlreadyFixed")
    Assert-True "KB 判定 26100.3775 已修复" ((Get-Kb5053656Advice 26100 3775).Verdict -eq "AlreadyFixed")
    Assert-True "KB 判定 26340.9502 不适用" ((Get-Kb5053656Advice 26340 9502).Verdict -eq "NotApplicable")
    Assert-True "KB 判定 26200 不适用" ((Get-Kb5053656Advice 26200 9974).Verdict -eq "NotApplicable")

    $vp = ConvertTo-VersionParts "5.2.44.0"
    Assert-True "版本解析 5.2.44" ($vp.Major -eq 5 -and $vp.Minor -eq 2 -and $vp.Patch -eq 44)
    Assert-True "版本解析空值" ($null -eq (ConvertTo-VersionParts ""))

    Assert-True "系统名纠正 26340 显示 Windows 11" ((Get-WindowsDisplayName "Windows 10 Pro" 26340) -eq "Windows 11 Pro")
    Assert-True "系统名纠正 26100 显示 Windows 11" ((Get-WindowsDisplayName "Windows 10 Pro" 26100) -eq "Windows 11 Pro")
    Assert-True "系统名 19045 保持 Windows 10" ((Get-WindowsDisplayName "Windows 10 Pro" 19045) -eq "Windows 10 Pro")
    Assert-True "系统名空值按 build 推断" ((Get-WindowsDisplayName "" 26340) -eq "Windows 11")

    Assert-True "Host-Only 无后缀名判定通过" ((Get-HostOnlyNameVerdict @("VirtualBox Host-Only Ethernet Adapter")).Verdict -eq "Exact")
    Assert-True "Host-Only 只有 #2 判定阻断" ((Get-HostOnlyNameVerdict @("VirtualBox Host-Only Ethernet Adapter #2")).Verdict -eq "SuffixOnly")
    Assert-True "Host-Only 无网卡判定缺失" ((Get-HostOnlyNameVerdict @()).Verdict -eq "Missing")
    Assert-True "Host-Only 无后缀+#2 仍有精确名" ((Get-HostOnlyNameVerdict @("VirtualBox Host-Only Ethernet Adapter #2", "VirtualBox Host-Only Ethernet Adapter")).HasExact)
    Assert-True "Host-Only 真实网卡不算数" ((Get-HostOnlyNameVerdict @("WLAN", "以太网")).Verdict -eq "Missing")
    $mkAdapter = { param($n, $d) [PSCustomObject]@{ Name = $n; InterfaceDescription = $d; Status = "Up" } }
    Assert-True "Host-Only 按描述定位实际名不一致判阻断" ((Get-HostOnlyAdapterVerdict @(& $mkAdapter "以太网 3" "VirtualBox Host-Only Ethernet Adapter")).Verdict -eq "NameMismatch")
    Assert-True "Host-Only 按描述定位无后缀名通过" ((Get-HostOnlyAdapterVerdict @(& $mkAdapter "VirtualBox Host-Only Ethernet Adapter" "VirtualBox Host-Only Ethernet Adapter")).Verdict -eq "Exact")
    Assert-True "Host-Only 按描述定位 Name #2 判阻断" ((Get-HostOnlyAdapterVerdict @(& $mkAdapter "VirtualBox Host-Only Ethernet Adapter #2" "VirtualBox Host-Only Ethernet Adapter")).Verdict -eq "SuffixOnly")
    Assert-True "Host-Only Name无后缀但描述#2判阻断" ((Get-HostOnlyAdapterVerdict @(& $mkAdapter "VirtualBox Host-Only Ethernet Adapter" "VirtualBox Host-Only Ethernet Adapter #2")).Verdict -eq "DescriptionSuffix")
    Assert-True "Host-Only 实际名不一致且描述#2判描述阻断" ((Get-HostOnlyAdapterVerdict @(& $mkAdapter "以太网 3" "VirtualBox Host-Only Ethernet Adapter #2")).Verdict -eq "DescriptionSuffix")
    Assert-True "Host-Only 描述#3同样判描述阻断" ((Get-HostOnlyAdapterVerdict @(& $mkAdapter "VirtualBox Host-Only Ethernet Adapter" "VirtualBox Host-Only Ethernet Adapter #3")).Verdict -eq "DescriptionSuffix")
    Assert-True "Host-Only 描述不匹配判缺失" ((Get-HostOnlyAdapterVerdict @(& $mkAdapter "WLAN" "Intel Wi-Fi 6")).Verdict -eq "Missing")

    $adv5 = Get-SuffixFixAdvice "VirtualBox Host-Only Ethernet Adapter #2"
    Assert-True "Host-Only 描述后缀建议含 A 改绑定名" ($adv5 -match "A 改绑定名" -and $adv5 -match "05 脚本一键还原")
    Assert-True "Host-Only 描述后缀建议含 B 清幽灵实例" ($adv5 -match "B 清幽灵实例" -and $adv5 -match "pnputil /remove-device")
    $vboxSample = '<HostOnlyInterface name="VirtualBox Host-Only Ethernet Adapter"/><HostOnlyInterface name="VirtualBox Host-Only Ethernet Adapter #3"/>'
    $conv = Convert-HostOnlyBinding $vboxSample "VirtualBox Host-Only Ethernet Adapter #2"
    Assert-True "分支A .vbox 两处绑定名都改成 #2" ($conv.Count -eq 2 -and $conv.Content -notmatch 'Adapter"/' -and $conv.Content -notmatch '#3')
    Assert-True "分支A 无绑定名时替换数为0" ((Convert-HostOnlyBinding "<Machine/>" "VirtualBox Host-Only Ethernet Adapter #2").Count -eq 0)
    Assert-True "误判1 WinPcap 名称不误中 Npcap" (-not (Test-AppDisplayNameMatch "WinPcap 4.1.3" "Npcap"))
    Assert-True "误判1 Npcap 整词匹配自身" (Test-AppDisplayNameMatch "Npcap" "Npcap")
    Assert-True "误判2 #2 绑定全一致 IP 对判已适配" (Test-SuffixAdapted "VirtualBox Host-Only Ethernet Adapter #2" @("VirtualBox Host-Only Ethernet Adapter #2", "VirtualBox Host-Only Ethernet Adapter #2") $true)
    Assert-True "误判2 #2 绑定有无后缀判未适配" (-not (Test-SuffixAdapted "VirtualBox Host-Only Ethernet Adapter #2" @("VirtualBox Host-Only Ethernet Adapter") $true))
    Assert-True "误判3 eNSP 开着判使用中" ((Get-ProcessVerdict @("eNSP_Client", "eNSP_VBoxServer", "VBoxSVC")) -eq "InUse")
    Assert-True "误判3 无 Client 孤儿判残留" ((Get-ProcessVerdict @("VBoxHeadless")) -eq "Residual")
    Assert-True "误判4 VBoxSVC 单独存在判干净" ((Get-ProcessVerdict @("VBoxSVC")) -eq "Clean")
    Assert-True "误判4 VBoxSVC+VBoxHeadless 判残留" ((Get-ProcessVerdict @("VBoxSVC", "VBoxHeadless")) -eq "Residual")
    # 蓝屏历史（v7.3，2026-12-16 22:48 真机 d1 实锤后新增）
    Assert-True "蓝屏 代码映射 d1 驱动IRQL" ((Get-BugCheckCodeName "0x000000d1") -match "DRIVER_IRQL_NOT_LESS_OR_EQUAL")
    Assert-True "蓝屏 代码映射大小写不敏感" ((Get-BugCheckCodeName "0X000000D1".ToLowerInvariant()) -match "d1")
    Assert-True "蓝屏 未知代码映射为空" ((Get-BugCheckCodeName "0x00000abc") -eq "")
    Assert-True "蓝屏 中文消息提取 d1" ((ConvertFrom-BugCheckText "计算机已经从检测错误后重新启动。检测错误: 0x000000d1 (0x00000000041a1b78, 0x2, 0x0, 0xfffff8033190da90)。") -eq "0x000000d1")
    Assert-True "蓝屏 英文消息提取并补零" ((ConvertFrom-BugCheckText "The bugcheck was: 0xd1 (0x41a1b78, 0x2, 0x0, 0xfffff8033190da90).") -eq "0x000000d1")
    Assert-True "蓝屏 无代码文本返回空" ($null -eq (ConvertFrom-BugCheckText "普通事件消息，没有停止代码"))
    Assert-True "蓝屏 0次判通过" ((Get-BsodVerdict $true 0) -eq "Pass")
    Assert-True "蓝屏 1次判警告不降档" ((Get-BsodVerdict $true 1) -eq "Warn")
    Assert-True "蓝屏 多次仍判警告" ((Get-BsodVerdict $true 5) -eq "Warn")
    Assert-True "蓝屏 读不到日志判未知不误报" ((Get-BsodVerdict $false 0) -eq "Unknown")
    Assert-True "蓝屏 原版建议含老驱动与垫片出路" ((Get-BsodAdvice "Original") -match "VBoxNetLwf" -and (Get-BsodAdvice "Original") -match "垫片路线")
    Assert-True "蓝屏 垫片建议指向其他驱动" ((Get-BsodAdvice "Shim") -match "其他驱动")
    $bsodEv = Format-BsodEvidence ([PSCustomObject]@{ ReadOk = $true; Count = 1; LatestTime = [datetime]"2026-12-16 22:48"; LatestCode = "0x000000d1"; Error = "" })
    Assert-True "蓝屏 证据含次数时间代码与不降档口径" ($bsodEv -match "蓝屏 1 次" -and $bsodEv -match "2026-12-16 22:48" -and $bsodEv -match "0x000000d1" -and $bsodEv -match "不影响一档")
    Assert-True "蓝屏 读不到证据不报无蓝屏" ((Format-BsodEvidence ([PSCustomObject]@{ ReadOk = $false; Count = 0; LatestTime = $null; LatestCode = $null; Error = "拒绝访问" })) -match "不能当无蓝屏")
# 安装期坑（v7.4：WinPcap 冲突 DLL / VirtualBox Python 组件）
    $pcapConflict = Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\SysWOW64\packet.dll"; Exists = $true; Version = "5.1.60.1129"; Company = ""; Product = "" })
    Assert-True "WinPcap冲突 Npcap packet.dll 5.1.60 判冲突" ($pcapConflict.Verdict -eq "Conflict" -and $pcapConflict.Conflicts.Count -eq 1)
    Assert-True "WinPcap冲突 证据含路径与版本" ($pcapConflict.Evidence -match "SysWOW64" -and $pcapConflict.Evidence -match "5\.1\.60\.1129")
    Assert-True "WinPcap冲突 真 4.1.3 判通过" ((Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\SysWOW64\packet.dll"; Exists = $true; Version = "4.1.3.0"; Company = ""; Product = "" })).Verdict -eq "Pass")
    Assert-True "WinPcap冲突 真机 4.1.0.2980 不误判" ((Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\System32\wpcap.dll"; Exists = $true; Version = "4.1.0.2980"; Company = ""; Product = "" })).Verdict -eq "Pass")
    # 真机样本（浩平 2026-12-17 截图）：4 个 DLL 全是真 WinPcap 4.1.0.2980 Riverbed，
    # 产品名 WinPcap 含子串 nPcap，v7.4.0 裸 -match "Npcap" 误判 4 个冲突——必须判通过
    $realDlls = @("SysWOW64\packet.dll", "SysWOW64\wpcap.dll", "System32\packet.dll", "System32\wpcap.dll") | ForEach-Object {
        [PSCustomObject]@{ Path = "C:\Windows\$_"; Exists = $true; Version = "4.1.0.2980"; Company = "Riverbed Technology, Inc."; Product = "WinPcap" } }
    $realVerdict = Get-PcapDllVerdict $realDlls
    Assert-True "WinPcap冲突 真机4DLL 4.1.0.2980 Riverbed 全通过" ($realVerdict.Verdict -eq "Pass" -and $realVerdict.Conflicts.Count -eq 0)
    Assert-True "WinPcap冲突 CACE 真版判通过" ((Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\SysWOW64\packet.dll"; Exists = $true; Version = "4.1.0.1753"; Company = "CACE Technologies"; Product = "WinPcap" })).Verdict -eq "Pass")
    Assert-True "WinPcap冲突 Npcap 5.1.60 带公司名判冲突" ((Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\SysWOW64\packet.dll"; Exists = $true; Version = "5.1.60.1129"; Company = "Npcap Project"; Product = "Npcap" })).Verdict -eq "Conflict")
    Assert-True "WinPcap冲突 Npcap 公司名低版本也判冲突" ((Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\System32\packet.dll"; Exists = $true; Version = "1.0.0.1"; Company = "Npcap Project"; Product = "Npcap" })).Verdict -eq "Conflict")
    Assert-True "WinPcap冲突 版本读不到判未知" ((Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\SysWOW64\wpcap.dll"; Exists = $true; Version = ""; Company = ""; Product = "" })).Verdict -eq "Unknown")
    Assert-True "WinPcap冲突 无 DLL 判通过" ((Get-PcapDllVerdict @([PSCustomObject]@{ Path = "C:\Windows\SysWOW64\packet.dll"; Exists = $false; Version = ""; Company = ""; Product = "" })).Verdict -eq "Pass")
    Assert-True "WinPcap冲突 改名备份目标带时间戳" ((Get-PcapRenameTarget "C:\Windows\SysWOW64\packet.dll" "20261217-000100") -eq "C:\Windows\SysWOW64\packet.dll.old-20261217-000100")
    Assert-True "WinPcap冲突 办法含改名与 npf.sys 占用" ((Get-PcapConflictAdvice) -match "改名备份" -and (Get-PcapConflictAdvice) -match "npf\.sys")
    Assert-True "VBox静默 ADDLOCAL 排除 VBoxPython" (((Get-VBoxSilentArgs) -match "ADDLOCAL=VBoxApplication,VBoxUSB,VBoxNetwork") -and ((Get-VBoxSilentArgs) -notmatch "VBoxPython"))
    Assert-True "Python环境 装Python无pywin32判警告" ((Get-PythonEnvVerdict $true $false) -eq "Warn")
    Assert-True "Python环境 有pywin32判通过" ((Get-PythonEnvVerdict $true $true) -eq "Pass")
    Assert-True "Python环境 没装Python判通过" ((Get-PythonEnvVerdict $false $false) -eq "Pass")
    Assert-True "Python环境 办法说明可忽略与已跳过" ((Get-PythonEnvAdvice) -match "不影响" -and (Get-PythonEnvAdvice) -match "ADDLOCAL")
    Write-Host ""
    Write-Host "Doctor 检测 自测汇总：通过 $($script:passCount)，失败 $($script:failCount)"
    if ($script:failCount -gt 0) { Write-Host "失败项集中重列（避免滚屏漏看）：" -ForegroundColor Red; foreach ($fn in $script:failNames) { Write-Host "[FAIL] $fn" -ForegroundColor Red } }
    if ($script:failCount -gt 0) { exit 1 } else { exit 0 }
}

if ($SelfTest) { Invoke-SelfTest }
if ($Fix) {
    Write-Host "提示：v1 不自动执行修复（-Fix 仅预留）。本次仍只读检测并生成修复计划，照计划手动做、每步可回滚。" -ForegroundColor Yellow
}

# ---------------------------------------------------------------- 检测：系统
function Test-WindowsSystem {
    $cv = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
    $product = Get-RegValue $cv "ProductName"
    $display = Get-RegValue $cv "DisplayVersion"
    $buildText = Get-RegValue $cv "CurrentBuildNumber"
    $ubr = Get-RegValue $cv "UBR"
    $build = 0; $revision = 0
    if ($buildText) { [void][int]::TryParse([string]$buildText, [ref]$build) }
    if ($null -ne $ubr) { $revision = [int]$ubr }
    $arch = $env:PROCESSOR_ARCHITECTURE
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        if ($os.OSArchitecture) { $arch = $os.OSArchitecture }
        if (-not $product) { $product = $os.Caption }
    } catch { }
    $product = Get-WindowsDisplayName $product $build
    $script:Facts.Build = $build; $script:Facts.Revision = $revision
    $script:Facts.DisplayVersion = $display

    if ($build -gt 0) {
        Add-Check "win-version" "系统" "Windows 版本" "Pass" `
            "$product $display，build $build.$revision，架构 $arch" `
            "把这个 build 号记下来，判断补丁和兼容性都以它为准。" "注册表 CurrentVersion + Win32_OperatingSystem"
    } else {
        Add-Check "win-version" "系统" "Windows 版本" "Unknown" `
            "读不到 CurrentBuildNumber" "按 Win+R 输入 winver 手工确认版本和 build。" "注册表 CurrentVersion"
    }

    $kb = Get-Kb5053656Advice $build $revision
    $script:Facts.KbVerdict = $kb.Verdict
    $kbStatus = "Pass"
    if ($kb.Verdict -eq "Applicable") { $kbStatus = "Block" }
    elseif ($kb.Verdict -eq "Unknown") { $kbStatus = "Unknown" }
    Add-Check "kb5053656" "系统" "KB5053656（24H2 修复补丁）适用性" $kbStatus `
        "判定：$($kb.Verdict)（build $build.$revision）" $kb.Message "内置判定逻辑（-SelfTest 覆盖）"

    # CPU 虚拟化固件状态
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        $fw = $cpu.VirtualizationFirmwareEnabled
        $slat = $cpu.SecondLevelAddressTranslationExtensions
        $script:Facts.CpuName = $cpu.Name
        if ($fw -eq $true) {
            Add-Check "cpu-virt" "系统" "CPU 虚拟化（固件）" "Pass" `
                "$($cpu.Name)；VirtualizationFirmwareEnabled=True；SLAT=$slat" `
                "固件层已开。注意：这不代表 VirtualBox 能用，VT-x 可能已被 VBS/Hyper-V 占用，看下面 VBS 项和日志。" "Win32_Processor"
        } elseif ($fw -eq $false) {
            $hyper = $null
            try { $hyper = (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).HypervisorPresent } catch { }
            if ($hyper -eq $true) {
                Add-Check "cpu-virt" "系统" "CPU 虚拟化（固件）" "Unknown" `
                    "$($cpu.Name)；VirtualizationFirmwareEnabled=False，但 HypervisorPresent=True" `
                    "hypervisor 已在运行，固件开关读数不可靠（常见假阴性），不能据此说 BIOS 没开。先看 VBS 项。" "Win32_Processor + Win32_ComputerSystem"
            } else {
                Add-Check "cpu-virt" "系统" "CPU 虚拟化（固件）" "Block" `
                    "$($cpu.Name)；VirtualizationFirmwareEnabled=False；HypervisorPresent=$hyper" `
                    "大概率 BIOS/UEFI 里 VT-x/AMD-V（SVM）没开。进 BIOS 打开 Intel Virtualization Technology 或 AMD SVM Mode，保存重启后再测。" "Win32_Processor"
            }
        } else {
            Add-Check "cpu-virt" "系统" "CPU 虚拟化（固件）" "Unknown" `
                "$($cpu.Name)；固件状态读不到" "任务管理器>性能>CPU 看「虚拟化」是否已启用，或进 BIOS 确认。" "Win32_Processor"
        }
    } catch {
        Add-Check "cpu-virt" "系统" "CPU 虚拟化（固件）" "Unknown" `
            "Win32_Processor 读取失败：$($_.Exception.Message)" "任务管理器>性能>CPU 手工确认。" "Win32_Processor"
    }
}

# ---------------------------------------------------------------- 检测：VBS/Hyper-V
function Test-VirtualizationSecurity {
    $vbsRunning = $null; $hvciRunning = $null; $evidence = @()

    # 来源1：Win32_DeviceGuard（最权威，能区分已启用/正在运行）
    try {
        $dg = Get-CimInstance -Namespace "root\Microsoft\Windows\DeviceGuard" `
            -ClassName Win32_DeviceGuard -ErrorAction Stop
        $status = [int]$dg.VirtualizationBasedSecurityStatus
        $evidence += "Win32_DeviceGuard VBS状态=$status（0关/1已启用未运行/2正在运行）"
        if ($status -eq 2) { $vbsRunning = $true }
        elseif ($status -eq 0) { $vbsRunning = $false }
        $running = @($dg.SecurityServicesRunning | ForEach-Object { [int]$_ })
        $evidence += "SecurityServicesRunning=[$($running -join ',')]（1=Credential Guard,2=HVCI内存完整性）"
        if ($running -contains 2) { $hvciRunning = $true } else { $hvciRunning = $false }
    } catch {
        $evidence += "Win32_DeviceGuard 读取失败（可能需管理员）：$($_.Exception.Message)"
    }

    # 来源2：注册表 DeviceGuard
    $dgReg = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard"
    $enableVbs = Get-RegValue $dgReg "EnableVirtualizationBasedSecurity"
    $evidence += "注册表 EnableVirtualizationBasedSecurity=$enableVbs"
    $hvciReg = Get-RegValue "$dgReg\Scenarios\HypervisorEnforcedCodeIntegrity" "Enabled"
    $evidence += "注册表 HVCI Enabled=$hvciReg"
    if ($null -eq $vbsRunning -and $enableVbs -eq 0) { $vbsRunning = $false }

    # 来源3：bcdedit hypervisorlaunchtype（可能需管理员，只读解析）
    $launch = $null
    try {
        $bcd = & bcdedit.exe /enum "{current}" 2>$null | Out-String
        if ($bcd -match "hypervisorlaunchtype\s+(\w+)") { $launch = $Matches[1] }
        elseif ($bcd) { $launch = "（未设置，默认 auto）" }
    } catch { }
    if ($launch) { $evidence += "bcdedit hypervisorlaunchtype=$launch" }
    else { $evidence += "bcdedit 读取失败（可能需管理员），hypervisorlaunchtype 未知" }
    $script:Facts.HypervisorLaunchType = $launch

    # 来源4：可选功能（只读，可能需管理员）
    foreach ($feat in @("Microsoft-Hyper-V-All","VirtualMachinePlatform","Microsoft-Windows-Subsystem-Linux","Containers-DisposableClientVM")) {
        try {
            $f = Get-WindowsOptionalFeature -Online -FeatureName $feat -ErrorAction Stop
            $evidence += "功能 $feat=$($f.State)"
        } catch {
            $evidence += "功能 $feat 状态未知（读取失败，可能需管理员）"
        }
    }

    # 来源5：服务
    foreach ($svc in @("HvHost","hvservice")) {
        $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
        if ($s) { $evidence += "服务 $svc=$($s.Status)" }
        else { $evidence += "服务 $svc 不存在" }
    }

    $script:Facts.VbsRunning = $vbsRunning
    $script:Facts.HvciRunning = $hvciRunning
    $evText = $evidence -join "；"

    if ($vbsRunning -eq $true) {
        Add-Check "vbs" "虚拟化安全" "VBS（基于虚拟化的安全性）" "Block" $evText `
            "VBS 正在运行，hypervisor 独占 VT-x，VirtualBox 5.2 开不了机（错误40 常见根因）。按修复计划关 VBS+重启验证；代价是安全防护降低、WSL2/Docker 暂时不能用，可回滚。注意只关内存完整性不够。" `
            "Win32_DeviceGuard/注册表/bcdedit/可选功能/服务（见证据）"
    } elseif ($vbsRunning -eq $false) {
        Add-Check "vbs" "虚拟化安全" "VBS（基于虚拟化的安全性）" "Pass" $evText `
            "VBS 未运行，这一层不挡 VirtualBox 5.2。大版本更新后可能被重新启用，更新后复检。" `
            "Win32_DeviceGuard/注册表/bcdedit/可选功能/服务（见证据）"
    } else {
        Add-Check "vbs" "虚拟化安全" "VBS（基于虚拟化的安全性）" "Unknown" $evText `
            "测不准，不能当通过。用管理员 PowerShell 重跑本脚本，或 Win+R 输入 msinfo32 看底部「基于虚拟化的安全性」是否正在运行，把结果对照报告。" `
            "Win32_DeviceGuard/注册表/bcdedit/可选功能/服务（见证据）"
    }

    if ($hvciRunning -eq $true) {
        Add-Check "hvci" "虚拟化安全" "HVCI 内存完整性" "Warn" $evText `
            "内存完整性正在运行，可能拦截 VirtualBox 5.2/WinPcap 旧驱动。修复计划里先在 Windows 安全中心>设备安全性>内核隔离 关掉它，再处理 VBS 本体。" "Win32_DeviceGuard/注册表"
    } elseif ($hvciRunning -eq $false) {
        Add-Check "hvci" "虚拟化安全" "HVCI 内存完整性" "Pass" "HVCI 未在运行服务列表中" `
            "这一项不挡旧驱动；但 HVCI 关不等于 VBS 关，看上一项。" "Win32_DeviceGuard"
    } else {
        Add-Check "hvci" "虚拟化安全" "HVCI 内存完整性" "Unknown" $evText `
            "测不准。Windows 安全中心>设备安全性>内核隔离详细信息 手工看内存完整性开关。" "Win32_DeviceGuard/注册表"
    }

    if ($launch -and $launch -notmatch "off") {
        Add-Check "hypervisor-launch" "虚拟化安全" "hypervisor 启动类型" "Warn" `
            "hypervisorlaunchtype=$launch" `
            "不是 off。单这一项不证明 VBS 在跑，但若 VBS 项为阻断/未知，修复时要把它设 off 并重启（见计划，可回滚）。" "bcdedit /enum {current}（只读）"
    } elseif ($launch -match "off") {
        Add-Check "hypervisor-launch" "虚拟化安全" "hypervisor 启动类型" "Pass" `
            "hypervisorlaunchtype=off" "引导阶段不启动 hypervisor，利于 VirtualBox 5.2；WSL2/Docker 需要时改回 auto。" "bcdedit /enum {current}（只读）"
    } else {
        Add-Check "hypervisor-launch" "虚拟化安全" "hypervisor 启动类型" "Unknown" `
            "bcdedit 读不到（可能需管理员）" "管理员 PowerShell 执行 bcdedit /enum {current} 看 hypervisorlaunchtype。" "bcdedit（只读）"
    }
}

# ---------------------------------------------------------------- 检测：已装软件
function Get-UninstallEntries {
    $roots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
    )
    $entries = @()
    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }
        foreach ($key in (Get-ChildItem $root -ErrorAction SilentlyContinue)) {
            try {
                $p = Get-ItemProperty $key.PSPath -ErrorAction Stop
                if ($p.DisplayName) {
                    $entries += [PSCustomObject]@{
                        Name = [string]$p.DisplayName
                        Version = [string]$p.DisplayVersion
                        InstallLocation = [string]$p.InstallLocation
                    }
                }
            } catch { }
        }
    }
    return $entries
}

function Find-AppEntry {
    param($Entries, [string]$AppName)
    # 整词匹配，禁止子串（Npcap 误中 WinPcap，v6 真机误判）
    return @($Entries | Where-Object { Test-AppDisplayNameMatch ([string]$_.Name) $AppName } | Select-Object -First 1)
}

function Test-InstalledApps {
    param([string]$UserEnspPath)
    $entries = Get-UninstallEntries
    $script:Facts.UninstallCount = $entries.Count

    # --- eNSP
    $enspEntry = Find-AppEntry $entries "eNSP"
    $candidates = @()
    if ($UserEnspPath) { $candidates += $UserEnspPath }
    if ($enspEntry -and $enspEntry.InstallLocation) { $candidates += $enspEntry.InstallLocation }
    $candidates += @(
        "C:\Program Files\Huawei\eNSP",
        "C:\Program Files (x86)\Huawei\eNSP",
        "D:\Program Files\Huawei\eNSP",
        "D:\Huawei\eNSP",
        "C:\Huawei\eNSP"
    )
    $enspDir = $null
    foreach ($c in ($candidates | Select-Object -Unique)) {
        if ($c -and (Test-Path -LiteralPath (Join-Path $c "eNSP_Client.exe"))) { $enspDir = $c; break }
        if ($c -and (Test-Path -LiteralPath $c) -and (Get-ChildItem -LiteralPath $c -Filter "eNSP*.exe" -ErrorAction SilentlyContinue)) { $enspDir = $c; break }
    }
    $script:Facts.EnspDir = $enspDir
    if ($enspDir) {
        $exeVer = Get-FileVersionText (Join-Path $enspDir "eNSP_Client.exe")
        $regVer = if ($enspEntry) { $enspEntry.Version } else { "" }
        Add-Check "ensp" "软件" "原版 eNSP" "Pass" `
            "路径 $enspDir；注册表版本 $regVer；eNSP_Client.exe 文件版本 $exeVer" `
            "已装。路径含中文/特殊字符时旧组件容易出问题，建议英文默认路径。" "注册表卸载项+常见路径+文件版本"
        if ($enspDir -match "[^\x00-\x7F]") {
            Add-Check "ensp-path-ascii" "软件" "eNSP 路径字符" "Warn" `
                "路径含非英文字符：$enspDir" "旧 VirtualBox/WinPcap 对中文路径敏感，条件允许时重装到英文路径（先备份拓扑和配置）。" "路径检查"
        }
    } elseif ($enspEntry) {
        Add-Check "ensp" "软件" "原版 eNSP" "Warn" `
            "注册表有卸载项（$($enspEntry.Name) $($enspEntry.Version)，InstallLocation=$($enspEntry.InstallLocation)），但候选路径下没找到 eNSP_Client.exe" `
            "可能装在自定义目录。用 -EnspPath 指定实际目录重跑；或确认是否已卸载残留。" "注册表卸载项+常见路径"
    } else {
        Add-Check "ensp" "软件" "原版 eNSP" "Block" `
            "注册表卸载项和常见路径都没找到 eNSP（已扫描卸载项 $($entries.Count) 条）" `
            "还没装或装在非常规位置。先看本报告系统/VBS 结论再决定装不装原版；装的顺序：WinPcap→Wireshark→VirtualBox 5.2.44→eNSP，英文路径。" "注册表卸载项+常见路径"
    }

    # --- VirtualBox
    $vboxEntry = Find-AppEntry $entries "VirtualBox"
    $vboxDir = Get-RegValue "HKLM:\SOFTWARE\Oracle\VirtualBox" "InstallDir"
    if (-not $vboxDir -and $vboxEntry) { $vboxDir = $vboxEntry.InstallLocation }
    if (-not $vboxDir) {
        foreach ($c in @("C:\Program Files\Oracle\VirtualBox","C:\Program Files (x86)\Oracle\VirtualBox")) {
            if (Test-Path -LiteralPath (Join-Path $c "VBoxManage.exe")) { $vboxDir = $c; break }
        }
    }
    $vboxManage = if ($vboxDir) { Join-Path $vboxDir "VBoxManage.exe" } else { $null }
    $vboxVerText = Get-FileVersionText $vboxManage
    if (-not $vboxVerText -and $vboxEntry) { $vboxVerText = $vboxEntry.Version }
    $vboxVer = ConvertTo-VersionParts $vboxVerText
    $script:Facts.VBoxDir = $vboxDir
    $script:Facts.VBoxVersion = $vboxVer
    $script:Facts.VBoxManage = $vboxManage

    if ($vboxVer) {
        $ev = "版本 $($vboxVer.Text)（文件/注册表线索 $vboxVerText）；目录 $vboxDir；VBoxManage $vboxManage（未执行，避免拉起服务）"
        if ($vboxVer.Major -eq 5 -and $vboxVer.Minor -eq 2) {
            $st = "Pass"; $adv = "5.2.x 是原版 eNSP 配套版本。但它与新 Windows/VBS 的冲突看系统与日志项，版本对不等于能跑。"
            if ($script:Facts.Build -ge 26300) {
                $st = "Block"
                $adv = "版本是配套的 5.2.x，但当前 build $($script:Facts.Build).$($script:Facts.Revision)（26H2 线）上原版组合没有官方支持，已知启动 AR 报错误40。先按计划关 VBS 验证一次；仍不行就走 VirtualBox 7.2+垫片或 NetLab，别反复重装 5.2。"
            }
            Add-Check "virtualbox" "软件" "VirtualBox 版本" $st $ev $adv "注册表 Oracle\VirtualBox+卸载项+文件版本"
        } elseif ($vboxVer.Major -ge 6) {
            Add-Check "virtualbox" "软件" "VirtualBox 版本" "Block" $ev `
                "原版 eNSP 只认 5.2.x，直接用 $($vboxVer.Text) 会被版本闸门拦或启动失败。二选一：降回 5.2.44（新系统可能装不上/被 VBS 挡），或保留 7.2.x 走垫片路线（第三方补丁，先备份，见计划）。不要两个版本混装。" `
                "注册表 Oracle\VirtualBox+卸载项+文件版本"
        } else {
            Add-Check "virtualbox" "软件" "VirtualBox 版本" "Warn" $ev `
                "版本偏旧且不是常用配套 5.2.44，行为不确定。原版路线建议统一到 5.2.44，垫片路线统一到 7.2.x。" "注册表+文件版本"
        }
    } else {
        Add-Check "virtualbox" "软件" "VirtualBox 版本" "Block" `
            "没找到 VirtualBox 安装目录/VBoxManage（卸载项线索：$(if ($vboxEntry) { $vboxEntry.Name + ' ' + $vboxEntry.Version } else { '无' })）" `
            "eNSP 设备靠 VirtualBox 跑，没它必然错误40。按报告结论选 5.2.44 原版路线或 7.2.x+垫片路线，只装一个版本。" "注册表+常见路径"
    }

    # --- VBoxSup 驱动服务
    $supSvc = Get-Service -Name "VBoxSup" -ErrorAction SilentlyContinue
    $supFile = "C:\Windows\System32\drivers\VBoxSup.sys"
    $supVer = Get-FileVersionText $supFile
    $script:Facts.VBoxSupVersion = $supVer
    if ($supSvc -or $supVer) {
        $supParts = ConvertTo-VersionParts $supVer
        $mismatch = $false
        if ($supParts -and $vboxVer -and $supParts.Major -ne $vboxVer.Major) { $mismatch = $true }
        if ($mismatch) {
            Add-Check "vboxsup" "软件" "VBoxSup 驱动" "Block" `
                "服务状态 $(if ($supSvc) { $supSvc.Status } else { '无服务' })；驱动文件版本 $supVer；已装 VirtualBox $($vboxVer.Text)，大版本不一致" `
                "这是 -5657 证书冲突的典型现场：残留了另一版本驱动。不要直接删服务，先按计划走干净卸载/重装单一版本。" "Get-Service+驱动文件版本"
        } else {
            Add-Check "vboxsup" "软件" "VBoxSup 驱动" "Pass" `
                "服务状态 $(if ($supSvc) { $supSvc.Status } else { '无服务' })；驱动文件版本 $supVer" `
                "驱动线索与已装版本未见大版本冲突。服务未运行时不一定是问题，VirtualBox 启动时才拉起。" "Get-Service+驱动文件版本"
        }
    } else {
        Add-Check "vboxsup" "软件" "VBoxSup 驱动" "Unknown" `
            "没找到 VBoxSup 服务和 $supFile" `
            "VirtualBox 没装好或驱动被拦截/删除。结合 VirtualBox 项判断；重装时留意杀毒拦截记录。" "Get-Service+文件检查"
    }

    # --- WinPcap / Npcap / Wireshark
    $winpcapEntry = Find-AppEntry $entries "WinPcap"
    $npcapEntry = Find-AppEntry $entries "Npcap"
    $npfSvc = Get-Service -Name "npf" -ErrorAction SilentlyContinue
    $npcapSvc = Get-Service -Name "npcap" -ErrorAction SilentlyContinue
    # Npcap 专属证据：整词卸载项 / Program Files\Npcap / 注册表 Npcap 项 / System32\Npcap；
    # npf 服务两家共用，不能单独证明 Npcap（v6 误判：WinPcap 4.1.0.2980 被报成 Npcap）
    $npcapPresent = [bool]($npcapEntry -or $npcapSvc -or (Test-Path (Join-Path $env:ProgramFiles "Npcap")) -or (Test-Path "HKLM:\SOFTWARE\Npcap") -or (Test-Path "$env:SystemRoot\System32\Npcap"))
    $winpcapPresent = [bool]($winpcapEntry -or (Test-Path "HKLM:\SOFTWARE\WinPcap"))
    $wpcap64 = Get-FileVersionText "C:\Windows\System32\wpcap.dll"
    $wpcap32 = Get-FileVersionText "C:\Windows\SysWOW64\wpcap.dll"
    $capEv = "WinPcap卸载项=$(if ($winpcapEntry) { $winpcapEntry.Version } else { '无' })；Npcap卸载项=$(if ($npcapEntry) { $npcapEntry.Version } else { '无' })；npf服务=$(if ($npfSvc) { $npfSvc.Status } else { '无' })；npcap服务=$(if ($npcapSvc) { $npcapSvc.Status } else { '无' })；wpcap.dll System32=$wpcap64 SysWOW64=$wpcap32"
    if ($winpcapPresent -and $npcapPresent) {
        Add-Check "capture-driver" "软件" "抓包驱动 WinPcap/Npcap" "Warn" $capEv `
            "WinPcap 与 Npcap 共存。若 Npcap 开了 WinPcap 兼容模式会顶掉真 WinPcap，抓包异常时先卸载 Npcap 重启再测。" "卸载项+服务+文件版本"
    } elseif ($winpcapPresent) {
        Add-Check "capture-driver" "软件" "抓包驱动 WinPcap/Npcap" "Pass" $capEv `
            "有真 WinPcap、无 Npcap 专属证据，原版 eNSP 能识别。" "卸载项+服务+文件版本"
    } elseif ($npcapPresent) {
        Add-Check "capture-driver" "软件" "抓包驱动 WinPcap/Npcap" "Warn" $capEv `
            "只有 Npcap、没 WinPcap。原版 eNSP 常只认 WinPcap 4.1.3，Npcap 兼容模式又可能挡住真 WinPcap 安装。设备能起但抓包/连通异常时优先怀疑这里；NetLab 路线则直接用 Npcap。" "卸载项+服务+文件版本"
    } else {
        Add-Check "capture-driver" "软件" "抓包驱动 WinPcap/Npcap" "Warn" $capEv `
            "没找到抓包驱动线索。eNSP 安装/抓包会受影响；原版路线装 WinPcap 4.1.3（兼容模式装），注意杀毒拦截。" "卸载项+服务+文件版本"
    }

    # WinPcap 安装冲突 DLL（只读检测；修复由 AutoFix L1 改名备份，垫片路线属正常故此处只警告）
    $pcapVerdict = Get-PcapDllVerdict (Get-PcapDllInfo)
    $script:Facts.PcapConflictVerdict = $pcapVerdict.Verdict
    if ($pcapVerdict.Verdict -eq "Conflict") {
        Add-Check "winpcap-conflict" "软件" "WinPcap 安装冲突" "Warn" "冲突 DLL $($pcapVerdict.Conflicts.Count) 个：$($pcapVerdict.Evidence)" `
            ((Get-PcapConflictAdvice) + "（垫片路线用 Npcap 时此项属正常，可忽略。）") "packet.dll/wpcap.dll 文件版本"
    } elseif ($pcapVerdict.Verdict -eq "Unknown") {
        Add-Check "winpcap-conflict" "软件" "WinPcap 安装冲突" "Unknown" $pcapVerdict.Evidence `
            "DLL 存在但版本读不到，无法确认是否 Npcap 冒充；装 WinPcap 若提示已装更新版本，手动改名 SysWOW64\packet.dll 为 packet.dll.old 后重装。" "packet.dll/wpcap.dll 文件版本"
    } else {
        Add-Check "winpcap-conflict" "软件" "WinPcap 安装冲突" "Pass" $pcapVerdict.Evidence `
            "无 Npcap 冒充的冲突 DLL，WinPcap 4.1.3 可正常安装。" "packet.dll/wpcap.dll 文件版本"
    }
    # Python 环境（VirtualBox Python 绑定报错提示，只警告不降档）
    $pyEnv = Get-PythonEnvInfo
    $script:Facts.PythonPresent = $pyEnv.PythonPresent; $script:Facts.Pywin32Present = $pyEnv.Pywin32Present
    if ((Get-PythonEnvVerdict $pyEnv.PythonPresent $pyEnv.Pywin32Present) -eq "Warn") {
        Add-Check "python-env" "软件" "Python 环境（VirtualBox 绑定）" "Warn" `
            "已装 Python（$($pyEnv.PythonDirs -join '; ')）但未发现 pywin32，手动装 VirtualBox 可能报 Python Core/win32api 错误" `
            (Get-PythonEnvAdvice) "注册表 PythonCore+site-packages"
    } else {
        Add-Check "python-env" "软件" "Python 环境（VirtualBox 绑定）" "Pass" `
            "Python=$($pyEnv.PythonPresent) pywin32=$($pyEnv.Pywin32Present)" `
            "VirtualBox 安装不会因 Python 绑定报错。" "注册表 PythonCore+site-packages"
    }

    $wsEntry = Find-AppEntry $entries "Wireshark"
    if ($wsEntry) {
        Add-Check "wireshark" "软件" "Wireshark" "Pass" `
            "$($wsEntry.Name) $($wsEntry.Version)，路径 $($wsEntry.InstallLocation)" `
            "已装，抓包可用。装 Wireshark 时 Npcap 选项会影响 WinPcap，见上一项。" "注册表卸载项"
    } else {
        Add-Check "wireshark" "软件" "Wireshark" "Warn" "卸载项里没找到 Wireshark" `
            "不挡设备启动，但实验抓包没工具。需要时再装，留意 Npcap 兼容模式选项。" "注册表卸载项"
    }

    # --- 共存软件
    $coexist = @()
    $vmwareEntry = Find-AppEntry $entries "VMware"
    if ($vmwareEntry) { $coexist += "VMware（$($vmwareEntry.Name) $($vmwareEntry.Version)）" }
    $dockerEntry = Find-AppEntry $entries "Docker"
    if ($dockerEntry) { $coexist += "Docker（$($dockerEntry.Name) $($dockerEntry.Version)）" }
    $lxss = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss"
    if (Test-Path $lxss) {
        $distros = @(Get-ChildItem $lxss -ErrorAction SilentlyContinue).Count
        if ($distros -gt 0) { $coexist += "WSL 发行版注册数 $distros" }
    }
    foreach ($pn in @("vmware-vmx","vmmem","Docker Desktop","com.docker.backend")) {
        if (Get-Process -Name $pn -ErrorAction SilentlyContinue) { $coexist += "进程 $pn 正在运行" }
    }
    if ($coexist.Count -gt 0) {
        Add-Check "coexist" "软件" "共存虚拟化软件" "Warn" ($coexist -join "；") `
            "共存本身不判死刑，但 WSL2/Docker 依赖 hypervisor，与 VirtualBox 5.2 路线互斥（关 VBS 后它们暂时不能用）；VMware 与 VirtualBox 同时跑虚拟机也容易抢 VT-x。测 eNSP 时先关掉其他虚拟机。" `
            "卸载项+注册表 Lxss+进程（未执行 wsl 命令，避免拉起发行版）"
    } else {
        Add-Check "coexist" "软件" "共存虚拟化软件" "Pass" "未发现 VMware/Docker/WSL 线索" `
            "少一层冲突。以后装 WSL2/Docker 后 eNSP 突然错误40，先复检 VBS 项。" "卸载项+注册表+进程"
    }
}

# ---------------------------------------------------------------- 检测：网卡/端口/进程
function Test-HostOnlyAdapter {
    try {
        # -IncludeHidden：#2 网卡在 v1 曾被漏检（真机实锤），隐藏/断开的也要列出来
        $adapters = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {
            $_.Name -like "VirtualBox Host-Only*" -or $_.InterfaceDescription -match "VirtualBox Host-Only"
        })
    } catch {
        Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Unknown" `
            "Get-NetAdapter -IncludeHidden 读取失败：$($_.Exception.Message)" `
            "Win+R 输入 ncpa.cpl 手工找 VirtualBox Host-Only 网卡，核对名字是否为无后缀的「VirtualBox Host-Only Ethernet Adapter」、是否启用、IPv4 是否 192.168.56.1/24。" "Get-NetAdapter -IncludeHidden"
        $script:Facts.HostOnlyCount = 0
        return
    }
    $script:Facts.HostOnlyCount = $adapters.Count
    $script:Facts.HostOnlyNames = @($adapters | ForEach-Object { $_.Name })
    $script:Facts.HostOnlyDescriptions = @($adapters | ForEach-Object { $_.InterfaceDescription })
    if ($adapters.Count -eq 0) {
        Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Block" `
            "没找到 VirtualBox Host-Only 网卡（含隐藏网卡）" `
            "eNSP 设备网络靠它，缺失必然启动失败。跑修复包 v5 的 04 脚本处理（描述带 # 后缀时选 A 改 *_Base 绑定名快速验证或 B 清幽灵实例根治，改连接名无效），或 VirtualBox>管理>主机网络管理器新建，名字必须是无后缀的「VirtualBox Host-Only Ethernet Adapter」、IPv4 192.168.56.1/24；新建失败多半是驱动被 VBS/杀毒拦，先处理那两项。" "Get-NetAdapter -IncludeHidden"
        return
    }
    $details = @()
    $hasGood = $false; $anyDisabled = $false
    foreach ($a in $adapters) {
        $ips = @()
        try {
            $ips = @(Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction Stop |
                ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" })
        } catch { $ips = @("IP读取失败") }
        $details += "Name=「$($a.Name)」 InterfaceDescription=「$($a.InterfaceDescription)」 状态=$($a.Status) IP=[$($ips -join ',')]"
        if ($a.Name -eq $script:ExactHostOnlyName -and $a.InterfaceDescription -eq $script:ExactHostOnlyName -and $a.Status -ne "Up") { $anyDisabled = $true }
        if ($a.Name -eq $script:ExactHostOnlyName -and $a.InterfaceDescription -eq $script:ExactHostOnlyName -and $a.Status -eq "Up" -and ($ips -contains "192.168.56.1/24")) { $hasGood = $true }
    }
    $ev = $details -join "；"
    $nameVerdict = Get-HostOnlyNameVerdict @($adapters | ForEach-Object { $_.Name })
    $adapterVerdict = Get-HostOnlyAdapterVerdict $adapters
    $script:Facts.HostOnlyNameVerdict = $adapterVerdict.Verdict
    # v6.1：后缀名但 *_Base 绑定名已全部适配成该后缀名且 IP 正确 = 通过，不判阻断
    $bindingNames = @()
    if ($script:Facts.EnspDir) {
        foreach ($f in @(Get-ChildItem -Path (Join-Path $script:Facts.EnspDir "vboxserver") -Recurse -Filter "*.vbox" -ErrorAction SilentlyContinue)) {
            try {
                foreach ($mm in [regex]::Matches([IO.File]::ReadAllText($f.FullName), 'HostOnlyInterface name="([^"]*)"')) { $bindingNames += $mm.Groups[1].Value }
            } catch { }
        }
    }
    $suffixDesc = @($adapters | ForEach-Object { $_.InterfaceDescription } | Where-Object { $_ -match "#\d+$" } | Select-Object -First 1)[0]
    $suffixIpOk = @($details | Where-Object { $_ -match "192\.168\.56\.1/24" }).Count -gt 0
    if ($suffixDesc -and (Test-SuffixAdapted $suffixDesc $bindingNames $suffixIpOk)) {
        Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Pass" $ev `
            "网卡描述带后缀「$suffixDesc」（幽灵实例占名），但 *_Base 绑定名已全部适配成该名且 IP 192.168.56.1/24，不影响启动；可选 B 清幽灵根治，非必须。" "Get-NetAdapter -IncludeHidden+Get-NetIPAddress+.vbox 绑定名"
    } elseif ($adapterVerdict.Verdict -in @("DescriptionSuffix", "SuffixOnly", "NameMismatch")) {
        if ($adapterVerdict.Verdict -eq "DescriptionSuffix") {
            $badDesc = $adapterVerdict.BadDescriptions[0]
            Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Block" $ev `
                "InterfaceDescription 是「$badDesc」带 # 后缀。VirtualBox list hostonlyifs 认的是驱动实例名/描述，不是 Windows 连接名：哪怕 Name 已改成无后缀名，描述后缀还在，eNSP 硬编码引用的无后缀名就对不上，AR 仍报错误40（v4 真机实锤，VBoxManage.log 报 is not a Host-Only Adapter interface）。改连接名无效。关掉 eNSP/VirtualBox 后跑修复包 v5 的 04 脚本选分支：两条分支（跑修复包 v5 的 04 脚本选）：A（默认推荐先快速验证，可逆）改各 *_Base 的 .vbox 绑定名为实际后缀名并设回 192.168.56.1/24，先备份、05 脚本一键还原，若 eNSP 重写 .vbox 则无效转 B；B（根治）pnputil 清断开的 VirtualBox Host-Only 幽灵实例（逐个 YES 确认，绝不删 Up 的真实网卡/VMware/WLAN）后 remove+create 期望新名无后缀。v5 真机实锤：remove #2 后 create 仍叫 #2、IP 变 192.168.103.1，反复删建没用。不要动真实网卡。" "Get-NetAdapter -IncludeHidden+Get-NetIPAddress"
        } else {
            $bad = $adapterVerdict.BadNames[0]
            Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Block" $ev `
                "按 InterfaceDescription 定位到的 VirtualBox Host-Only 网卡，Windows 实际 Name 是「$bad」，与 eNSP 硬编码引用的无后缀名「VirtualBox Host-Only Ethernet Adapter」不一致，IP 对了也起不来。判定以 VBoxManage list hostonlyifs 的 Name（驱动实例名/描述）为准，改连接名只是辅助、去不掉描述后缀；跑修复包 v5 的 04 脚本选分支：两条分支（跑修复包 v5 的 04 脚本选）：A（默认推荐先快速验证，可逆）改各 *_Base 的 .vbox 绑定名为实际后缀名并设回 192.168.56.1/24，先备份、05 脚本一键还原，若 eNSP 重写 .vbox 则无效转 B；B（根治）pnputil 清断开的 VirtualBox Host-Only 幽灵实例（逐个 YES 确认，绝不删 Up 的真实网卡/VMware/WLAN）后 remove+create 期望新名无后缀。v5 真机实锤：remove #2 后 create 仍叫 #2、IP 变 192.168.103.1，反复删建没用。不要动真实网卡。" "Get-NetAdapter -IncludeHidden+Get-NetIPAddress"
        }
    } elseif ($hasGood -and ($nameVerdict.SuffixNames.Count -gt 0 -or $adapterVerdict.BadDescriptions.Count -gt 0)) {
        Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Warn" $ev `
            "无后缀名网卡可用，但另有名字或描述带 # 后缀的 Host-Only 网卡，容易混淆。先截图记录，确认 eNSP 引用无后缀那块；多余的不要乱删，确属幽灵网卡再按 README 处理。" "Get-NetAdapter -IncludeHidden+Get-NetIPAddress"
    } elseif ($hasGood) {
        Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Pass" $ev `
            "Name 与 InterfaceDescription 都是无后缀「VirtualBox Host-Only Ethernet Adapter」、启用、192.168.56.1/24，符合 eNSP 硬编码引用。" "Get-NetAdapter -IncludeHidden+Get-NetIPAddress"
    } elseif ($anyDisabled) {
        Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Warn" $ev `
            "无后缀名网卡存在但未启用（禁用/断开）。ncpa.cpl 里右键启用，并确认 IPv4 是 192.168.56.1/24、网关 DNS 留空。" "Get-NetAdapter -IncludeHidden+Get-NetIPAddress"
    } else {
        Add-Check "hostonly" "网络" "VirtualBox Host-Only 网卡" "Warn" $ev `
            "无后缀名网卡在，但 IPv4 不是期望的 192.168.56.1/24。跑 04 脚本或手动改回该地址/24，网关 DNS 留空，再测设备启动。" "Get-NetAdapter -IncludeHidden+Get-NetIPAddress"
    }
}

function Test-PortsAndProcesses {
    $ports = @(65510, 65511, 65514)
    $occupied = @(); $unknownPorts = $false
    foreach ($port in $ports) {
        try {
            $tcp = @(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
            foreach ($c in $tcp) {
                $proc = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
                $occupied += "TCP $port 被 $(if ($proc) { $proc.ProcessName } else { 'PID ' + $c.OwningProcess }) 占用"
            }
        } catch { $unknownPorts = $true }
        try {
            $udp = @(Get-NetUDPEndpoint -LocalPort $port -ErrorAction SilentlyContinue)
            foreach ($u in $udp) {
                $proc = Get-Process -Id $u.OwningProcess -ErrorAction SilentlyContinue
                $occupied += "UDP $port 被 $(if ($proc) { $proc.ProcessName } else { 'PID ' + $u.OwningProcess }) 占用"
            }
        } catch { $unknownPorts = $true }
    }
    if ($occupied.Count -eq 0 -and -not $unknownPorts) {
        Add-Check "ports" "网络" "eNSP 固定端口 65510/65511/65514" "Pass" `
            "三个端口当前无监听占用" "eNSP 运行时它们被 eNSP 自己占用是正常的；关掉 eNSP 后仍被占才算残留。" "Get-NetTCPConnection/Get-NetUDPEndpoint"
    } elseif ($occupied.Count -eq 0) {
        Add-Check "ports" "网络" "eNSP 固定端口 65510/65511/65514" "Unknown" `
            "端口查询部分失败，没查到占用但不能当通过" `
            "管理员 PowerShell 执行 netstat -ano | findstr 6551 手工确认。" "Get-NetTCPConnection/Get-NetUDPEndpoint"
    } else {
        $byEnsp = @($occupied | Where-Object { $_ -match "eNSP|VBox" }).Count
        $st = if ($byEnsp -eq $occupied.Count) { "Warn" } else { "Block" }
        Add-Check "ports" "网络" "eNSP 固定端口 65510/65511/65514" $st `
            ($occupied -join "；") `
            "若 eNSP 正在运行，这是正常占用；若 eNSP 已关闭仍被占，是残留进程或别的软件抢端口。先正常退出 eNSP/重启电脑，别直接杀不认识的进程。" `
            "Get-NetTCPConnection/Get-NetUDPEndpoint"
    }

    $names = @("eNSP_Client","eNSP_VBoxServer","VBoxHeadless","VBoxSVC","VirtualBox")
    $running = @()
    foreach ($n in $names) {
        foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) {
            $running += "$n(PID $($p.Id))"
        }
    }
    $script:Facts.RunningEnspProcs = $running
    $procVerdict = Get-ProcessVerdict @($names | Where-Object { $n = $_; @($running | Where-Object { $_ -like "$n(*" }).Count -gt 0 })
    if ($procVerdict -eq "InUse") {
        Add-Check "residual-procs" "进程" "eNSP/VirtualBox 进程" "Pass" `
            ($running -join "；") `
            "eNSP 使用中，属正常占用，不要结束这些进程。做修复前先保存拓扑、正常关闭 eNSP 再重跑。" "Get-Process"
    } elseif ($procVerdict -eq "Clean") {
        $onlySvc = (@($running | Where-Object { $_ -notmatch "^VBoxSVC\(" }).Count -eq 0)
        if ($running.Count -eq 0) {
            Add-Check "residual-procs" "进程" "eNSP/VirtualBox 残留进程" "Pass" `
                "未发现 eNSP/VBoxHeadless 等进程" "干净状态，适合启动测试。" "Get-Process"
        } elseif ($onlySvc) {
            Add-Check "residual-procs" "进程" "eNSP/VirtualBox 残留进程" "Pass" `
                (($running -join "；") + "，VirtualBox 正常后台服务") "关 eNSP/VirtualBox 后常驻属正常，无害、会自动重启，不用结束。适合启动测试。" "Get-Process"
        } else {
            Add-Check "residual-procs" "进程" "eNSP/VirtualBox 残留进程" "Pass" `
                ($running -join "；") "无残留孤儿进程（VBoxSVC 为正常后台服务）。适合启动测试。" "Get-Process"
        }
    } else {
        $hasHeadless = @($running | Where-Object { $_ -match "VBoxHeadless" }).Count -gt 0
        $hasClient = @($running | Where-Object { $_ -match "eNSP_Client" }).Count -gt 0
        if ($hasHeadless -and -not $hasClient) {
            Add-Check "residual-procs" "进程" "eNSP/VirtualBox 残留进程" "Warn" `
                ($running -join "；") `
                "有 VBoxHeadless 但没 eNSP 界面，像上次设备没退干净的残留，会占端口和虚拟机锁。优先重启电脑；急用时确认拓扑已保存后再结束残留进程。" "Get-Process"
        } else {
            Add-Check "residual-procs" "进程" "eNSP/VirtualBox 残留进程" "Warn" `
                ($running -join "；") `
                "eNSP/VirtualBox 正在运行。若这是你刚打开的，属正常；做启动测试前先保存拓扑、正常退出再重开，避免旧会话干扰判断。" "Get-Process"
        }
    }
}

# ---------------------------------------------------------------- 检测：日志
function Test-Logs {
    param([string]$ExtraLogPath)
    $roots = @()
    if ($ExtraLogPath) { $roots += $ExtraLogPath }
    if ($env:LOCALAPPDATA) { $roots += (Join-Path $env:LOCALAPPDATA "eNSP") }
    if ($script:Facts.EnspDir) {
        $roots += (Join-Path $script:Facts.EnspDir "vboxserver")
        $roots += (Join-Path $script:Facts.EnspDir "VBoxServer")
        $roots += $script:Facts.EnspDir
    }
    if ($env:USERPROFILE) { $roots += (Join-Path $env:USERPROFILE "VirtualBox VMs") }
    if ($env:ProgramData) { $roots += (Join-Path $env:ProgramData "eNSP") }
    $roots = @($roots | Select-Object -Unique | Where-Object { $_ -and (Test-Path -LiteralPath $_) })

    $logFiles = @()
    foreach ($root in $roots) {
        try {
            if ((Get-Item -LiteralPath $root).PSIsContainer) {
                $logFiles += @(Get-ChildItem -LiteralPath $root -Recurse -Depth 6 -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -in @("VBox.log","VBoxHardening.log") })
            } else {
                $logFiles += @(Get-Item -LiteralPath $root -ErrorAction SilentlyContinue)
            }
        } catch { }
    }
    $logFiles = @($logFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 6)
    $script:Facts.LogRootsSearched = $roots
    $script:Facts.LogFiles = @($logFiles | ForEach-Object { $_.FullName })

    if ($logFiles.Count -eq 0) {
        Add-Check "logs" "日志" "最近 VBox 日志" "Unknown" `
            "候选路径下没找到 VBox.log/VBoxHardening.log。已找：$(if ($roots.Count) { $roots -join '；' } else { '无可用候选路径（eNSP 目录未知）' })" `
            "没日志就不能定根因，不要猜。打开 eNSP 拖一台 AR 启动一次（报40也行），关掉后立刻重跑本脚本；或用 -LogPath 指定日志文件/目录。日志常见位置 %LOCALAPPDATA%\eNSP\VBoxServer\devices\<GUID>\AR_Clone_*\Logs\" `
            "候选路径递归查找（深度6，只读）"
        return
    }

    $allText = ""
    $fileDesc = @()
    foreach ($f in $logFiles) {
        $fileDesc += "$($f.FullName)（$($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))，$([math]::Round($f.Length/1KB))KB）"
        try {
            $tail = Get-Content -LiteralPath $f.FullName -Tail 3000 -ErrorAction Stop
            $allText += "`n" + ($tail -join "`n")
        } catch {
            $fileDesc += "读取失败：$($_.Exception.Message)"
        }
    }

    $sigs = Get-LogSignatures $allText
    foreach ($s in $sigs) { $null = $script:Signatures.Add($s) }

    if ($sigs.Count -eq 0) {
        Add-Check "logs" "日志" "最近 VBox 日志" "Unknown" `
            "找到日志但尾部3000行没命中已知签名：$($fileDesc -join '；')" `
            "根因不在已知五类里，或日志太旧。确认日志时间是最近一次启动失败的时间；把 HTML 报告和日志尾部一起发给排查的人，不要只发错误40截图。" `
            "日志尾部签名匹配"
    } else {
        $titles = @($sigs | ForEach-Object { $_.Title }) -join "；"
        Add-Check "logs" "日志" "最近 VBox 日志" "Block" `
            "命中签名：$titles。日志：$($fileDesc -join '；')" `
            "按报告「日志签名」一节逐类处理，先处理阻断类。修完一类就重启 eNSP 启动 AR 复测，并重跑本脚本看签名是否消失，不要一次全改。" `
            "日志尾部签名匹配"
    }
}

# ---------------------------------------------------------------- 检测：蓝屏历史
function Test-BsodHistory {
    $bsod = Get-BsodHistory 30
    $script:Facts.BsodCount30d = $bsod.Count
    $script:Facts.BsodLatestTime = if ($bsod.LatestTime) { ([datetime]$bsod.LatestTime).ToString("yyyy-MM-dd HH:mm") } else { "" }
    $script:Facts.BsodLatestCode = [string]$bsod.LatestCode
    $verdict = Get-BsodVerdict $bsod.ReadOk $bsod.Count
    if ($verdict -eq "Pass") {
        Add-Check "bsod-history" "系统" "蓝屏历史（近30天）" "Pass" (Format-BsodEvidence $bsod) `
            "近 30 天无蓝屏记录。原版路线老驱动仍有偶发蓝屏风险，不用 AR 时关设备、勤保存。" `
            "System 日志 WER-SystemErrorReporting 1001（只读）"
    } elseif ($verdict -eq "Warn") {
        Add-Check "bsod-history" "系统" "蓝屏历史（近30天）" "Warn" (Format-BsodEvidence $bsod) `
            (Get-BsodAdvice "") "System 日志 WER-SystemErrorReporting 1001（只读）"
    } else {
        Add-Check "bsod-history" "系统" "蓝屏历史（近30天）" "Unknown" (Format-BsodEvidence $bsod) `
            "可靠性监视器（Win+R 输入 perfmon /rel）手工看最近 30 天有没有蓝屏（Windows 故障）记录，不要当无蓝屏。" `
            "System 日志 WER-SystemErrorReporting 1001（只读）"
    }
}

# ---------------------------------------------------------------- 结论与修复计划
function Get-Verdict {
    $blocks = @($script:Checks | Where-Object { $_.Status -eq "Block" })
    $warns  = @($script:Checks | Where-Object { $_.Status -eq "Warn" })
    $unknowns = @($script:Checks | Where-Object { $_.Status -eq "Unknown" })
    $sigCodes = @($script:Signatures | ForEach-Object { $_.Code })
    $build = [int]$script:Facts.Build
    $vbox = $script:Facts.VBoxVersion
    $isVbox52 = ($vbox -and $vbox.Major -eq 5 -and $vbox.Minor -eq 2)

    $hardOriginal = $false
    $reason = ""
    if (($sigCodes -contains "SizeOfImage-5607") -and $build -ne 26100) {
        $hardOriginal = $true
        $reason = "日志已实锤 -5607 SizeOfImage，且当前 build 不是能靠 KB5053656 修的 26100，旧 VirtualBox 与新系统 DLL 对不上。"
    } elseif ($blocks.Count -ge 4 -and $build -ge 26200) {
        $hardOriginal = $true
        $reason = "新 build 上阻断项多达 $($blocks.Count) 项叠加，原版路线要同时动系统安全、驱动和网卡，代价和风险都高。"
    }

    if ($hardOriginal) {
        return [PSCustomObject]@{
            Tier = 3; Title = "原版路线大概率走不通，建议垫片或 NetLab"
            Reason = $reason + " 仍可按计划先做一次低成本验证（关 VBS 后启动 AR），但不要把希望押在反复重装和旧补丁上。"
            BlockCount = $blocks.Count; WarnCount = $warns.Count; UnknownCount = $unknowns.Count
        }
    }
    $tierWarns = @($warns | Where-Object { $_.Id -ne "bsod-history" })
    $bsodWarn = @($warns | Where-Object { $_.Id -eq "bsod-history" }).Count -gt 0
    if ($blocks.Count -eq 0 -and $tierWarns.Count -eq 0 -and $unknowns.Count -le 2) {
        return [PSCustomObject]@{
            Tier = 1; Title = "可直接用（静态检测未发现阻断）"
            Reason = "没有阻断" + $(if ($bsodWarn) { "；蓝屏历史为警告项（不计阻断、不影响档位，见逐项办法）" } else { "和警告" }) + "。注意：本程序不启动虚拟机，这不等于已实测 AR 能起；请打开 eNSP 启动一台 AR2220 进入命令行做最后确认。未知项 $($unknowns.Count) 项不算通过，见报告。"
            BlockCount = 0; WarnCount = $warns.Count; UnknownCount = $unknowns.Count
        }
    }
    return [PSCustomObject]@{
        Tier = 2; Title = "可修复后用（先按计划逐项处理）"
        Reason = "阻断 $($blocks.Count) 项、警告 $($warns.Count) 项、未知 $($unknowns.Count) 项。按修复计划顺序做，每修一类就启动 AR 复测并重跑本脚本；未知项先补测，不要当通过。"
        BlockCount = $blocks.Count; WarnCount = $warns.Count; UnknownCount = $unknowns.Count
    }
}

function Build-RepairPlan {
    param($Verdict)
    $checkStatus = @{}
    foreach ($c in $script:Checks) { $checkStatus[$c.Id] = $c.Status }
    $sigCodes = @($script:Signatures | ForEach-Object { $_.Code })

    Add-PlanStep "操作前备份（任何修复前先做）" "所有路线通用" @(
        "创建系统还原点：搜索「创建还原点」> 配置>启用保护>创建",
        "记录现状：msinfo32 截图、bcdedit /enum {current} 输出、本报告 HTML",
        "备份 eNSP 拓扑/配置目录和实验文件到非系统盘",
        "导出注册表：reg export HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard %USERPROFILE%\Desktop\DeviceGuard-backup.reg"
    ) "低。还原点占磁盘空间。" "否" "系统还原可整体回退；注册表用 reg import 备份文件恢复。"

    if ($script:Facts.KbVerdict -eq "Applicable") {
        Add-PlanStep "装 KB5053656 或更新到 26100.3624+" "24H2/26100 低于 3624" @(
            "优先：设置>Windows Update>检查更新，装到 build 26100.3624 及以上",
            "或 Microsoft Update Catalog 搜 KB5053656，按 x64 下载安装",
            "重启后 winver 确认 build，再启动 AR 验证"
        ) "低，官方累计更新。" "是" "一般不回滚；出问题用系统还原/更新卸载。"
    }

    if ($checkStatus["vbs"] -eq "Block" -or $checkStatus["hvci"] -eq "Warn" -or ($sigCodes -contains "HyperV-RawMode")) {
        Add-PlanStep "关内存完整性 + 关 VBS/Hyper-V 后验证" "VBS 正在运行或日志命中 Hyper-V 占用" @(
            "1) Windows 安全中心>设备安全性>内核隔离详细信息>关闭「内存完整性」",
            "2) 管理员 PowerShell：bcdedit /set hypervisorlaunchtype off",
            "3) 管理员 PowerShell：reg add `"HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard`" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 0 /f",
            "4) 整机重启（不是重启 eNSP）",
            "5) msinfo32 确认「基于虚拟化的安全性：未启用」，再启动 AR2220 验证；重跑本脚本留档"
        ) "中：系统安全防护降低；WSL2/Docker/沙盒/Hyper-V 虚拟机暂时不能用；公司策略可能把 VBS 重新打开。" "是（整机）" `
            "bcdedit /set hypervisorlaunchtype auto；reg add 同上路径 /d 1 /f；安全中心重新打开内存完整性；重启。恢复后 eNSP 5.2 会再次被挡，二者按需切换。"
    }

    if ($checkStatus["hostonly"] -in @("Block","Warn")) {
        Add-PlanStep "修复 Host-Only 网卡（删除重建 hostonlyif，改连接名无效）" "网卡缺失/禁用/IP 不对/VBoxManage 名或 InterfaceDescription 带 # 后缀" @(
            "先看描述：eNSP 硬编码引用无后缀「VirtualBox Host-Only Ethernet Adapter」；VirtualBox list hostonlyifs 认驱动实例名/InterfaceDescription，只有「...Adapter #2」时 IP 对了也报错误40（查 VBoxManage.log 的 is not a Host-Only Adapter interface）。改 Windows 连接名去不掉描述后缀（v4 真机实锤：Name 无后缀、描述仍 #2，AR 仍 40）",
            "首选跑修复包 v4 的 04-修复HostOnly网卡.bat（管理员运行；先关 eNSP/VirtualBox，输入 YES 后 hostonlyif remove 实际后缀名再 create，读回新名；新名无后缀则设 192.168.56.1/24 并验证，Windows 连接名不一致时顺手辅助改名）",
            '手动等价命令（管理员 PowerShell，先关 eNSP/VirtualBox）：& "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe" hostonlyif remove "VirtualBox Host-Only Ethernet Adapter #2"; & "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe" hostonlyif create; 再 list hostonlyifs 读回新名，无后缀才 hostonlyif ipconfig "VirtualBox Host-Only Ethernet Adapter" --ip 192.168.56.1 --netmask 255.255.255.0（只删这一块 VirtualBox 虚拟网卡）',
            "重建后新名仍带 # 后缀（#3 等）=幽灵设备实例占名：停下不要反复删建；设备管理器>查看>显示隐藏的设备>网络适配器，删灰色的 VirtualBox Host-Only 实例（只删这一类、不勾删除驱动），ncpa.cpl 核对无残留，整机重启后再跑 04 重建；不要动 WLAN/以太网/VMware 网卡",
            "禁用则 ncpa.cpl 右键启用；IPv4 设 192.168.56.1，掩码 255.255.255.0，网关/DNS 留空；缺失则跑 04 创建（创建后名字带后缀同样按幽灵实例处理）"
        ) "低到中：删错真实网卡会断网，务必核对名字；重建期间虚拟机网络短暂不可用。" "一般否，幽灵实例清理后需重启" `
            "在主机网络管理器重新创建 Host-Only 网卡并设回 192.168.56.1/24。"
    }

    Add-PlanStep "防火墙放行 eNSP（不要长期关防火墙/UAC）" "设备起不来且怀疑拦截，或装好后首次验证" @(
        "Windows Defender 防火墙>允许应用通过防火墙>添加 eNSP_Client.exe 和 eNSP_VBoxServer.exe（在 eNSP 安装目录及 vboxserver 子目录）",
        "专用和公用网络都勾选",
        "火绒等第三方防护把 eNSP 与 VirtualBox 目录加入信任区，并看拦截记录"
    ) "低：只放行两个程序。长期关闭整个防火墙/UAC 风险高，不建议。" "否" `
        "在防火墙允许列表移除这两项；第三方防护移除信任区条目。"

    if ($checkStatus["residual-procs"] -eq "Warn" -or $checkStatus["ports"] -in @("Warn","Block")) {
        Add-PlanStep "清理残留进程/端口占用" "eNSP 已关但端口仍占或有残留 VBoxHeadless" @(
            "先保存拓扑，正常退出 eNSP 和 VirtualBox",
            "优先整机重启一次，最干净",
            "急用且确认是残留时，任务管理器结束 VBoxHeadless/eNSP_VBoxServer（先确认没有正在跑的实验；VBoxSVC 是 VirtualBox 正常后台服务，不要结束）"
        ) "低到中：强杀进程可能丢未保存拓扑。" "重启最稳" "无回滚需要；重新打开 eNSP 即可。"
    }

    if (($sigCodes -contains "DriverCert-5657") -or $checkStatus["vboxsup"] -eq "Block") {
        Add-PlanStep "处理驱动版本混杂（-5657）" "VBoxSup 驱动与已装 VirtualBox 大版本不一致" @(
            "先建还原点，记录驱动文件版本和已装 VirtualBox 版本",
            "卸载 VirtualBox，重启，确认只装一个版本：原版路线 5.2.44 / 垫片路线 7.2.x",
            "最后手段（高风险）：管理员命令行 sc stop VBoxSup 后 sc delete VBoxSup，再重装对应版本 VirtualBox；不懂就不要做这步"
        ) "中高：删驱动服务会影响全部 VirtualBox 虚拟机。" "是" "重装对应版本 VirtualBox 恢复驱动；或系统还原。"
    }

    if (($sigCodes -contains "SizeOfImage-5607") -and $script:Facts.Build -ne 26100) {
        Add-PlanStep "新 build 的 -5607：别装旧补丁" "26340/26H2 等新 build 命中 SizeOfImage" @(
            "不要装 KB5053656（不适用当前 build）",
            "Windows Update 到最新累计更新后复测一次",
            "仍失败：选下面垫片路线或 NetLab；系统更新回退只在回退窗口内、备份后考虑"
        ) "更新低；回退系统中高（丢安全补丁）。" "是" "更新一般不回滚；回退在 设置>系统>恢复。"
    }

    Add-PlanStep "可选路线：VirtualBox 7.2.x + eNSP 垫片（第三方）" "原版 5.2 路线走不通、又必须用原版 eNSP 界面时" @(
        "先完整备份 eNSP 安装目录、注册表相关项和拓扑文件",
        "只装官方 VirtualBox 7.2.x（卸载 5.2，不要混装）",
        "垫片只从其开源仓库获取，核对发布说明和校验值；它会改注册表版本伪装、放垫片 DLL、给 AR 插件打可逆补丁",
        "装完先跑其只读环境检查，再启动单台 AR 验证（Hyper-V 开着时启动可能要 3-5 分钟，别误判卡死）",
        "记录卸载/还原方法再动手"
    ) "中：第三方二进制补丁，非华为/Oracle 官方；可能被杀毒拦截，后续 eNSP/VirtualBox 更新可能失效。" "可能" `
        "用垫片卸载脚本还原，恢复备份的 eNSP 目录，必要时重装 5.2.44 或系统还原。"

    Add-PlanStep "可选路线：NetLab Studio" "不想再被旧 VirtualBox/VBS 绑住时" @(
        "用 NetLab 在新 Windows 上配合新版 VirtualBox/Npcap/Wireshark 做实验",
        "启动失败给明确中文原因，不只报错误码",
        "与原版 eNSP 的命令输入输出逐项对照验证后再迁移实验"
    ) "低：独立实现，不改原版 eNSP；成熟度以真机验证为准。" "否" "卸载 NetLab 不影响原版 eNSP。"
}

# ---------------------------------------------------------------- 报告
function ConvertTo-HtmlText {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

function Write-Reports {
    param($Verdict, [string]$OutDir)
    if (-not (Test-Path -LiteralPath $OutDir)) {
        $null = New-Item -ItemType Directory -Path $OutDir -Force
    }
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $base = Join-Path $OutDir "eNSP-Doctor-$stamp"

    $report = [PSCustomObject]@{
        Tool = "eNSP-Doctor"; Version = $script:Version
        GeneratedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        ReadOnly = $true
        Note = "默认只读检测，未改系统、未启动虚拟机；未知不等于通过；结论需以启动 AR 实测为准。"
        Verdict = $Verdict
        Facts = [PSCustomObject]$script:Facts
        Checks = @($script:Checks)
        LogSignatures = @($script:Signatures)
        RepairPlan = @($script:Plan)
    }
    $jsonPath = "$base.json"
    $report | ConvertTo-Json -Depth 8 | Out-File -LiteralPath $jsonPath -Encoding utf8

    $statusColor = @{ Pass = "#1a7f37"; Warn = "#b58900"; Block = "#cf222e"; Unknown = "#6e7781" }
    $rows = ""
    foreach ($c in $script:Checks) {
        $rows += "<tr><td>$(ConvertTo-HtmlText $c.Category)</td><td>$(ConvertTo-HtmlText $c.Name)</td>" +
            "<td style='color:$($statusColor[$c.Status]);font-weight:bold'>$(ConvertTo-HtmlText $c.StatusText)</td>" +
            "<td>$(ConvertTo-HtmlText $c.Evidence)</td><td>$(ConvertTo-HtmlText $c.Advice)</td>" +
            "<td>$(ConvertTo-HtmlText $c.Source)</td></tr>`n"
    }
    $sigHtml = ""
    if ($script:Signatures.Count -eq 0) {
        $sigHtml = "<p>未命中已知日志签名（可能没找到日志、日志太旧，或根因不在已知五类）。这不等于没问题。</p>"
    } else {
        foreach ($s in $script:Signatures) {
            $sigHtml += "<h3>$(ConvertTo-HtmlText $s.Title)</h3>" +
                "<p><b>证据行：</b><code>$(ConvertTo-HtmlText $s.EvidenceLine)</code></p>" +
                "<p><b>根因：</b>$(ConvertTo-HtmlText $s.Cause)</p>" +
                "<p><b>解决：</b>$(ConvertTo-HtmlText $s.Fix)</p>" +
                "<p><b>风险：</b>$(ConvertTo-HtmlText $s.Risk) <b>回滚：</b>$(ConvertTo-HtmlText $s.Rollback)</p>"
        }
    }
    $planHtml = ""
    foreach ($p in $script:Plan) {
        $cmds = ($p.Commands | ForEach-Object { "<li><code>$(ConvertTo-HtmlText $_)</code></li>" }) -join "`n"
        $planHtml += "<h3>第 $($p.Step) 步：$(ConvertTo-HtmlText $p.Title)</h3>" +
            "<p><b>适用：</b>$(ConvertTo-HtmlText $p.When)</p><ul>$cmds</ul>" +
            "<p><b>风险：</b>$(ConvertTo-HtmlText $p.Risk) <b>需重启：</b>$(ConvertTo-HtmlText $p.Restart) <b>回滚：</b>$(ConvertTo-HtmlText $p.Rollback)</p>"
    }

    $html = @"
<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>eNSP 环境检测报告 $stamp</title>
<style>
body{font-family:"Microsoft YaHei",sans-serif;margin:24px;color:#1f2328;line-height:1.6}
table{border-collapse:collapse;width:100%;font-size:14px}
th,td{border:1px solid #d0d7de;padding:8px;vertical-align:top;text-align:left}
th{background:#f6f8fa} code{background:#f6f8fa;padding:1px 4px;word-break:break-all}
.verdict{border:2px solid #0969da;border-radius:8px;padding:12px 16px;background:#ddf4ff}
.warnbox{border:1px solid #d4a72c;background:#fff8c5;border-radius:8px;padding:10px 14px}
</style></head><body>
<h1>eNSP 环境检测报告</h1>
<p>生成时间：$(ConvertTo-HtmlText $report.GeneratedAt)　工具版本：$($script:Version)　模式：只读检测（未改系统、未启动虚拟机）</p>
<div class="verdict"><h2>结论：$(ConvertTo-HtmlText $Verdict.Title)</h2>
<p>$(ConvertTo-HtmlText $Verdict.Reason)</p>
<p>阻断 $($Verdict.BlockCount) 项 · 警告 $($Verdict.WarnCount) 项 · 未知 $($Verdict.UnknownCount) 项（未知不等于通过）</p></div>
<div class="warnbox"><b>先看这条：</b>本报告是静态检测，没有真的启动 AR。修完任何一类，都要打开 eNSP 启动一台 AR2220 进入命令行验证，并重跑检测留档。修复计划只生成、不自动执行；动手前先做计划第 1 步备份。</div>
<h2>逐项检测</h2>
<table><tr><th>类别</th><th>项目</th><th>状态</th><th>证据</th><th>解决办法</th><th>来源</th></tr>
$rows</table>
<h2>日志签名</h2>
$sigHtml
<h2>修复计划（手动执行，每步可回滚）</h2>
$planHtml
<h2>真机验证清单</h2>
<ul>
<li>双击 Run-eNSP-Doctor.bat 能跑完，控制台有分级结论，reports 里有 HTML 和 JSON。</li>
<li>报告里的 Windows build、eNSP/VirtualBox 路径与本机实际一致。</li>
<li>管理员 PowerShell 重跑后，未知项是否减少（VBS/bcdedit/可选功能）。</li>
<li>启动 AR 失败后立刻重跑，能定位到最新 VBox.log/VBoxHardening.log 并给出签名或如实说未命中。</li>
<li>按计划修一类后启动 AR2220，能进命令行；重跑检测对应项变通过。</li>
<li>回滚命令能恢复 VBS/Hyper-V，WSL2/Docker 恢复可用。</li>
</ul>
</body></html>
"@
    $htmlPath = "$base.html"
    $html | Out-File -LiteralPath $htmlPath -Encoding utf8
    return [PSCustomObject]@{ Html = $htmlPath; Json = $jsonPath }
}

# ---------------------------------------------------------------- 主流程
Write-Host "==============================================" -ForegroundColor Cyan
Write-Host " eNSP 环境自动检测 v$($script:Version)（只读，不改系统）" -ForegroundColor Cyan
Write-Host "==============================================" -ForegroundColor Cyan

Test-WindowsSystem
Test-VirtualizationSecurity
Test-InstalledApps -UserEnspPath $EnspPath
Test-HostOnlyAdapter
Test-PortsAndProcesses
Test-Logs -ExtraLogPath $LogPath
Test-BsodHistory

$verdict = Get-Verdict
Build-RepairPlan $verdict

Write-Host ""
Write-Host "逐项结果：" -ForegroundColor Cyan
foreach ($c in $script:Checks) {
    $color = @{ Pass = "Green"; Warn = "Yellow"; Block = "Red"; Unknown = "Gray" }[$c.Status]
    Write-Host (" [{0}] {1} - {2}" -f $c.StatusText, $c.Category, $c.Name) -ForegroundColor $color
    if ($c.Evidence) { Write-Host "        证据：$($c.Evidence)" }
    if ($c.Status -ne "Pass" -and $c.Advice) { Write-Host "        办法：$($c.Advice)" }
}

if ($script:Signatures.Count -gt 0) {
    Write-Host ""
    Write-Host "日志签名命中：" -ForegroundColor Cyan
    foreach ($s in $script:Signatures) {
        Write-Host " - $($s.Title)" -ForegroundColor Red
        Write-Host "   证据：$($s.EvidenceLine)"
        Write-Host "   解决：$($s.Fix)"
    }
}

Write-Host ""
Write-Host "==============================================" -ForegroundColor Cyan
$tierColor = @{ 1 = "Green"; 2 = "Yellow"; 3 = "Red" }[$verdict.Tier]
Write-Host " 结论：$($verdict.Title)" -ForegroundColor $tierColor
Write-Host " $($verdict.Reason)"
Write-Host " 阻断 $($verdict.BlockCount) · 警告 $($verdict.WarnCount) · 未知 $($verdict.UnknownCount)（未知不等于通过）"
Write-Host "==============================================" -ForegroundColor Cyan

Write-Host ""
Write-Host "修复计划（只生成，不自动执行）：" -ForegroundColor Cyan
foreach ($p in $script:Plan) {
    Write-Host " 第 $($p.Step) 步：$($p.Title)（适用：$($p.When)；需重启：$($p.Restart)）"
    foreach ($cmd in $p.Commands) { Write-Host "    - $cmd" }
    Write-Host "    风险：$($p.Risk)"
    Write-Host "    回滚：$($p.Rollback)"
}

if (-not $NoReport) {
    $outDir = $ReportDir
    if ($Desktop) {
        $outDir = Join-Path ([Environment]::GetFolderPath("Desktop")) "eNSP-Doctor-reports"
    } elseif (-not $outDir) {
        $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
        if (-not $scriptDir) { $scriptDir = (Get-Location).Path }
        $outDir = Join-Path $scriptDir "reports"
    }
    try {
        $paths = Write-Reports $verdict $outDir
        Write-Host ""
        Write-Host "报告已生成：" -ForegroundColor Green
        Write-Host " HTML：$($paths.Html)"
        Write-Host " JSON：$($paths.Json)"
    } catch {
        Write-Host "报告生成失败：$($_.Exception.Message)。可用 -ReportDir 指定可写目录，或 -Desktop。" -ForegroundColor Red
    }
} else {
    Write-Host ""
    Write-Host "已按 -NoReport 跳过报告生成。"
}

Write-Host ""
Write-Host "下一步：按计划先备份，只修一类，启动 AR2220 验证，再重跑本脚本对照。"
if ($verdict.Tier -eq 3) { exit 3 } elseif ($verdict.Tier -eq 2) { exit 2 } else { exit 0 }
