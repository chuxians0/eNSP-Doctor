<#
.SYNOPSIS
  03 回滚恢复 VBS：按最新 backup-*/state.json 精确恢复注册表，hypervisorlaunchtype 恢复 auto。需输入 YES、需重启。
.DESCRIPTION
  eNSP 修复包 v5。管理员权限 + 输入 YES 才执行，全程日志 logs/。
  不关防火墙/UAC、不卸载软件、不自动重启。
#>
$script:StepName = "03-RollbackVBS"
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

Write-Log "==== 03 回滚恢复 VBS（eNSP 修复包 v5）====" "Cyan"
Assert-Admin
Write-Log "当前状态：$(Get-VbsStateText)"

# 找最新备份的 state.json，按备份精确恢复（包括删除原本不存在的值）
$stateFile = $null; $state = $null
$backups = @(Get-ChildItem -Path $script:ScriptDir -Directory -Filter "backup-*" -ErrorAction SilentlyContinue | Sort-Object Name)
if ($backups.Count -gt 0) {
$candidate = Join-Path ($backups | Select-Object -Last 1).FullName "state.json"
if (Test-Path $candidate) {
try { $state = Get-Content $candidate -Raw -Encoding UTF8 | ConvertFrom-Json; $stateFile = $candidate} catch {}
}
}
if ($state) {
Write-Log "将按备份恢复：$stateFile" "Green"
Write-Log " EnableVirtualizationBasedSecurity -> $($state.EnableVirtualizationBasedSecurity)（空=删除该值，恢复未设置）"
Write-Log " HVCI Enabled -> $($state.HvciEnabled)（空=删除该值）"
Write-Log " hypervisorlaunchtype -> auto（备份时为 $($state.HypervisorLaunchType)）"
} else {
Write-Log "没找到可用的备份 state.json，将按默认值恢复：EnableVirtualizationBasedSecurity=1，hypervisorlaunchtype=auto。" "Yellow"
}
Write-Log "恢复后 VBS 重新启用，WSL2/Docker/沙盒/Hyper-V 恢复可用；VirtualBox 5.2 将再次开不了机（eNSP 回到修复前状态）。"
Write-Log "必须整机重启后生效。本脚本不会自动重启。"
Confirm-Yes "确认回滚恢复 VBS 吗？"

$bcdOut = & bcdedit.exe /set hypervisorlaunchtype auto 2>&1 | Out-String
Write-Log "bcdedit 输出：$($bcdOut.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "bcdedit 执行失败（退出码 $LASTEXITCODE），请截图日志反馈。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 7
}

function Restore-RegDword {
param([string]$Path, [string]$Name, $Value)
if ($null -eq $Value) {
Remove-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
Write-Log "已删除 $Name（恢复为未设置）" "Green"
} else {
if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null}
New-ItemProperty -Path $Path -Name $Name -Value ([int]$Value) -PropertyType DWord -Force | Out-Null
Write-Log "已恢复 $Name = $Value（读回：$(Get-RegDword $Path $Name)）" "Green"
}
}

try {
if ($state) {
Restore-RegDword $script:DgKey "EnableVirtualizationBasedSecurity" $state.EnableVirtualizationBasedSecurity
Restore-RegDword $script:HvciKey "Enabled" $state.HvciEnabled
} else {
Restore-RegDword $script:DgKey "EnableVirtualizationBasedSecurity" 1
}
} catch {
Write-Log "注册表恢复失败：$($_.Exception.Message)。也可手动双击备份目录里的 DeviceGuard.reg 导入。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 8
}

Write-Log ""
Write-Log "回滚完成，必须重启电脑才生效。" "Green"
$restart = Read-Host "现在重启吗？输入 Y 重启，其他任意输入（默认）不重启"
if ($restart -eq "Y" -or $restart -eq "y") {
Write-Log "请先保存好其他程序的工作，再点击开始菜单→电源→重启（脚本不自动重启）。"
} else {
Write-Log "不重启。手动重启后 VBS 恢复，重启前状态不变。" "Yellow"
}
Write-Log "日志：$($script:LogFile)"
exit 0
