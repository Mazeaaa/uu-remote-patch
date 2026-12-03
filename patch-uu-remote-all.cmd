@echo off
setlocal EnableExtensions
chcp 936 >nul
title UU Remote Patch
set "UU_SELF=%~f0"
set "UU_ARGS=%*"

rem 兼容文件被重命名/加序号：先找原名，再找带序号的，最后按通配符找同目录下唯一的 *patch-uu-remote-all.ps1
set "UU_PS1=%~dp0patch-uu-remote-all.ps1"
if not exist "%UU_PS1%" set "UU_PS1=%~dp05.patch-uu-remote-all.ps1"
if not exist "%UU_PS1%" for %%F in ("%~dp0*patch-uu-remote-all.ps1") do if not exist "%UU_PS1%" set "UU_PS1=%%~fF"

if not exist "%UU_PS1%" (
  echo [x] patch-uu-remote-all.ps1 not found.
  echo     Keep this .cmd and *patch-uu-remote-all.ps1 in the same folder.
  echo     Current folder: %~dp0
  echo.
  pause
  exit /b 9
)

fltmc >nul 2>&1
if errorlevel 1 (
  echo [i] Administrator rights required - click YES on the UAC prompt.
  powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:UU_SELF;$a=$env:UU_ARGS;if($a){Start-Process -FilePath $p -Verb RunAs -ArgumentList $a}else{Start-Process -FilePath $p -Verb RunAs}"
  exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "& '%UU_PS1%' -ArgLine $env:UU_ARGS"

set "RC=%errorlevel%"
if not "%RC%"=="0" (
  echo.
  echo [!] exit code %RC%
)
if "%UU_NOPAUSE%"=="" pause
endlocal
exit /b
