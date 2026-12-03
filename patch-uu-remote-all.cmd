@echo off
setlocal
title UU Remote Patch
echo [i] patch build 2026-12-03-cpalign
set "UU_SELF=%~f0"
set "UU_ARG=%~1"

rem cmd layer is pure ASCII: every Chinese string comes from PowerShell,
rem which aligns its output encoding to the real console code page.
fltmc >nul 2>&1
if errorlevel 1 (
  echo [i] Requesting administrator rights - click Yes on the UAC prompt...
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$e = [Text.Encoding]::GetEncoding(936); $t = [IO.File]::ReadAllText('%~f0', $e); $i = $t.LastIndexOf('#PS_BEGIN'); if ($i -lt 0) { Write-Host '[x] payload missing'; exit 1 }; $c = $t.Substring($i + 9).TrimStart([char]13, [char]10); $p = @{}; if ($env:UU_ARG -eq 'revert') { $p.Revert = $true } elseif ($env:UU_ARG -eq 'dry') { $p.DryRun = $true }; & ([scriptblock]::Create($c)) @p"
set "RC=%errorlevel%"
if not "%RC%"=="0" (
  echo.
  echo [!] Exit code %RC% - window kept open for review. Press any key to close.
  pause >nul
)
endlocal
exit /b

#PS_BEGIN
<#
  UU 远程（NetEase GameViewer）一体化补丁  ——  v1 + v2 合并版

  一次做完四件事：
    1. 版本伪装：bin 下四个二进制（Client / Server / Healthd / Launcher）的版本串
       等长替换成指定版本（ASCII 1 处 + UTF-16 2 处 × 每组件）。
       四个必须一起改，只改客户端会让客户端启动 1~2 秒后静默 exit(-1)。
    2. 去强制更新弹窗：bin\GameViewer.exe 的 UpdateForce 分支 JZ -> JMP。
    3. 停闲时静默升级：bin\GameViewer.exe 的 idle_upgrade_check 执行体 JZ -> JMP。
    4. 物理兜底：Upgrade.exe 禁用（改名为 .off / 无重复时直接删除），
       Download 目录拒绝 Everyone 写入。

  定位方式：先精确字节特征，命中不了走启发式（UpdateForce / idle_upgrade_check
  字符串的 RIP 相对引用回溯），换构建也能找；都找不到会明确报错，不会乱写。

  进程占用：默认自动结束客户端进程（含托盘），结束不掉会给出明确指引而不是抛异常。

  权限：非管理员启动时会自动请求 UAC 提权重启（写 Program Files / 改 ACL 需要）。
        加 -NoElevate 可跳过提权（例如自己开管理员 PowerShell 跑）。

  用法：
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-all.ps1 -DryRun
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-all.ps1
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-all.ps1 -Version 4.49.0.6162
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-all.ps1 -NoSpoof
    powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-all.ps1 -Revert

  参数：
    -Version <x.y.z.build>  目标伪装版本，必须 11 字符；默认 4.49.0.6162
    -InstallDir <path>      安装根目录（默认自动从注册表/常见路径探测）
    -NoSpoof                跳过版本伪装，只做 2/3/4
    -NoPhysical             跳过第 4 层（不动 Upgrade.exe / Download 权限）
    -NoKill                 不自动结束 UU 远程进程（进程在时会给提示并退出）
    -Revert                 全部还原
    -DryRun                 只报告，不写任何字节
    -Launch                 补丁完成后启动客户端（根目录引导器）
    -Quiet                  精简输出
#>
param(
  [string]$Version = "4.49.0.6162",
  [string]$InstallDir,
  [switch]$Revert,
  [switch]$DryRun,
  [switch]$NoSpoof,
  [switch]$NoPhysical,
  [switch]$NoKill,
  [switch]$Launch,
  [switch]$Quiet,
  [switch]$NoElevate,
  [switch]$Elevated
)

$ErrorActionPreference = "Stop"

# 对齐控制台编码：读出窗口真实代码页（chcp 的结果），让 PowerShell 按同一个编码输出。
# 不写死 936 / 65001 —— 只读不改，哪种窗口都不会出现「字节和渲染错位」。
$script:ConsoleCp = 0
try {
  $rawCp = (chcp 2>$null | Out-String)
  if ($rawCp -match "(\d{3,5})") { $script:ConsoleCp = [int]$Matches[1] }
} catch {}
if ($script:ConsoleCp -gt 0) {
  try {
    [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding($script:ConsoleCp)
    $OutputEncoding = [Console]::OutputEncoding
  } catch {}
}
$script:Enc1252   = [System.Text.Encoding]::GetEncoding(28591)
$script:ProcNms = @("GameViewer", "GameViewerServer", "GameViewerHealthd", "GameViewerLauncher")
$script:Targets = @("bin\GameViewer.exe", "bin\GameViewerServer.exe", "bin\GameViewerHealthd.exe", "bin\GameViewerLauncher.exe")

function Say([string]$m) { if (-not $Quiet) { Write-Host $m } }
function Warn([string]$m) { Write-Host ("[!] " + $m) -ForegroundColor Yellow }
function Ok([string]$m) { if (-not $Quiet) { Write-Host ("[OK] " + $m) -ForegroundColor Green } }
function Info([string]$m) { Say ("[i] " + $m) }

# =====================================================  安装目录
function Resolve-InstallDir([string]$Given) {
  if ($Given) {
    if (-not (Test-Path -LiteralPath $Given)) { throw "指定路径不存在：$Given" }
    $p = (Resolve-Path -LiteralPath $Given).Path
    if (Test-Path (Join-Path $p "bin\GameViewer.exe")) { return $p }
    if ((Split-Path $p -Leaf) -ieq "bin") {
      $parent = Split-Path $p -Parent
      if (Test-Path (Join-Path $parent "bin\GameViewer.exe")) { return $parent }
    }
    throw "路径里找不到 bin\GameViewer.exe：$Given"
  }

  $cands = New-Object System.Collections.Generic.List[string]
  foreach ($key in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                     "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
                     "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*")) {
    try {
      Get-ItemProperty $key -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayIcon -match "GameViewer\.exe" } |
        ForEach-Object {
          $ico = ($_.DisplayIcon -split ",")[0].Trim('"')
          if ($ico) { $cands.Add((Split-Path (Split-Path $ico -Parent) -Parent)) }
        }
    } catch {}
  }
  foreach ($d in @("D:\Program Files\Netease\GameViewer",
                   "C:\Program Files\Netease\GameViewer",
                   "C:\Program Files (x86)\Netease\GameViewer",
                   "D:\Netease\GameViewer",
                   "C:\Netease\GameViewer")) { $cands.Add($d) }

  foreach ($c in $cands) {
    if ($c -and (Test-Path (Join-Path $c "bin\GameViewer.exe"))) { return (Resolve-Path -LiteralPath $c).Path }
  }
  throw "没找到 UU 远程安装目录，请用 -InstallDir 指定（例如 -InstallDir 'D:\Program Files\Netease\GameViewer'）"
}

# =====================================================  PE / 字节工具
function Get-Sections([byte[]]$b) {
  if ($b.Length -lt 0x40) { return @() }
  $pe = [BitConverter]::ToInt32($b, 0x3C)
  if ($pe -le 0 -or $pe + 0x18 -ge $b.Length) { return @() }
  $n   = [BitConverter]::ToUInt16($b, $pe + 6)
  $opt = [BitConverter]::ToUInt16($b, $pe + 20)
  $base = $pe + 24 + $opt
  $list = @()
  for ($i = 0; $i -lt $n; $i++) {
    $o = $base + $i * 40
    if ($o + 40 -gt $b.Length) { break }
    $name  = $script:Enc1252.GetString($b, $o, 8).Trim([char]0)
    $vsize = [BitConverter]::ToUInt32($b, $o + 8)
    $vaddr = [BitConverter]::ToUInt32($b, $o + 12)
    $rsize = [BitConverter]::ToUInt32($b, $o + 16)
    $roff  = [BitConverter]::ToUInt32($b, $o + 20)
    if ($rsize -gt 0) {
      $list += [pscustomobject]@{ Name = $name; VAddr = [int64]$vaddr; VSize = [int64]$vsize; Raw = [int64]$roff; RawSize = [int64]$rsize }
    }
  }
  return $list
}

function OffToRva($secs, [int64]$off) {
  foreach ($s in $secs) { if ($off -ge $s.Raw -and $off -lt $s.Raw + $s.RawSize) { return ($off - $s.Raw + $s.VAddr) } }
  return -1
}
function RvaToOff($secs, [int64]$rva) {
  foreach ($s in $secs) { if ($rva -ge $s.VAddr -and $rva -lt $s.VAddr + $s.RawSize) { return ($rva - $s.VAddr + $s.Raw) } }
  return -1
}
function Cs([int[]]$arr) { -join ($arr | ForEach-Object { [char]$_ }) }

# =====================================================  版本串探测 / 替换
function Get-Utf16LatinPattern([string]$s) {
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $s.ToCharArray()) { [void]$sb.Append($ch); [void]$sb.Append([char]0) }
  return $sb.ToString()
}

function Measure-Tag([string]$latin, [string]$tag) {
  $ac = 0; $i = 0
  while (($i = $latin.IndexOf($tag, $i, [System.StringComparison]::Ordinal)) -ge 0) { $ac++; $i += $tag.Length }
  $u = Get-Utf16LatinPattern $tag
  $uc = 0; $j = 0
  while (($j = $latin.IndexOf($u, $j, [System.StringComparison]::Ordinal)) -ge 0) { $uc++; $j += $u.Length }
  return [pscustomobject]@{ Ascii = $ac; Utf16 = $uc }
}

# 找 exe 内“真实版本常量”：ASCII 1 处 + UTF-16 2 处（FileVersion / ProductVersion）
function Get-VersionTag([byte[]]$Bytes) {
  $latin = $script:Enc1252.GetString($Bytes)
  $seen = @{}
  foreach ($m in [regex]::Matches($latin, '[0-9]{1,2}\.[0-9]{1,2}\.[0-9]{1,2}\.[0-9]{3,5}')) {
    $s = $m.Value
    if ($s.Length -ne 11) { continue }
    if ($seen.ContainsKey($s)) { continue }
    $seen[$s] = $true
    $c = Measure-Tag $latin $s
    if ($c.Ascii -eq 1 -and $c.Utf16 -eq 2) { return $s }
  }
  return $null
}

function Set-VersionTag([byte[]]$Bytes, [string]$From, [string]$To) {
  $latin  = $script:Enc1252.GetString($Bytes)
  $fromB  = $script:Enc1252.GetBytes($From)
  $toB    = $script:Enc1252.GetBytes($To)
  $fromU  = $script:Enc1252.GetBytes((Get-Utf16LatinPattern $From))
  $toU    = $script:Enc1252.GetBytes((Get-Utf16LatinPattern $To))
  $n = 0

  $i = 0
  while (($i = $latin.IndexOf($From, $i, [System.StringComparison]::Ordinal)) -ge 0) {
    [Array]::Copy($toB, 0, $Bytes, $i, $toB.Length); $n++; $i += $From.Length
  }

  $p = $script:Enc1252.GetString($fromU)
  $k = 0
  while (($k = $latin.IndexOf($p, $k, [System.StringComparison]::Ordinal)) -ge 0) {
    [Array]::Copy($toU, 0, $Bytes, $k, $toU.Length); $n++; $k += $fromU.Length
  }
  return $n
}

# =====================================================  补丁点定位
# A：强制更新分支 (test sil,sil ; je ; mov rcx,[rcx+..])
$sigA_old = Cs @(0x40,0x84,0xF6,0x74,0x11,0x48,0x8B,0x89)
$sigA_new = Cs @(0x40,0x84,0xF6,0xEB,0x11,0x48,0x8B,0x89)
# B：闲时静默升级执行点 (test al,al ; je ; lea rdx,[rbp+..] ; mov rcx,rdi)
$sigB_old = Cs @(0x84,0xC0,0x74,0x0D,0x48,0x8D,0x55,0x70,0x48,0x8B,0xCF)
$sigB_new = Cs @(0x84,0xC0,0xEB,0x0D,0x48,0x8D,0x55,0x70,0x48,0x8B,0xCF)

function Find-SpotA([string]$latin, $secs, [byte[]]$bytes) {
  $p = $latin.IndexOf($sigA_new, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 3; How = "already" } }
  $p = $latin.IndexOf($sigA_old, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 3; How = "exact" } }

  foreach ($sk in @("UpdateForce")) {
    $from = 0
    while ($true) {
      $sp = $latin.IndexOf($sk, $from, [System.StringComparison]::Ordinal)
      if ($sp -lt 0) { break }
      $from = $sp + 1
      $rva = OffToRva $secs $sp
      if ($rva -lt 0) { continue }

      foreach ($pat in @(@(0x48,0x8D,0x0D), @(0x48,0x8D,0x15), @(0x4C,0x8D,0x0D), @(0x4C,0x8D,0x15))) {
        $sig = Cs $pat
        $q = 0
        while (($q = $latin.IndexOf($sig, $q, [System.StringComparison]::Ordinal)) -ge 0) {
          if ($q + 7 -ge $bytes.Length) { break }
          $disp = [BitConverter]::ToInt32($bytes, $q + 3)
          $nextRva = OffToRva $secs ($q + 7)
          if ($nextRva -ge 0 -and ($nextRva + $disp) -eq $rva) {
            $limit = [Math]::Min($q + 0x300, $latin.Length - 8)
            for ($r = $q + 7; $r -lt $limit; $r++) {
              if ($latin[$r] -ne [char]0x74) { continue }
              if ($r -lt 3) { continue }
              $prev = $latin.Substring($r - 3, 3)
              if ($prev -eq (Cs @(0x40,0x84,0xF6)) -or $prev -eq (Cs @(0x84,0xC0)) -or
                  $prev -eq (Cs @(0x84,0xDB)) -or $prev -eq (Cs @(0x85,0xC0))) {
                $nxt = $latin.Substring($r + 2, 3)
                if ($nxt -eq (Cs @(0x48,0x8B,0x89)) -or $nxt -eq (Cs @(0x48,0x8B,0x8B))) {
                  return @{ Off = $r; How = "heuristic" }
                }
              }
            }
          }
          $q++
        }
      }
    }
  }
  return $null
}

function Find-SpotB([string]$latin, $secs, [byte[]]$bytes) {
  $p = $latin.IndexOf($sigB_new, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 2; How = "already" } }
  $p = $latin.IndexOf($sigB_old, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 2; How = "exact" } }

  $k = $latin.IndexOf("idle_upgrade_check", [System.StringComparison]::Ordinal)
  if ($k -lt 0) { return $null }
  $krva = OffToRva $secs $k
  if ($krva -lt 0) { return $null }

  $ref = -1
  foreach ($pat in @(@(0x48,0x8D,0x0D), @(0x48,0x8D,0x15), @(0x4C,0x8D,0x0D), @(0x4C,0x8D,0x15))) {
    $sig = Cs $pat
    $q = 0
    while (($q = $latin.IndexOf($sig, $q, [System.StringComparison]::Ordinal)) -ge 0) {
      if ($q + 7 -ge $bytes.Length) { break }
      $disp = [BitConverter]::ToInt32($bytes, $q + 3)
      $nextRva = OffToRva $secs ($q + 7)
      if ($nextRva -ge 0 -and ($nextRva + $disp) -eq $krva) { $ref = $q; break }
      $q++
    }
    if ($ref -ge 0) { break }
  }
  if ($ref -lt 0) { return $null }

  $from = [Math]::Max($ref - 0x120, 0)
  $to   = [Math]::Min($ref + 0x400, $latin.Length - 12)
  for ($r = $from; $r -lt $to; $r++) {
    if ($latin[$r] -ne [char]0x84 -or $latin[$r + 1] -ne [char]0xC0 -or $latin[$r + 2] -ne [char]0x74) { continue }
    if ($latin.Substring($r + 3, 3) -eq (Cs @(0x48,0x8D,0x55)) -and $latin.Substring($r + 9, 3) -eq (Cs @(0x48,0x8B,0xCF))) {
      return @{ Off = $r + 2; How = "heuristic" }
    }
  }
  return $null
}

# =====================================================  进程 / 写入
function Get-RemoteProcesses {
  return @(Get-Process -Name $script:ProcNms -ErrorAction SilentlyContinue)
}

function Stop-RemoteProcesses {
  $procs = Get-RemoteProcesses
  if ($procs.Count -eq 0) { return $true }

  Info ("检测到 UU 远程在运行：" + (($procs | ForEach-Object { $_.ProcessName + "(" + $_.Id + ")" }) -join ", "))
  Info "正在关闭，请稍候（远程会话会断开）"

  foreach ($p in $procs) {
    try { if ($p.MainWindowHandle -ne [IntPtr]::Zero) { [void]$p.CloseMainWindow() } } catch {}
  }
  Start-Sleep -Seconds 2

  $left = Get-RemoteProcesses
  if ($left.Count -gt 0) {
    Info "强制结束残留进程"
    foreach ($p in $left) { try { $p.Kill(); [void]$p.WaitForExit(5000) } catch {} }
  }

  for ($i = 0; $i -lt 20; $i++) {
    if ((Get-RemoteProcesses).Count -eq 0) { Ok "UU 远程已完全退出"; return $true }
    Start-Sleep -Milliseconds 500
  }

  $still = Get-RemoteProcesses
  Warn ("仍有进程无法结束：" + (($still | ForEach-Object { $_.ProcessName + "(" + $_.Id + ")" }) -join ", "))
  Warn "请右键托盘图标退出，或用管理员 PowerShell 再执行一次；GameViewerService 服务本身不影响改文件。"
  return $false
}

# 允许其他进程持有读句柄时也能读；被独占（FileShare.None）时抛异常，由调用方给指引
function Read-BytesShared([string]$Path) {
  $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
  try {
    $len = [int]$fs.Length
    $buf = New-Object byte[] $len
    $read = 0
    while ($read -lt $len) {
      $n = $fs.Read($buf, $read, $len - $read)
      if ($n -le 0) { break }
      $read += $n
    }
    if ($read -ne $len) { $buf = $buf[0..($read - 1)] }
    return ,$buf
  } finally { $fs.Dispose() }
}

function Test-Writable([string]$Path) {
  try {
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $fs.Dispose()
    return $true
  } catch { return $false }
}

function Save-Bytes([string]$Path, [byte[]]$Bytes, [int]$TimeoutSec = 20) {
  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  $last = $null
  while ($true) {
    try {
      $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
      try { $fs.Write($Bytes, 0, $Bytes.Length); $fs.Flush() } finally { $fs.Dispose() }
      return $true
    } catch {
      $last = $_.Exception
      if ((Get-Date) -ge $deadline) { break }
      Start-Sleep -Milliseconds 400
    }
  }
  Warn ("写入失败：" + $Path + " —— " + $last.Message)
  if ($last -is [System.UnauthorizedAccessException]) {
    Warn "这是权限不足：请用「管理员身份运行」的 PowerShell 执行本脚本。"
  } else {
    Warn "文件仍被占用：确认托盘已退出 UU 远程，然后重跑本脚本。"
  }
  return $false
}

# =====================================================  物理兜底层
function Disable-UpgradeExe([string]$BinDir) {
  $exe = Join-Path $BinDir "Upgrade.exe"
  $off = $exe + ".off"

  if (-not (Test-Path -LiteralPath $exe)) {
    if (Test-Path -LiteralPath $off) { Info "C 层：Upgrade.exe 已不存在（保留 .off 备份）" }
    else { Warn "C 层：bin 里没有 Upgrade.exe，跳过" }
    return $true
  }

  if (Test-Path -LiteralPath $off) {
    $h1 = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
    $h2 = (Get-FileHash -LiteralPath $off -Algorithm SHA256).Hash
    if ($h1 -eq $h2) {
      try { Remove-Item -LiteralPath $exe -Force; Ok "C 层：删除 Upgrade.exe（.off 是完全相同的备份）"; return $true }
      catch { Warn ("C 层：删除 Upgrade.exe 失败：" + $_.Exception.Message); return $false }
    }
    $alt = $exe + ".off2"
    try { Rename-Item -LiteralPath $exe -NewName (Split-Path $alt -Leaf) -Force; Ok "C 层：Upgrade.exe 已改名为 .off2（已存在不同的 .off）"; return $true }
    catch { Warn ("C 层：改名失败：" + $_.Exception.Message); return $false }
  }

  try { Rename-Item -LiteralPath $exe -NewName "Upgrade.exe.off" -Force; Ok "C 层：Upgrade.exe 已禁用（改名 .off）"; return $true }
  catch { Warn ("C 层：改名失败：" + $_.Exception.Message); return $false }
}

function Lock-DownloadDir([string]$Dir) {
  if (-not (Test-Path -LiteralPath $Dir)) { Info "D 层：没有 Download 目录，跳过"; return $true }
  try {
    $acl = Get-Acl -LiteralPath $Dir
    $has = @($acl.Access) | Where-Object { $_.AccessControlType -eq "Deny" -and $_.IdentityReference -eq "Everyone" }
    if ($has) { Info "D 层：Download 已锁定"; return $true }
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
      "Everyone", "CreateFiles, WriteData, AppendData", "ContainerInherit, ObjectInherit", "None", "Deny")
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $Dir -AclObject $acl
    Ok "D 层：Download 目录已禁止 Everyone 写入"
    return $true
  } catch {
    Warn ("D 层：设置权限失败（需要管理员）：" + $_.Exception.Message)
    return $false
  }
}

function Unlock-DownloadDir([string]$Dir) {
  if (-not (Test-Path -LiteralPath $Dir)) { return }
  try {
    $acl = Get-Acl -LiteralPath $Dir
    $rules = @($acl.Access) | Where-Object { $_.AccessControlType -eq "Deny" -and $_.IdentityReference -eq "Everyone" }
    if (-not $rules) { Info "D 层：没有需要移除的拒绝规则"; return }
    foreach ($r in $rules) { [void]$acl.RemoveAccessRule($r) }
    Set-Acl -LiteralPath $Dir -AclObject $acl
    Ok "D 层：Download 写入限制已移除"
  } catch { Warn ("D 层：移除限制失败：" + $_.Exception.Message) }
}

# =====================================================  自提权
function Test-Administrator {
  try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Build-RelaunchArguments([string]$ScriptPath, $Bound) {
  $list = New-Object System.Collections.Generic.List[string]
  $list.Add('-NoProfile')
  $list.Add('-ExecutionPolicy'); $list.Add('Bypass')
  $list.Add('-File'); $list.Add('"' + $ScriptPath + '"')
  $skip = @('Elevated', 'NoElevate')
  foreach ($k in $Bound.Keys) {
    if ($skip -contains $k) { continue }
    $v = $Bound[$k]
    if ($v -is [System.Management.Automation.SwitchParameter]) {
      if ($v.IsPresent) { $list.Add('-' + $k) }
    } else {
      $list.Add('-' + $k)
      $list.Add('"' + ([string]$v) + '"')
    }
  }
  $list.Add('-Elevated')
  $list.Add('-NoExit')
  return ($list -join ' ')
}

if (-not $Elevated -and -not $NoElevate -and -not $env:UU_SELF) {
  $isAdmin = Test-Administrator
  if (-not $isAdmin) {
    if ($DryRun) {
      Warn "当前不是管理员；DRY RUN 只读不改，跳过提权（正式执行时会自动请求 UAC）。"
    } else {
      $relaunch = Build-RelaunchArguments $PSCommandPath $PSBoundParameters
      Info "写 Program Files 需要管理员，正在请求提权…"
      Info ("  " + $relaunch)
      try {
        $exe = Join-Path $PSHOME 'powershell.exe'
        if (-not (Test-Path -LiteralPath $exe)) { $exe = 'powershell.exe' }
        Start-Process -FilePath $exe -Verb RunAs -ArgumentList $relaunch -ErrorAction Stop
        return
      } catch {
        Warn ("提权被取消或失败：" + $_.Exception.Message)
        Warn "改用管理员 PowerShell 手动执行，或加 -NoElevate 以普通权限继续（可能写不进 Program Files）。"
        exit 1
      }
    }
  }
}

# =====================================================  主流程
$root    = Resolve-InstallDir $InstallDir
$binDir  = Join-Path $root "bin"
$client  = Join-Path $binDir "GameViewer.exe"

Info ("安装目录 : " + $root)
if ($DryRun) { Info "模式     : DRY RUN（不写任何字节，不结束进程）" }

# ---------------------------------------------------------------- 还原
if ($Revert) {
  if (-not $DryRun) {
    if (-not $NoKill) { [void](Stop-RemoteProcesses) }
  }
  $n = 0
  foreach ($rel in $script:Targets) {
    $p   = Join-Path $root $rel
    $bak = $p + ".bak-orig"
    if (Test-Path -LiteralPath $bak) {
      if ($DryRun) { Info ("将恢复：" + $rel); $n++ }
      else {
        try { Copy-Item -LiteralPath $bak -Destination $p -Force; Ok ("已还原：" + $rel); $n++ }
        catch { Warn ("还原失败：" + $rel + " —— " + $_.Exception.Message) }
      }
    } else { Info ("没有备份，跳过：" + $rel) }
  }

  $upgOff = Join-Path $binDir "Upgrade.exe.off"
  $upgExe = Join-Path $binDir "Upgrade.exe"
  if ((Test-Path -LiteralPath $upgOff) -and -not (Test-Path -LiteralPath $upgExe)) {
    if ($DryRun) { Info "将把 Upgrade.exe.off 改回 Upgrade.exe" }
    else { try { Rename-Item -LiteralPath $upgOff -NewName "Upgrade.exe" -Force; Ok "Upgrade.exe 已恢复" } catch { Warn ("Upgrade.exe 恢复失败：" + $_.Exception.Message) } }
  }

  if (-not $NoPhysical) {
    if ($DryRun) { Info "将移除 Download 的 Everyone 拒绝规则" }
    else { Unlock-DownloadDir (Join-Path $root "Download") }
  }

  if ($DryRun) { Info "DRY RUN 结束，未做改动（预计还原 $n 个文件）" }
  else { Ok ("还原完成，共 $n 个文件。") }
  return
}

# ---------------------------------------------------------------- 预检：进程
if (-not $DryRun -and -not $NoKill) {
  [void](Stop-RemoteProcesses)
}

# ---------------------------------------------------------------- 读取四个组件
if (-not (Test-Path -LiteralPath $client)) { throw "找不到 bin\GameViewer.exe：$client" }

$comps = @()
$unreadable = @()
foreach ($rel in $script:Targets) {
  $p = Join-Path $root $rel
  if (-not (Test-Path -LiteralPath $p)) { Info ("缺少组件，跳过：" + $rel); continue }
  try {
    $comps += [pscustomobject]@{
      Rel   = $rel
      Path  = $p
      Bytes = (Read-BytesShared $p)
      Bak   = $p + ".bak-orig"
    }
  } catch {
    $unreadable += $rel
  }
}

if ($unreadable.Count -gt 0) {
  Warn ("以下文件正被独占打开，读不到：" + ($unreadable -join ", "))
  Warn "UU 远程还在运行。请右键托盘图标 -> 退出（任务管理器里确认没有 GameViewer.exe），"
  Warn "或用「管理员身份运行」的 PowerShell 重跑本脚本；也可以加 -NoKill 先查看诊断。"
  return
}
if ($comps.Count -eq 0) { throw "bin 下没有可处理的组件" }

# ---------------------------------------------------------------- 可写性预检
$notWritable = @()
foreach ($c in $comps) { if (-not (Test-Writable $c.Path)) { $notWritable += $c.Rel } }
if ($notWritable.Count -gt 0) {
  Warn ("以下文件当前不可写：" + ($notWritable -join ", "))
  if ($DryRun) { Info "DRY RUN 仍会继续报告；正式执行前请先退出 UU 远程（或用管理员 PowerShell）。" }
  else {
    Warn "请先完全退出 UU 远程（右键托盘 -> 退出），或用管理员身份运行 PowerShell，然后重跑本脚本。"
    return
  }
}
Info ("当前用户" + $(if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { "：管理员" } else { "：非管理员（写 Program Files 可能需要）" }))

# ---------------------------------------------------------------- 版本伪装
$spoofPlan = @()
if (-not $NoSpoof) {
  if ($Version.Length -ne 11 -or $Version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$') {
    throw "-Version 必须是 11 字符的 x.y.z.build，例如 4.49.0.6162（当前：'$Version'）"
  }

  $tags = @{}
  foreach ($c in $comps) {
    $t = Get-VersionTag $c.Bytes
    if (-not $t) { Warn ("版本串定位失败：" + $c.Rel); continue }
    $tags[$c.Rel] = $t
    Info ("版本串   : " + $c.Rel + " -> " + $t)
  }

  $distinct = @($tags.Values | Select-Object -Unique)
  if ($distinct.Count -gt 1) {
    Warn ("四个组件的版本串不一致：" + (($tags.GetEnumerator() | ForEach-Object { $_.Key + "=" + $_.Value }) -join ", "))
    Warn "已安装版本可能是混合状态，建议先用官方安装包重装后再打补丁。"
  }

  foreach ($c in $comps) {
    if (-not $tags.ContainsKey($c.Rel)) { continue }
    $cur = $tags[$c.Rel]
    if ($cur -eq $Version) { Info ("已是目标版本，跳过：" + $c.Rel); continue }
    $spoofPlan += [pscustomobject]@{ Rel = $c.Rel; From = $cur; To = $Version }
  }
}

# ---------------------------------------------------------------- 跳转点
$spotA = $null; $spotB = $null
$main = $comps | Where-Object { $_.Rel -eq "bin\GameViewer.exe" } | Select-Object -First 1
$latin = $script:Enc1252.GetString($main.Bytes)
$secs  = Get-Sections $main.Bytes
if ($secs.Count -eq 0) { Warn "PE 段表解析失败，启发式定位可能不可用" }

$spotA = Find-SpotA $latin $secs $main.Bytes
$spotB = Find-SpotB $latin $secs $main.Bytes

if ($spotA) { Info ("A 层     : 0x" + $spotA.Off.ToString("X") + "  (" + $spotA.How + ") 强制更新分支") }
else { Warn "A 层定位失败：没找到强制更新分支，这个构建可能改了结构" }
if ($spotB) { Info ("B 层     : 0x" + $spotB.Off.ToString("X") + "  (" + $spotB.How + ") 闲时静默升级") }
else { Warn "B 层定位失败：没找到闲时升级执行点，将只做 A + 物理层" }

if (-not $spotA) {
  $ver = Get-VersionTag $main.Bytes
  Warn ("A 层定位失败：客户端里没有可识别的强制更新分支（当前版本串：" + $(if ($ver) { $ver } else { "未识别" }) + "）")
  Warn "已知原因：原生 4.46 / 4.48 / 4.49 重写了这段判定，4.45 的精确签名和启发式模板都不再匹配。"
  Warn "可行路径：装官方 4.45.0.4318 安装包，再用本脚本 -Version 4.49.0.6162（4.45 本体 + 新版本号）。"
  Warn "若版本串确实是 4.45.0.4318 仍失败，请把 bin\GameViewer.exe 发来重新定位。"
  return
}

# already 判定：换构建时它可能是巧合字节，给一句提醒即可（不做全文件扫描）
if ($spotA.How -eq "already" -and $spotB -and $spotB.How -eq "already") {
  Info "A/B 两处都已是跳转；若启动后仍出现更新页，说明这个构建的判定点已变化。"
}

# ---------------------------------------------------------------- 汇总计划
Say ""
Say "—— 变更计划 ——"
if ($spoofPlan.Count -eq 0) { Say "  版本伪装 : 无需改动" }
foreach ($s in $spoofPlan) { Say ("  版本伪装 : " + $s.Rel + "  " + $s.From + " -> " + $s.To + "  (ASCII 1 + UTF-16 2)") }
Say ("  跳转 A/B : " + $(if ($spotA.How -eq "already") { "已打过" } else { "将写入 EB" }) +
     " / " + $(if (-not $spotB) { "未定位" } elseif ($spotB.How -eq "already") { "已打过" } else { "将写入 EB" }))
if (-not $NoPhysical) {
  $upgExe = Join-Path $binDir "Upgrade.exe"
  $upgOff = $upgExe + ".off"
  if (-not (Test-Path -LiteralPath $upgExe)) { $upgState = "已不存在" }
  elseif (Test-Path -LiteralPath $upgOff) { $upgState = "将删除 .exe（.off 已存在）" }
  else { $upgState = "将改名 .off" }

  $dl = Join-Path $root "Download"
  if (-not (Test-Path -LiteralPath $dl)) { $dlState = "无此目录" }
  else {
    try {
      $hasDeny = @((Get-Acl -LiteralPath $dl).Access) | Where-Object { $_.AccessControlType -eq "Deny" -and $_.IdentityReference -eq "Everyone" }
      if ($hasDeny) { $dlState = "已锁定" } else { $dlState = "将锁定" }
    } catch { $dlState = "将锁定" }
  }
  Say ("  物理兜底 : Upgrade.exe " + $upgState + "；Download " + $dlState)
}
Say ""

if ($DryRun) { Info "DRY RUN 结束，未写入任何字节。"; return }

# ---------------------------------------------------------------- 实施
$fail = 0

foreach ($c in $comps) {
  $plan  = $spoofPlan | Where-Object { $_.Rel -eq $c.Rel }
  $isCli = ($c.Rel -eq "bin\GameViewer.exe")
  $needA = $isCli -and $spotA -and ($c.Bytes[$spotA.Off] -ne 0xEB)
  $needB = $isCli -and $spotB -and ($c.Bytes[$spotB.Off] -ne 0xEB)

  if (-not $plan -and -not $needA -and -not $needB) { Info ("无需改动：" + $c.Rel); continue }

  if (-not (Test-Path -LiteralPath $c.Bak)) {
    try { Copy-Item -LiteralPath $c.Path -Destination $c.Bak -Force; Info ("备份：" + $c.Rel + " -> .bak-orig") }
    catch { Warn ("备份失败，跳过写入：" + $c.Rel + " —— " + $_.Exception.Message); $fail++; continue }
  }

  $changed = $false

  if ($plan) {
    $n = Set-VersionTag $c.Bytes $plan.From $plan.To
    if ($n -gt 0) { $changed = $true; Ok ("版本伪装：" + $c.Rel + " 替换 " + $n + " 处 -> " + $plan.To) }
    else { Warn ("版本伪装：" + $c.Rel + " 未命中任何版本串"); $fail++ }
  }

  if ($needA) { $c.Bytes[$spotA.Off] = 0xEB; $changed = $true; Ok ("A 层已写入：0x" + $spotA.Off.ToString("X")) }
  if ($needB) { $c.Bytes[$spotB.Off] = 0xEB; $changed = $true; Ok ("B 层已写入：0x" + $spotB.Off.ToString("X")) }

  if (-not $changed) { continue }
  if (-not (Save-Bytes $c.Path $c.Bytes)) { $fail++ }
}

# ---------------------------------------------------------------- 物理层
if (-not $NoPhysical) {
  if (-not (Disable-UpgradeExe $binDir)) { $fail++ }
  if (-not (Lock-DownloadDir (Join-Path $root "Download"))) { $fail++ }
}

Say ""
if ($fail -gt 0) {
  Warn ("完成，但有 $fail 项失败，见上方 [ ! ] 行。")
} else {
  Ok "全部完成：无强制更新弹窗、无闲时静默升级、版本已伪装。"
  Say ""
  Say ("启动方式：" + (Join-Path $root "GameViewer.exe") + "   （用根目录引导器，不要直接跑 bin\GameViewer.exe）")
}

if ($Launch) {
  $boot = Join-Path $root "GameViewer.exe"
  if (Test-Path -LiteralPath $boot) { Start-Process -FilePath $boot; Info "已启动客户端" }
  else { Warn ("引导器不存在：" + $boot) }
}

