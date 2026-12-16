<#
.SYNOPSIS
  04 修复 Host-Only 网卡：以 VBoxManage list hostonlyifs 的 Name 为准，必须存在名字恰为无后缀「VirtualBox Host-Only Ethernet Adapter」且 192.168.56.1/24 才算通过。VBoxManage 认的是驱动实例名/InterfaceDescription，改 Windows 连接名（Rename-NetAdapter）去不掉描述后缀（v4 真机实锤）；只要 VBoxManage 名带 # 后缀，哪怕 Windows Name 已无后缀，也判未修好，走删除重建 hostonlyif 让新实例描述无后缀。改连接名只作辅助。v5 实锤（2026-12-16 21:43）：remove #2 后 create 新网卡仍叫 #2、IP 变 192.168.103.1，幽灵设备实例占着无后缀名。此时两条分支：A 改各 *_Base 的 .vbox 绑定名为实际后缀名（可逆、默认推荐先快速验证）；B 用 pnputil 清断开的幽灵实例后重建（根治）。只动 VirtualBox 虚拟网卡与 eNSP 的 .vbox 绑定名（先备份）。
.DESCRIPTION
  eNSP 修复包 v5。管理员权限 + 输入 YES 才执行，全程日志 logs/。
  不关防火墙/UAC、不卸载软件、不自动重启。
#>
param([string]$EnspPath = "")
$script:StepName = "04-FixHostOnly"
$ErrorActionPreference = "Continue"
$script:ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $script:ScriptDir) { $script:ScriptDir = (Get-Location).Path}
$script:LogDir = Join-Path $script:ScriptDir "logs"
if (-not (Test-Path $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null}
$script:LogFile = Join-Path $script:LogDir ("{0}-{1}.log" -f $script:StepName, (Get-Date -Format "yyyyMMdd-HHmmss"))

function Write-Log {
param([string]$Text = "", [string]$Color = "Gray")
Write-Host $Text -ForegroundColor $Color
try { Add-Content -Path $script:LogFile -Value $Text -Encoding UTF8} catch {}
}

function Test-IsAdmin {
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($id)
return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Admin {
if (-not (Test-IsAdmin)) {
Write-Log "当前不是管理员权限。请右键本.bat 文件，选择「以管理员身份运行」。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 5
}
Write-Log "管理员权限：已确认" "Green"
}

function Confirm-Yes {
param([string]$Prompt)
Write-Log ""
Write-Log $Prompt "Yellow"
$answer = Read-Host "确认执行请输入 YES（大写），其他任意输入取消"
if ($answer -ne "YES") {
Write-Log "已取消，没有做任何修改。" "Yellow"
Write-Log "日志：$($script:LogFile)"
exit 0
}
Write-Log "用户已输入 YES，开始执行。" "Green"
}

function Get-RegDword {
param([string]$Path, [string]$Name)
try {
$item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop
return [int]$item.$Name
} catch { return $null}
}

function Get-VbsStateText {
try {
$dg = Get-CimInstance -Namespace "root\Microsoft\Windows\DeviceGuard" -ClassName Win32_DeviceGuard -ErrorAction Stop
$running = @($dg.SecurityServicesRunning) -join ","
return "VBS状态=$($dg.VirtualizationBasedSecurityStatus)（0关/1已启用未运行/2正在运行）；SecurityServicesRunning=[$running]（1=Credential Guard，2=HVCI内存完整性）"
} catch {
return "Win32_DeviceGuard 读取失败：$($_.Exception.Message)"
}
}

$script:DgKey = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard"
$script:HvciKey = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity"

Write-Log "==== 04 修复 Host-Only 网卡（eNSP 修复包 v5）====" "Cyan"
Write-Log "本步只动 VirtualBox Host-Only 虚拟网卡，绝不动真实网卡（以太网/Wi-Fi/VMware 网卡）。"
Assert-Admin

# 定位 VBoxManage
$vboxManage = $null
try {
$installDir = (Get-ItemProperty -Path "HKLM:\SOFTWARE\Oracle\VirtualBox" -Name "InstallDir" -ErrorAction Stop).InstallDir
$candidate = Join-Path $installDir "VBoxManage.exe"
if (Test-Path $candidate) { $vboxManage = $candidate}
} catch {}
if (-not $vboxManage) {
foreach ($p in @("C:\Program Files\Oracle\VirtualBox\VBoxManage.exe", "C:\Program Files (x86)\Oracle\VirtualBox\VBoxManage.exe")) {
if (Test-Path $p) { $vboxManage = $p; break}
}
}
if (-not $vboxManage) {
Write-Log "找不到 VBoxManage.exe，VirtualBox 可能没装好。请先修复安装 VirtualBox 5.2.44（不要混装 7.x），再重跑本步。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 9
}
Write-Log "VBoxManage：$vboxManage" "Green"
$verOut = & $vboxManage --version 2>&1 | Out-String
Write-Log "VirtualBox 版本：$($verOut.Trim())"

function Get-HostOnlyIfs {
$out = & $vboxManage list hostonlyifs 2>&1 | Out-String
$script:LastListOutput = $out
$ifs = @(); $cur = $null
foreach ($line in ($out -split "`r?`n")) {
if ($line -match "^Name:\s+(.+)$") {
if ($cur) { $ifs += $cur}
$cur = [PSCustomObject]@{ Name = $Matches[1].Trim(); IPAddress = ""; NetworkMask = ""; Status = ""}
} elseif ($cur -and $line -match "^IPAddress:\s+(.+)$") { $cur.IPAddress = $Matches[1].Trim()}
elseif ($cur -and $line -match "^NetworkMask:\s+(.+)$") { $cur.NetworkMask = $Matches[1].Trim()}
elseif ($cur -and $line -match "^Status:\s+(.+)$") { $cur.Status = $Matches[1].Trim()}
}
if ($cur) { $ifs += $cur}
return $ifs
}

function Show-NextSteps {
Write-Log ""
Write-Log "" "Yellow"
Write-Log "1) 先确认已完成 02 步并重启，msinfo32 里 VBS 为「未启用」。VBoxSup 驱动缺失常是被 VBS/内存完整性拦下，关 VBS 重启后可能自愈。"
Write-Log "2) 若仍失败：以管理员身份对 VirtualBox 5.2.44 安装包选「修复」（Repair），不要卸载重装、不要混装 VirtualBox 7.x（会和 eNSP 的 5.2 适配冲突）。"
Write-Log "3) 检查杀毒/火绒等是否拦截了 VBoxSup.sys 或虚拟网卡驱动安装，在拦截记录里放行后重试。"
Write-Log "4) 检查 C:\Windows\System32\drivers\VBoxSup.sys 是否出现；仍缺失就把本日志和检测报告一起反馈，再议垫片路线。"
}

$script:ExactHostOnlyName = "VirtualBox Host-Only Ethernet Adapter"

function Get-HostOnlyNameVerdict {
param([string[]]$Names = @())
$clean = @($Names | Where-Object { $_ -and $_.Trim() } | ForEach-Object { $_.Trim() })
$exact = @($clean | Where-Object { $_ -eq $script:ExactHostOnlyName })
$suffix = @($clean | Where-Object { $_ -match "^VirtualBox Host-Only Ethernet Adapter #\d+$" })
$verdict = "Missing"
if ($exact.Count -gt 0) { $verdict = "Exact" }
elseif ($suffix.Count -gt 0) { $verdict = "SuffixOnly" }
return [PSCustomObject]@{ Verdict = $verdict; HasExact = ($exact.Count -gt 0); SuffixNames = $suffix }
}

function Show-Ifs {
param($List, [string]$Title)
Write-Log $Title
foreach ($i in @($List)) { Write-Log " - $($i.Name)，IP=$($i.IPAddress)，掩码=$($i.NetworkMask)，状态=$($i.Status)"}
}

function Show-GhostInstanceSteps {
Write-Log "" "Yellow"
Write-Log "幽灵设备实例清理（重建后名字仍带 # 后缀，说明旧的 VirtualBox Host-Only 设备实例还占着无后缀名；本脚本不会自动删设备）：" "Yellow"
Write-Log "1) 先关掉 eNSP 和 VirtualBox（包括托盘/任务管理器里的 VirtualBox、VBoxHeadless），不要在设备运行时删实例。"
Write-Log "2) 设备管理器 > 查看 > 显示隐藏的设备 > 网络适配器，找灰色的 VirtualBox Host-Only Ethernet Adapter（及带 #2/#3 的灰色项），逐个右键「卸载设备」（只删这一类灰色 VirtualBox Host-Only 幽灵实例，绝不删 WLAN/以太网/VMware 网卡；若有「删除此设备的驱动程序」复选框，不要勾）。"
Write-Log "3) Win+R 输入 ncpa.cpl 核对：不应再有残留的 VirtualBox Host-Only 连接；有就截图记录，不要手动删真实网卡。"
Write-Log "4) 整机重启一次，再重跑本脚本（04）：它会重新 hostonlyif create，期望新实例描述为无后缀名，再设 192.168.56.1/24 并读回验证。"
Write-Log "5) 重启后重建仍带后缀，就把本日志和设备管理器截图一起反馈，不要反复删建。"
}

function Write-AdapterDiagnostic {
# 真机实锤（v2，2026-12-16 21:39）：VBoxManage 显示「...Adapter #2」，但
# Rename-NetAdapter -Name "...#2" 报找不到 MSFT_NetAdapter 对象。
# 说明 Windows 侧网卡 Name 不是 VBoxManage 里的名字（可能叫「以太网 x」或隐藏），
# VBoxManage 的名字来自驱动实例/描述。v4 实锤：改连接名后 Name 无后缀、
# InterfaceDescription 仍带 #2，AR 仍错误40。诊断必须把全部网卡
# Name/InterfaceDescription/Status/InterfaceGuid 打进日志，再按描述定位。
try {
$all = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop)
} catch {
Write-Log "Get-NetAdapter -IncludeHidden 读取失败：$($_.Exception.Message)" "Red"
return $null
}
Write-Log "Windows 全部网卡诊断（Get-NetAdapter -IncludeHidden，共 $($all.Count) 块）："
foreach ($a in $all) {
Write-Log " - Name=「$($a.Name)」 InterfaceDescription=「$($a.InterfaceDescription)」 Status=$($a.Status) InterfaceGuid=$($a.InterfaceGuid) ifIndex=$($a.ifIndex)"
}
return $all
}

function Get-WindowsHostOnlyCandidates {
param($Adapters)
if (-not $Adapters) { return @() }
return @($Adapters | Where-Object { $_.InterfaceDescription -like "*VirtualBox Host-Only*" })
}

function Sync-WindowsAdapterName {
# 辅助步骤（非主修复）：VBoxManage 已是无后缀名时，若 Windows 连接名还不一致
# （如叫「以太网 x」），顺手改成无后缀名方便对照。改连接名去不掉
# InterfaceDescription 的 # 后缀（v4 真机实锤），失败也不判修复失败。
$all = Write-AdapterDiagnostic
if ($null -eq $all) { Write-Log "辅助改连接名跳过：网卡诊断读取失败。" "Yellow"; return }
$candidates = @(Get-WindowsHostOnlyCandidates $all)
foreach ($c in $candidates) {
Write-Log "Windows 侧候选：Name=「$($c.Name)」 InterfaceDescription=「$($c.InterfaceDescription)」 Status=$($c.Status)"
}
$exactDesc = @($candidates | Where-Object { $_.InterfaceDescription -eq $script:ExactHostOnlyName })
if ($exactDesc.Count -eq 0) {
Write-Log "Windows 侧没有 InterfaceDescription 为无后缀名的网卡，辅助改连接名跳过（以 VBoxManage 判定为准）。" "Yellow"
return
}
$candidate = @($exactDesc | Sort-Object @{ Expression = { if ($_.Status -eq "Up") { 0 } else { 1 } } })[0]
if ($candidate.Name -eq $script:ExactHostOnlyName) {
Write-Log "Windows 连接名已是无后缀名，与 VBoxManage 一致，无需辅助改名。" "Green"
return
}
$occupying = @($all | Where-Object { $_.Name -eq $script:ExactHostOnlyName })
if ($occupying.Count -gt 0) {
Write-Log "已有网卡占着无后缀连接名（InterfaceDescription=「$($occupying[0].InterfaceDescription)」），辅助改连接名跳过，不影响 VBoxManage 判定。" "Yellow"
return
}
Write-Log "辅助：把 Windows 连接名「$($candidate.Name)」改成无后缀名（只改连接名，不改驱动描述）。"
Confirm-Yes "确认把 Windows 连接名「$($candidate.Name)」改名为「$($script:ExactHostOnlyName)」吗？（辅助步骤，只改这一块 VirtualBox 虚拟网卡）"
try {
Rename-NetAdapter -Name $candidate.Name -NewName $script:ExactHostOnlyName -ErrorAction Stop
Write-Log "Windows 连接名已改成无后缀名。" "Green"
} catch {
Write-Log "辅助改连接名失败（不影响主判定）：$($_.Exception.Message)" "Yellow"
}
}

function Get-EnspDir {
# eNSP 路径：优先 -EnspPath 参数，其次注册表卸载项 InstallLocation，
# 最后才试常见候选（不写死盘符为唯一来源）。返回含 vboxserver 的目录。
$candidates = @()
if ($EnspPath) { $candidates += $EnspPath }
foreach ($key in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
"HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall",
"HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall")) {
try {
foreach ($sub in @(Get-ChildItem -Path $key -ErrorAction Stop)) {
try {
$props = Get-ItemProperty -Path $sub.PSPath -ErrorAction Stop
if ($props.DisplayName -like "*eNSP*" -and $props.InstallLocation) { $candidates += [string]$props.InstallLocation }
} catch {}
}
} catch {}
}
foreach ($c in $candidates) {
if (-not $c) { continue }
$dir = $c.Trim().TrimEnd("\")
if ((Split-Path -Leaf $dir) -ieq "vboxserver") { $dir = Split-Path -Parent $dir }
if (Test-Path (Join-Path $dir "vboxserver")) { return $dir }
}
return $null
}

function Invoke-BranchA {
# 分支 A（默认推荐先快速验证，可逆）：把各 *_Base 的 .vbox 里
# HostOnlyInterface name 从无后缀名改成实际后缀名（如 #2），快照与硬件
# 两处都改；先整份备份到 backup-vbox-时间戳，可用 05 脚本一键还原。
# 若 eNSP 启动时重写 .vbox 把绑定名改回无后缀，此路无效，转分支 B。
param([string]$TargetName)
Write-Log "" "Yellow"
Write-Log "分支 A：改 *_Base 绑定名为实际网卡名「$TargetName」（可逆，先备份 .vbox）。" "Yellow"
$enspDir = Get-EnspDir
if (-not $enspDir) {
Write-Log "找不到 eNSP 安装目录（注册表卸载项无 InstallLocation 或其下无 vboxserver）。请用参数指定：04-修复HostOnly网卡.ps1 -EnspPath <eNSP安装目录>，或改走分支 B。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 12
}
Write-Log "eNSP 目录：$enspDir"
$running = @(Get-Process -Name "eNSP_Client","eNSP_VBoxServer","VirtualBox","VBoxHeadless" -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
Write-Log "检测到仍在运行的进程：$(($running | ForEach-Object { $_.Name }) -join '、')。改 .vbox 前必须先关掉 eNSP 和 VirtualBox，否则改动会被覆盖；本脚本不会替你杀进程，请关掉后重跑。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 12
}
$baseNames = @("AR_Base","WLAN_AC_Base","WLAN_AP_Base","WLAN_AD_Base","WLAN_SAP_Base")
$vboxFiles = @()
foreach ($b in $baseNames) {
$f = Join-Path $enspDir ("vboxserver\{0}\{0}.vbox" -f $b)
if (Test-Path $f) { $vboxFiles += [PSCustomObject]@{ Base = $b; Path = $f } }
else { Write-Log "未找到 $f，跳过（该 Base 可能未注册）。" "Yellow" }
}
if ($vboxFiles.Count -eq 0) {
Write-Log "vboxserver 下一个 *_Base 的 .vbox 都没找到，先在 eNSP 里注册设备，或改走分支 B。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 12
}
Confirm-Yes "确认备份并把 $($vboxFiles.Count) 个 *_Base 的 .vbox 绑定名改成「$TargetName」，并把该网卡 IP 设回 192.168.56.1/24 吗？"
$backupDir = Join-Path $script:ScriptDir ("backup-vbox-{0}" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$totalReplaced = 0
foreach ($item in $vboxFiles) {
$destDir = Join-Path $backupDir $item.Base
New-Item -ItemType Directory -Path $destDir -Force | Out-Null
Copy-Item -Path $item.Path -Destination (Join-Path $destDir (Split-Path -Leaf $item.Path)) -Force
$content = [System.IO.File]::ReadAllText($item.Path, [System.Text.Encoding]::UTF8)
$pattern = '(<HostOnlyInterface\s+name=")VirtualBox Host-Only Ethernet Adapter(?: #\d+)?(")'
$count = ([regex]::Matches($content, $pattern)).Count
if ($count -gt 0) {
$newContent = [regex]::Replace($content, $pattern, ('${1}' + $TargetName + '${2}'))
[System.IO.File]::WriteAllText($item.Path, $newContent, $utf8NoBom)
}
$totalReplaced += $count
Write-Log "$($item.Base)：备份完成，HostOnlyInterface 绑定名替换 $count 处（快照与硬件两处都在内）。"
}
# 记录备份清单供 05 还原脚本定位
$manifest = [PSCustomObject]@{ EnspDir = $enspDir; TargetName = $TargetName; Files = @($vboxFiles | ForEach-Object { $_.Path }) }
$manifest | ConvertTo-Json | Set-Content -Path (Join-Path $backupDir "manifest.json") -Encoding UTF8
Write-Log "备份目录：$backupDir（还原：双击 05-还原Base绑定名.bat，或把备份里各 .vbox 拷回原位）" "Green"
if ($totalReplaced -eq 0) {
Write-Log "警告：所有 .vbox 里都没找到 HostOnlyInterface 绑定名，分支 A 没改到东西，请把日志反馈或改走分支 B。备份仍保留。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 12
}
$out = & $vboxManage hostonlyif ipconfig $TargetName --ip 192.168.56.1 --netmask 255.255.255.0 2>&1 | Out-String
Write-Log "VBoxManage hostonlyif ipconfig「$TargetName」输出：$($out.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "IP 设回 192.168.56.1/24 失败（退出码 $LASTEXITCODE）。绑定名已改、备份在 $backupDir；先停下反馈日志，不要反复改。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 10
}
$final = @(Get-HostOnlyIfs)
Show-Ifs $final "分支 A 后 Host-Only 网卡（VBoxManage list hostonlyifs）："
$good = @($final | Where-Object { $_.Name -eq $TargetName -and $_.IPAddress -eq "192.168.56.1" -and $_.NetworkMask -eq "255.255.255.0" })
if ($good.Count -eq 0) {
Write-Log "读回验证未通过：「$TargetName」+ 192.168.56.1/24 没同时满足。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 10
}
Write-Log "分支 A 完成：*_Base 绑定名已改为「$TargetName」且 IP 192.168.56.1/24（共替换 $totalReplaced 处）。" "Green"
Write-Log "下一步：打开 eNSP 单台启动 AR2220 验证。注意：若 eNSP 启动时重写 .vbox 把绑定名改回无后缀、AR 仍错误40，说明分支 A 被覆盖无效，转分支 B 清幽灵实例根治；还原绑定名跑 05-还原Base绑定名.bat。"
Write-Log "日志：$($script:LogFile)"
exit 0
}

function Get-GhostHostOnlyDevices {
# 只列断开的 VirtualBox Host-Only 设备实例（幽灵项）。pnputil 输出语言
# 随系统而变，按空行分块、块内含 VirtualBox Host-Only 且能提取实例 ID
# 才算候选；/disconnected 保证不碰正在 Up 的真实网卡。
$out = & pnputil /enum-devices /class Net /disconnected 2>&1 | Out-String
$script:LastPnputilOutput = $out
$devices = @()
foreach ($block in ($out -split "(\r?\n){2,}")) {
if ($block -notmatch "VirtualBox Host-Only") { continue }
$idMatch = [regex]::Match($block, "(?m)([A-Za-z][A-Za-z0-9]*\\[^\s:]+\\[^\s:]+)\s*$")
if (-not $idMatch.Success) {
$idMatch = [regex]::Match($block, "(ROOT\\NET\\\d+|SWD\\[^\s]+|USB\\[^\s]+)")
}
if (-not $idMatch.Success) { continue }
$descMatch = [regex]::Match($block, "VirtualBox Host-Only[^\r\n]*")
$devices += [PSCustomObject]@{ InstanceId = $idMatch.Groups[1].Value.Trim(); Description = $descMatch.Value.Trim() }
}
return $devices
}

function Invoke-BranchB {
# 分支 B（根治）：清断开的幽灵 VirtualBox Host-Only 设备实例，
# 再 remove 后缀网卡 + create，期望新实例无后缀。逐个 YES 确认，
# 绝不删 Up 的真实网卡/VMware/WLAN（只删 /disconnected 且描述匹配项）。
param([string]$TargetName)
Write-Log "" "Yellow"
Write-Log "分支 B：清幽灵设备实例后重建（根治）。先关掉 eNSP 和 VirtualBox。" "Yellow"
$running = @(Get-Process -Name "eNSP_Client","eNSP_VBoxServer","VirtualBox","VBoxHeadless" -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
Write-Log "检测到仍在运行的进程：$(($running | ForEach-Object { $_.Name }) -join '、')。请先关掉它们再继续；本脚本不会替你杀进程。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 12
}
$ghosts = @(Get-GhostHostOnlyDevices)
Write-Log "pnputil /enum-devices /class Net /disconnected 原始输出（留档）："
Write-Log $script:LastPnputilOutput
if ($ghosts.Count -eq 0) {
Write-Log "没列出断开的 VirtualBox Host-Only 幽灵实例。可能 pnputil 输出格式不同或幽灵项不在 Net 类；先停下，把本日志反馈，不要手动乱删设备。可先走分支 A 快速验证。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 12
}
Write-Log "找到 $($ghosts.Count) 个断开的 VirtualBox Host-Only 实例（幽灵候选）："
foreach ($g in $ghosts) { Write-Log " - 实例 ID：$($g.InstanceId)；描述：$($g.Description)" }
foreach ($g in $ghosts) {
Confirm-Yes "确认删除幽灵实例「$($g.InstanceId)」（$($g.Description)，已断开）吗？只删这一项，不删 Up 的真实网卡/VMware/WLAN。"
$out = & pnputil /remove-device $g.InstanceId 2>&1 | Out-String
Write-Log "pnputil /remove-device「$($g.InstanceId)」输出：$($out.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "删除幽灵实例失败（退出码 $LASTEXITCODE），先停下反馈日志，不要手动删真实网卡。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 11
}
}
Write-Log "幽灵实例已清，接着删除后缀网卡「$TargetName」并重建。" "Green"
return @(Invoke-RebuildHostOnly @($TargetName))
}

function Invoke-RebuildHostOnly {
# 主修复分支：VBoxManage 名带 # 后缀时删除重建，只删指定的 VirtualBox 虚拟网卡，再创建。
# 返回重建后的 VBoxManage 网卡列表；失败时直接退出并给下一步。
param([string[]]$RemoveNames)
Write-Log "" "Yellow"
Write-Log "删除重建前请先关掉 eNSP 和 VirtualBox（包括托盘图标和正在运行的设备），否则删除可能失败或被占用。" "Yellow"
$running = @(Get-Process -Name "eNSP_Client","eNSP_VBoxServer","VirtualBox","VBoxHeadless" -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
Write-Log "检测到仍在运行的进程：$(($running | ForEach-Object { $_.Name }) -join '、')。请先关掉它们再继续；本脚本不会替你杀进程。" "Red"
}
Write-Log "重建分支：删除 VBoxManage 里的带后缀网卡「$($RemoveNames -join '、')」后重新创建一块 Host-Only 网卡。" "Yellow"
Write-Log "只删这一块 VirtualBox 虚拟网卡，绝不动以太网/Wi-Fi/VMware 真实网卡；eNSP 设备网络会短暂不可用，建好设回 192.168.56.1/24。"
Confirm-Yes "确认删除「$($RemoveNames -join '、')」并重新创建 VirtualBox Host-Only 网卡吗？"
foreach ($name in $RemoveNames) {
$out = & $vboxManage hostonlyif remove $name 2>&1 | Out-String
Write-Log "VBoxManage hostonlyif remove 「$name」输出：$($out.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "删除 Host-Only 网卡「$name」失败（退出码 $LASTEXITCODE），先停下，不要手动删真实网卡。" "Red"
Show-GhostInstanceSteps
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 11
}
}
Start-Sleep -Seconds 2
$out = & $vboxManage hostonlyif create 2>&1 | Out-String
Write-Log "VBoxManage hostonlyif create 输出：$($out.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "重新创建 Host-Only 网卡失败（退出码 $LASTEXITCODE）。常见原因：VBoxSup 驱动缺失/被拦截，或 VBS 还没关干净。" "Red"
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 10
}
Start-Sleep -Seconds 2
$list = @(Get-HostOnlyIfs)
Show-Ifs $list "重建后 Host-Only 网卡（VBoxManage list hostonlyifs）："
if ($list.Count -eq 0) {
Write-Log "命令报成功但仍列不出 Host-Only 网卡，驱动可能没装上。" "Red"
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 10
}
return $list
}

function Test-FinalOk {
$final = @(Get-HostOnlyIfs)
$winCandidates = @(Get-WindowsHostOnlyCandidates (Write-AdapterDiagnostic))
foreach ($c in $winCandidates) { Write-Log "Windows 侧按描述定位：Name=「$($c.Name)」 InterfaceDescription=「$($c.InterfaceDescription)」 Status=$($c.Status)" }
Show-Ifs $final "当前 Host-Only 网卡（VBoxManage list hostonlyifs）："
$good = @($final | Where-Object { $_.Name -eq $script:ExactHostOnlyName -and $_.IPAddress -eq "192.168.56.1" -and $_.NetworkMask -eq "255.255.255.0" })
return ($good.Count -gt 0)
}

function Set-ExactIp {
param($Target)
Write-Log "将把无后缀网卡「$($Target.Name)」IP 改为 192.168.56.1/24（只改这一块虚拟网卡）。"
Confirm-Yes "确认修改 Host-Only 网卡「$($Target.Name)」的 IP 吗？"
$out = & $vboxManage hostonlyif ipconfig $Target.Name --ip 192.168.56.1 --netmask 255.255.255.0 2>&1 | Out-String
Write-Log "VBoxManage 输出：$($out.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "IP 配置失败（退出码 $LASTEXITCODE）。" "Red"
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 10
}
}

$ifs = @(Get-HostOnlyIfs)
if ($ifs.Count -eq 0) {
Write-Log "VBoxManage 列不出 Host-Only 网卡，将创建一块。注意：创建出的名字若带 # 后缀，说明有幽灵设备实例占名，改连接名无效，要按幽灵实例清理步骤处理。"
if ($script:LastListOutput -and $script:LastListOutput.Trim()) {
Write-Log "VBoxManage list hostonlyifs 原始输出：$($script:LastListOutput.Trim())"
}
Confirm-Yes "确认创建 VirtualBox Host-Only 网卡吗？"
$out = & $vboxManage hostonlyif create 2>&1 | Out-String
Write-Log "VBoxManage 输出：$($out.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "创建 Host-Only 网卡失败（退出码 $LASTEXITCODE）。常见原因：VBoxSup 驱动缺失/被拦截，或 VBS 还没关干净。" "Red"
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 10
}
$ifs = @(Get-HostOnlyIfs)
if ($ifs.Count -eq 0) {
Write-Log "命令报成功但仍列不出 Host-Only 网卡，驱动可能没装上。" "Red"
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 10
}
}

Show-Ifs $ifs "现有 Host-Only 网卡 $($ifs.Count) 块（以 VBoxManage list hostonlyifs 为准）："
$verdict = Get-HostOnlyNameVerdict @($ifs | ForEach-Object { $_.Name })

if ($verdict.Verdict -eq "SuffixOnly") {
$candidates = @($ifs | Where-Object { $_.Name -match "^VirtualBox Host-Only Ethernet Adapter #\d+$" })
$target = @($candidates | Where-Object { $_.IPAddress -eq "192.168.56.1" }) | Select-Object -First 1
if (-not $target) { $target = $candidates[0] }
Write-Log "" "Yellow"
Write-Log "发现真机实锤的坑：VBoxManage 里网卡叫「$($target.Name)」带后缀，IP 就算对了也不算修好。" "Yellow"
Write-Log "eNSP 的 AR_Base 硬编码引用无后缀名「VirtualBox Host-Only Ethernet Adapter」，对不上就报错误40，VBoxManage.log 会写 is not a Host-Only Adapter interface (VERR_INTERNAL_ERROR)。"
Write-Log "注意（v4 真机实锤 2026-12-16 21:41）：按描述改名后 Windows Name 已是无后缀名，但 InterfaceDescription 仍是「VirtualBox Host-Only Ethernet Adapter #2」，AR 仍错误40。VirtualBox list hostonlyifs 认的是驱动实例名/描述，改 Windows 连接名无效；必须删除重建 hostonlyif，让新实例描述无后缀。下面先诊断全部网卡留档，再走删除重建（改连接名只作辅助，不再作为主修复）。"
$null = Write-AdapterDiagnostic
Write-Log "" "Yellow"
Write-Log "v5 真机实锤（2026-12-16 21:43）：hostonlyif remove「$($target.Name)」后 create，新网卡仍叫「$($target.Name)」、IP 变 192.168.103.1，说明幽灵设备实例占着无后缀名，反复删建没用。两条分支：" "Yellow"
Write-Log "A（默认推荐，先快速验证，可逆）：改各 *_Base 的 .vbox 绑定名为实际后缀名「$($target.Name)」并设回 192.168.56.1/24，先备份、05 脚本可一键还原；若 eNSP 重写 .vbox 则此路无效转 B。"
Write-Log "B（根治）：pnputil 列断开的 VirtualBox Host-Only 幽灵实例，逐个 YES 确认删除后 remove+create，期望新名无后缀。"
$choice = Read-Host "请选择分支 A 或 B（直接回车默认 A）"
if ($choice -match "^[Bb]$") {
$ifs = @(Invoke-BranchB $target.Name)
} else {
Invoke-BranchA $target.Name
}
$verdict = Get-HostOnlyNameVerdict @($ifs | ForEach-Object { $_.Name })
if ($verdict.Verdict -eq "SuffixOnly") {
$rebuilt = @($ifs | Where-Object { $_.Name -match "^VirtualBox Host-Only Ethernet Adapter #\d+$" })[0]
Write-Log "分支 B 重建出的新网卡名字仍带后缀「$($rebuilt.Name)」，说明旧的 VirtualBox Host-Only 设备实例还占着无后缀名。改连接名去不掉描述后缀，先停下，不要反复删建、不要手动删真实网卡。" "Red"
$null = Write-AdapterDiagnostic
Show-GhostInstanceSteps
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 11
}
if ($verdict.Verdict -ne "Exact") {
Write-Log "重建后仍没有无后缀名 Host-Only 网卡，判定未修复。" "Red"
Show-GhostInstanceSteps
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 11
}
Write-Log "重建后 VBoxManage 已列出无后缀名，继续核对 IP 并辅助同步 Windows 连接名。" "Green"
}

if ($verdict.Verdict -eq "Exact") {
$exact = @($ifs | Where-Object { $_.Name -eq $script:ExactHostOnlyName })[0]
if ($exact.IPAddress -eq "192.168.56.1" -and $exact.NetworkMask -eq "255.255.255.0") {
Write-Log "已有无后缀名「$($script:ExactHostOnlyName)」且 IP 192.168.56.1/24，主判定通过。" "Green"
Sync-WindowsAdapterName
} else {
Write-Log "无后缀名网卡在，但 IP/掩码不对（当前 $($exact.IPAddress)/$($exact.NetworkMask)）。"
Set-ExactIp $exact
Sync-WindowsAdapterName
}
} else {
Write-Log "仍没有无后缀名 Host-Only 网卡，判定未修复。" "Red"
Show-GhostInstanceSteps
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 11
}

Write-Log ""
if (Test-FinalOk) {
Write-Log "验证通过：无后缀名「$($script:ExactHostOnlyName)」+ 192.168.56.1/24。" "Green"
Write-Log "下一步：重跑检测程序（Run-eNSP-Doctor.bat）对照，再打开 eNSP 单台启动 AR2220 验证；仍报40就看 VBoxManage.log 最新签名。"
Write-Log "日志：$($script:LogFile)"
exit 0
} else {
Write-Log "读回验证未通过：无后缀名 + 192.168.56.1/24 还没同时满足，不要急着试 eNSP。" "Red"
Show-NextSteps
Write-Log "日志：$($script:LogFile)"
exit 10
}
