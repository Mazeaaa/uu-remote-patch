@echo off
setlocal
chcp 65001 >nul
pushd "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build-exe.ps1" %*
set "RC=%errorlevel%"
popd
echo.
if not "%RC%"=="0" echo [!] build failed, exit code %RC%
pause
exit /b %RC%
