@echo off
setlocal
title UU Remote Patch
set "PS1=%~dp0patch-uu-remote-all.ps1"
if not exist "%PS1%" (
  echo [x] 找不到 patch-uu-remote-all.ps1，请与本文件放在同一目录。
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "RC=%errorlevel%"
if not "%RC%"=="0" (
  echo.
  echo [!] 退出码 %RC%，窗口保留供查看。按任意键关闭。
  pause
)
endlocal
