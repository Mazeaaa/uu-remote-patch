param(
  # 兼容老分发方式：把载荷 Base64 塞进 .cmd，产出一个单文件。
  # 注意：Base64 + scriptblock::Create 是杀软 HEUR:PS.NetLoader 的典型特征，
  # 默认不生成，只在本机自用且愿意加白名单时开启。
  [switch]$OneFile
)

$ErrorActionPreference = "Stop"
$root   = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$srcPs1 = Join-Path $PSScriptRoot "payload.ps1"
$outCmd = Join-Path $root "patch-uu-remote-all.cmd"
$outPs1 = Join-Path $root "patch-uu-remote-all.ps1"

$payload = [IO.File]::ReadAllText($srcPs1, [System.Text.Encoding]::UTF8)
$payload = $payload.Replace("`r`n", "`n").Replace("`n", "`r`n")

# ---------------------------------------------------------------- 双文件版（默认，无混淆特征）
$header = @'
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
'@

$header = $header.Replace("`r`n", "`n").Replace("`n", "`r`n")

$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[IO.File]::WriteAllText($outPs1, $payload, $utf8Bom)
[IO.File]::WriteAllText($outCmd, $header, [System.Text.Encoding]::ASCII)

"cmd : {0}  {1} bytes" -f $outCmd, (Get-Item $outCmd).Length
"ps1 : {0}  {1} bytes" -f $outPs1, (Get-Item $outPs1).Length

# ---------------------------------------------------------------- 单文件版（可选）
if ($OneFile) {
  $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($payload))
  $sb = New-Object System.Text.StringBuilder
  for ($i = 0; $i -lt $b64.Length; $i += 120) {
    [void]$sb.AppendLine($b64.Substring($i, [Math]::Min(120, $b64.Length - $i)))
  }
  $body = $sb.ToString()

  $h1 = @'
@echo off
setlocal EnableExtensions
chcp 936 >nul
title UU Remote Patch
set "UU_SELF=%~f0"
set "UU_ARGS=%*"
echo [*] UU Remote Patch  -  loading...
fltmc >nul 2>&1
if errorlevel 1 (
  echo [i] Administrator rights required - click YES on the UAC prompt.
  powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:UU_SELF;$a=$env:UU_ARGS;if($a){Start-Process -FilePath $p -Verb RunAs -ArgumentList $a}else{Start-Process -FilePath $p -Verb RunAs}"
  exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:UU_SELF,[Text.Encoding]::GetEncoding(936));$i=$s.LastIndexOf('#PS'+'b64');if($i -lt 0){Write-Host '[x] payload missing';exit 9};$b=$s.Substring($i+6) -replace '[^A-Za-z0-9+/=]','';$c=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b));$al=$(if($env:UU_ARGS){$env:UU_ARGS}else{''});& ([scriptblock]::Create($c)) -ArgLine $al"

set "RC=%errorlevel%"
if not "%RC%"=="0" (
  echo.
  echo [!] exit code %RC%
)
if "%UU_NOPAUSE%"=="" pause
endlocal
exit /b
#PSb64
'@
  $h1 = $h1.Replace("`r`n", "`n").Replace("`n", "`r`n")
  $one = Join-Path $root "patch-uu-remote-all.onefile.cmd"
  [IO.File]::WriteAllText($one, $h1 + $body, [System.Text.Encoding]::ASCII)
  "one : {0}  {1} bytes" -f $one, (Get-Item $one).Length
}
