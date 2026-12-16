<#
.SYNOPSIS
  02 关闭 VBS：bcdedit hypervisorlaunchtype off + EnableVirtualizationBasedSecurity=0（HVCI 如存在设 0）。需输入 YES、需重启、不自动重启。
.DESCRIPTION
  eNSP 修复包 v5。管理员权限 + 输入 YES 才执行，全程日志 logs/。
  不关防火墙/UAC、不卸载软件、不自动重启。
#>
$script:StepName = "02-DisableVBS"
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

Write-Log "==== 02 关闭 VBS 修复（eNSP 修复包 v5）====" "Cyan"
Assert-Admin
Write-Log "当前状态：$(Get-VbsStateText)"
Write-Log "当前 EnableVirtualizationBasedSecurity = $(Get-RegDword $script:DgKey 'EnableVirtualizationBasedSecurity')（空=未设置）"
Write-Log "当前 HVCI Enabled = $(Get-RegDword $script:HvciKey 'Enabled')（空=未设置）"

$backups = @(Get-ChildItem -Path $script:ScriptDir -Directory -Filter "backup-*" -ErrorAction SilentlyContinue)
if ($backups.Count -eq 0) {
Write-Log "没找到 backup-* 备份目录。请先运行 01-备份现状.bat，再回来执行本步。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 6
}
Write-Log "已找到备份目录 $($backups.Count) 个（最新：$(($backups | Sort-Object Name | Select-Object -Last 1).Name)）。" "Green"

Write-Log ""
Write-Log "本步将执行：" "Red"
Write-Log " 1) bcdedit /set hypervisorlaunchtype off"
Write-Log " 2) 注册表 EnableVirtualizationBasedSecurity = 0"
Write-Log " 3) 若 HVCI Enabled 存在，设为 0"
Write-Log "后果：Windows 基于虚拟化的安全（VBS）关闭，安全防护降低；" "Yellow"
Write-Log "WSL2、Docker Desktop、Windows 沙盒、Hyper-V 虚拟机将暂时不能用；" "Yellow"
Write-Log "VMware、VirtualBox 不受影响（这正是给 VirtualBox 5.2 让出 VT-x）。" "Yellow"
Write-Log "必须整机重启后才生效。本脚本不会自动重启，也不会关防火墙/UAC、不会卸载软件。" "Yellow"
Write-Log "回滚：运行 03-回滚恢复VBS.bat 后重启即可恢复。"
Confirm-Yes "确认关闭 VBS 吗？"

# 1) bcdedit
$bcdOut = & bcdedit.exe /set hypervisorlaunchtype off 2>&1 | Out-String
Write-Log "bcdedit 输出：$($bcdOut.Trim())"
if ($LASTEXITCODE -ne 0) {
Write-Log "bcdedit 执行失败（退出码 $LASTEXITCODE）。常见原因：安全启动策略或组策略限制。未继续改注册表，请截图日志反馈。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 7
}

# 2) 注册表 EnableVirtualizationBasedSecurity = 0
try {
if (-not (Test-Path $script:DgKey)) { New-Item -Path $script:DgKey -Force | Out-Null}
New-ItemProperty -Path $script:DgKey -Name "EnableVirtualizationBasedSecurity" -Value 0 -PropertyType DWord -Force | Out-Null
Write-Log "已设置 EnableVirtualizationBasedSecurity = 0（读回：$(Get-RegDword $script:DgKey 'EnableVirtualizationBasedSecurity')）" "Green"
} catch {
Write-Log "注册表写入失败：$($_.Exception.Message)。bcdedit 已改，可用 03 步回滚。" "Red"
Write-Log "日志：$($script:LogFile)"
exit 8
}

# 3) HVCI Enabled = 0（如存在）
$hvciNow = Get-RegDword $script:HvciKey "Enabled"
if ($null -ne $hvciNow) {
try {
New-ItemProperty -Path $script:HvciKey -Name "Enabled" -Value 0 -PropertyType DWord -Force | Out-Null
Write-Log "已设置 HVCI Enabled = 0（原值 $hvciNow，读回：$(Get-RegDword $script:HvciKey 'Enabled')）" "Green"
} catch {
Write-Log "HVCI Enabled 写入失败：$($_.Exception.Message)。VBS 本体已关，重启后看 msinfo32 再判断。" "Yellow"
}
} else {
Write-Log "HVCI Enabled 未设置（检测报告里 HVCI 本来就未运行），跳过。"
}

Write-Log ""
Write-Log "修改完成，必须重启电脑才生效。" "Green"
Write-Log "重启后先按 Win+R 输入 msinfo32，确认「基于虚拟化的安全性」显示为「未启用」；"
Write-Log "再运行 04-修复HostOnly网卡.bat，然后重跑检测程序对照，最后在 eNSP 里单台启动 AR2220 验证。"
$restart = Read-Host "现在重启吗？输入 Y 重启，其他任意输入（默认）不重启"
if ($restart -eq "Y" -or $restart -eq "y") {
Write-Log "用户选择现在重启。请先保存好其他程序的工作，电脑将在你手动确认后重启。" "Yellow"
Write-Log "请点击开始菜单→电源→重启（脚本不自动重启，避免未保存工作丢失）。"
} else {
Write-Log "不重启。记得手动重启后再继续 04 步，重启前 eNSP 仍然用不了。" "Yellow"
}
Write-Log "日志：$($script:LogFile)"
exit 0
