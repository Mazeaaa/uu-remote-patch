<#
  UU Remote (NetEase GameViewer) - no forced update + no silent upgrade.

  What it does
    1. Removes the mandatory "new version released" screen (patches one jump).
    2. Stops the idle auto-upgrade from launching the install step (second jump).
    3. Renames bin\Upgrade.exe so nothing can execute an installer.
    4. Denies write access on the Download folder (where update packages land).

  Usage (close UU Remote first):
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote.ps1
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote.ps1 -DryRun
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote.ps1 -Revert

  Options:
    -ExePath <path>   explicit bin\GameViewer.exe
    -NoIdlePatch      only do step 1 (keep auto-upgrade logic untouched)
    -NoPhysical       only patch the exe, do not touch Upgrade.exe / Download
    -Quiet            less output
#>
param(
  [string]$ExePath,
  [string]$SpoofVersion = "",
  [switch]$Revert,
  [switch]$DryRun,
  [switch]$Heuristic,
  [switch]$NoIdlePatch,
  [switch]$NoPhysical,
  [switch]$Quiet
)

$ErrorActionPreference = "Stop"
function Say([string]$m) { if (-not $Quiet) { Write-Host $m } }

# ------------------------------------------------------------- find install
function Resolve-ExePath([string]$given) {
  if ($given) { if (Test-Path -LiteralPath $given) { return (Resolve-Path -LiteralPath $given).Path } else { throw "not found: $given" } }
  $cands = New-Object System.Collections.Generic.List[string]
  foreach ($root in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                      "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
                      "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*")) {
    try {
      Get-ItemProperty $root -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match "UU远程|UU Remote|GameViewer" -and $_.DisplayIcon } |
        ForEach-Object {
          $ico = ($_.DisplayIcon -split ",")[0].Trim('"')
          if ($ico -match "GameViewer\.exe$") { $cands.Add((Join-Path (Split-Path $ico) "bin\GameViewer.exe")) }
        }
    } catch {}
  }
  foreach ($d in @("D:\Program Files\Netease\GameViewer", "C:\Program Files\Netease\GameViewer",
                   "C:\Program Files (x86)\Netease\GameViewer", "D:\Netease\GameViewer", "C:\Netease\GameViewer")) {
    $cands.Add((Join-Path $d "bin\GameViewer.exe"))
  }
  foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return (Resolve-Path -LiteralPath $c).Path } }
  throw "GameViewer.exe not found - pass -ExePath"
}

# ---------------------------------------------------------------- PE helpers
function Get-Sections([byte[]]$b) {
  $pe = [BitConverter]::ToInt32($b, 0x3c)
  $n = [BitConverter]::ToUInt16($b, $pe + 6)
  $opt = [BitConverter]::ToUInt16($b, $pe + 20)
  $base = $pe + 24 + $opt
  $list = @()
  for ($i = 0; $i -lt $n; $i++) {
    $o = $base + $i * 40
    $name = [System.Text.Encoding]::ASCII.GetString($b, $o, 8).Trim([char]0)
    $vsize = [BitConverter]::ToUInt32($b, $o + 8)
    $vaddr = [BitConverter]::ToUInt32($b, $o + 12)
    $rsize = [BitConverter]::ToUInt32($b, $o + 16)
    $roff  = [BitConverter]::ToUInt32($b, $o + 20)
    if ($rsize -gt 0) { $list += [pscustomobject]@{ Name=$name; VAddr=$vaddr; VSize=$vsize; Raw=$roff; RawSize=$rsize } }
  }
  return $list
}
function OffToRva($secs, [int]$off) { foreach ($s in $secs) { if ($off -ge $s.Raw -and $off -lt $s.Raw + $s.RawSize) { return ($off - $s.Raw + $s.VAddr) } }; return -1 }
function RvaToOff($secs, [int]$rva) { foreach ($s in $secs) { if ($rva -ge $s.VAddr -and $rva -lt $s.VAddr + $s.RawSize) { return ($rva - $s.VAddr + $s.Raw) } }; return -1 }

$ASCII = [System.Text.Encoding]::GetEncoding(28591)
function Cs([int[]]$arr) { -join ($arr | ForEach-Object { [char]$_ }) }

# --------------------------------------------------------------- patch spots
# spot A: forced-update branch  (test sil,sil ; je ; mov rcx,[rcx+..] ; call)
$sigA_old = Cs @(0x40,0x84,0xF6,0x74,0x11,0x48,0x8B,0x89)
$sigA_new = Cs @(0x40,0x84,0xF6,0xEB,0x11,0x48,0x8B,0x89)
# spot B: idle auto-upgrade execution (test al,al ; je ; lea rdx,[rbp+..] ; mov rcx,rdi ; call)
$sigB_old = Cs @(0x84,0xC0,0x74,0x0D,0x48,0x8D,0x55,0x70,0x48,0x8B,0xCF)
$sigB_new = Cs @(0x84,0xC0,0xEB,0x0D,0x48,0x8D,0x55,0x70,0x48,0x8B,0xCF)

function Find-SpotA($latin, $secs) {
  $pn = $latin.IndexOf($sigA_new, [System.StringComparison]::Ordinal)
  if ($pn -ge 0) { return @{ Off = $pn + 3; How = "already" } }
  $p = $latin.IndexOf($sigA_old, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 3; How = "exact" } }
  $text = $secs | Where-Object { $_.Name -eq ".text" } | Select-Object -First 1
  if (-not $text) { return $null }
  $from = 0
  while ($true) {
    $p2 = $latin.IndexOf("UpdateForce", $from, [System.StringComparison]::Ordinal)
    if ($p2 -lt 0) { break }
    $from = $p2 + 1
    $rva = OffToRva $secs $p2
    if ($rva -lt 0) { continue }
    foreach ($pat in @(@(0x48,0x8D,0x0D), @(0x48,0x8D,0x15), @(0x4C,0x8D,0x0D), @(0x4C,0x8D,0x15))) {
      $sig = Cs $pat
      $q = $text.Raw
      $limit = $text.Raw + $text.RawSize - 8
      while ($q -lt $limit) {
        $q = $latin.IndexOf($sig, $q, [System.StringComparison]::Ordinal)
        if ($q -lt 0 -or $q -ge $limit) { break }
        $disp = [BitConverter]::ToInt32($script:bytes, $q + 3)
        $nextRva = OffToRva $secs ($q + 7)
        if ($nextRva -ge 0 -and ($nextRva + $disp) -eq $rva) {
          for ($r = $q + 7; $r -lt [Math]::Min($q + 0x300, $limit); $r++) {
            if ($latin[$r] -ne [char]0x74) { continue }
            $prev = $latin.Substring([Math]::Max(0, $r - 3), 3)
            if ($prev -eq (Cs @(0x40,0x84,0xF6)) -or $prev -eq (Cs @(0x84,0xC0)) -or
                $prev -eq (Cs @(0x84,0xDB)) -or $prev -eq (Cs @(0x85,0xC0))) {
              $nxt = $latin.Substring($r + 2, 3)
              if ($nxt -eq (Cs @(0x48,0x8B,0x89)) -or $nxt -eq (Cs @(0x48,0x8B,0x8B))) { return @{ Off = $r; How = "heuristic" } }
            }
          }
        }
        $q++
      }
    }
  }
  return $null
}

function Find-SpotB($latin, $secs) {
  $pn = $latin.IndexOf($sigB_new, [System.StringComparison]::Ordinal)
  if ($pn -ge 0) { return @{ Off = $pn + 2; How = "already" } }
  $p = $latin.IndexOf($sigB_old, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 2; How = "exact" } }
  if (-not $Heuristic) { return $null }
  # heuristic: locate the idle_upgrade_check log string, then its reference function body
  $k = $latin.IndexOf("idle_upgrade_check", [System.StringComparison]::Ordinal)
  if ($k -lt 0) { return $null }
  $krva = OffToRva $secs $k
  $text = $secs | Where-Object { $_.Name -eq ".text" } | Select-Object -First 1
  $ref = -1
  foreach ($pat in @(@(0x48,0x8D,0x0D), @(0x48,0x8D,0x15), @(0x4C,0x8D,0x0D), @(0x4C,0x8D,0x15))) {
    $sig = Cs $pat
    $q = $text.Raw
    $limit = $text.Raw + $text.RawSize - 8
    while ($q -lt $limit) {
      $q = $latin.IndexOf($sig, $q, [System.StringComparison]::Ordinal)
      if ($q -lt 0 -or $q -ge $limit) { break }
      $disp = [BitConverter]::ToInt32($script:bytes, $q + 3)
      $nextRva = OffToRva $secs ($q + 7)
      if ($nextRva -ge 0 -and ($nextRva + $disp) -eq $krva) { $ref = $q; break }
      $q++
    }
    if ($ref -ge 0) { break }
  }
  if ($ref -lt 0) { return $null }
  $from = [Math]::Max($ref - 0x120, 0)
  $to = [Math]::Min($ref + 0x400, $latin.Length - 12)
  for ($r = $from; $r -lt $to; $r++) {
    if ($latin[$r] -ne [char]0x84 -or $latin[$r+1] -ne [char]0xC0 -or $latin[$r+2] -ne [char]0x74) { continue }
    $nxt = $latin.Substring($r + 3, 6)
    if ($nxt.StartsWith((Cs @(0x48,0x8D,0x55))) -and $latin.Substring($r + 9, 3) -eq (Cs @(0x48,0x8B,0xCF))) {
      return @{ Off = $r + 2; How = "heuristic" }
    }
  }
  return $null
}

# ------------------------------------------------------------------- main
$target = Resolve-ExePath $ExePath
$root = Split-Path (Split-Path $target)
$upgradeExe = Join-Path $root "bin\Upgrade.exe"
$upgradeOff = $upgradeExe + ".off"
$download = Join-Path $root "Download"
$bak = $target + ".bak-orig"

Say ("[i] install : " + $root)
Say ("[i] version : " + (Get-Item -LiteralPath $target).VersionInfo.FileVersion)

# --------------------------------------------------------------- revert path
if ($Revert) {
  if (Test-Path -LiteralPath $bak) {
    Copy-Item -LiteralPath $bak -Destination $target -Force
    Say "[OK] GameViewer.exe restored"
  } else { Say "[i] no GameViewer.exe backup found" }

  if ((Test-Path -LiteralPath $upgradeOff) -and -not (Test-Path -LiteralPath $upgradeExe)) {
    Rename-Item -LiteralPath $upgradeOff -NewName "Upgrade.exe" -Force
    Say "[OK] Upgrade.exe restored"
  }

  if (Test-Path -LiteralPath $download) {
    try {
      $acl = Get-Acl -LiteralPath $download
      $removed = 0
      @($acl.Access) | Where-Object { $_.AccessControlType -eq "Deny" -and $_.IdentityReference -eq "Everyone" } | ForEach-Object {
        [void]$acl.RemoveAccessRule($_); $removed++
      }
      if ($removed -gt 0) { Set-Acl -LiteralPath $download -AclObject $acl; Say "[OK] Download write-lock removed" }
    } catch { Say ("[!] acl revert failed: " + $_.Exception.Message) }
  }
  exit 0
}

# ------------------------------------------------------------- write access
try {
  $fs = [System.IO.File]::Open($target, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
  $fs.Close()
} catch { throw "cannot write $target - close UU Remote first (or run as Administrator)" }

$script:bytes = [System.IO.File]::ReadAllBytes($target)
$latin = $ASCII.GetString($script:bytes)
$secs = Get-Sections $script:bytes

# optional version spoof (A patch conflicts with it, see ANALYSIS.md)
if ($SpoofVersion) {
  if ($SpoofVersion.Length -ne 11) { throw "-SpoofVersion must be exactly 11 characters, e.g. 4.48.3.5946" }
  $vi = $latin.IndexOf("4.45.0.4318", [System.StringComparison]::Ordinal)
  if ($vi -lt 0) { $vi = 0x3D34440 }
  [Array]::Copy($ASCII.GetBytes($SpoofVersion), 0, $script:bytes, $vi, 11)
  Say ("[i] spoof  : version -> " + $SpoofVersion)
}

$spotA = Find-SpotA $latin $secs
$spotB = if ($NoIdlePatch) { $null } else { Find-SpotB $latin $secs }

if (-not $spotA) { Write-Host "[!] forced-update branch not found - unsupported build"; exit 1 }
Say ("[i] spot A : 0x" + $spotA.Off.ToString("X") + "  (" + $spotA.How + ")")
if (-not $NoIdlePatch) {
  if ($spotB) { Say ("[i] spot B : 0x" + $spotB.Off.ToString("X") + "  (" + $spotB.How + ")") }
  else { Say "[!] idle auto-upgrade branch not located - continuing without it" }
}

if ($DryRun) {
  Say "[i] dry run - nothing written"
  exit 0
}

# ------------------------------------------------------------------ backup
if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $target -Destination $bak -Force; Say ("[i] backup : " + $bak) }

# ------------------------------------------------------------- apply patches
$changed = 0
if ($spotA -and $script:bytes[$spotA.Off] -ne 0xEB) { $script:bytes[$spotA.Off] = 0xEB; $changed++ }
if ($spotB -and $script:bytes[$spotB.Off] -ne 0xEB) { $script:bytes[$spotB.Off] = 0xEB; $changed++ }
if ($changed -gt 0) {
  [System.IO.File]::WriteAllBytes($target, $script:bytes)
  Say ("[OK] executable patched (" + $changed + " byte(s))")
} else { Say "[i] executable already patched" }

# ------------------------------------------------------- physical safeguards
if (-not $NoPhysical) {
  if (-not (Test-Path -LiteralPath $upgradeOff) -and (Test-Path -LiteralPath $upgradeExe)) {
    try { Rename-Item -LiteralPath $upgradeExe -NewName "Upgrade.exe.off" -Force; Say "[OK] Upgrade.exe disabled (renamed to .off)" }
    catch { Say ("[!] could not rename Upgrade.exe: " + $_.Exception.Message) }
  } elseif (Test-Path -LiteralPath $upgradeOff) { Say "[i] Upgrade.exe already disabled" }

  if (Test-Path -LiteralPath $download) {
    try {
      $acl = Get-Acl -LiteralPath $download
      $has = @($acl.Access) | Where-Object { $_.AccessControlType -eq "Deny" -and $_.IdentityReference -eq "Everyone" }
      if (-not $has) {
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule("Everyone","CreateFiles,WriteData,AppendData","ContainerInherit,ObjectInherit","None","Deny")
        $acl.AddAccessRule($rule)
        Set-Acl -LiteralPath $download -AclObject $acl
        Say "[OK] Download folder write-locked"
      } else { Say "[i] Download folder already write-locked" }
    } catch { Say ("[!] acl failed: " + $_.Exception.Message) }
  }
}

Say "[i] done. Start UU Remote - no forced-update screen, no idle upgrade."