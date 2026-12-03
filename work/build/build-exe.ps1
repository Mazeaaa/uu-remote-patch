param(
  [string]$OutName = "UURemotePatch.exe",
  # 生成不带 requireAdministrator 清单的副本，仅用于本地自动化自检（避免弹 UAC）
  [switch]$TestBuild
)

$ErrorActionPreference = "Stop"

$root    = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$sources = @(
  (Join-Path $PSScriptRoot "gui\UUPatch.cs"),
  (Join-Path $PSScriptRoot "gui\MainForm.cs")
)
$manifest= Join-Path $PSScriptRoot "gui\app.manifest"
$icon    = Join-Path $PSScriptRoot "gui\uu.ico"
$out     = Join-Path $root $OutName

# 用系统自带的 .NET Framework 编译器，不需要装 VS / SDK
$csc = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path -LiteralPath $csc)) {
  $csc = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe"
}
if (-not (Test-Path -LiteralPath $csc)) {
  throw "找不到 csc.exe（.NET Framework 4.x 缺失？）"
}

# 统一成 UTF-8 BOM 的临时副本，避免源码编码被 csc 猜错导致中文乱码
$temps = @()
$srcArgs = @()
foreach ($s in $sources) {
  $t = Join-Path $env:TEMP ("uupatch_" + [Guid]::NewGuid().ToString("N") + ".cs")
  $text = [IO.File]::ReadAllText($s, [Text.Encoding]::UTF8)
  [IO.File]::WriteAllText($t, $text, (New-Object System.Text.UTF8Encoding($true)))
  $temps += $t
  $srcArgs += $t
}

$cscArgs = @(
  "/nologo",
  "/target:winexe",
  "/platform:anycpu",
  "/optimize+",
  "/codepage:65001",
  "/out:$out",
  "/r:System.dll",
  "/r:System.Core.dll",
  "/r:System.Drawing.dll",
  "/r:System.Windows.Forms.dll",
  "/r:System.ServiceProcess.dll"
) + $srcArgs
$cscArgs = @("/win32manifest:$manifest") + $cscArgs
if ($TestBuild) { $cscArgs = $cscArgs | Where-Object { $_ -notlike "/win32manifest:*" } }
if (Test-Path -LiteralPath $icon) {
  $cscArgs = @("/win32icon:$icon") + $cscArgs
} else {
  Write-Host "警告：缺少图标 $icon，将使用默认图标" -ForegroundColor Yellow
}

try {
  $log = & $csc @cscArgs 2>&1
} finally {
  foreach ($t in $temps) { Remove-Item -LiteralPath $t -Force -ErrorAction SilentlyContinue }
}

if ($LASTEXITCODE -ne 0) {
  Write-Host "编译失败：" -ForegroundColor Red
  $log | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
  exit 1
}

$fi = Get-Item -LiteralPath $out
"OK  {0}  {1:N0} bytes" -f $fi.Name, $fi.Length
