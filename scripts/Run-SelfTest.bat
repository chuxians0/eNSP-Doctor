@echo off
title eNSP Doctor SelfTest
echo ===== Doctor self-test (42 asserts) =====
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0eNSP-Doctor.ps1" -SelfTest
set RC1=%ERRORLEVEL%
echo.
echo ===== AutoFix self-test (64 asserts) =====
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Invoke-eNSPAutoFix.ps1" -SelfTest
set RC2=%ERRORLEVEL%
echo.
echo SelfTest uses synthetic data only. It does not check or change this PC.
echo Doctor exit: %RC1%  AutoFix exit: %RC2%
echo Exit code meaning: 0 = all asserts passed; 1 = at least one FAIL
echo   (failed items are re-listed in red at the end of each section),
echo   or the script failed to parse/run (error text above, no PASS lines).
pause
if %RC1% neq 0 exit /b %RC1%
exit /b %RC2%
