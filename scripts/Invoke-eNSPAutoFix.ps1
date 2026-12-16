<#
.SYNOPSIS
  eNSP 自查 + 自修复一键程序 v6.6.1（v6.3.1 新增 -GuiMode 行协议；v6.4.0 新增 -Unattended 无人值守；v6.5.0 新增蓝屏历史警告检测；v6.6.0 新增 WinPcap 冲突 DLL 检测与 L1 改名备份、VirtualBox 静默安装跳过 Python 组件、Python 环境提示；原有交互与 -Auto 行为不变）
.DESCRIPTION
  先自查（复用 eNSP-Doctor.ps1 全项报告 + 本脚本的版本矩阵/分级判定），
  再按 L1 低风险自动修 / L2 需重启 / L3 需下载安装 / L4 需手动 分级修复。
  每级先展示将做什么、影响、回滚，用户确认后才动。
  -Auto 只跳过 L1 低风险确认；关 VBS、装软件、删幽灵实例永不静默。
  -Unattended 无人值守（GUI 总确认一次后传入）：L1/L2/L3 确认点自动执行、L2 关 VBS 后自动重启（shutdown /r /t 60，可 shutdown /a 取消）并在重启登录后自动续跑；L4 需手动项（BIOS 虚拟化、幽灵实例、冒烟测试）跳过并在报告中列明，不假装修好。GuiMode+Unattended 时不输出 @@CONFIRM@@/@@RESTART@@ 等待应答。
  需重启时写状态文件 %ProgramData%\eNSP-Doctor\state.json 并注册登录续跑，
  重启登录后自动继续自查 + 剩余修复 + 验证，最后清除续跑项。
  默认不自动重启：只提示，或经用户明确确认后 shutdown /r /t 60（可 shutdown /a 取消）。
  -GuiMode：供 GUI 以重定向 stdin/stdout 调用。stdout 输出独占一行的机器标记
  @@LOG@@<日志绝对路径> / @@TIER@@<1|2|3> / @@REPORT@@<json路径>|<html路径> / @@WAITREBOOT@@；
  确认点输出 @@CONFIRM@@<单行JSON:level,title,what,impact,rollback> 后从 stdin 读一行，
  等于 YES 才执行（EOF 按不执行，-Auto 跳 L1 逻辑不变）；重启询问输出
  @@RESTART@@<单行JSON:title,what,impact,rollback>，读到 RESTART 才 shutdown /r /t 60，
  其他/EOF 保留续跑状态稍后。GuiMode 下路线不询问，未判定默认 Original（GUI 显式传 -Route）。
.EXAMPLE
  双击 eNSP自查自修复.bat（推荐，自动提权）
.EXAMPLE
  .\Invoke-eNSPAutoFix.ps1 -CheckOnly        # 只自查，不修
.EXAMPLE
  .\Invoke-eNSPAutoFix.ps1 -Route Original   # 原版路线：VirtualBox 5.2.44 + Wireshark 2.6.6 + WinPcap 4.1.3
.EXAMPLE
  .\Invoke-eNSPAutoFix.ps1 -Route Shim       # 新版路线：VirtualBox 7.2.x + 垫片 + 新 Wireshark/Npcap（垫片只给说明，不自动装）
.EXAMPLE
  .\Invoke-eNSPAutoFix.ps1 -GuiMode -Route Original   # GUI 调用（行协议，见上）
.EXAMPLE
  .\Invoke-eNSPAutoFix.ps1 -SelfTest         # 纯函数自测，不碰本机
#>
[CmdletBinding()]
param(
    [ValidateSet("Auto", "Original", "Shim")][string]$Route = "Auto",
    [string]$EnspPath = "",
    [switch]$Auto,
    [switch]$CheckOnly,
    [switch]$Resume,
    [switch]$SkipDoctor,
    [switch]$GuiMode,
    [switch]$Unattended,
    [switch]$SelfTest
)

$ErrorActionPreference = "Continue"
$script:Version = "6.6.1"
$script:ToolDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $script:ToolDir) { $script:ToolDir = (Get-Location).Path }
$script:StateDir = Join-Path $env:ProgramData "eNSP-Doctor"
$script:StatePath = Join-Path $script:StateDir "state.json"
$script:LogDir = Join-Path $script:ToolDir "logs"
$script:ReportDir = Join-Path $script:ToolDir "reports"
$script:InstallerDir = Join-Path $script:ToolDir "installers"
$script:LogPath = Join-Path $script:LogDir ("autofix-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
$script:Checks = New-Object System.Collections.ArrayList
$script:Facts = @{}

# ================================================================ 版本矩阵（纯数据，2026-12-16 核对，来源见 README）
function Get-VersionMatrix {
    return @{
        CheckedAt = "2026-12-16"
        Original = @{
            VirtualBox = @{ Target = "5.2.44"; Range = "4.2.x-5.2.x（Win10/11 建议 5.2.x，5.2.44 为 5.2 线最后版）" }
            Wireshark  = @{ Target = "2.6.6";  Range = "2.6.6（华为官方配套；社区亦有 3.2.5 可用，未经官方确认）" }
            WinPcap    = @{ Target = "4.1.3";  Range = "4.1.3 真版（2013 年最后版；Npcap 的 WinPcap 兼容模式会冒充并顶掉它）" }
            Npcap      = @{ Target = "";       Range = "原版路线不装 Npcap；装 Wireshark 时 Npcap 页不要勾 WinPcap API-compatible Mode" }
        }
        Shim = @{
            VirtualBox = @{ Target = "7.2.24"; Range = "7.2.x（垫片 ensp-vbox-shim 面向 7.2.x；7.2.24 为 2026-12-15 最新稳定）" }
            Wireshark  = @{ Target = "5.0.0";  Range = "5.0.0（2026-12-02 最新稳定，旧稳定 4.6.10；自带 Npcap 1.89）" }
            WinPcap    = @{ Target = "";       Range = "新版路线不用 WinPcap，抓包走 Npcap；eNSP 内置抓包与 Npcap 的配合未经真机验证" }
            Npcap      = @{ Target = "1.90";   Range = "1.90（2026-10-21 最新；免费版无静默安装，需 GUI 点选）" }
        }
        Latest = @{ VirtualBox = "7.2.24 (2026-12-15)"; Wireshark = "5.0.0 (2026-12-02)"; Npcap = "1.90 (2026-10-21)"; WinPcap = "4.1.3 (2013，已停更)" }
    }
}

function ConvertTo-VersionParts {
    param([string]$Text)
    if (-not $Text) { return $null }
    $m = [regex]::Match($Text, "(\d+)\.(\d+)(?:\.(\d+))?")
    if (-not $m.Success) { return $null }
    $patch = 0
    if ($m.Groups[3].Success) { $patch = [int]$m.Groups[3].Value }
    return [PSCustomObject]@{ Major = [int]$m.Groups[1].Value; Minor = [int]$m.Groups[2].Value; Patch = $patch; Text = $m.Value }
}

# 版本矩阵判定（纯函数）：Pass / TooNew / TooOld / Missing / NotNeeded / Unknown
function Test-VersionInMatrix {
    param([string]$Component, [string]$VersionText, [string]$RouteName)
    $v = ConvertTo-VersionParts $VersionText
    if ($RouteName -eq "Original") {
        switch ($Component) {
            "VirtualBox" {
                if (-not $v) { return "Missing" }
                if ($v.Major -eq 5 -and $v.Minor -eq 2) { return "Pass" }
                if ($v.Major -gt 5 -or ($v.Major -eq 5 -and $v.Minor -gt 2)) { return "TooNew" }
                if ($v.Major -eq 4 -and $v.Minor -ge 2) { return "Pass" }
                return "TooOld"
            }
            "Wireshark" {
                if (-not $v) { return "Missing" }
                if ($v.Major -eq 2 -and $v.Minor -eq 6) { return "Pass" }
                if ($v.Major -gt 2) { return "TooNew" }
                return "TooOld"
            }
            "WinPcap" {
                if (-not $v) { return "Missing" }
                if ($v.Major -eq 4 -and $v.Minor -eq 1) { return "Pass" }
                return "Unknown"
            }
            "Npcap" { if ($v) { return "TooNew" } else { return "NotNeeded" } }
        }
    } else {
        switch ($Component) {
            "VirtualBox" {
                if (-not $v) { return "Missing" }
                if ($v.Major -eq 7 -and $v.Minor -eq 2) { return "Pass" }
                if ($v.Major -gt 7 -or ($v.Major -eq 7 -and $v.Minor -gt 2)) { return "TooNew" }
                return "TooOld"
            }
            "Wireshark" {
                if (-not $v) { return "Missing" }
                if ($v.Major -ge 4) { return "Pass" }
                return "TooOld"
            }
            "Npcap" {
                if (-not $v) { return "Missing" }
                if ($v.Major -ge 1) { return "Pass" }
                return "TooOld"
            }
            "WinPcap" { return "NotNeeded" }
        }
    }
    return "Unknown"
}

# 路线自动判定（纯函数）：装了 7.2 走垫片线，装了 5.2 走原版线，其余待用户选
function Get-DetectedRoute {
    param([string]$VBoxVersionText)
    $v = ConvertTo-VersionParts $VBoxVersionText
    if (-not $v) { return "Unknown" }
    if ($v.Major -eq 5 -and $v.Minor -eq 2) { return "Original" }
    if ($v.Major -eq 7 -and $v.Minor -eq 2) { return "Shim" }
    return "Unknown"
}

# 修复分级（纯函数）：L1 低风险自动修 / L2 需重启 / L3 需下载安装 / L4 需手动
function Get-FixLevel {
    param([string]$CheckId)
    switch ($CheckId) {
        "hostonly-missing"  { return "L1" }
        "hostonly-ip"       { return "L1" }
        "binding-mismatch"  { return "L1" }
        "residual-procs"    { return "L1" }
        "ports"             { return "L1" }
        "vbs"               { return "L2" }
        "hvci"              { return "L2" }
        "hypervisorlaunch"  { return "L2" }
        "vbox-version"      { return "L3" }
        "wireshark-version" { return "L3" }
        "winpcap-version"   { return "L3" }
        "npcap-version"     { return "L3" }
        "ensp-missing"      { return "L3" }
        "bios-virt"         { return "L4" }
        "ghost-adapter"     { return "L4" }
        "driver-signature"  { return "L4" }
        "bsod-history"      { return "L4" }
        "winpcap-conflict"  { return "L1" }
        "python-env"        { return "L4" }
        default             { return "L4" }
    }
}

# 确认策略（纯函数）：-Auto 只跳过 L1；-Unattended 时 L1/L2/L3 自动执行、L4 跳过（需手动，不假装修好）
function Test-ConfirmPolicy {
    param([string]$Level, [bool]$AutoMode, [bool]$UnattendedMode = $false)
    if ($UnattendedMode) {
        if ($Level -eq "L4") { return "SkipManual" }
        return "SkipConfirm"
    }
    if ($AutoMode -and $Level -eq "L1") { return "SkipConfirm" }
    return "MustConfirm"
}

# 修复范围（纯函数，v7.4.1）：一键修复只修应该修的——AutoFix(L1)/NeedRestart(L2)/
# NeedInstall(L3)；Pass 通过项不重跑不重装，Warn 警告项（Python 环境/蓝屏历史等
# 无影响）仅提示不处理，Manual/Unknown 不自动动。无可修项时不空跑。
function Get-FixPlan {
    param($Checks)
    $fixable = @($Checks | Where-Object { $_.Status -in @("AutoFix", "NeedRestart", "NeedInstall") })
    $warns = @($Checks | Where-Object { $_.Status -eq "Warn" })
    $manuals = @($Checks | Where-Object { $_.Status -eq "Manual" })
    return [PSCustomObject]@{
        Fixable = $fixable; Warns = $warns; Manuals = $manuals
        HasFixable = ($fixable.Count -gt 0)
    }
}

# 状态文件续跑判定（纯函数）
function Get-ResumeAction {
    param($State, [datetime]$LastBootTime)
    if (-not $State) { return "Normal" }
    if (-not $State.PendingReboot) { return "Normal" }
    $created = [datetime]::MinValue
    if (-not [datetime]::TryParse([string]$State.CreatedAt, [ref]$created)) { return "ResumeAfterReboot" }
    if ($LastBootTime -gt $created) { return "ResumeAfterReboot" }
    return "WaitReboot"
}

function New-StateObject {
    param([string]$RouteName, [string[]]$PendingSteps)
    return [PSCustomObject]@{
        Version = $script:Version
        Route = $RouteName
        PendingReboot = $true
        PendingSteps = @($PendingSteps)
        DoneSteps = @()
        CreatedAt = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss")
        ToolDir = $script:ToolDir
    }
}

# 安装包规格（纯数据）：官方下载页/直链、静默参数、installers/ 识别模式
function Get-InstallerSpec {
    param([string]$Component, [string]$RouteName)
    $specs = @{
        "VirtualBox-Original" = @{ Target = "5.2.44-139111"; Url = "https://download.virtualbox.org/virtualbox/5.2.44/VirtualBox-5.2.44-139111-Win.exe"; Page = "https://www.virtualbox.org/wiki/Download_Old_Builds_5_2"; Silent = (Get-VBoxSilentArgs); Pattern = "VirtualBox-5.2.44*.exe"; Note = "装前先卸载 6.x/7.x 并重启，不要混装；路径用英文。静默参数已用 ADDLOCAL 排除 VBoxPython，不会报 Python Core/win32api 找不到 pywin32。" }
        "VirtualBox-Shim"     = @{ Target = "7.2.24"; Url = ""; Page = "https://www.oracle.com/virtualization/technologies/vm/downloads/virtualbox-downloads.html"; Silent = (Get-VBoxSilentArgs); Pattern = "VirtualBox-7.2.*.exe"; Note = "从 Oracle 官方页下载 7.2.x Windows 包放 installers\；装前卸载 5.2 并重启。静默参数已排除 VBoxPython，不报 pywin32 错误。" }
        "Wireshark-Original"  = @{ Target = "2.6.6"; Url = ""; Page = "https://www.wireshark.org/download/win64/all-versions/"; Silent = "/S"; Pattern = "Wireshark-win64-2.6.6.exe"; Note = "官方归档页下载 2.6.6 x64；安装时 Npcap 页不要勾 WinPcap API-compatible Mode（会顶掉真 WinPcap）。" }
        "Wireshark-Shim"      = @{ Target = "5.0.0"; Url = ""; Page = "https://www.wireshark.org/download.html"; Silent = "/S"; Pattern = "Wireshark*5.0.0*x64.exe"; Note = "官方下载页取 5.0.0 x64，自带 Npcap 1.89；最低系统 Win10 21H2。" }
        "WinPcap-Original"    = @{ Target = "4.1.3"; Url = ""; Page = "https://www.winpcap.org/install/default.htm"; Silent = "/S"; Pattern = "WinPcap_4_1_3.exe"; Note = "先装真 WinPcap 4.1.3 再装 Wireshark；若提示已装更新版本 WinPcap，是 Npcap 的 packet.dll 冒充——本程序 L1 已自动改名备份冲突 DLL 后再装；报 npf.sys 写文件错误则关 Wireshark/eNSP 重启后管理员重装。" }
        "Npcap-Shim"          = @{ Target = "1.90"; Url = "https://npcap.com/dist/npcap-1.90.exe"; Page = "https://npcap.com/#download"; Silent = ""; Pattern = "npcap-1.90.exe"; Note = "免费版无静默安装（OEM 版才有 /S），会弹 GUI 需手动点；WinPcap 兼容模式按需勾选。" }
    }
    $key = "$Component-$RouteName"
    if ($specs.ContainsKey($key)) { return $specs[$key] }
    return $null
}

function Test-InstallerFileName {
    param([string]$FileName, [string]$Pattern)
    if (-not $FileName -or -not $Pattern) { return $false }
    return ($FileName -like $Pattern)
}

# .vbox 绑定名替换（纯函数，与检测 v1.5 同逻辑）
function Convert-HostOnlyBinding {
    param([string]$Content, [string]$TargetName)
    $count = ([regex]::Matches($Content, 'HostOnlyInterface name="[^"]*"')).Count
    $new = [regex]::Replace($Content, 'HostOnlyInterface name="[^"]*"', ('HostOnlyInterface name="{0}"' -f $TargetName))
    return [PSCustomObject]@{ Content = $new; Count = $count }
}


# 卸载项名称匹配（纯函数）：必须整词匹配。v6 真机误判实锤（2026-12-16 21:51）：
# -match "Npcap" 子串会误中 "WinPcap"（Wi-nPcap），把 WinPcap 4.1.0.2980 报成 Npcap。
function Test-AppDisplayNameMatch {
    param([string]$DisplayName, [string]$AppName)
    if (-not $DisplayName -or -not $AppName) { return $false }
    return ($DisplayName -match ("(?i)(?<![A-Za-z])" + [regex]::Escape($AppName) + "(?![A-Za-z])"))
}

# 抓包驱动证据判定（纯函数）：Npcap 必须有专属证据才算装了——整词卸载项、
# Program Files\Npcap 目录、HKLM\SOFTWARE\Npcap 注册表项、System32\Npcap 目录；
# npf 服务 WinPcap/Npcap 共用，不能单独证明 Npcap。无专属证据绝不报 Npcap。
function Get-CaptureDriverVerdict {
    param($Ev)
    $npcap = [bool]($Ev.NpcapEntry -or $Ev.NpcapDir -or $Ev.NpcapReg -or $Ev.NpcapSysDir)
    $winpcap = [bool]($Ev.WinPcapEntry -or $Ev.WinPcapReg -or ($Ev.WpcapDll -and -not $npcap))
    return [PSCustomObject]@{
        NpcapPresent = $npcap
        WinPcapPresent = $winpcap
        Coexist = ($npcap -and $winpcap)
        CompatSuspect = [bool]($npcap -and $Ev.WpcapDll)
        AmbiguousNpfOnly = [bool]($Ev.NpfService -and -not $npcap -and -not $winpcap)
    }
}

# Host-Only 后缀判定（纯函数）：名字带 # 后缀本身不是阻断。v6 真机误判实锤：
# #2 网卡 IP 正确、*_Base 绑定名已全部改成 #2（AR 可启动），仍被判 L4 阻断。
# 绑定一致+IP 正确=通过（附注可选根治）；仅绑定不一致才 L1 改绑定名。
function Get-HostOnlySuffixVerdict {
    param([string]$Name, [string]$Ip, [bool]$BindingChecked, [int]$MismatchCount)
    if (-not $Name) { return "Missing" }
    if ($Name -notmatch "#\d+$") { return "Exact" }
    if (-not $BindingChecked) { return "SuffixUnknownBinding" }
    if ($MismatchCount -gt 0) { return "SuffixBindingMismatch" }
    if ($Ip -ne "192.168.56.1") { return "SuffixAdaptedIpWrong" }
    return "SuffixAdapted"
}

# 进程判定（纯函数）：eNSP_Client 在跑=eNSP 使用中（正常，绝不提议结束）；
# 仅无 Client 时的 VBoxHeadless/eNSP_VBoxServer 孤儿才算残留。
# VBoxSVC 是 VirtualBox 正常后台服务，关 eNSP/VirtualBox 后常驻、无害、会自动重启，
# 单独存在判干净，永不列入结束名单（v6.2 真机误判实锤 2026-12-16 22:04：
# 关 eNSP 后仅 VBoxSVC(8288) 被判 L1 残留、结论降二档）。
function Get-ProcessVerdict {
    param([string[]]$Names = @())
    $hasClient = @($Names | Where-Object { $_ -eq "eNSP_Client" }).Count -gt 0
    $orphans = @($Names | Where-Object { $_ -in @("VBoxHeadless", "eNSP_VBoxServer") })
    $hasSvc = @($Names | Where-Object { $_ -eq "VBoxSVC" }).Count -gt 0
    if ($hasClient) { return [PSCustomObject]@{ Verdict = "InUse"; Orphans = @(); VBoxSvcPresent = $hasSvc } }
    if ($orphans.Count -gt 0) { return [PSCustomObject]@{ Verdict = "Residual"; Orphans = $orphans; VBoxSvcPresent = $hasSvc } }
    return [PSCustomObject]@{ Verdict = "Clean"; Orphans = @(); VBoxSvcPresent = $hasSvc }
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

# ================================================================ GuiMode 行协议（v6.3.1，供 Windows GUI 重定向 stdin/stdout 调用）
# 标记独占 stdout 一行、无颜色码；确认/重启标记后跟单行 JSON，GUI 弹窗后往 stdin 写一行应答。
# Format-GuiMarker 为纯函数（自测覆盖）：无载荷只输出标记本身，字符串/数字载荷原样跟随，对象载荷转单行 JSON。
function Format-GuiMarker {
    param([string]$Marker, $Data = $null)
    if ($null -eq $Data) { return "@@$Marker@@" }
    if ($Data -is [string] -or $Data -is [ValueType]) { return "@@$Marker@@$Data" }
    return "@@$Marker@@" + (ConvertTo-Json -InputObject $Data -Compress -Depth 5)
}

function Write-GuiMarker {
    param([string]$Line)
    [Console]::Out.WriteLine($Line)
    [Console]::Out.Flush()
    try {
        if (-not (Test-Path $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null }
        Add-Content -LiteralPath $script:LogPath -Value ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $Line) -Encoding UTF8
    } catch { }
}

# GuiMode 读一行应答：EOF（ReadLine 返回 $null）按空串处理，调用方按不执行/稍后
function Read-GuiAnswer {
    $line = [Console]::In.ReadLine()
    if ($null -eq $line) { return "" }
    return $line.Trim()
}

# ================================================================ 自测（纯函数，不碰本机）
function Invoke-SelfTest {
    $script:passCount = 0; $script:failCount = 0; $script:failNames = @()
    function Assert-True {
        param([string]$Name, [bool]$Cond)
        if ($Cond) { Write-Host "[PASS] $Name" -ForegroundColor Green; $script:passCount++ }
        else { Write-Host "[FAIL] $Name" -ForegroundColor Red; $script:failCount++; $script:failNames += $Name }
    }
    # 版本矩阵
    Assert-True "矩阵 原版 VBox 5.2.44 通过" ((Test-VersionInMatrix "VirtualBox" "5.2.44" "Original") -eq "Pass")
    Assert-True "矩阵 原版 VBox 7.2.24 太新" ((Test-VersionInMatrix "VirtualBox" "7.2.24" "Original") -eq "TooNew")
    Assert-True "矩阵 原版 VBox 6.1.50 太新" ((Test-VersionInMatrix "VirtualBox" "6.1.50" "Original") -eq "TooNew")
    Assert-True "矩阵 原版 VBox 缺失" ((Test-VersionInMatrix "VirtualBox" "" "Original") -eq "Missing")
    Assert-True "矩阵 垫片 VBox 7.2.24 通过" ((Test-VersionInMatrix "VirtualBox" "7.2.24" "Shim") -eq "Pass")
    Assert-True "矩阵 垫片 VBox 5.2.44 太旧" ((Test-VersionInMatrix "VirtualBox" "5.2.44" "Shim") -eq "TooOld")
    Assert-True "矩阵 原版 Wireshark 2.6.6 通过" ((Test-VersionInMatrix "Wireshark" "2.6.6" "Original") -eq "Pass")
    Assert-True "矩阵 原版 Wireshark 5.0.0 太新" ((Test-VersionInMatrix "Wireshark" "5.0.0" "Original") -eq "TooNew")
    Assert-True "矩阵 垫片 Wireshark 5.0.0 通过" ((Test-VersionInMatrix "Wireshark" "5.0.0" "Shim") -eq "Pass")
    Assert-True "矩阵 原版 WinPcap 4.1.3 通过" ((Test-VersionInMatrix "WinPcap" "4.1.3" "Original") -eq "Pass")
    Assert-True "矩阵 原版 Npcap 存在判冲突" ((Test-VersionInMatrix "Npcap" "1.90" "Original") -eq "TooNew")
    Assert-True "矩阵 原版 Npcap 缺失判不需要" ((Test-VersionInMatrix "Npcap" "" "Original") -eq "NotNeeded")
    Assert-True "矩阵 垫片 Npcap 1.90 通过" ((Test-VersionInMatrix "Npcap" "1.90" "Shim") -eq "Pass")
    Assert-True "矩阵 垫片 WinPcap 不需要" ((Test-VersionInMatrix "WinPcap" "4.1.3" "Shim") -eq "NotNeeded")
    # 路线判定
    Assert-True "路线 5.2.44 判原版" ((Get-DetectedRoute "5.2.44") -eq "Original")
    Assert-True "路线 7.2.24 判垫片" ((Get-DetectedRoute "7.2.24") -eq "Shim")
    Assert-True "路线 6.1 判未知" ((Get-DetectedRoute "6.1.50") -eq "Unknown")
    Assert-True "路线 缺失判未知" ((Get-DetectedRoute "") -eq "Unknown")
    # 分级
    Assert-True "分级 HostOnly 缺失 L1" ((Get-FixLevel "hostonly-missing") -eq "L1")
    Assert-True "分级 绑定名不一致 L1" ((Get-FixLevel "binding-mismatch") -eq "L1")
    Assert-True "分级 VBS L2" ((Get-FixLevel "vbs") -eq "L2")
    Assert-True "分级 VBox 版本 L3" ((Get-FixLevel "vbox-version") -eq "L3")
    Assert-True "分级 BIOS 虚拟化 L4" ((Get-FixLevel "bios-virt") -eq "L4")
    Assert-True "分级 幽灵实例 L4" ((Get-FixLevel "ghost-adapter") -eq "L4")
    Assert-True "分级 蓝屏历史警告 L4" ((Get-FixLevel "bsod-history") -eq "L4")
    Assert-True "分级 WinPcap冲突 L1" ((Get-FixLevel "winpcap-conflict") -eq "L1")
    Assert-True "分级 Python环境警告 L4" ((Get-FixLevel "python-env") -eq "L4")
    # 确认策略
    Assert-True "确认 -Auto 只跳 L1" ((Test-ConfirmPolicy "L1" $true) -eq "SkipConfirm")
    Assert-True "确认 -Auto 不跳 L2 关VBS" ((Test-ConfirmPolicy "L2" $true) -eq "MustConfirm")
    Assert-True "确认 -Auto 不跳 L3 装软件" ((Test-ConfirmPolicy "L3" $true) -eq "MustConfirm")
    Assert-True "确认 -Auto 不跳 L4 删幽灵" ((Test-ConfirmPolicy "L4" $true) -eq "MustConfirm")
    Assert-True "确认 非Auto L1 也确认" ((Test-ConfirmPolicy "L1" $false) -eq "MustConfirm")
    Assert-True "无人值守 L1 自动执行" ((Test-ConfirmPolicy "L1" $false $true) -eq "SkipConfirm")
    Assert-True "无人值守 L2 关VBS 自动执行" ((Test-ConfirmPolicy "L2" $false $true) -eq "SkipConfirm")
    Assert-True "无人值守 L3 装软件自动执行" ((Test-ConfirmPolicy "L3" $false $true) -eq "SkipConfirm")
    Assert-True "无人值守 L4 需手动跳过" ((Test-ConfirmPolicy "L4" $false $true) -eq "SkipManual")
    Assert-True "无人值守不改变 Auto 语义" ((Test-ConfirmPolicy "L2" $true $false) -eq "MustConfirm")
    # 修复范围：只修阻断项，通过不重跑、警告仅提示
    $planNone = Get-FixPlan @([PSCustomObject]@{ Status = "Pass" }, [PSCustomObject]@{ Status = "Warn" }, [PSCustomObject]@{ Status = "Unknown" })
    Assert-True "修复范围 全通过+警告无可修项" (-not $planNone.HasFixable -and $planNone.Warns.Count -eq 1)
    $planSome = Get-FixPlan @([PSCustomObject]@{ Status = "Pass" }, [PSCustomObject]@{ Status = "Warn" }, [PSCustomObject]@{ Status = "AutoFix" }, [PSCustomObject]@{ Status = "NeedInstall" }, [PSCustomObject]@{ Status = "Manual" })
    Assert-True "修复范围 只含L1L3不含通过警告手动" ($planSome.HasFixable -and $planSome.Fixable.Count -eq 2 -and $planSome.Manuals.Count -eq 1)
    # 状态续跑
    $st = New-StateObject "Original" @("vbs")
    Assert-True "状态 新建待重启" ($st.PendingReboot -eq $true -and $st.Route -eq "Original")
    Assert-True "续跑 无状态正常流程" ((Get-ResumeAction $null (Get-Date)) -eq "Normal")
    Assert-True "续跑 未重启等待" ((Get-ResumeAction $st (Get-Date).AddHours(-2)) -eq "WaitReboot")
    Assert-True "续跑 已重启继续" ((Get-ResumeAction $st (Get-Date).AddMinutes(5)) -eq "ResumeAfterReboot")
    $st2 = New-StateObject "Original" @(); $st2.PendingReboot = $false
    Assert-True "续跑 已完成正常流程" ((Get-ResumeAction $st2 (Get-Date)) -eq "Normal")
    # 安装包规格/识别
    $spec = Get-InstallerSpec "VirtualBox" "Original"
    Assert-True "安装规格 原版 VBox 目标 5.2.44 且静默跳过 Python" ($spec.Target -match "5\.2\.44" -and $spec.Silent -match "ADDLOCAL" -and $spec.Silent -notmatch "VBoxPython")
    Assert-True "安装规格 垫片 Npcap 无静默" ((Get-InstallerSpec "Npcap" "Shim").Silent -eq "")
    Assert-True "安装包名识别 VBox 5.2.44" (Test-InstallerFileName "VirtualBox-5.2.44-139111-Win.exe" $spec.Pattern)
    Assert-True "安装包名拒绝 VBox 7.2" (-not (Test-InstallerFileName "VirtualBox-7.2.24-Win.exe" $spec.Pattern))
    # 绑定名替换
    $conv = Convert-HostOnlyBinding '<HostOnlyInterface name="VirtualBox Host-Only Ethernet Adapter"/>' "VirtualBox Host-Only Ethernet Adapter #2"
    Assert-True "绑定名替换到 #2" ($conv.Count -eq 1 -and $conv.Content -match '#2')
    # v6.1 真机误判回归（2026-12-16 21:51 浩平已修好机器自查截图）
    Assert-True "误判1 WinPcap 名称不误中 Npcap" (-not (Test-AppDisplayNameMatch "WinPcap 4.1.3" "Npcap"))
    Assert-True "误判1 WinPcap 整词匹配自身" (Test-AppDisplayNameMatch "WinPcap 4.1.3" "WinPcap")
    Assert-True "误判1 Npcap 整词匹配自身" (Test-AppDisplayNameMatch "Npcap" "Npcap")
    Assert-True "误判1 只有 WinPcap 证据不报 Npcap" (-not (Get-CaptureDriverVerdict @{ WinPcapEntry = $true; WpcapDll = $true; NpfService = $true }).NpcapPresent)
    Assert-True "误判1 npf 服务单独不证明 Npcap" ((Get-CaptureDriverVerdict @{ NpfService = $true }).AmbiguousNpfOnly)
    Assert-True "误判1 Npcap 目录算专属证据" ((Get-CaptureDriverVerdict @{ NpcapDir = $true }).NpcapPresent)
    Assert-True "误判1 两者共存判共存" ((Get-CaptureDriverVerdict @{ WinPcapEntry = $true; NpcapEntry = $true; WpcapDll = $true }).Coexist)
    Assert-True "误判2 #2 绑定一致 IP 对判已适配通过" ((Get-HostOnlySuffixVerdict "VirtualBox Host-Only Ethernet Adapter #2" "192.168.56.1" $true 0) -eq "SuffixAdapted")
    Assert-True "误判2 #2 绑定不一致才需改绑定" ((Get-HostOnlySuffixVerdict "VirtualBox Host-Only Ethernet Adapter #2" "192.168.56.1" $true 3) -eq "SuffixBindingMismatch")
    Assert-True "误判2 #2 绑定未查判未知" ((Get-HostOnlySuffixVerdict "VirtualBox Host-Only Ethernet Adapter #2" "192.168.56.1" $false 0) -eq "SuffixUnknownBinding")
    Assert-True "误判2 无后缀判精确名" ((Get-HostOnlySuffixVerdict "VirtualBox Host-Only Ethernet Adapter" "192.168.56.1" $true 0) -eq "Exact")
    Assert-True "误判3 eNSP 开着判使用中非残留" ((Get-ProcessVerdict @("eNSP_Client", "eNSP_VBoxServer", "VBoxSVC")).Verdict -eq "InUse")
    Assert-True "误判3 无 Client 的孤儿判残留" ((Get-ProcessVerdict @("VBoxHeadless", "VBoxSVC")).Verdict -eq "Residual")
    Assert-True "误判3 无进程判干净" ((Get-ProcessVerdict @()).Verdict -eq "Clean")
    Assert-True "误判3 使用中不列孤儿待杀" ((Get-ProcessVerdict @("eNSP_Client", "VBoxHeadless")).Orphans.Count -eq 0)
    Assert-True "误判4 VBoxSVC 单独存在判干净" ((Get-ProcessVerdict @("VBoxSVC")).Verdict -eq "Clean")
    Assert-True "误判4 VBoxSVC+VBoxHeadless 判残留且待杀名单无 VBoxSVC" (((Get-ProcessVerdict @("VBoxSVC", "VBoxHeadless")).Verdict -eq "Residual") -and ((Get-ProcessVerdict @("VBoxSVC", "VBoxHeadless")).Orphans -notcontains "VBoxSVC"))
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
    # v6.3.1 GuiMode 行协议（纯函数）
    $gm = Format-GuiMarker "CONFIRM" ([ordered]@{ level = "L2"; title = "关闭 VBS（需重启）"; what = "写入 `"YES`" 确认与反斜杠 \ 测试"; impact = "WSL2/Docker 暂时不能用"; rollback = "跑 03-回滚恢复VBS.bat" })
    $gmJson = $gm.Substring("@@CONFIRM@@".Length) | ConvertFrom-Json
    Assert-True "GuiMode CONFIRM 标记+JSON 字段齐全" ($gm.StartsWith("@@CONFIRM@@{") -and $gmJson.level -eq "L2" -and $gmJson.title -eq "关闭 VBS（需重启）" -and $gmJson.impact -match "WSL2" -and $gmJson.rollback -match "03-")
    Assert-True "GuiMode CONFIRM 引号反斜杠转义往返" ($gmJson.what -eq "写入 `"YES`" 确认与反斜杠 \ 测试")
    Assert-True "GuiMode CONFIRM 单行无换行" ($gm -notmatch "`r|`n")
    Assert-True "GuiMode CONFIRM 字段顺序 level-title-what-impact-rollback" (($gm.IndexOf('"level"') -lt $gm.IndexOf('"title"')) -and ($gm.IndexOf('"title"') -lt $gm.IndexOf('"what"')) -and ($gm.IndexOf('"what"') -lt $gm.IndexOf('"impact"')) -and ($gm.IndexOf('"impact"') -lt $gm.IndexOf('"rollback"')))
    $gm2 = Format-GuiMarker "RESTART" ([ordered]@{ title = "必须重启"; what = "第一行`n第二行 关 VBS 已写入"; impact = "WSL2/Docker 暂时不能用"; rollback = "03 回滚或稍后保留续跑" })
    $gm2Json = $gm2.Substring("@@RESTART@@".Length) | ConvertFrom-Json
    Assert-True "GuiMode RESTART 标记+换行转义单行往返" ($gm2.StartsWith("@@RESTART@@{") -and ($gm2 -notmatch "`r|`n") -and $gm2Json.what -eq "第一行`n第二行 关 VBS 已写入")
    Assert-True "GuiMode LOG 纯路径标记" ((Format-GuiMarker "LOG" "C:\tools\logs\autofix.log") -eq "@@LOG@@C:\tools\logs\autofix.log")
    Assert-True "GuiMode TIER 数字标记" ((Format-GuiMarker "TIER" 2) -eq "@@TIER@@2")
    Assert-True "GuiMode WAITREBOOT 无载荷标记" ((Format-GuiMarker "WAITREBOOT") -eq "@@WAITREBOOT@@")
    Write-Host ""
    Write-Host "AutoFix 自修复 自测汇总：通过 $($script:passCount)，失败 $($script:failCount)"
    if ($script:failCount -gt 0) { Write-Host "失败项集中重列（避免滚屏漏看）：" -ForegroundColor Red; foreach ($fn in $script:failNames) { Write-Host "[FAIL] $fn" -ForegroundColor Red } }
    if ($script:failCount -gt 0) { exit 1 } else { exit 0 }
}
if ($SelfTest) { Invoke-SelfTest }

# ================================================================ 基础工具
function Write-Log {
    param([string]$Text, [string]$Color = "")
    if ($Color) { Write-Host $Text -ForegroundColor $Color } else { Write-Host $Text }
    try {
        if (-not (Test-Path $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null }
        Add-Content -LiteralPath $script:LogPath -Value ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $Text) -Encoding UTF8
    } catch { }
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Confirm-Step {
    param([string]$Level, [string]$Title, [string]$What, [string]$Impact, [string]$Rollback)
    Write-Log ""
    Write-Log "---- [$Level] $Title ----" "Cyan"
    Write-Log " 将做什么：$What"
    Write-Log " 影响：$Impact"
    Write-Log " 回滚：$Rollback"
    $policy = Test-ConfirmPolicy $Level ([bool]$Auto) ([bool]$Unattended)
    if ($policy -eq "SkipConfirm") {
        if ($Unattended) { Write-Log " （无人值守：已总确认，自动执行）" "Yellow" }
        else { Write-Log " （-Auto 模式：L1 低风险，跳过确认直接执行）" "Yellow" }
        return $true
    }
    if ($policy -eq "SkipManual") {
        Write-Log " （无人值守：L4 需手动项跳过，未修好，已在报告中列明）" "Yellow"
        return $false
    }
    if ($GuiMode) {
        Write-GuiMarker (Format-GuiMarker "CONFIRM" ([ordered]@{ level = $Level; title = $Title; what = $What; impact = $Impact; rollback = $Rollback }))
        $guiAns = Read-GuiAnswer
        Write-Log " GuiMode 应答：$(if ($guiAns) { $guiAns } else { '(EOF/空)' })"
        return ($guiAns -eq "YES")
    }
    if ([Console]::IsInputRedirected) {
        Write-Log " 读不到输入（无人值守/重定向），按不执行处理。" "Yellow"
        return $false
    }
    $ans = Read-Host " 输入 YES 执行，其他任意键跳过"
    return ($ans -eq "YES")
}

function Add-Check {
    param([string]$Id, [string]$Name, [string]$Status, [string]$Evidence = "", [string]$Action = "")
    # Status: Pass / Warn(警告,L4,不降档) / AutoFix(L1) / NeedRestart(L2) / NeedInstall(L3) / Manual(L4) / Unknown
    $level = if ($Status -eq "Pass" -or $Status -eq "Unknown") { "-" } else { Get-FixLevel $Id }
    $null = $script:Checks.Add([PSCustomObject]@{
        Id = $Id; Name = $Name; Status = $Status; Level = $level
        StatusText = @{ Pass = "通过"; Warn = "警告"; AutoFix = "可自动修"; NeedRestart = "需重启"; NeedInstall = "需下载安装"; Manual = "需手动"; Unknown = "未知" }[$Status]
        Evidence = $Evidence; Action = $Action
    })
}

function Get-UninstallEntries {
    $entries = @()
    foreach ($root in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
                        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*")) {
        try { $entries += @(Get-ItemProperty $root -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName }) } catch { }
    }
    return $entries
}

function Find-App {
    param($Entries, [string]$AppName)
    # 整词匹配：-match "Npcap" 子串会误中 WinPcap（v6 真机误判），禁止子串找应用
    return @($Entries | Where-Object { Test-AppDisplayNameMatch ([string]$_.DisplayName) $AppName } | Select-Object -First 1)[0]
}

function Get-RegValue {
    param([string]$Path, [string]$Name)
    try { return (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}

# ================================================================ 状态文件与续跑
function Save-State {
    param($State)
    try {
        if (-not (Test-Path $script:StateDir)) { New-Item -ItemType Directory -Path $script:StateDir -Force | Out-Null }
        $State | ConvertTo-Json -Depth 5 | Out-File -LiteralPath $script:StatePath -Encoding utf8
        Write-Log "状态文件已写：$($script:StatePath)"
    } catch { Write-Log "状态文件写入失败：$($_.Exception.Message)" "Red" }
}

function Load-State {
    if (-not (Test-Path $script:StatePath)) { return $null }
    try { return (Get-Content -LiteralPath $script:StatePath -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Register-Resume {
    # 把工具复制到 ProgramData（原文件夹被删也能续跑），注册登录计划任务，失败退 RunOnce
    $toolCopy = Join-Path $script:StateDir "tool"
    try {
        if (-not (Test-Path $toolCopy)) { New-Item -ItemType Directory -Path $toolCopy -Force | Out-Null }
        Copy-Item -Path (Join-Path $script:ToolDir "*.ps1") -Destination $toolCopy -Force -ErrorAction SilentlyContinue
        Copy-Item -Path (Join-Path $script:ToolDir "*.bat") -Destination $toolCopy -Force -ErrorAction SilentlyContinue
    } catch { }
    $scriptPath = Join-Path $toolCopy "Invoke-eNSPAutoFix.ps1"
    if (-not (Test-Path $scriptPath)) { $scriptPath = Join-Path $script:ToolDir "Invoke-eNSPAutoFix.ps1" }
    $resumeArgs = if ($Unattended) { "-Resume -Unattended" } else { "-Resume" }
    $cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" $resumeArgs"
    try {
        $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" $resumeArgs"
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -RunLevel Highest
        Register-ScheduledTask -TaskName "eNSP-Doctor-Resume" -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
        Write-Log "已注册重启续跑：计划任务 eNSP-Doctor-Resume（登录后自动继续自查+剩余修复）"
        return $true
    } catch {
        try {
            Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce" -Name "eNSP-Doctor-Resume" -Value $cmd
            Write-Log "计划任务注册失败，已退用 RunOnce 续跑（下次登录自动运行一次）"
            return $true
        } catch {
            Write-Log "续跑注册失败：重启后请手动再双击 eNSP自查自修复.bat，它会读状态文件自动续。" "Yellow"
            return $false
        }
    }
}

function Clear-Resume {
    try { Unregister-ScheduledTask -TaskName "eNSP-Doctor-Resume" -Confirm:$false -ErrorAction SilentlyContinue } catch { }
    try { Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce" -Name "eNSP-Doctor-Resume" -ErrorAction SilentlyContinue } catch { }
    try { if (Test-Path $script:StatePath) { Remove-Item -LiteralPath $script:StatePath -Force } } catch { }
    Write-Log "续跑项与状态文件已清除。"
}

# ================================================================ 自查
function Invoke-SelfCheck {
    param([string]$RouteName)
    $script:Checks = New-Object System.Collections.ArrayList
    $entries = Get-UninstallEntries
    $matrix = Get-VersionMatrix

    # 系统
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $build = 0; if ($os) { $build = [int]$os.BuildNumber }
    $script:Facts.Build = $build
    Add-Check "windows" "Windows 版本" "Pass" "$($os.Caption) build $build（26H2 线无官方支持，靠实测）" ""

    # BIOS 虚拟化
    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs -and $cs.HypervisorPresent) {
        Add-Check "bios-virt" "CPU 虚拟化（BIOS）" "Pass" "已检测到虚拟机监控程序，固件虚拟化已开" ""
    } elseif ($cpu -and $cpu.VirtualizationFirmwareEnabled -eq $true) {
        Add-Check "bios-virt" "CPU 虚拟化（BIOS）" "Pass" "VirtualizationFirmwareEnabled=True" ""
    } elseif ($cpu -and $cpu.VirtualizationFirmwareEnabled -eq $false) {
        Add-Check "bios-virt" "CPU 虚拟化（BIOS）" "Manual" "VirtualizationFirmwareEnabled=False" "进 BIOS/UEFI 开 Intel VT-x / AMD SVM，保存重启后重跑本程序"
    } else {
        Add-Check "bios-virt" "CPU 虚拟化（BIOS）" "Unknown" "读不到固件虚拟化状态" "任务管理器>性能>CPU 看「虚拟化」是否已启用"
    }

    # VBS / HVCI / hypervisorlaunchtype
    $dg = Get-CimInstance -Namespace "root\Microsoft\Windows\DeviceGuard" -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue
    $vbsRunning = $false; $hvciRunning = $false
    if ($dg) {
        $vbsRunning = ($dg.VirtualizationBasedSecurityStatus -eq 2)
        $hvciRunning = (@($dg.SecurityServicesRunning) -contains 2)
    }
    $script:Facts.VbsRunning = $vbsRunning; $script:Facts.HvciRunning = $hvciRunning
    if ($RouteName -eq "Shim") {
        Add-Check "vbs" "VBS/Hyper-V（垫片路线可保留）" "Pass" "VBS运行=$vbsRunning HVCI=$hvciRunning；垫片路线不用关，代价是设备启动慢（单台 AR 3-5 分钟属正常）" ""
    } else {
        if ($vbsRunning) { Add-Check "vbs" "VBS 基于虚拟化的安全性" "NeedRestart" "正在运行，VirtualBox 5.2 拿不到 VT-x（错误40主因）" "备份后关 VBS 并整机重启，重启后自动续跑" }
        else { Add-Check "vbs" "VBS 基于虚拟化的安全性" "Pass" "未运行" "" }
        if ($hvciRunning) { Add-Check "hvci" "内存完整性 HVCI" "NeedRestart" "正在运行" "随关 VBS 一并关闭并重启" }
        else { Add-Check "hvci" "内存完整性 HVCI" "Pass" "未运行" "" }
    }
    $launch = ""
    try {
        $bcd = & bcdedit /enum "{current}" 2>$null | Out-String
        if ($bcd -match "hypervisorlaunchtype\s+(\S+)") { $launch = $Matches[1] }
    } catch { }
    $script:Facts.HypervisorLaunchType = $launch
    if ($RouteName -eq "Original" -and $launch -and $launch -ne "Off") {
        Add-Check "hypervisorlaunch" "hypervisorlaunchtype" "NeedRestart" "当前 $launch" "设为 off 并重启（与关 VBS 同批）"
    } elseif ($RouteName -eq "Original" -and -not $launch) {
        Add-Check "hypervisorlaunch" "hypervisorlaunchtype" "Unknown" "未设置（默认 auto）或读不到（需管理员）" "关 VBS 时一并设 off"
    } else {
        Add-Check "hypervisorlaunch" "hypervisorlaunchtype" "Pass" "当前 '$launch'" ""
    }

    # eNSP 本体
    $enspEntry = Find-App $entries "eNSP"
    $enspDir = $EnspPath
    if (-not $enspDir -and $enspEntry -and $enspEntry.InstallLocation) { $enspDir = $enspEntry.InstallLocation.TrimEnd("\") }
    if (-not $enspDir) {
        foreach ($p in @("C:\Program Files\Huawei\eNSP", "D:\Program Files\Huawei\eNSP", "E:\Network\Huawei\eNSP")) {
            if (Test-Path (Join-Path $p "eNSP_Client.exe")) { $enspDir = $p; break }
        }
    }
    $script:Facts.EnspDir = $enspDir
    if ($enspDir -and (Test-Path $enspDir)) {
        Add-Check "ensp" "eNSP 本体" "Pass" "$enspDir（版本 $($enspEntry.DisplayVersion)）" ""
    } else {
        Add-Check "ensp-missing" "eNSP 本体" "NeedInstall" "未找到 eNSP 安装" "先装配套软件（WinPcap>Wireshark>VirtualBox），最后装 eNSP 1.3（华为已停更，安装包自备并核对来源）"
    }

    # VirtualBox
    $vboxEntry = Find-App $entries "VirtualBox"
    $vboxDir = Get-RegValue "HKLM:\SOFTWARE\Oracle\VirtualBox" "InstallDir"
    if (-not $vboxDir) { $vboxDir = "C:\Program Files\Oracle\VirtualBox\" }
    $vboxManage = Join-Path $vboxDir "VBoxManage.exe"
    $vboxVer = ""
    if ($vboxEntry) { $vboxVer = [string]$vboxEntry.DisplayVersion }
    if (-not $vboxVer -and (Test-Path $vboxManage)) {
        try { $vboxVer = ((& $vboxManage --version 2>$null | Out-String).Trim() -replace "r\d+$", "") } catch { }
    }
    $script:Facts.VBoxDir = $vboxDir; $script:Facts.VBoxManage = $vboxManage; $script:Facts.VBoxVersion = $vboxVer
    $vboxVerdict = Test-VersionInMatrix "VirtualBox" $vboxVer $RouteName
    $m = $matrix.$RouteName.VirtualBox
    switch ($vboxVerdict) {
        "Pass"    { Add-Check "vbox-version" "VirtualBox 版本" "Pass" "$vboxVer 符合$RouteName 路线（$($m.Range)）" "" }
        "Missing" { Add-Check "vbox-version" "VirtualBox 版本" "NeedInstall" "未安装" "安装 $($m.Target)（见 L3）" }
        "TooNew"  { Add-Check "vbox-version" "VirtualBox 版本" "NeedInstall" "$vboxVer 对原版路线太新：eNSP 经 VBox52.dll 版本锁定 5.2，6/7 直接报不支持" "卸载现版重启后装 5.2.44，或改走垫片路线（-Route Shim）" }
        "TooOld"  { Add-Check "vbox-version" "VirtualBox 版本" "NeedInstall" "$vboxVer 对垫片路线太旧" "卸载现版重启后装 7.2.x，再按说明手动装垫片" }
        default   { Add-Check "vbox-version" "VirtualBox 版本" "Unknown" "版本 '$vboxVer' 无法判定" "手动核对版本矩阵" }
    }

    # Wireshark / WinPcap / Npcap
    $wsEntry = Find-App $entries "Wireshark"
    $wsVer = if ($wsEntry) { [string]$wsEntry.DisplayVersion } else { "" }
    $script:Facts.WiresharkVersion = $wsVer
    $wsVerdict = Test-VersionInMatrix "Wireshark" $wsVer $RouteName
    $m = $matrix.$RouteName.Wireshark
    switch ($wsVerdict) {
        "Pass"    { Add-Check "wireshark-version" "Wireshark 版本" "Pass" "$wsVer 符合$RouteName 路线（$($m.Range)）" "" }
        "Missing" { Add-Check "wireshark-version" "Wireshark 版本" "NeedInstall" "未安装（抓包功能需要）" "安装 $($m.Target)（见 L3）" }
        "TooNew"  { Add-Check "wireshark-version" "Wireshark 版本" "NeedInstall" "$wsVer 高于官方配套 2.6.6；新版自带 Npcap 可能顶掉 WinPcap" "原版路线建议换 2.6.6；或确认 Npcap 未开 WinPcap 兼容模式后保留并实测抓包" }
        default   { Add-Check "wireshark-version" "Wireshark 版本" "Unknown" "版本 '$wsVer'" "手动核对" }
    }
    # 抓包驱动：Npcap 必须有专属证据才算装了（v6 误判：WinPcap 4.1.0.2980 被报成 Npcap）
    $winpcapEntry = Find-App $entries "WinPcap"
    $npcapEntry = Find-App $entries "Npcap"
    $capEv = @{
        WinPcapEntry = [bool]$winpcapEntry
        WinPcapReg   = [bool](Test-Path "HKLM:\SOFTWARE\WinPcap")
        NpcapEntry   = [bool]$npcapEntry
        NpcapDir     = [bool](Test-Path (Join-Path $env:ProgramFiles "Npcap"))
        NpcapReg     = [bool](Test-Path "HKLM:\SOFTWARE\Npcap")
        NpcapSysDir  = [bool](Test-Path "$env:SystemRoot\System32\Npcap")
        WpcapDll     = [bool](Test-Path "$env:SystemRoot\System32\wpcap.dll")
        NpfService   = [bool](Get-Service -Name "npf" -ErrorAction SilentlyContinue)
    }
    $capVerdict = Get-CaptureDriverVerdict $capEv
    $script:Facts.CaptureEvidence = $capEv
    $winpcapVer = if ($winpcapEntry) { [string]$winpcapEntry.DisplayVersion } else { "" }
    if (-not $winpcapVer -and $capVerdict.WinPcapPresent) { $winpcapVer = "4.1.x(文件存在)" }
    $script:Facts.WinPcapVersion = $winpcapVer
    $wpVerdict = Test-VersionInMatrix "WinPcap" $winpcapVer $RouteName
    switch ($wpVerdict) {
        "Pass"      { Add-Check "winpcap-version" "WinPcap" "Pass" "$winpcapVer" "" }
        "Missing"   { Add-Check "winpcap-version" "WinPcap" "NeedInstall" "未安装（原版抓包依赖）" "安装真 WinPcap 4.1.3（见 L3）" }
        "NotNeeded" { Add-Check "winpcap-version" "WinPcap" "Pass" "新版路线不需要（当前 '$winpcapVer'）" "" }
        default     { Add-Check "winpcap-version" "WinPcap" "Unknown" "版本 '$winpcapVer'，注意 Npcap 兼容模式会冒充 WinPcap" "核对是否为真 4.1.3" }
    }
    $npcapVer = if ($npcapEntry) { [string]$npcapEntry.DisplayVersion } else { "" }
    if (-not $capVerdict.NpcapPresent) { $npcapVer = "" }
    $script:Facts.NpcapVersion = $npcapVer
    if ($RouteName -eq "Original") {
        if (-not $capVerdict.NpcapPresent) {
            Add-Check "npcap-version" "Npcap" "Pass" "原版路线未装 Npcap（无 Npcap 专属证据），正确" ""
        } elseif ($capVerdict.Coexist) {
            Add-Check "npcap-version" "Npcap" "Manual" "WinPcap 与 Npcap $npcapVer 共存；若 Npcap 开了 WinPcap 兼容模式会顶掉真 WinPcap" "确认兼容模式关闭；抓包异常时先卸载 Npcap、重启、装 WinPcap、再装 Wireshark 且不勾兼容模式"
        } else {
            Add-Check "npcap-version" "Npcap" "Manual" "原版路线只有 Npcap $npcapVer、没真 WinPcap；兼容模式会挡住真 WinPcap 安装" "先卸载 Npcap、重启、装 WinPcap 4.1.3、再装 Wireshark 且不勾兼容模式"
        }
    } else {
        $npVerdict = Test-VersionInMatrix "Npcap" $npcapVer $RouteName
        switch ($npVerdict) {
            "Pass"    { Add-Check "npcap-version" "Npcap" "Pass" "$npcapVer" "" }
            "Missing" {
                if ($capVerdict.NpcapPresent) { Add-Check "npcap-version" "Npcap" "Pass" "已装（有 Npcap 专属证据，版本读不到）" "" }
                else { Add-Check "npcap-version" "Npcap" "NeedInstall" "未安装（新版抓包需要）" "安装 1.90 或随 Wireshark 5.0.0 自带 1.89（见 L3）" }
            }
            default   { Add-Check "npcap-version" "Npcap" "Unknown" "版本 '$npcapVer'" "手动核对" }
        }
    }

    # WinPcap 安装冲突 DLL（原版路线 L1 可自动改名备份；垫片路线 Npcap DLL 属正常）
    $pcapVerdict = Get-PcapDllVerdict (Get-PcapDllInfo)
    $script:Facts.PcapConflictVerdict = $pcapVerdict.Verdict
    $script:Facts.PcapConflicts = @($pcapVerdict.Conflicts | ForEach-Object { $_.Path })
    if ($RouteName -eq "Shim") {
        Add-Check "winpcap-conflict" "WinPcap 安装冲突" "Pass" "垫片路线用 Npcap，packet.dll/wpcap.dll 属正常：$($pcapVerdict.Evidence)" ""
    } elseif ($pcapVerdict.Verdict -eq "Conflict") {
        Add-Check "winpcap-conflict" "WinPcap 安装冲突" "AutoFix" "冲突 DLL $($pcapVerdict.Conflicts.Count) 个：$($pcapVerdict.Evidence)" (Get-PcapConflictAdvice)
    } elseif ($pcapVerdict.Verdict -eq "Unknown") {
        Add-Check "winpcap-conflict" "WinPcap 安装冲突" "Unknown" $pcapVerdict.Evidence "DLL 存在但版本读不到，无法确认是否 Npcap 冒充；装 WinPcap 若提示已装更新版本，按办法手动改名 SysWOW64\packet.dll 后重装。"
    } else {
        Add-Check "winpcap-conflict" "WinPcap 安装冲突" "Pass" $pcapVerdict.Evidence ""
    }
    # Python 环境（VirtualBox Python 绑定报错提示，只警告不降档）
    $pyEnv = Get-PythonEnvInfo
    $script:Facts.PythonPresent = $pyEnv.PythonPresent; $script:Facts.Pywin32Present = $pyEnv.Pywin32Present
    if ((Get-PythonEnvVerdict $pyEnv.PythonPresent $pyEnv.Pywin32Present) -eq "Warn") {
        Add-Check "python-env" "Python 环境（VirtualBox 绑定）" "Warn" "已装 Python（$($pyEnv.PythonDirs -join '; ')）但未发现 pywin32，手动装 VirtualBox 可能报 Python Core/win32api 错误" (Get-PythonEnvAdvice)
    } else {
        Add-Check "python-env" "Python 环境（VirtualBox 绑定）" "Pass" "Python=$($pyEnv.PythonPresent) pywin32=$($pyEnv.Pywin32Present)，VirtualBox 安装不会因 Python 绑定报错（本软件静默安装亦已跳过该组件）" ""
    }

    # Host-Only 网卡（以 VBoxManage 名/描述为准）
    $hostOnlyName = ""; $hostOnlyIp = ""
    if (Test-Path $vboxManage) {
        try {
            $raw = & $vboxManage list hostonlyifs 2>$null | Out-String
            foreach ($block in ($raw -split "(\r?\n){2,}")) {
                if ($block -match "Name:\s*(.+)" ) {
                    $n = $Matches[1].Trim()
                    $ip = ""; if ($block -match "IPAddress:\s*(\S+)") { $ip = $Matches[1] }
                    if (-not $hostOnlyName) { $hostOnlyName = $n; $hostOnlyIp = $ip }
                }
            }
        } catch { }
    }
    $script:Facts.HostOnlyName = $hostOnlyName; $script:Facts.HostOnlyIp = $hostOnlyIp

    # .vbox 绑定名一致性（先算，后缀判定要结合它：绑定已适配时 # 后缀不算阻断）
    $bindingChecked = $false; $mismatch = @()
    if ($enspDir -and $hostOnlyName) {
        $bindingChecked = $true
        $vboxFiles = @(Get-ChildItem -Path (Join-Path $enspDir "vboxserver") -Recurse -Filter "*.vbox" -ErrorAction SilentlyContinue)
        foreach ($f in $vboxFiles) {
            try {
                $content = [IO.File]::ReadAllText($f.FullName)
                foreach ($mm in [regex]::Matches($content, 'HostOnlyInterface name="([^"]*)"')) {
                    if ($mm.Groups[1].Value -ne $hostOnlyName) { $mismatch += "$($f.Name):$($mm.Groups[1].Value)" }
                }
            } catch { }
        }
    }
    $script:Facts.BindingMismatch = $mismatch
    $suffixVerdict = Get-HostOnlySuffixVerdict $hostOnlyName $hostOnlyIp $bindingChecked $mismatch.Count
    $script:Facts.HostOnlySuffixVerdict = $suffixVerdict

    if (-not (Test-Path $vboxManage)) {
        Add-Check "hostonly-missing" "Host-Only 网卡" "Unknown" "VirtualBox 未装，无法查" "装好 VirtualBox 后重跑"
    } elseif (-not $hostOnlyName) {
        Add-Check "hostonly-missing" "Host-Only 网卡" "AutoFix" "无 Host-Only 网卡" "hostonlyif create 创建并设 192.168.56.1/24"
    } elseif ($hostOnlyIp -ne "192.168.56.1") {
        Add-Check "hostonly-ip" "Host-Only 网卡 IP" "AutoFix" "$hostOnlyName 当前 IP $hostOnlyIp" "设回 192.168.56.1/24"
    } elseif ($suffixVerdict -eq "SuffixAdapted") {
        Add-Check "hostonly" "Host-Only 网卡" "Pass" "$hostOnlyName $hostOnlyIp/24（名字带后缀=幽灵实例占名，但 *_Base 绑定名已适配一致，不影响启动；可选 B 清幽灵根治，非必须）" ""
    } else {
        Add-Check "hostonly" "Host-Only 网卡" "Pass" "$hostOnlyName $hostOnlyIp/24" ""
    }
    # 仅绑定未查清时后缀才需手动确认；绑定不一致走下面 L1，不再叠加 L4 阻断
    if ($suffixVerdict -eq "SuffixUnknownBinding") {
        Add-Check "ghost-adapter" "Host-Only 名字带后缀（绑定未查清）" "Manual" "实际名 '$hostOnlyName'，且没查到 *_Base 绑定名（eNSP 路径未知？），无法确认绑定是否已适配" "用 -EnspPath 指定 eNSP 目录重跑；绑定不一致时 L1 改绑定名，根治走 B 清幽灵实例（逐个确认）"
    }
    if ($bindingChecked) {
        if ($mismatch.Count -gt 0) {
            Add-Check "binding-mismatch" "*_Base 绑定名与实际网卡名" "AutoFix" "不一致 $($mismatch.Count) 处（期望 '$hostOnlyName'）" "备份后把 .vbox 绑定名改成实际名（05 可还原）"
        } else {
            Add-Check "binding" "*_Base 绑定名与实际网卡名" "Pass" "全部一致（$hostOnlyName）" ""
        }
    }

    # 进程：eNSP_Client 在跑=使用中（通过，绝不提议结束）；无 Client 的 VBoxHeadless/eNSP_VBoxServer 孤儿才算残留；VBoxSVC 正常后台服务不算
    $procs = @(Get-Process -Name "eNSP_Client", "eNSP_VBoxServer", "VBoxHeadless", "VBoxSVC" -ErrorAction SilentlyContinue)
    $procVerdict = Get-ProcessVerdict @($procs | ForEach-Object { $_.ProcessName })
    $script:Facts.EnspInUse = ($procVerdict.Verdict -eq "InUse")
    $script:Facts.ResidualProcs = @($procs | Where-Object { $_.ProcessName -in $procVerdict.Orphans } | ForEach-Object { "$($_.ProcessName)($($_.Id))" })
    if ($procVerdict.Verdict -eq "InUse") {
        Add-Check "ensp-inuse" "eNSP 进程" "Pass" "eNSP 使用中（$(@($procs | ForEach-Object { "$($_.ProcessName)($($_.Id))" }) -join ', ')），属正常占用" "要做修复先正常关闭 eNSP 再重跑本程序；只自查不受影响"
    } elseif ($procVerdict.Verdict -eq "Residual") {
        Add-Check "residual-procs" "残留进程" "AutoFix" ($script:Facts.ResidualProcs -join ", ") "无 eNSP 界面却有孤儿进程，确认无正在跑的实验后结束（VBoxSVC 是 VirtualBox 正常后台服务，不在结束名单）"
    } elseif ($procVerdict.VBoxSvcPresent) {
        $svcList = @($procs | Where-Object { $_.ProcessName -eq "VBoxSVC" } | ForEach-Object { "$($_.ProcessName)($($_.Id))" }) -join ", "
        Add-Check "residual-procs" "残留进程" "Pass" "仅 $svcList，VirtualBox 正常后台服务" "关 eNSP/VirtualBox 后常驻属正常，无害、会自动重启，不用结束"
    } else {
        Add-Check "residual-procs" "残留进程" "Pass" "无" ""
    }
    $busyPorts = @(); $busyByEnsp = $true
    foreach ($port in @(65510, 65511, 65514)) {
        try {
            $conn = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
            if ($conn) {
                $owner = Get-Process -Id $conn[0].OwningProcess -ErrorAction SilentlyContinue
                $ownerName = if ($owner) { $owner.ProcessName } else { "PID $($conn[0].OwningProcess)" }
                $busyPorts += "$port($ownerName)"
                if ($ownerName -notmatch "eNSP|VBox") { $busyByEnsp = $false }
            }
        } catch { }
    }
    if ($busyPorts.Count -eq 0) {
        Add-Check "ports" "eNSP 端口占用" "Pass" "65510/65511/65514 空闲" ""
    } elseif ($script:Facts.EnspInUse -and $busyByEnsp) {
        Add-Check "ports" "eNSP 端口占用" "Pass" "eNSP 使用中占用 $($busyPorts -join ', ')，属正常" ""
    } else {
        Add-Check "ports" "eNSP 端口占用" "AutoFix" ($busyPorts -join ", ") "只报告不杀未知进程；先正常退出 eNSP，仍占用则查 PID 是谁或重启"
    }

    # 蓝屏历史（近30天）：有蓝屏只警告（L4）不降档；读不到判未知不误报
    $bsod = Get-BsodHistory 30
    $script:Facts.BsodCount30d = $bsod.Count
    $script:Facts.BsodLatestTime = if ($bsod.LatestTime) { ([datetime]$bsod.LatestTime).ToString("yyyy-MM-dd HH:mm") } else { "" }
    $script:Facts.BsodLatestCode = [string]$bsod.LatestCode
    $bsodVerdict = Get-BsodVerdict $bsod.ReadOk $bsod.Count
    if ($bsodVerdict -eq "Pass") {
        Add-Check "bsod-history" "蓝屏历史（近30天）" "Pass" (Format-BsodEvidence $bsod) ""
    } elseif ($bsodVerdict -eq "Warn") {
        Add-Check "bsod-history" "蓝屏历史（近30天）" "Warn" (Format-BsodEvidence $bsod) (Get-BsodAdvice $RouteName)
    } else {
        Add-Check "bsod-history" "蓝屏历史（近30天）" "Unknown" (Format-BsodEvidence $bsod) "可靠性监视器（Win+R 输入 perfmon /rel）手工看最近 30 天有没有蓝屏（Windows 故障）记录。"
    }

    return $script:Checks
}

function Show-CheckTable {
    param($Checks)
    Write-Log ""
    Write-Log "自查结果（通过 / 警告 L4 不降档 / 可自动修 L1 / 需重启 L2 / 需下载安装 L3 / 需手动 L4 / 未知）：" "Cyan"
    foreach ($c in $Checks) {
        $color = @{ Pass = "Green"; Warn = "DarkYellow"; AutoFix = "Yellow"; NeedRestart = "Magenta"; NeedInstall = "Yellow"; Manual = "Red"; Unknown = "Gray" }[$c.Status]
        Write-Log (" [{0}] [{1}] {2} - {3}" -f $c.StatusText, $c.Level, $c.Name, $c.Evidence) $color
        if ($c.Status -ne "Pass" -and $c.Action) { Write-Log "        办法：$($c.Action)" }
    }
    $blocks = @($Checks | Where-Object { $_.Status -in @("NeedRestart", "NeedInstall", "Manual") }).Count
    $auto = @($Checks | Where-Object { $_.Status -eq "AutoFix" }).Count
    $unknown = @($Checks | Where-Object { $_.Status -eq "Unknown" }).Count
    $warn = @($Checks | Where-Object { $_.Status -eq "Warn" }).Count
    Write-Log ""
    if ($blocks -eq 0 -and $auto -eq 0) {
        Write-Log "结论：一档 可直接用（静态自查无阻断；警告 $warn 项不计阻断、不影响档位，见逐项办法；仍需开 eNSP 单台 AR 进命令行实测，未知 $unknown 项不算通过）" "Green"
        $tierValue = 1
    } elseif ($blocks -le 3) {
        Write-Log "结论：二档 可修复后用（可自动修 $auto 项，阻断类 $blocks 项，警告 $warn 项不影响档位，未知 $unknown 项）" "Yellow"
        $tierValue = 2
    } else {
        Write-Log "结论：三档 阻断较多（$blocks 项，警告 $warn 项不影响档位），先按分级逐项修；原版路线反复失败时考虑垫片路线或 NetLab" "Red"
        $tierValue = 3
    }
    if ($GuiMode) { Write-GuiMarker (Format-GuiMarker "TIER" $tierValue) }
    return $tierValue
}

function Write-AutoFixReport {
    param($Checks, [string]$RouteName, [int]$Tier)
    try {
        if (-not (Test-Path $script:ReportDir)) { New-Item -ItemType Directory -Path $script:ReportDir -Force | Out-Null }
        $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $jsonPath = Join-Path $script:ReportDir "autofix-$stamp.json"
        [PSCustomObject]@{
            GeneratedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"); ToolVersion = $script:Version
            Route = $RouteName; Tier = $Tier; Facts = $script:Facts; Checks = @($Checks)
        } | ConvertTo-Json -Depth 6 | Out-File -LiteralPath $jsonPath -Encoding utf8
        $rows = ($Checks | ForEach-Object {
            "<tr><td>$($_.StatusText)</td><td>$($_.Level)</td><td>$([Security.SecurityElement]::Escape($_.Name))</td><td>$([Security.SecurityElement]::Escape($_.Evidence))</td><td>$([Security.SecurityElement]::Escape($_.Action))</td></tr>"
        }) -join "`n"
        $html = "<!DOCTYPE html><html lang=`"zh-CN`"><head><meta charset=`"utf-8`"><title>eNSP 自查报告 $stamp</title><style>body{font-family:'Microsoft YaHei',sans-serif;margin:24px;line-height:1.6}table{border-collapse:collapse;width:100%}th,td{border:1px solid #d0d7de;padding:8px;text-align:left}</style></head><body><h1>eNSP 自查报告（v$($script:Version)，路线 $RouteName，结论 $Tier 档）</h1><p>生成 $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')。静态自查不等于 AR 实测通过。</p><table><tr><th>状态</th><th>分级</th><th>项目</th><th>证据</th><th>办法</th></tr>$rows</table></body></html>"
        $htmlPath = Join-Path $script:ReportDir "autofix-$stamp.html"
        $html | Out-File -LiteralPath $htmlPath -Encoding utf8
        Write-Log "报告已生成：$htmlPath / $jsonPath" "Green"
        if ($GuiMode) { Write-GuiMarker (Format-GuiMarker "REPORT" ("{0}|{1}" -f [IO.Path]::GetFullPath($jsonPath), [IO.Path]::GetFullPath($htmlPath))) }
    } catch { Write-Log "报告生成失败：$($_.Exception.Message)" "Red" }
}

# ================================================================ L1 低风险自动修
function Invoke-L1Fix {
    param($Checks, [string]$RouteName)
    if ($script:Facts.EnspInUse -and @($Checks | Where-Object { $_.Status -eq "AutoFix" }).Count -gt 0) {
        Write-Log "[L1] 检测到 eNSP 正在运行：为免影响正在跑的实验，L1 修复整体跳过。请保存拓扑、正常关闭 eNSP 后重跑本程序再修。" "Yellow"
        return
    }
    $vboxManage = $script:Facts.VBoxManage
    foreach ($c in @($Checks | Where-Object { $_.Status -eq "AutoFix" })) {
        switch ($c.Id) {
            "hostonly-missing" {
                if (-not (Test-Path $vboxManage)) { Write-Log "跳过建网卡：VirtualBox 未装，先做 L3。" "Yellow"; break }
                if (Confirm-Step "L1" "创建 Host-Only 网卡" "VBoxManage hostonlyif create，并设 IP 192.168.56.1/24" "新增一块虚拟网卡，短暂影响虚拟机网络" "hostonlyif remove 删掉即可") {
                    $out = & $vboxManage hostonlyif create 2>&1 | Out-String
                    Write-Log $out.Trim()
                    $name = ""
                    if ($out -match "Interface '([^']+)' was successfully created") { $name = $Matches[1] }
                    if ($name) {
                        & $vboxManage hostonlyif ipconfig $name --ip 192.168.56.1 --netmask 255.255.255.0 2>&1 | Out-String | ForEach-Object { Write-Log $_.Trim() }
                        Write-Log "已创建 $name 并设 192.168.56.1/24。若名字带 # 后缀，属幽灵实例占名，见 L4 说明。" "Green"
                    }
                }
            }
            "hostonly-ip" {
                $name = $script:Facts.HostOnlyName
                if (Confirm-Step "L1" "Host-Only IP 设回 192.168.56.1/24" "hostonlyif ipconfig `"$name`" --ip 192.168.56.1 --netmask 255.255.255.0" "该虚拟网卡网段变化，正在跑的设备需重启" "同命令改回原 IP $($script:Facts.HostOnlyIp)") {
                    & $vboxManage hostonlyif ipconfig $name --ip 192.168.56.1 --netmask 255.255.255.0 2>&1 | Out-String | ForEach-Object { Write-Log $_.Trim() }
                    Write-Log "IP 已设回 192.168.56.1/24。" "Green"
                }
            }
            "binding-mismatch" {
                $enspDir = $script:Facts.EnspDir; $target = $script:Facts.HostOnlyName
                if (Confirm-Step "L1" "改 *_Base 绑定名为实际网卡名" "备份 vboxserver 下 .vbox 后，把 HostOnlyInterface name 改成 '$target'（含快照与硬件两处）" "只改 eNSP 基础 VM 配置文件；eNSP 若重写 .vbox 则此路无效，转 L4 清幽灵" "跑 05-还原Base绑定名.bat 一键还原备份") {
                    $backupDir = Join-Path $script:ToolDir ("backup-vbox-{0}" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
                    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                    $changed = 0
                    foreach ($f in @(Get-ChildItem -Path (Join-Path $enspDir "vboxserver") -Recurse -Filter "*.vbox" -ErrorAction SilentlyContinue)) {
                        $content = [IO.File]::ReadAllText($f.FullName)
                        $conv = Convert-HostOnlyBinding $content $target
                        if ($conv.Count -gt 0 -and $conv.Content -ne $content) {
                            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $backupDir $f.Name) -Force
                            [IO.File]::WriteAllText($f.FullName, $conv.Content, (New-Object Text.UTF8Encoding $false))
                            $changed++; Write-Log "已改 $($f.FullName)（$($conv.Count) 处）"
                        }
                    }
                    Write-Log "绑定名改完 $changed 个文件，备份在 $backupDir（05 脚本可还原）。" "Green"
                }
            }
            "residual-procs" {
                if (Get-Process -Name "eNSP_Client" -ErrorAction SilentlyContinue) {
                    Write-Log "eNSP 已打开（使用中），不结束任何进程。关闭 eNSP 后重跑再处理残留。" "Yellow"; break
                }
                if (Confirm-Step "L1" "结束残留进程" "结束 $($script:Facts.ResidualProcs -join ', ')" "若有未保存拓扑/正在跑的实验会丢失" "重新打开 eNSP 即可") {
                    foreach ($p in @(Get-Process -Name "eNSP_VBoxServer", "VBoxHeadless" -ErrorAction SilentlyContinue)) {
                        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; Write-Log "已结束 $($p.ProcessName)($($p.Id))" } catch { Write-Log "结束失败 $($p.ProcessName)：$($_.Exception.Message)" "Yellow" }
                    }
                }
            }
            "winpcap-conflict" {
                $targets = @($script:Facts.PcapConflicts)
                if ($targets.Count -eq 0) { Write-Log "[L1] WinPcap 冲突清单为空，跳过。" "Yellow"; break }
                if (Confirm-Step "L1" "改名备份 WinPcap 冲突 DLL" "把 $($targets -join '、') 改名为 .old-时间戳 备份，解除 Npcap packet.dll 冒充新版 WinPcap，之后重装 WinPcap 4.1.3" "Npcap 兼容模式的抓包入口暂时失效（原版路线本就不用）；正在抓包的程序需先关闭" "把 .old-时间戳 文件改回原名即可还原（报告与日志记录对照表）") {
                    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
                    $renamed = @(); $failed = @()
                    foreach ($src in $targets) {
                        $dst = Get-PcapRenameTarget $src $stamp
                        try {
                            Rename-Item -LiteralPath $src -NewName ([IO.Path]::GetFileName($dst)) -ErrorAction Stop
                            $renamed += "$src -> $dst（还原：改回 $([IO.Path]::GetFileName($src))）"
                            Write-Log "已改名备份：$src -> $dst" "Green"
                        } catch {
                            $failed += $src
                            Write-Log "改名失败（未假装修好）：$src —— $($_.Exception.Message)。多半被占用或需管理员：关 Wireshark/eNSP/抓包程序，重启后以管理员重跑本程序，或手动改名后重装 WinPcap。" "Red"
                        }
                    }
                    $script:Facts.PcapRenamed = $renamed
                    if ($renamed.Count -gt 0) { Write-Log "还原方法：把上述 .old-$stamp 文件改回原名即恢复 Npcap 兼容 DLL。改名后请重装 WinPcap 4.1.3（L3/手动），再装 eNSP。" }
                    if ($failed.Count -gt 0) { Write-Log "[L1] WinPcap 冲突仍有 $($failed.Count) 个 DLL 未改名，复查会继续报冲突，按上面步骤处理后重跑。" "Yellow" }
                }
            }
            "ports" {
                Write-Log "[L1] 端口占用只报告不杀未知进程：$($c.Evidence)。先正常退出 eNSP；仍占用用任务管理器按 PID 查是谁，或重启后重跑。" "Yellow"
            }
        }
    }
}

# ================================================================ L3 下载/安装
function Invoke-L3Fix {
    param($Checks, [string]$RouteName)
    $need = @($Checks | Where-Object { $_.Status -eq "NeedInstall" })
    if ($need.Count -eq 0) { return }
    if (-not (Test-Path $script:InstallerDir)) { New-Item -ItemType Directory -Path $script:InstallerDir -Force | Out-Null }
    $map = @{ "vbox-version" = "VirtualBox"; "wireshark-version" = "Wireshark"; "winpcap-version" = "WinPcap"; "npcap-version" = "Npcap" }
    foreach ($c in $need) {
        if ($c.Id -eq "ensp-missing") {
            Write-Log "[L3] eNSP 本体缺失：华为已停更 eNSP 1.3，本程序不捆绑、不下载来路不明安装包。请自备官方/可信来源安装包，装序 WinPcap > Wireshark > VirtualBox > eNSP（eNSP 最后装，它会检查前三者）。" "Yellow"
            continue
        }
        $component = $map[$c.Id]
        $spec = Get-InstallerSpec $component $RouteName
        if (-not $spec) { continue }
        Write-Log ""
        Write-Log "---- [L3] $component 目标版本 $($spec.Target) ----" "Cyan"
        Write-Log " 官方页：$($spec.Page)"
        if ($spec.Url) { Write-Log " 官方直链：$($spec.Url)" }
        Write-Log " 静默参数：$(if ($spec.Silent) { $spec.Silent } else { '无（免费版需 GUI 手动点）' })"
        Write-Log " 注意：$($spec.Note)"
        Write-Log " 安装前：建还原点、关 eNSP/VirtualBox；有旧版先卸载并重启，不要混装（尤其 VirtualBox）。"
        $local = @(Get-ChildItem -Path $script:InstallerDir -Filter $spec.Pattern -ErrorAction SilentlyContinue | Select-Object -First 1)[0]
        $installerPath = ""
        if ($local) {
            $installerPath = $local.FullName
            Write-Log " installers\ 已有安装包：$installerPath（请确认来源为官方）"
        } elseif ($spec.Url) {
            if (Confirm-Step "L3" "下载 $component $($spec.Target)" "从官方直链下载到 installers\" "联网下载约几十到一百多 MB" "删掉下载文件即可") {
                $installerPath = Join-Path $script:InstallerDir ([IO.Path]::GetFileName(([Uri]$spec.Url).AbsolutePath))
                try {
                    Invoke-WebRequest -Uri $spec.Url -OutFile $installerPath -UseBasicParsing
                    Write-Log "下载完成：$installerPath（$([math]::Round((Get-Item $installerPath).Length/1MB,1)) MB）。请核对数字签名发布者再装。" "Green"
                } catch {
                    Write-Log "下载失败（可能离线）：$($_.Exception.Message)。把官方安装包放进 installers\ 后重跑本程序自动识别。" "Red"
                    $installerPath = ""
                }
            }
        } else {
            Write-Log " 无官方直链（归档/下载页需手动选）：打开 $($spec.Page) 下载 $($spec.Target)，放进 installers\（文件名匹配 $($spec.Pattern)）后重跑本程序。" "Yellow"
            continue
        }
        if ($installerPath -and (Test-Path $installerPath)) {
            $argsText = if ($spec.Silent) { "静默参数 $($spec.Silent)" } else { "GUI 安装，需手动点选" }
            if (Confirm-Step "L3" "安装 $component $($spec.Target)" "运行 $installerPath（$argsText）" "装驱动/网卡组件，可能短暂断网，装完可能需重启" "控制面板卸载该组件；系统还原点回退") {
                try {
                    if ($spec.Silent) {
                        $p = Start-Process -FilePath $installerPath -ArgumentList $spec.Silent -Wait -PassThru
                        Write-Log "安装进程退出码 $($p.ExitCode)（0/3010 常见为成功，3010 表示需重启）。"
                    } else {
                        $p = Start-Process -FilePath $installerPath -Wait -PassThru
                        Write-Log "GUI 安装结束，退出码 $($p.ExitCode)。"
                    }
                } catch { Write-Log "安装启动失败：$($_.Exception.Message)" "Red" }
            }
        }
    }
    if ($RouteName -eq "Shim") {
        Write-Log ""
        Write-Log "[垫片说明] 本程序不自动装垫片。手动步骤：1) 装好官方 VirtualBox 7.2.x 与原版 eNSP；2) 只从开源仓库 https://github.com/lbxaaa/ensp-vbox-shim 的 Releases 取整合包并核对说明；3) 备份 eNSP 目录后双击其 安装.bat（它放 VBox52.dll 垫片、写版本伪装注册表、给 VAR_Plugin.dll 打可逆补丁）；4) 先跑其 环境检查.bat 只读诊断；5) 单台 AR 验证，Hyper-V 开着时启动 3-5 分钟属正常。风险：第三方二进制补丁、非官方、可能被杀毒拦截、后续更新可能失效；还原用其 卸载.bat。未经浩平真机验证。" "Yellow"
    }
}

# ================================================================ L2 需重启（关 VBS）
function Invoke-L2Fix {
    param($Checks, [string]$RouteName)
    $need = @($Checks | Where-Object { $_.Status -eq "NeedRestart" })
    if ($need.Count -eq 0) { return $false }
    if (-not (Test-IsAdmin)) {
        Write-Log "[L2] 关 VBS 需要管理员权限：请用 eNSP自查自修复.bat（自动提权）重跑。" "Red"
        return $false
    }
    $what = "备份注册表 DeviceGuard 与 bcdedit 现状后：bcdedit /set hypervisorlaunchtype off；EnableVirtualizationBasedSecurity=0；内存完整性 HVCI 关闭"
    $impact = "必须整机重启才生效。重启后 WSL2/Docker/Windows 沙盒/Hyper-V 虚拟机暂时不能用，系统安全防护降低；VMware 一般不受影响"
    $rollback = "跑 03-回滚恢复VBS.bat（或 bcdedit /set hypervisorlaunchtype auto + 还原注册表备份）后重启；恢复后原版 eNSP 会再次被挡"
    if (-not (Confirm-Step "L2" "关闭 VBS/HVCI（需重启）" $what $impact $rollback)) {
        Write-Log "已跳过关 VBS。原版路线在 VBS 开着时 AR 大概率仍报错误40。" "Yellow"
        return $false
    }
    $backupDir = Join-Path $script:ToolDir ("backup-vbs-{0}" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    try { & reg export "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" (Join-Path $backupDir "DeviceGuard-backup.reg") /y 2>&1 | Out-Null } catch { }
    try { (& bcdedit /enum all 2>$null | Out-String) | Out-File (Join-Path $backupDir "bcdedit-enum.txt") -Encoding utf8 } catch { }
    Write-Log "备份已存 $backupDir"
    & bcdedit /set hypervisorlaunchtype off 2>&1 | Out-String | ForEach-Object { Write-Log $_.Trim() }
    & reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 0 /f 2>&1 | Out-String | ForEach-Object { Write-Log $_.Trim() }
    & reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v Enabled /t REG_DWORD /d 0 /f 2>&1 | Out-String | ForEach-Object { Write-Log $_.Trim() }
    $state = New-StateObject $RouteName @($need | ForEach-Object { $_.Id })
    Save-State $state
    Register-Resume | Out-Null
    Write-Log ""
    Write-Log "==== 必须重启 ====" "Magenta"
    Write-Log "关 VBS 已写入，但整机重启后才生效。重启登录后本程序会自动续跑：重查 VBS 是否已关、做剩余修复、验证。选稍后重启也可以，状态已保留，下次运行自动续。"
    if ($Unattended) {
        Write-Log "无人值守：60 秒后自动重启（取消请在 60 秒内运行 shutdown /a）。重启登录后自动续跑完成剩余修复。" "Magenta"
        & shutdown /r /t 60 /c "eNSP 自查自修复（无人值守）：关 VBS 后重启，登录后自动续跑。取消: shutdown /a"
        return $true
    }
    if ($GuiMode) {
        Write-GuiMarker (Format-GuiMarker "RESTART" ([ordered]@{
            title = "必须重启：关 VBS 已写入"
            what = "关 VBS 已写入（hypervisorlaunchtype off、EnableVirtualizationBasedSecurity=0、内存完整性 HVCI 关闭），必须整机重启才生效。应答 RESTART 将在 60 秒后重启（可运行 shutdown /a 取消），重启登录后自动续跑自查与剩余修复；其他应答/EOF 则稍后手动重启。"
            impact = "重启会关闭当前所有程序，请先保存工作；重启后 WSL2/Docker/Windows 沙盒/Hyper-V 虚拟机暂时不能用，系统安全防护降低，VMware 一般不受影响。"
            rollback = "稍后重启会保留续跑状态，手动整机重启登录后自动继续；想恢复 VBS 跑 03-回滚恢复VBS.bat 后重启（恢复后原版 eNSP 会再次被挡）。"
        }))
        $ans = Read-GuiAnswer
        Write-Log "GuiMode 重启应答：$(if ($ans) { $ans } else { '(EOF/空)' })"
    } elseif ([Console]::IsInputRedirected) { Write-Log "读不到输入，不自动重启。请手动重启后登录等待续跑，或再双击本程序。"; return $true }
    else { $ans = Read-Host "现在重启吗？输入 RESTART 立即重启（60 秒倒计时，可 shutdown /a 取消），其他任意键稍后手动重启" }
    if ($ans -eq "RESTART") {
        Write-Log "60 秒后重启。取消请在 60 秒内运行 shutdown /a。重启登录后自动续跑。" "Magenta"
        & shutdown /r /t 60 /c "eNSP 自查自修复：关 VBS 后重启，登录后自动续跑。取消: shutdown /a"
    } else {
        Write-Log "已保留状态与续跑项。方便时手动整机重启，登录后自动继续；或重启后双击本程序。" "Yellow"
    }
    return $true
}

# ================================================================ L4 需手动
function Show-L4Guidance {
    param($Checks)
    if ($Unattended -and @($Checks | Where-Object { $_.Status -eq "Manual" }).Count -gt 0) {
        Write-Log ""
        Write-Log "==== 无人值守跳过的 L4 需手动项（未修好，需按下面步骤手动处理，报告中已列明）====" "Yellow"
    }
    foreach ($c in @($Checks | Where-Object { $_.Status -eq "Warn" })) {
        Write-Log ""
        Write-Log "---- [警告 · 仅提示，不处理] $($c.Name) ----" "DarkYellow"
        Write-Log " 证据：$($c.Evidence)"
        Write-Log " 办法：$($c.Action)"
        Write-Log " （警告项仅提示，不处理：不计阻断、不影响档位，已在报告中列明。）" "DarkYellow"
    }
    foreach ($c in @($Checks | Where-Object { $_.Status -eq "Manual" })) {
        Write-Log ""
        Write-Log "---- [L4 需手动] $($c.Name) ----" "Red"
        Write-Log " 证据：$($c.Evidence)"
        switch ($c.Id) {
            "bios-virt" {
                Write-Log " 步骤：1) 保存工作，重启按 Del/F2/F12（看开机提示）进 BIOS/UEFI；2) 找 Virtualization / Intel VT-x / AMD SVM / SVM Mode 设 Enabled；3) F10 保存退出；4) 进 Windows 后重跑本程序。"
            }
            "ghost-adapter" {
                Write-Log " 步骤（根治，逐个确认，绝不自动删）：1) 先确认 L1 改绑定名是否已让 AR 能起，能起可暂不根治；2) 管理员 PowerShell 跑 pnputil /enum-devices /class Net /disconnected，找断开的 VirtualBox Host-Only 实例；3) 只删灰色/断开的那类：pnputil /remove-device `"<实例ID>`"（逐个核对，绝不删 WLAN/以太网/VMware）；4) 整机重启；5) 重跑本程序 L1 重建网卡，期望新名无后缀，再把绑定名改回无后缀（05 还原或重跑 L1）。"
                Write-Log " 也可以跑修复包 04-修复HostOnly网卡.bat 选 B 分支，它逐个展示实例 ID、输入 YES 才删。"
            }
            "npcap-version" { Write-Log " 办法：$($c.Action)" }
            default { Write-Log " 办法：$($c.Action)" }
        }
    }
    Write-Log ""
    Write-Log "[L4] 驱动签名拦截（-5657 等）：先建还原点，卸载 VirtualBox 重启后只装矩阵内一个版本；不要关驱动签名强制硬装旧驱动。日志签名细节看 eNSP-Doctor 报告。" "Yellow"
}

# ================================================================ 验证闭环
function Invoke-SmokeTest {
    $vboxManage = $script:Facts.VBoxManage
    if (-not (Test-Path $vboxManage)) { Write-Log "冒烟跳过：VBoxManage 不存在。" "Yellow"; return }
    $vms = ""
    try { $vms = & $vboxManage list vms 2>$null | Out-String } catch { }
    if ($vms -notmatch '"AR_Base"') {
        Write-Log "冒烟跳过：未注册 AR_Base（先开一次 eNSP 让它注册基础 VM）。请手动开 eNSP 单台 AR 验证。" "Yellow"
        return
    }
    # 冒烟永不静默（-Auto 也不跳）：直接启动基础 VM 需用户明确确认
    if (-not (Confirm-Step "L4" "冒烟测试：无头启动 AR_Base 30 秒" "VBoxManage startvm AR_Base --type headless，检测 running 后 poweroff" "短暂占用 CPU/内存；直接启动基础 VM 可能影响其快照状态，介意就跳过改手动验证" "poweroff 后无残留；异常时 VBoxManage controlvm AR_Base poweroff")) {
        Write-Log "已跳过冒烟。请开 eNSP 只启动一台 AR2220，进命令行才算修好。" "Yellow"
        return
    }
    $out = & $vboxManage startvm "AR_Base" --type headless 2>&1 | Out-String
    Write-Log $out.Trim()
    $running = $false
    for ($i = 0; $i -lt 15; $i++) {
        Start-Sleep -Seconds 2
        try {
            $info = & $vboxManage showvminfo "AR_Base" --machinereadable 2>$null | Out-String
            if ($info -match 'VMState="running"') { $running = $true; break }
            if ($info -match 'VMState="(poweroff|aborted)"') { break }
        } catch { }
    }
    if ($running) {
        Write-Log "冒烟通过：AR_Base 已 running。正在 poweroff。" "Green"
        & $vboxManage controlvm "AR_Base" poweroff 2>&1 | Out-String | ForEach-Object { Write-Log $_.Trim() }
        Write-Log "注意：冒烟只证明基础 VM 能起，最终以 eNSP 里单台 AR 进命令行 + 两台互联 ping 为准。"
    } else {
        Write-Log "冒烟失败：AR_Base 未进入 running。读最近 VBoxManage.log 尾部：" "Red"
        $logPath = Join-Path $script:Facts.EnspDir "vboxserver\log\VBoxManage.log"
        if (Test-Path $logPath) { Get-Content $logPath -Tail 20 | ForEach-Object { Write-Log "  $_" } }
        Write-Log "下一条建议：对照日志签名（Host-Only 名 / Hyper-V 占用 / -5607 / -5657）重跑自查，报告在 reports\。"
        try { & $vboxManage controlvm "AR_Base" poweroff 2>$null | Out-Null } catch { }
    }
}

# ================================================================ 主流程
if ($GuiMode) {
    # 重定向 stdout 下强制 UTF-8（无 BOM），保证标记 JSON 中文不乱码；设置失败不阻断
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }
    try { [Console]::InputEncoding = New-Object Text.UTF8Encoding $false } catch { }
    Write-GuiMarker (Format-GuiMarker "LOG" ([IO.Path]::GetFullPath($script:LogPath)))
}
Write-Log "==============================================" "Cyan"
Write-Log " eNSP 自查 + 自修复 v$($script:Version)" "Cyan"
Write-Log " 日志：$($script:LogPath)" "Cyan"
Write-Log "==============================================" "Cyan"
if (-not (Test-IsAdmin)) {
    Write-Log "当前非管理员：自查可跑，L2 关 VBS/L3 装软件/L1 建网卡可能失败。建议用 eNSP自查自修复.bat 提权重跑。" "Yellow"
}

# 续跑判定
$state = Load-State
$lastBoot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
if (-not $lastBoot) { $lastBoot = Get-Date }
$resumeAction = Get-ResumeAction $state $lastBoot
if ($resumeAction -eq "WaitReboot") {
    Write-Log "检测到待重启状态（$($state.CreatedAt) 写入，路线 $($state.Route)），但还没重启。关 VBS 必须整机重启才生效；重启登录后自动续跑，或现在手动重启。" "Magenta"
    if (-not $CheckOnly) {
        if ($GuiMode) { Write-GuiMarker (Format-GuiMarker "WAITREBOOT") }
        exit 10
    }
} elseif ($resumeAction -eq "ResumeAfterReboot") {
    Write-Log "检测到重启后续跑（路线 $($state.Route)，待办 $($state.PendingSteps -join ',')）。继续自查+剩余修复，完成后清除续跑项。" "Green"
    if ($Route -eq "Auto" -and $state.Route) { $Route = $state.Route }
}

# 路线判定
$entries0 = Get-UninstallEntries
$vboxEntry0 = Find-App $entries0 "VirtualBox"
$detected = Get-DetectedRoute $(if ($vboxEntry0) { [string]$vboxEntry0.DisplayVersion } else { "" })
if ($Route -eq "Auto") {
    if ($detected -ne "Unknown") {
        $Route = $detected
        Write-Log "路线自动判定：$Route（按已装 VirtualBox 版本）。可用 -Route Original/Shim 强制切换。"
    } elseif ($GuiMode -or [Console]::IsInputRedirected -or $Auto -or $Unattended) {
        $Route = "Original"
        if ($GuiMode) { Write-Log "GuiMode：路线未判定，不询问，默认 Original 原版路线（VirtualBox 5.2.44 组合）；GUI 可显式传 -Route Original/Shim。" "Yellow" }
        else { Write-Log "路线无法自动判定，默认原版路线（VirtualBox 5.2.44 组合）。想走新版垫片路线用 -Route Shim。" "Yellow" }
    } else {
        Write-Log "选路线：1=原版（VirtualBox 5.2.44+Wireshark 2.6.6+WinPcap 4.1.3，需关 VBS） 2=新版垫片（VirtualBox 7.2.x+垫片+Wireshark 5.0.0/Npcap，可保留 WSL2/Hyper-V 但启动慢，垫片手动装）"
        $pick = Read-Host "输入 1 或 2（回车=1）"
        $Route = if ($pick -eq "2") { "Shim" } else { "Original" }
    }
}
Write-Log "当前路线：$Route"

# 自查 + 完整检测报告
$checks = Invoke-SelfCheck $Route
$tier = Show-CheckTable $checks
Write-AutoFixReport $checks $Route $tier
$plan0 = Get-FixPlan $checks
if (-not $SkipDoctor -and ($CheckOnly -or $plan0.HasFixable)) {
    $doctor = Join-Path $script:ToolDir "eNSP-Doctor.ps1"
    if (Test-Path $doctor) {
        Write-Log ""
        Write-Log "复用检测 v1.9.1 生成完整报告（只读）..." "Cyan"
        try {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $doctor -ReportDir $script:ReportDir | Out-Null
            Write-Log "完整检测报告已生成到 reports\（eNSP-Doctor-*.html/json）。"
        } catch { Write-Log "完整检测运行失败：$($_.Exception.Message)" "Yellow" }
    }
}

if ($CheckOnly) {
    Write-Log ""
    Write-Log "只自查模式结束。修复：去掉 -CheckOnly 重跑，按 L1>L3>L2>L4 分级确认执行。"
    exit ($tier - 1)
}

# 修复范围：只修应该修的。通过项不重跑不重装；警告项仅提示，不处理。
$plan = Get-FixPlan $checks
if ($plan.Warns.Count -gt 0) {
    Write-Log "警告项仅提示，不处理（无影响、不降档）：$(@($plan.Warns | ForEach-Object { $_.Name }) -join '、')" "DarkYellow"
}
if (-not $plan.HasFixable) {
    Write-Log ""
    if ($plan.Manuals.Count -gt 0) {
        Write-Log "无需自动修复：没有可自动修的阻断项（通过项不重跑）。剩 $($plan.Manuals.Count) 项需手动，按自查表办法处理。" "Green"
        Show-L4Guidance $checks
    } else {
        Write-Log "无需修复：自查无阻断项，通过项不重跑、警告项仅提示。一键修复到此结束，不空跑。" "Green"
    }
    if ($resumeAction -eq "ResumeAfterReboot") { Clear-Resume }
    exit ($tier - 1)
}
Write-Log "本轮只修 $($plan.Fixable.Count) 项阻断：$(@($plan.Fixable | ForEach-Object { $_.Name }) -join '、')（通过项不重跑不重装）" "Cyan"

# 分级修复：L1 -> L3 -> 再查一遍补 L1 -> L2（最后，一次重启）-> L4 说明
Invoke-L1Fix $checks $Route
Invoke-L3Fix $checks $Route
$checks2 = Invoke-SelfCheck $Route
if (@($checks2 | Where-Object { $_.Status -eq "AutoFix" }).Count -gt 0) {
    Write-Log ""
    Write-Log "L3 后复查仍有 L1 项，补做一轮：" "Cyan"
    Invoke-L1Fix $checks2 $Route
    $checks2 = Invoke-SelfCheck $Route
}
$needReboot = Invoke-L2Fix $checks2 $Route
Show-L4Guidance $checks2

if ($needReboot) {
    Write-Log ""
    Write-Log "本轮到此：已写入关 VBS 并安排重启续跑。重启登录后自动继续，不要在重启前反复试 AR（还没生效）。" "Magenta"
    exit 10
}

# 验证闭环
Write-Log ""
Write-Log "==== 修复后复查 ====" "Cyan"
$finalChecks = Invoke-SelfCheck $Route
$finalTier = Show-CheckTable $finalChecks
Write-AutoFixReport $finalChecks $Route $finalTier
if ($resumeAction -eq "ResumeAfterReboot") { Clear-Resume }
Invoke-SmokeTest
Write-Log ""
Write-Log "最后一步（必须人工确认）：开 eNSP 只启动一台 AR2220，能进 <Huawei> 命令行，再拖一台交换机互联 ping 通，才算这台电脑修好。回滚：绑定名 05、VBS 03、软件卸载+还原点。"
exit ($finalTier - 1)
