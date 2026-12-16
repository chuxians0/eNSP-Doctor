@echo off
title eNSP SelfCheck AutoFix v6.3
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting administrator rights...
  set "BATPATH=%~f0"
  powershell.exe -NoProfile -Command "Start-Process -FilePath $env:BATPATH -Verb RunAs"
  exit /b
)
pushd "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Invoke-eNSPAutoFix.ps1" %*
set RC=%ERRORLEVEL%
popd
echo.
echo Finished. Exit code: %RC%  (0=ok 1=fixable 2=many-blockers 10=restart-needed)
pause
exit /b %RC%
