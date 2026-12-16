<#
.SYNOPSIS
  05 还原 Base 绑定名：把 04 分支 A 备份的各 *_Base .vbox 拷回原位。
.DESCRIPTION
  eNSP 修复包 v5。找脚本同目录最新 backup-vbox-*（含 manifest.json），
  输入 YES 才还原；还原前请关掉 eNSP 和 VirtualBox。不自动重启。
#>
$script:StepName = "05-RestoreBaseBinding"
$ErrorActionPreference = "Continue"
$script:ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $script:ScriptDir) { $script:ScriptDir = (Get-Location).Path }
$script:LogDir = Join-Path $script:ScriptDir "logs"
if (-not (Test-Path $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null }
$script:LogFile = Join-Path $script:LogDir ("{0}-{1}.log" -f $script:StepName, (Get-Date -Format "yyyyMMdd-HHmmss"))
function Write-Log {
param([string]$Text = "", [string]$Color = "Gray")
Write-Host $Text -ForegroundColor $Color
try { Add-Content -Path $script:LogFile -Value $Text -Encoding UTF8 } catch {}
}
Write-Log "==== 05 还原 Base 绑定名（eNSP 修复包 v5）====" "Cyan"
$running = @(Get-Process -Name "eNSP_Client","eNSP_VBoxServer","VirtualBox","VBoxHeadless" -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
Write-Log "检测到仍在运行的进程：$(($running | ForEach-Object { $_.Name }) -join '、')。请先关掉 eNSP 和 VirtualBox 再还原。" "Red"
Write-Log "日志：$($script:LogFile)"; exit 12
}
$backups = @(Get-ChildItem -Path $script:ScriptDir -Directory -Filter "backup-vbox-*" -ErrorAction SilentlyContinue |
Where-Object { Test-Path (Join-Path $_.FullName "manifest.json") } | Sort-Object LastWriteTime -Descending)
if ($backups.Count -eq 0) {
Write-Log "脚本同目录没找到 backup-vbox-* 备份（04 分支 A 才会生成），无可还原。" "Red"
Write-Log "日志：$($script:LogFile)"; exit 12
}
$backupDir = $backups[0].FullName
$manifest = Get-Content -Path (Join-Path $backupDir "manifest.json") -Raw -Encoding UTF8 | ConvertFrom-Json
Write-Log "最新备份：$backupDir（eNSP 目录 $($manifest.EnspDir)，当时绑定名 $($manifest.TargetName)）"
foreach ($f in @($manifest.Files)) { Write-Log " - 将还原：$f" }
$answer = Read-Host "确认把备份的 .vbox 拷回原位吗？输入 YES（大写），其他任意输入取消"
if ($answer -ne "YES") { Write-Log "已取消，没有做任何修改。" "Yellow"; exit 0 }
foreach ($f in @($manifest.Files)) {
$base = Split-Path -Leaf (Split-Path -Parent $f)
$src = Join-Path $backupDir (Join-Path $base (Split-Path -Leaf $f))
if (-not (Test-Path $src)) { Write-Log "备份缺失 $src，跳过。" "Red"; continue }
Copy-Item -Path $src -Destination $f -Force
Write-Log "已还原 $f" "Green"
}
Write-Log "还原完成。注意：还原后绑定名回到无后缀，网卡若仍是后缀名 AR 会再报错误40；要根治走 04 分支 B 清幽灵实例。"
Write-Log "日志：$($script:LogFile)"
exit 0
