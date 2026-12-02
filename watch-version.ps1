<#
  UU Remote version guard - detects if bin\GameViewer.exe was replaced
  (for example by a remote "update controlled device" trigger) and can roll back.

  Usage:
    powershell -ExecutionPolicy Bypass -File .\watch-version.ps1                 # watch forever (60s)
    powershell -ExecutionPolicy Bypass -File .\watch-version.ps1 -Once           # single check
    powershell -ExecutionPolicy Bypass -File .\watch-version.ps1 -AutoRestore    # auto rollback on change

  First run records the current file hash as the baseline (.guard-baseline next to the exe).
#>
param(
  [string]$ExePath = "D:\Program Files\Netease\GameViewer\bin\GameViewer.exe",
  [int]$IntervalSeconds = 60,
  [switch]$AutoRestore,
  [switch]$Once,
  [string]$BaselineFile = ""
)

$ErrorActionPreference = "Stop"
$binDir = Split-Path $ExePath
$installRoot = Split-Path $binDir
if (-not $BaselineFile) { $BaselineFile = Join-Path $installRoot "gameviewer.guard-baseline" }
$logFile = Join-Path $installRoot "gameviewer.guard.log"

function Log([string]$m) {
  $line = "[" + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + "] " + $m
  Write-Host $line
  try { Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8 } catch {}
}

function Get-Hash([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }

function Check-Once {
  if (-not (Test-Path -LiteralPath $ExePath)) { Log "missing: $ExePath"; return $false }
  $cur = Get-Hash $ExePath
  if (-not (Test-Path -LiteralPath $BaselineFile)) {
    Set-Content -LiteralPath $BaselineFile -Value $cur -Encoding ASCII
    Log "baseline recorded: $cur"
    return $true
  }
  $base = (Get-Content -LiteralPath $BaselineFile -TotalCount 1).Trim()
  if ($cur -eq $base) { return $true }

  Log "CHANGED  baseline=$base  current=$cur"
  $ver = (Get-Item -LiteralPath $ExePath).VersionInfo.FileVersion
  Log "current file version: $ver"

  if ($AutoRestore) {
    $patcher = Join-Path (Split-Path $PSCommandPath) "patch-uu-remote.ps1"
    if (-not (Test-Path -LiteralPath $patcher)) { Log "patcher not found next to this script"; return $false }
    Get-Process | Where-Object { $_.Name -ieq "GameViewer" -and $_.Path -like "*\bin\GameViewer.exe" } | ForEach-Object {
      try { $_.Kill() } catch {}
    }
    Start-Sleep -Seconds 2
    Log "restoring via patch-uu-remote.ps1"
    & powershell -ExecutionPolicy Bypass -NoProfile -File $patcher -Revert | Out-Null
    & powershell -ExecutionPolicy Bypass -NoProfile -File $patcher | Out-Null
    $after = Get-Hash $ExePath
    Set-Content -LiteralPath $BaselineFile -Value $after -Encoding ASCII
    Log "restored, new hash=$after"
    return $true
  }
  Log "auto-restore disabled - run patch-uu-remote.ps1 again"
  return $false
}

if ($Once) { [void](Check-Once); exit 0 }

Log "guard started, interval=" + $IntervalSeconds + "s, autoRestore=" + $AutoRestore
while ($true) {
  [void](Check-Once)
  Start-Sleep -Seconds $IntervalSeconds
}