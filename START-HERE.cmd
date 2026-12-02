@echo off
rem START-HERE.cmd - double-click this. It asks Windows for administrator rights and runs the full setup.
rem To use options (for example a backup), run Setup-StudyLaptop.ps1 yourself in an administrator PowerShell instead.
setlocal
net session >nul 2>&1
if %errorlevel% neq 0 goto elevate
goto run

:elevate
echo Asking Windows for administrator rights...
powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b

:run
cd /d "%~dp0"
echo.
echo Study laptop setup - starting. Keep this window open until it says it is finished.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup-StudyLaptop.ps1" %*
echo.
echo ---- The setup has finished (or stopped). Read the lines above, then press a key to close. ----
pause >nul
