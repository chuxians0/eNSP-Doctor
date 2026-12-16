@echo off
title eNSP Fix 05-RestoreBase
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting administrator rights...
  set "BATPATH=%~f0"
  powershell.exe -NoProfile -Command "Start-Process -FilePath $env:BATPATH -Verb RunAs"
  exit /b
)
pushd "%~dp0"
set "PS1="
for %%F in (05-*.ps1) do set "PS1=%%~fF"
popd
if not defined PS1 (
  echo Script 05-*.ps1 not found next to this bat file.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set RC=%ERRORLEVEL%
echo.
echo Finished. Exit code: %RC%
pause
exit /b %RC%
