@echo off
title eNSP Doctor v1.3 (read-only)
echo Running read-only check. No system changes, no VM start. Please wait...
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0eNSP-Doctor.ps1" %*
set RC=%ERRORLEVEL%
echo.
echo Done. Report is in the reports folder next to this file (open the HTML).
echo Exit code %RC% : 0 = ready to use, 2 = fixable, 3 = original route likely blocked.
pause
exit /b %RC%
