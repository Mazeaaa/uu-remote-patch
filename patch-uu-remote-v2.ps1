<#
  UU Remote (NetEase GameViewer) - version spoof + no forced update.

  Patches:
    1. Version string 4.45.0.4318 -> TARGET across client, server, healthd, launcher
       (ascii + utf16 copies). All four must match: if only the client is changed the
       client exits(-1) because it disagrees with the local service about its version.
    2. bin\GameViewer.exe +0x21470D  JZ -> JMP   (skip "new version released" gate)
    3. bin\GameViewer.exe +0x81DCD8  JZ -> JMP   (skip idle auto-upgrade launch)

  Usage (launch via the ROOT launcher, not bin\GameViewer.exe):
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-v2.ps1
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-v2.ps1 -DryRun
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-v2.ps1 -Version 4.49.0.6162
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-v2.ps1 -Revert
#>
param(
  [string]$Version = "4.49.0.6162",
  [string]$InstallDir,
  [switch]$Revert,
  [switch]$DryRun
)

$ErrorActionPreference = "Stop"

$ORIG  = "4.45.0.4318"
$JUMP1 = 0x21470D
$JUMP2 = 0x81DCD8

function Say($m) { Write-Host $m }

function Resolve-InstallDir([string]$given) {
  if ($given) { return (Resolve-Path -LiteralPath $given).Path }
  $keys = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
  )
  foreach ($k in $keys) {
    try {
      $hit = Get-ItemProperty $k -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like "*UU*" -and $_.DisplayIcon -like "*GameViewer*" } |
        Select-Object -First 1
      if ($hit) {
        $ico = ($hit.DisplayIcon -split ",")[0].Trim('"')
        $d = Split-Path $ico -Parent
        if ($d -and (Test-Path (Join-Path $d "bin\GameViewer.exe"))) { return $d }
      }
    } catch {}
  }
  foreach ($d in @("D:\Program Files\Netease\GameViewer", "C:\Program Files\Netease\GameViewer", "C:\Program Files (x86)\Netease\GameViewer")) {
    if (Test-Path (Join-Path $d "bin\GameViewer.exe")) { return $d }
  }
  throw "UU Remote install dir not found - pass -InstallDir"
}

Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Text;
public class UUPatch {
  public static int ReplaceVersion(string path, string from, string to, bool dry) {
    var b = File.ReadAllBytes(path);
    int n = 0;
    n += Rep(b, Encoding.ASCII.GetBytes(from), Encoding.ASCII.GetBytes(to));
    n += Rep(b, Encoding.Unicode.GetBytes(from), Encoding.Unicode.GetBytes(to));
    if (n > 0 && !dry) File.WriteAllBytes(path, b);
    return n;
  }
  public static string PatchJump(string path, int offset, byte expect, byte value, bool dry) {
    var b = File.ReadAllBytes(path);
    if (b.Length <= offset) return "out-of-range";
    var before = b[offset];
    if (before == value) return "already 0x" + value.ToString("X2") + " (patched)";
    if (before != expect) return "unexpected 0x" + before.ToString("X2") + " (left as-is)";
    if (!dry) { b[offset] = value; File.WriteAllBytes(path, b); }
    return "0x" + before.ToString("X2") + " -> 0x" + value.ToString("X2");
  }
  static int Rep(byte[] hay, byte[] from, byte[] to) {
    int c = 0, i = 0;
    while (i <= hay.Length - from.Length) {
      bool ok = true;
      for (int j = 0; j < from.Length; j++) if (hay[i+j] != from[j]) { ok = false; break; }
      if (ok) { for (int j = 0; j < to.Length; j++) hay[i+j] = to[j]; c++; i += from.Length; }
      else i++;
    }
    return c;
  }
}
"@

$dir = Resolve-InstallDir $InstallDir
Say "install: $dir"
if ($DryRun) { Say "mode   : DRY RUN (no bytes written)" }

$running = Get-Process -Name GameViewer,GameViewerServer,GameViewerHealthd,GameViewerLauncher -ErrorAction SilentlyContinue
if ($running -and -not $DryRun) {
  Say "UU Remote is running. Closing client processes..."
  $running | ForEach-Object { try { $_.Kill() } catch {} }
  Start-Sleep -Seconds 4
}

$targets = @(
  "bin\GameViewer.exe",
  "bin\GameViewerServer.exe",
  "bin\GameViewerHealthd.exe",
  "bin\GameViewerLauncher.exe"
)

if ($Revert) {
  foreach ($rel in $targets) {
    $p = Join-Path $dir $rel
    $bak = "$p.bak-orig"
    if (Test-Path $bak) { Copy-Item $bak $p -Force; Say "reverted: $rel" }
    else { Say "no backup, skipped: $rel" }
  }
  Say ("launch : " + (Join-Path $dir "GameViewer.exe"))
  return
}

foreach ($rel in $targets) {
  $p = Join-Path $dir $rel
  if (-not (Test-Path $p)) { Say "missing, skipped: $rel"; continue }
  $bak = "$p.bak-orig"
  if (-not (Test-Path $bak)) {
    if (-not $DryRun) { Copy-Item $p $bak -Force }
    Say "backup   : $rel -> .bak-orig"
  }
  $n = [UUPatch]::ReplaceVersion($p, $ORIG, $Version, $DryRun.IsPresent)
  Say ("version  : {0}  ({1} string copies -> {2})" -f $rel, $n, $Version)
}

$client = Join-Path $dir "bin\GameViewer.exe"
Say ("jump1    : " + [UUPatch]::PatchJump($client, $JUMP1, 0x74, 0xEB, $DryRun.IsPresent) + "   (forced-update gate)")
Say ("jump2    : " + [UUPatch]::PatchJump($client, $JUMP2, 0x74, 0xEB, $DryRun.IsPresent) + "   (idle auto-upgrade)")
Say ""
Say ("launch   : " + (Join-Path $dir "GameViewer.exe") + "   <- use THIS, not bin\GameViewer.exe")
