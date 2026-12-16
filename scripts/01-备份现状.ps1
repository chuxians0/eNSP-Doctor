<#
.SYNOPSIS
  01 备份现状：导出 DeviceGuard 注册表、bcdedit 输出、VBS/HVCI 状态与网卡清单到 backup-时间戳/，并尝试创建系统还原点。不改任何设置。
.DESCRIPTION
  eNSP 修复包 v5。管理员权限 + 输入 YES 才执行，全程日志 logs/。
  不关防火墙/UAC、不卸载软件、不自动重启。
#>
$script:StepName = "01-Backup"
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

Write-Log "==== 01 备份现状（eNSP 修复包 v5）====" "Cyan"
Write-Log "本步只备份：导出注册表与启动配置、记录 VBS/HVCI 与网卡清单，并尝试创建系统还原点。不改任何设置。"
Assert-Admin

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$backupDir = Join-Path $script:ScriptDir "backup-$stamp"
Write-Log "备份目录：$backupDir"
Write-Log "当前状态：$(Get-VbsStateText)"
Confirm-Yes "即将创建备份目录并尝试创建系统还原点（还原点可能需要几分钟，失败会如实提示）。"

New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

# 1) DeviceGuard 注册表导出
$regFile = Join-Path $backupDir "DeviceGuard.reg"
& reg.exe export "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" $regFile /y | Out-Null
if (Test-Path $regFile) { Write-Log "已导出注册表：$regFile" "Green"}
else { Write-Log "DeviceGuard 注册表导出失败（该键可能不存在），回滚时将按 state.json 恢复。" "Yellow"}

# 2) bcdedit 输出
$bcdFile = Join-Path $backupDir "bcdedit-enum.txt"
$bcdOut = & bcdedit.exe /enum 2>&1 | Out-String
Set-Content -Path $bcdFile -Value $bcdOut -Encoding UTF8
Write-Log "已保存 bcdedit /enum 输出：$bcdFile" "Green"
$hlt = "（未设置，默认 auto）"
if ($bcdOut -match "hypervisorlaunchtype\s+(\S+)") { $hlt = $Matches[1]}

# 3) 状态快照 state.json（回滚脚本按它精确恢复，包括“原本没有这个值”）
$state = [ordered]@{
CreatedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
EnableVirtualizationBasedSecurity = Get-RegDword $script:DgKey "EnableVirtualizationBasedSecurity"
HvciEnabled = Get-RegDword $script:HvciKey "Enabled"
HypervisorLaunchType = $hlt
VbsState = Get-VbsStateText
}
$state | ConvertTo-Json | Set-Content -Path (Join-Path $backupDir "state.json") -Encoding UTF8
Write-Log "已保存状态快照 state.json（EnableVBS=$($state.EnableVirtualizationBasedSecurity)，HVCI Enabled=$($state.HvciEnabled)，hypervisorlaunchtype=$hlt）" "Green"

# 4) 网卡清单
try {
$adapters = Get-NetAdapter -ErrorAction Stop | Select-Object Name, InterfaceDescription, Status, MacAddress, LinkSpeed
$adapters | Format-Table -AutoSize | Out-String | Set-Content -Path (Join-Path $backupDir "net-adapters.txt") -Encoding UTF8
Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
Select-Object InterfaceAlias, IPAddress, PrefixLength |
Format-Table -AutoSize | Out-String | Set-Content -Path (Join-Path $backupDir "net-ipv4.txt") -Encoding UTF8
Write-Log "已保存网卡与 IPv4 清单。" "Green"
$hostOnly = @($adapters | Where-Object { $_.Name -like "*Host-Only*" -or $_.InterfaceDescription -like "*Host-Only*"})
if ($hostOnly.Count -eq 0) { Write-Log "当前没有 VirtualBox Host-Only 网卡（与检测报告一致，后面用 04 步修复）。" "Yellow"}
else { Write-Log "当前 Host-Only 网卡：$(($hostOnly | ForEach-Object { $_.Name}) -join '；')"}
} catch {
Write-Log "网卡清单读取失败：$($_.Exception.Message)" "Yellow"
}

# 5) 尝试创建还原点（失败如实提示，不假装成功）
Write-Log ""
Write-Log "正在尝试创建系统还原点「eNSP修复前备份 $stamp」……"
try {
Checkpoint-Computer -Description "eNSP修复前备份 $stamp" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
Write-Log "系统还原点创建成功。" "Green"
} catch {
Write-Log "还原点创建失败：$($_.Exception.Message)" "Yellow"
Write-Log "常见原因：系统保护未开启、24 小时内已建过还原点。请手动确认：设置→系统→关于→系统保护，开启 C 盘保护并点「创建」。手动建好后再继续下一步。" "Yellow"
}

Write-Log ""
Write-Log "备份完成：$backupDir" "Green"
Write-Log "下一步：运行 02-关闭VBS修复.bat（执行前会再次警告并要求输入 YES）。"
Write-Log "日志：$($script:LogFile)"
exit 0
