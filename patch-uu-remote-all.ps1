<#
  UU 远程（网易 GameViewer）一体化补丁  ——  合并版 v3

  一次做完四件事：
    1. 版本伪装：bin 下四个二进制（Client / Server / Healthd / Launcher）的版本串
       等长替换（ASCII 1 处 + UTF-16 2 处 / 每组件）。四个必须一起改，
       只改客户端会让客户端启动 1~2 秒后静默 exit(-1)。
    2. A 层 去强制更新弹窗：GameViewer.exe 的 UpdateForce 分支 JZ -> JMP。
    3. B 层 停闲时静默升级：GameViewer.exe 的 idle_upgrade_check 执行体 JZ -> JMP。
    4. C/D 层 物理兜底：禁用 Upgrade.exe、Download 目录拒绝写入。

  定位方式：精确字节特征 -> 启发式（字符串 RIP 相对引用回溯）-> 明确报错不盲写。
  写入方式：先备份 .bak-orig，写入失败自动重试，写完重新读盘校验。

  用法：
    patch-uu-remote-all.cmd                  打开菜单：[1] 官网 [2] 打补丁 [3] 去除补丁 [4] GitHub
    patch-uu-remote-all.cmd patch            直接全量打补丁，不进菜单（默认伪装 4.49.0.6162）
    patch-uu-remote-all.cmd dry              只预检，不写任何字节
    patch-uu-remote-all.cmd revert           全部还原
    patch-uu-remote-all.cmd -NoSpoof         只做 A/B/C/D，不动版本号
    patch-uu-remote-all.cmd -Version 4.48.4.6020

  参数：
    -Version <x.y.z.build>  目标伪装版本，必须 11 字符；默认 4.49.0.6162
    -InstallDir <path>      安装根目录（默认自动探测注册表 + 常见路径）
    -NoSpoof                跳过版本伪装
    -NoPhysical             跳过 C/D 层（不动 Upgrade.exe / Download 权限）
    -NoKill                 不自动结束 UU 远程进程
    -Revert                 全部还原
    -DryRun                 只报告，不写任何字节
    -Launch                 完成后启动客户端（根目录引导器）
    -Quiet                  精简输出
    -NoElevate              跳过自提权（已在管理员 PowerShell 里时用）
    -Force                  四组件版本串不一致时仍然继续（默认中止）
    -Detail                 显示每一步的细节（默认只显示阶段和结果）
    -NoUi                   关闭进度条，输出退化为纯文本追加
    -Menu                   无参数时强制进菜单（默认无参数即进菜单）
#>
param(
  [string]$ArgLine = "",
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
  [switch]$Force,
  [switch]$Detail,
  [switch]$NoUi,
  [switch]$Elevated,
  [switch]$Menu
)

$ErrorActionPreference = "Stop"
$script:CliGiven = $false

# ============================================================ 控制台编码
# 读窗口真实代码页，不写死 936：936 窗口输出 GBK，65001 窗口输出 UTF-8，两边都对得上。
$script:Cp = 0
if ($env:UU_SELF) {
  # 由 .cmd 拉起：批处理已 chcp 936，这里再强制钉一次内核代码页，
  # 防止个别机器上 autorun / 组策略把 chcp 冲掉导致中文变乱码
  try {
    if (-not ('UUC.Cp' -as [type])) {
      Add-Type -Namespace UUC -Name Cp -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleOutputCP(uint wCodePageID);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleCP(uint wCodePageID);
'@
    }
    [void][UUC.Cp]::SetConsoleOutputCP(936)
    [void][UUC.Cp]::SetConsoleCP(936)
  } catch {}
  $script:Cp = 936
} else {
  try {
    $rawCp = (& chcp) 2>$null | Out-String
    if ($rawCp -match '(\d{3,5})') { $script:Cp = [int]$Matches[1] }
  } catch {}
  if ($script:Cp -le 0) { $script:Cp = 936 }
}
try {
  [Console]::OutputEncoding = [Text.Encoding]::GetEncoding($script:Cp)
  $OutputEncoding = [Console]::OutputEncoding
} catch {}

# ============================================================ 常量
$script:Enc     = [Text.Encoding]::GetEncoding(28591)
$script:ProcNms = @("GameViewer", "GameViewerServer", "GameViewerHealthd", "GameViewerLauncher")
$script:SvcName = "GameViewerService"
$script:Targets = @("bin\GameViewer.exe", "bin\GameViewerServer.exe", "bin\GameViewerHealthd.exe", "bin\GameViewerLauncher.exe")

# ============================================================ 呈现层
# 目标：CMD 里只有中文界面 + 一行进度条；引擎的细节默认不刷屏（加 -Detail 才显示）。
$script:Ui = @{
  Width   = 78
  Total   = 6
  Cur     = 0
  Label   = ""
  T0      = (Get-Date)
  BarLen  = 0
  Live    = $false
  ShowAll = [bool]$Detail
  Done    = $false
  Started = $false
}
if (-not $Quiet -and -not $NoUi) {
  try { $script:Ui.Width = [Math]::Max(40, [Console]::WindowWidth - 1) } catch { $script:Ui.Width = 78 }
  $script:Ui.Live = -not [Console]::IsOutputRedirected
  if ($env:UU_FORCEUI -eq '1') { $script:Ui.Live = $true }
}

function Ui-Pad([string]$s) {
  if ($s.Length -ge $script:Ui.Width) { return $s.Substring(0, $script:Ui.Width) }
  return $s + (' ' * ($script:Ui.Width - $s.Length))
}

function Ui-Bar {
  if (-not $script:Ui.Live -or $script:Ui.Done -or -not $script:Ui.Started) { return }
  $pct = 0
  if ($script:Ui.Total -gt 0) { $pct = [int](100 * $script:Ui.Cur / $script:Ui.Total) }
  if ($pct -gt 100) { $pct = 100 }
  if ($pct -lt 0) { $pct = 0 }
  $cells = 20
  $fill = [int]($pct * $cells / 100)
  $bar = ('#' * $fill) + ('-' * ($cells - $fill))
  $el = [TimeSpan]::FromSeconds([int](((Get-Date) - $script:Ui.T0).TotalSeconds))
  $line = "  [$bar] {0,3}%  {1:00}:{2:00}" -f $pct, $el.Minutes, $el.Seconds
  $line = Ui-Pad $line
  [Console]::Write("`r" + $line)
  $script:Ui.BarLen = $line.Length
}

function Ui-ClearBar {
  if (-not $script:Ui.Live -or $script:Ui.BarLen -le 0) { return }
  [Console]::Write("`r" + (' ' * $script:Ui.BarLen) + "`r")
  $script:Ui.BarLen = 0
}

function Ui-HideCursor { if ($script:Ui.Live) { try { [Console]::CursorVisible = $false } catch {} } }
function Ui-ShowCursor { if ($script:Ui.Live) { try { [Console]::CursorVisible = $true } catch {} } }

# conhost 里中文糊，多半是窗口用了点阵字体；运行时换成等宽中文字体（不动注册表）
function Set-ConsoleFont {
  if (-not $script:Ui.Live -or $env:UU_NOFONT -eq '1') { return }
  try {
    if (-not ('UUC.ConsoleFont' -as [type])) {
      Add-Type -Namespace UUC -Name ConsoleFont -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct FONTINFOEX {
  public uint cbSize;
  public uint nFont;
  public short dwFontSizeX;
  public short dwFontSizeY;
  public uint FontFamily;
  public uint FontWeight;
  [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
  public string FaceName;
}
[DllImport("kernel32.dll", SetLastError = true)]
public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern bool SetCurrentConsoleFontEx(IntPtr hConsoleOutput, bool bMaximumWindow, ref FONTINFOEX lpConsoleCurrentFontEx);
'@
    }
    $h = [UUC.ConsoleFont]::GetStdHandle(-11)
    $cands = @(
      @('新宋体', 8, 18), @('新宋体', 8, 16),
      @('宋体', 8, 18), @('黑体', 8, 18),
      @('Consolas', 0, 16)
    )
    foreach ($f in $cands) {
      $fi = New-Object UUC.ConsoleFont+FONTINFOEX
      $fi.cbSize = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($fi)
      $fi.FaceName = [string]$f[0]
      $fi.FontFamily = 54
      $fi.FontWeight = 400
      $fi.dwFontSizeX = [int16]$f[1]
      $fi.dwFontSizeY = [int16]$f[2]
      if ([UUC.ConsoleFont]::SetCurrentConsoleFontEx($h, $false, [ref]$fi)) { return }
    }
  } catch {}
}

# 只在窗口窄到放不下进度条时“横向”补一点；纵向一律不动，
# 否则提权后会弹出一个占满屏幕的巨窗口。
function Ui-InitSize {
  if (-not $script:Ui.Live) { return }
  try {
    $w = [Console]::WindowWidth
    $h = [Console]::WindowHeight
    if ($w -lt 84 -and -not ($env:UU_NORESIZE -eq '1')) {
      $maxW = 88
      try { $maxW = [Math]::Min($maxW, [Console]::LargestWindowWidth) } catch {}
      $nw = [Math]::Min([Math]::Max($w, 84), $maxW)
      if ($nw -gt $w) {
        try { if ([Console]::BufferWidth -lt $nw) { [Console]::BufferWidth = $nw } } catch {}
        try { if ([Console]::BufferHeight -lt $h) { [Console]::BufferHeight = $h } } catch {}
        try { [Console]::SetWindowSize($nw, $h) } catch {}
      }
    }
  } catch {}
  try {
    $w2 = [Console]::WindowWidth
    if ($w2 -gt 4) { $script:Ui.Width = [Math]::Max(40, [Math]::Min($w2 - 1, 96)) }
  } catch {}
}

function Short-Name([string]$rel) {
  if ($rel -like "*Server*")   { return "Server" }
  if ($rel -like "*Healthd*")  { return "Healthd" }
  if ($rel -like "*Launcher*") { return "Launcher" }
  return "Client"
}

# 启动提示分两行，避免长路径把窗口挤到换行错位
function Show-Launch([string]$boot) {
  Say "  启动方式" -ForegroundColor Gray
  Say ("            " + $boot) -ForegroundColor White
  Say "            用根目录引导器启动，不要直接双击 bin\GameViewer.exe" -ForegroundColor DarkGray
}

function Set-UiTitle {
  try { $Host.UI.RawUI.WindowTitle = "UU 远程 一体化补丁" } catch {}
}

function Say([string]$m = "", [ConsoleColor]$ForegroundColor = [ConsoleColor]::Gray) {
  if ($Quiet) { return }
  Ui-ClearBar
  Write-Host $m -ForegroundColor $ForegroundColor
  Ui-Bar
}

function Step([string]$m) {
  if ($Quiet) { return }
  $n = 0; $tot = $script:Ui.Total; $label = $m
  if ($m -match '^\s*\[(\d+)/(\d+)\]\s*(.+)$') {
    $n = [int]$Matches[1]; $tot = [int]$Matches[2]; $label = $Matches[3]
  } else {
    $n = $script:Ui.Cur + 1
  }
  $script:Ui.Cur = $n; $script:Ui.Total = $tot; $script:Ui.Label = $label
  $script:Ui.Started = $true
  Ui-ClearBar
  Write-Host ""
  Write-Host ("  [" + $n + "/" + $tot + "] " + $label) -ForegroundColor Cyan
  Ui-Bar
}

function Info([string]$m) {
  if ($Quiet -or -not $script:Ui.ShowAll) { return }
  Say ("          " + $m) -ForegroundColor DarkGray
}
function Ok([string]$m)   { if ($Quiet) { return }; Say ("          [OK] " + $m) -ForegroundColor Green }
function Warn([string]$m) { Say ("          [!]  " + $m) -ForegroundColor Yellow }
function Bad([string]$m)  { Say ("          [x]  " + $m) -ForegroundColor Red }

function Ui-Done([string]$tail = "") {
  if ($Quiet) { return }
  $script:Ui.Cur = $script:Ui.Total
  Ui-ClearBar
  if ($script:Ui.Live -and $script:Ui.Started) {
    $script:Ui.Done = $true
    $cells = 20
    $line = "  [" + ('#' * $cells) + "] 100%  OK"
    [Console]::Write((Ui-Pad $line))
    [Console]::Write("`r`n")
  }
  $script:Ui.Done = $true
  Ui-ShowCursor
  if ($tail) { Say $tail -ForegroundColor Green }
}

function Show-Usage {
  Say ""
  Say "  UU 远程一体化补丁"
  Say ""
  Say "    patch-uu-remote-all.cmd                 打开菜单（推荐）"
  Say "    patch-uu-remote-all.cmd patch           直接全量打补丁，不进菜单"
  Say "    patch-uu-remote-all.cmd dry             预检，不写字节"
  Say "    patch-uu-remote-all.cmd revert          全部还原"
  Say "    patch-uu-remote-all.cmd -NoSpoof        不动版本号"
  Say "    patch-uu-remote-all.cmd -Version 4.49.0.6162"
  Say ""
  Say "  参数：-Version -InstallDir -NoSpoof -NoPhysical -NoKill -Revert -Menu"
  Say "        -DryRun -Launch -Quiet -NoElevate -Force -Detail -NoUi"
  Say ""
}

# ============================================================ 参数解析（.cmd 透传）
function Split-ArgLine([string]$s) {
  $out = New-Object System.Collections.Generic.List[string]
  if (-not $s) { return $out }
  $cur = New-Object System.Text.StringBuilder
  $inQ = $false
  foreach ($ch in $s.ToCharArray()) {
    if ($ch -eq [char]34) { $inQ = -not $inQ; continue }
    if (-not $inQ -and ($ch -eq ' ' -or $ch -eq [char]9)) {
      if ($cur.Length -gt 0) { $out.Add($cur.ToString()); [void]$cur.Clear() }
      continue
    }
    [void]$cur.Append($ch)
  }
  if ($cur.Length -gt 0) { $out.Add($cur.ToString()) }
  return $out
}

if ($ArgLine) {
  $toks = @(Split-ArgLine $ArgLine)
  $i = 0
  while ($i -lt $toks.Count) {
    $n = $toks[$i].TrimStart('-').ToLower()
    $v = $null
    if ($i + 1 -lt $toks.Count) { $v = $toks[$i + 1] }
    if ($n -eq 'dry' -or $n -eq 'dryrun')       { $DryRun = $true;  $i += 1 }
    elseif ($n -eq 'patch' -or $n -eq 'full' -or $n -eq 'apply') { $script:CliGiven = $true; $i += 1 }
    elseif ($n -eq 'revert')                     { $Revert = $true;  $i += 1 }
    elseif ($n -eq 'version')                    { if ($v) { $Version = $v; $i += 2 } else { $i += 1 } }
    elseif ($n -eq 'installdir')                 { if ($v) { $InstallDir = $v; $i += 2 } else { $i += 1 } }
    elseif ($n -eq 'nospoof')                    { $NoSpoof = $true; $i += 1 }
    elseif ($n -eq 'nosphysical')                { $NoPhysical = $true; $i += 1 }
    elseif ($n -eq 'nokill')                     { $NoKill = $true; $i += 1 }
    elseif ($n -eq 'noelevate')                  { $NoElevate = $true; $i += 1 }
    elseif ($n -eq 'launch')                     { $Launch = $true; $i += 1 }
    elseif ($n -eq 'quiet')                      { $Quiet = $true; $i += 1 }
    elseif ($n -eq 'force')                      { $Force = $true; $i += 1 }
    elseif ($n -eq 'detail' -or $n -eq 'verbose') { $Detail = $true; $i += 1 }
    elseif ($n -eq 'noui')                       { $NoUi = $true; $i += 1 }
    elseif ($n -eq 'help' -or $n -eq 'h' -or $n -eq '?') { Show-Usage; exit 0 }
    else { Warn ("忽略未知参数：" + $toks[$i]); $i += 1 }
  }
}

# 参数可能改变了呈现方式（-Detail / -Quiet / -NoUi），在此重新生效
$script:Ui.ShowAll = [bool]$Detail
$script:Ui.T0 = Get-Date
if ($Quiet -or $NoUi) { $script:Ui.Live = $false }

# ============================================================ 安装目录
function Resolve-InstallDir([string]$Given) {
  if ($Given) {
    $Given = $Given.Trim().Trim('"').TrimEnd('\')
    if (-not (Test-Path -LiteralPath $Given)) { throw "路径不存在：$Given" }
    $p = (Resolve-Path -LiteralPath $Given).Path
    if (Test-Path -LiteralPath (Join-Path $p "bin\GameViewer.exe")) { return $p }
    if ((Split-Path $p -Leaf) -ieq "bin") {
      $par = Split-Path $p -Parent
      if (Test-Path -LiteralPath (Join-Path $par "bin\GameViewer.exe")) { return $par }
    }
    throw "该目录下找不到 bin\GameViewer.exe：$Given"
  }

  $cands = New-Object System.Collections.Generic.List[string]
  foreach ($key in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                     "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
                     "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*")) {
    try {
      foreach ($it in @(Get-ItemProperty -Path $key -ErrorAction SilentlyContinue)) {
        if (-not $it) { continue }
        $dn  = [string]$it.DisplayName
        $ico = [string]$it.DisplayIcon
        $loc = [string]$it.InstallLocation
        $hit = ($dn -like "*UU远程*") -or ($dn -like "*UU Remote*") -or ($dn -like "*GameViewer*") -or ($ico -like "*GameViewer*")
        if (-not $hit) { continue }
        if ($ico) {
          $p1 = ($ico -split ",")[0].Trim().Trim('"')
          if ($p1) {
            $cands.Add((Split-Path $p1 -Parent))
            $cands.Add((Split-Path (Split-Path $p1 -Parent) -Parent))
          }
        }
        if ($loc) { $cands.Add($loc.Trim().Trim('"').TrimEnd('\')) }
      }
    } catch {}
  }
  foreach ($b in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
    if ($b) { $cands.Add((Join-Path $b "Netease\GameViewer")) }
  }
  foreach ($d in @("D:\Program Files\Netease\GameViewer",
                   "C:\Program Files\Netease\GameViewer",
                   "C:\Program Files (x86)\Netease\GameViewer",
                   "D:\Netease\GameViewer",
                   "C:\Netease\GameViewer",
                   "D:\UU远程\GameViewer",
                   "C:\UU远程\GameViewer")) { $cands.Add($d) }

  foreach ($c in $cands) {
    if (-not $c) { continue }
    if (Test-Path -LiteralPath (Join-Path $c "bin\GameViewer.exe")) { return (Resolve-Path -LiteralPath $c).Path }
  }

  # 再扫一层常见根目录下名字相关的子目录（安装路径被改过时兜底）
  foreach ($r in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA, "D:\", "E:\", "F:\")) {
    if (-not $r -or -not (Test-Path -LiteralPath $r)) { continue }
    try {
      $subs = @(Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match 'Netease|UU|GameViewer' })
      foreach ($d in $subs) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName "bin\GameViewer.exe")) { return $d.FullName }
        foreach ($d2 in @(Get-ChildItem -LiteralPath $d.FullName -Directory -ErrorAction SilentlyContinue)) {
          if (Test-Path -LiteralPath (Join-Path $d2.FullName "bin\GameViewer.exe")) { return $d2.FullName }
        }
      }
    } catch {}
  }

  # 交互式终端里让用户直接输入，避免只因为路径特殊就整脚本失败
  if (-not [Console]::IsInputRedirected) {
    for ($k = 0; $k -lt 3; $k++) {
      Ui-ClearBar
      Write-Host "  没自动找到 UU 远程安装目录。" -ForegroundColor Yellow
      Write-Host "  请粘贴安装目录（含 bin\GameViewer.exe 的那一层），直接回车放弃：" -ForegroundColor Yellow
      $in = Read-Line "  目录"
      if (-not $in) { break }
      $in = $in.Trim().Trim('"').TrimEnd('\')
      if (Test-Path -LiteralPath (Join-Path $in "bin\GameViewer.exe")) { return (Resolve-Path -LiteralPath $in).Path }
      if ((Split-Path $in -Leaf) -ieq "bin" -and (Test-Path -LiteralPath (Join-Path (Split-Path $in -Parent) "bin\GameViewer.exe"))) {
        return (Resolve-Path -LiteralPath (Split-Path $in -Parent)).Path
      }
      Write-Host "  这个目录里没有 bin\GameViewer.exe，再试一次。" -ForegroundColor Red
    }
  }

  throw "没找到 UU 远程安装目录。用 -InstallDir 指定，例如：-InstallDir 'D:\Program Files\Netease\GameViewer'"
}

# ============================================================ PE / 字节工具
function Get-Sections([byte[]]$b) {
  if ($b.Length -lt 0x40) { return @() }
  $pe = [BitConverter]::ToInt32($b, 0x3C)
  if ($pe -le 0 -or $pe + 0x18 -ge $b.Length) { return @() }
  $n    = [BitConverter]::ToUInt16($b, $pe + 6)
  $opt  = [BitConverter]::ToUInt16($b, $pe + 20)
  $base = $pe + 24 + $opt
  $list = @()
  for ($i = 0; $i -lt $n; $i++) {
    $o = $base + $i * 40
    if ($o + 40 -gt $b.Length) { break }
    $name  = $script:Enc.GetString($b, $o, 8).Trim([char]0)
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

function Cs([int[]]$arr) { -join ($arr | ForEach-Object { [char]$_ }) }

# 代码段范围，启发式只在 .text 里搜，减少误命中
function Get-TextRange($secs, [int]$len) {
  $t = $secs | Where-Object { $_.Name -eq ".text" } | Select-Object -First 1
  if ($t) { return @{ From = [int]$t.Raw; To = [int]([Math]::Min($t.Raw + $t.RawSize - 8, $len)) } }
  return @{ From = 0; To = $len }
}

# ============================================================ 版本串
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

# 真版本常量判据：ASCII 命中 1 次 + UTF-16LE 命中 2 次（FileVersion / ProductVersion）
function Get-VersionTag([byte[]]$Bytes) {
  $latin = $script:Enc.GetString($Bytes)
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

# 等长替换：ASCII 若干处 + UTF-16LE 若干处
function Set-VersionTag([byte[]]$Bytes, [string]$From, [string]$To) {
  $latin = $script:Enc.GetString($Bytes)
  $fromB = $script:Enc.GetBytes($From)
  $toB   = $script:Enc.GetBytes($To)
  $fromU = $script:Enc.GetBytes((Get-Utf16LatinPattern $From))
  $toU   = $script:Enc.GetBytes((Get-Utf16LatinPattern $To))
  $n = 0
  $i = 0
  while (($i = $latin.IndexOf($From, $i, [System.StringComparison]::Ordinal)) -ge 0) {
    [Array]::Copy($toB, 0, $Bytes, $i, $toB.Length); $n++; $i += $From.Length
  }
  $p = $script:Enc.GetString($fromU)
  $k = 0
  while (($k = $latin.IndexOf($p, $k, [System.StringComparison]::Ordinal)) -ge 0) {
    [Array]::Copy($toU, 0, $Bytes, $k, $toU.Length); $n++; $k += $fromU.Length
  }
  return $n
}

# ============================================================ 补丁点特征
# A：test sil,sil ; jz +0x11 ; mov rcx,[rcx+..]      强制更新分支
$script:SigAOld = Cs @(0x40, 0x84, 0xF6, 0x74, 0x11, 0x48, 0x8B, 0x89)
$script:SigANew = Cs @(0x40, 0x84, 0xF6, 0xEB, 0x11, 0x48, 0x8B, 0x89)
# B：test al,al ; jz +0x0D ; lea rdx,[rbp+..] ; mov rcx,rdi   闲时升级
$script:SigBOld = Cs @(0x84, 0xC0, 0x74, 0x0D, 0x48, 0x8D, 0x55, 0x70, 0x48, 0x8B, 0xCF)
$script:SigBNew = Cs @(0x84, 0xC0, 0xEB, 0x0D, 0x48, 0x8D, 0x55, 0x70, 0x48, 0x8B, 0xCF)

function Find-SpotA([string]$latin, $secs, [byte[]]$bytes) {
  $p = $latin.IndexOf($script:SigANew, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 3; How = "already" } }
  $p = $latin.IndexOf($script:SigAOld, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 3; How = "exact" } }

  # 启发式：找 UpdateForce 字符串的 RIP 相对引用，再在它后面找 test xx,xx / jz / mov rcx,[rcx+..]
  $tr = Get-TextRange $secs $latin.Length
  $from = 0
  while ($true) {
    $sp = $latin.IndexOf("UpdateForce", $from, [System.StringComparison]::Ordinal)
    if ($sp -lt 0) { break }
    $from = $sp + 1
    $rva = OffToRva $secs $sp
    if ($rva -lt 0) { continue }
    foreach ($pat in @(@(0x48,0x8D,0x0D), @(0x48,0x8D,0x15), @(0x4C,0x8D,0x0D), @(0x4C,0x8D,0x15))) {
      $sig = Cs $pat
      $q = $tr.From
      while ($q -lt $tr.To -and ($q = $latin.IndexOf($sig, $q, [System.StringComparison]::Ordinal)) -ge 0) {
        if ($q -ge $tr.To) { break }
        if ($q + 7 -ge $bytes.Length) { break }
        $disp = [BitConverter]::ToInt32($bytes, $q + 3)
        $nextRva = OffToRva $secs ($q + 7)
        if ($nextRva -ge 0 -and ($nextRva + $disp) -eq $rva) {
          $limit = [Math]::Min($q + 0x300, $latin.Length - 8)
          for ($r = $q + 7; $r -lt $limit; $r++) {
            if ($latin[$r] -ne [char]0x74) { continue }
            if ($r -lt 3) { continue }
            $prev = $latin.Substring($r - 3, 3)
            $testLike = ($prev -eq (Cs @(0x40,0x84,0xF6))) -or ($prev -eq (Cs @(0x84,0xC0))) -or
                        ($prev -eq (Cs @(0x84,0xDB))) -or ($prev -eq (Cs @(0x85,0xC0)))
            if (-not $testLike) { continue }
            $nxt = $latin.Substring($r + 2, 3)
            if (($nxt -eq (Cs @(0x48,0x8B,0x89))) -or ($nxt -eq (Cs @(0x48,0x8B,0x8B)))) {
              return @{ Off = $r; How = "heuristic" }
            }
          }
        }
        $q++
      }
    }
  }
  return $null
}

function Find-SpotB([string]$latin, $secs, [byte[]]$bytes) {
  $p = $latin.IndexOf($script:SigBNew, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 2; How = "already" } }
  $p = $latin.IndexOf($script:SigBOld, [System.StringComparison]::Ordinal)
  if ($p -ge 0) { return @{ Off = $p + 2; How = "exact" } }

  # 启发式：找 idle_upgrade_check 字符串的 RIP 相对引用，再在窗口内找 test al,al / jz / lea rdx,[rbp+70] / mov rcx,rdi
  $k = $latin.IndexOf("idle_upgrade_check", [System.StringComparison]::Ordinal)
  if ($k -lt 0) { return $null }
  $krva = OffToRva $secs $k
  if ($krva -lt 0) { return $null }

  $tr = Get-TextRange $secs $latin.Length
  $ref = -1
  foreach ($pat in @(@(0x48,0x8D,0x0D), @(0x48,0x8D,0x15), @(0x4C,0x8D,0x0D), @(0x4C,0x8D,0x15))) {
    $sig = Cs $pat
    $q = $tr.From
    while ($q -lt $tr.To -and ($q = $latin.IndexOf($sig, $q, [System.StringComparison]::Ordinal)) -ge 0) {
      if ($q -ge $tr.To) { break }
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
    if ($latin[$r] -ne [char]0x84) { continue }
    if ($latin[$r + 1] -ne [char]0xC0) { continue }
    if ($latin[$r + 2] -ne [char]0x74) { continue }
    if ($latin.Substring($r + 3, 3) -eq (Cs @(0x48,0x8D,0x55)) -and $latin.Substring($r + 9, 3) -eq (Cs @(0x48,0x8B,0xCF))) {
      return @{ Off = $r + 2; How = "heuristic" }
    }
  }
  return $null
}

# ============================================================ 进程 / 服务
function Get-RemoteProcesses { return @(Get-Process -Name $script:ProcNms -ErrorAction SilentlyContinue) }

function Stop-RemoteProcesses {
  $procs = Get-RemoteProcesses
  if ($procs.Count -eq 0) { return $true }
  Warn ("UU 远程在运行：" + (($procs | ForEach-Object { $_.ProcessName + "(" + $_.Id + ")" }) -join ", "))
  Info "正在关闭，远程会话会断开"
  foreach ($p in $procs) { try { if ($p.MainWindowHandle -ne [IntPtr]::Zero) { [void]$p.CloseMainWindow() } } catch {} }
  Start-Sleep -Seconds 2
  $left = Get-RemoteProcesses
  if ($left.Count -gt 0) {
    Info "强制结束残留进程"
    foreach ($p in $left) { try { $p.Kill(); [void]$p.WaitForExit(5000) } catch {} }
  }
  for ($i = 0; $i -lt 20; $i++) {
    if ((Get-RemoteProcesses).Count -eq 0) { Ok "客户端已完全退出"; return $true }
    Start-Sleep -Milliseconds 500
  }
  $still = Get-RemoteProcesses
  Warn ("仍有进程无法结束：" + (($still | ForEach-Object { $_.ProcessName + "(" + $_.Id + ")" }) -join ", "))
  Warn "请右键托盘图标退出，或用管理员 PowerShell 再跑一次。"
  return $false
}

function Stop-RemoteService {
  $svc = Get-Service -Name $script:SvcName -ErrorAction SilentlyContinue
  if (-not $svc) { return }
  if ($svc.Status -eq "Stopped") { return }
  Info ("停止服务 " + $script:SvcName)
  try { Stop-Service -Name $script:SvcName -Force -ErrorAction Stop } catch { Warn ("服务停止失败：" + $_.Exception.Message); return }
  for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Milliseconds 400
    $svc.Refresh()
    if ($svc.Status -eq "Stopped") { return }
  }
}

function Start-RemoteService {
  $svc = Get-Service -Name $script:SvcName -ErrorAction SilentlyContinue
  if (-not $svc) { return }
  if ($svc.Status -eq "Running") { return }
  try { Start-Service -Name $script:SvcName -ErrorAction SilentlyContinue; Start-Sleep -Seconds 1 } catch {}
}

# ============================================================ 读写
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
    Warn "权限不足：请用管理员身份运行。"
  } else {
    Warn "文件仍被占用：请右键托盘图标彻底退出 UU 远程后重试。"
  }
  return $false
}

# ============================================================ 物理层
function Disable-UpgradeExe([string]$BinDir) {
  $exe = Join-Path $BinDir "Upgrade.exe"
  $off = $exe + ".off"

  if (-not (Test-Path -LiteralPath $exe)) {
    if (Test-Path -LiteralPath $off) { Info "C 层：Upgrade.exe 已不存在，保留 .off 备份" }
    else { Warn "C 层：bin 里没有 Upgrade.exe，跳过" }
    return $true
  }

  if (Test-Path -LiteralPath $off) {
    $h1 = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
    $h2 = (Get-FileHash -LiteralPath $off -Algorithm SHA256).Hash
    if ($h1 -eq $h2) {
      try { Remove-Item -LiteralPath $exe -Force; Ok "C 层：已删除 Upgrade.exe（.off 备份内容相同）"; return $true }
      catch { Warn ("C 层：删除 Upgrade.exe 失败：" + $_.Exception.Message); return $false }
    }
    try {
      Rename-Item -LiteralPath $exe -NewName "Upgrade.exe.off2" -Force
      Ok "C 层：.off 内容不同，本次改为 .off2"
      return $true
    } catch { Warn ("C 层：改名失败：" + $_.Exception.Message); return $false }
  }

  try { Rename-Item -LiteralPath $exe -NewName "Upgrade.exe.off" -Force; Ok "C 层：Upgrade.exe 已改名为 .off"; return $true }
  catch { Warn ("C 层：改名失败：" + $_.Exception.Message); return $false }
}

function Lock-DownloadDir([string]$Dir) {
  if (-not (Test-Path -LiteralPath $Dir)) { Info "D 层：没有 Download 目录，跳过"; return $true }
  try {
    $acl = Get-Acl -LiteralPath $Dir
    $has = @($acl.Access) | Where-Object { $_.AccessControlType -eq "Deny" -and ([string]$_.IdentityReference) -like "*Everyone*" }
    if ($has) { Info "D 层：Download 目录已锁定"; return $true }
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
      "Everyone", "CreateFiles, WriteData, AppendData", "ContainerInherit, ObjectInherit", "None", "Deny")
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $Dir -AclObject $acl
    Ok "D 层：Download 目录已禁止 Everyone 写入"
    return $true
  } catch {
    Warn ("D 层：设置 ACL 失败（需要管理员）：" + $_.Exception.Message)
    return $false
  }
}

function Unlock-DownloadDir([string]$Dir) {
  if (-not (Test-Path -LiteralPath $Dir)) { return $true }
  try {
    $acl = Get-Acl -LiteralPath $Dir
    $rules = @($acl.Access) | Where-Object { $_.AccessControlType -eq "Deny" -and ([string]$_.IdentityReference) -like "*Everyone*" }
    if (-not $rules) { Info "D 层：没有需要移除的拒绝规则"; return $true }
    foreach ($r in $rules) { [void]$acl.RemoveAccessRule($r) }
    Set-Acl -LiteralPath $Dir -AclObject $acl
    Ok "D 层：Download 写入限制已解除"
    return $true
  } catch { Warn ("D 层：移除限制失败：" + $_.Exception.Message); return $false }
}

# ============================================================ 状态检测（预检 + 写后校验共用）
function Get-PatchStatus([string]$Root) {
  $exe    = Join-Path $Root "bin\GameViewer.exe"
  $upgExe = Join-Path $Root "bin\Upgrade.exe"
  $upgOff = $upgExe + ".off"
  $dl     = Join-Path $Root "Download"

  $a = $false; $b = $false; $ver = ""
  if (Test-Path -LiteralPath $exe) {
    try {
      $bytes = Read-BytesShared $exe
      $latin = $script:Enc.GetString($bytes)
      $a = ($latin.IndexOf($script:SigANew, [System.StringComparison]::Ordinal) -ge 0)
      $b = ($latin.IndexOf($script:SigBNew, [System.StringComparison]::Ordinal) -ge 0)
    } catch {}
    try { $ver = (Get-Item -LiteralPath $exe).VersionInfo.FileVersion } catch { $ver = "" }
  }

  $upg = ((Test-Path -LiteralPath $upgOff) -and -not (Test-Path -LiteralPath $upgExe))
  $dlk = $false
  if (Test-Path -LiteralPath $dl) {
    try {
      $acl = Get-Acl -LiteralPath $dl
      $dlk = [bool](@($acl.Access) | Where-Object { $_.AccessControlType -eq "Deny" -and ([string]$_.IdentityReference) -like "*Everyone*" })
    } catch {}
  }
  return [pscustomobject]@{ A = $a; B = $b; UpgradeDisabled = $upg; DownloadLocked = $dlk; Version = $ver }
}

# ============================================================ 权限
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
  $skip = @('Elevated', 'NoElevate', 'ArgLine')
  foreach ($k in $Bound.Keys) {
    if ($skip -contains $k) { continue }
    $v = $Bound[$k]
    if ($v -is [System.Management.Automation.SwitchParameter]) {
      if ($v.IsPresent) { $list.Add('-' + $k) }
    } elseif ($null -ne $v -and "$v" -ne "") {
      $list.Add('-' + $k)
      $list.Add('"' + ([string]$v) + '"')
    }
  }
  $list.Add('-Elevated')
  return ($list -join ' ')
}

# 由 .cmd 拉起时（UU_SELF 存在）cmd 层已经提过权，这里不再重复弹 UAC
if (-not $Elevated -and -not $NoElevate -and -not $env:UU_SELF) {
  if (-not (Test-Administrator)) {
    if ($DryRun) {
      Warn "当前不是管理员。预检是只读的，跳过提权。"
    } else {
      $relaunch = Build-RelaunchArguments $PSCommandPath $PSBoundParameters
      Info "写程序目录需要管理员权限，正在申请提权..."
      try {
        $exe = Join-Path $PSHOME 'powershell.exe'
        if (-not (Test-Path -LiteralPath $exe)) { $exe = 'powershell.exe' }
        Start-Process -FilePath $exe -Verb RunAs -ArgumentList $relaunch -ErrorAction Stop
        exit 0
      } catch {
        Warn ("提权被取消或失败：" + $_.Exception.Message)
        Warn "请用管理员 PowerShell 执行，或加 -NoElevate 以当前权限继续。"
        exit 1
      }
    }
  }
}

# ============================================================ 交互菜单
$script:SiteUrl  = "https://uuyc.163.com/download/"
$script:RepoUrl  = "https://github.com/Mazeaaa/uu-remote-patch"
$script:FlowExit = 0
$script:FromMenu = $false

function Open-Url([string]$u) {
  Say ""
  Say ("  正在打开：" + $u) -ForegroundColor Gray
  try { Start-Process $u } catch { Warn ("打不开浏览器，请手动访问：" + $u) }
}

# 不用 Read-Host：非交互宿主（-NonInteractive / 输入重定向）下它会直接抛异常
function Read-Line([string]$prompt) {
  try {
    [Console]::Write($prompt + ": ")
    return [Console]::ReadLine()
  } catch {
    return $null
  }
}

function Show-Menu {
  Ui-ShowCursor
  Say ""
  Say "  ==============================================================" -ForegroundColor DarkGray
  Say "         UU 远程   一 体 化 补 丁" -ForegroundColor White
  Say "         v3  ·  版本伪装 + 拦截强制更新 / 静默升级" -ForegroundColor DarkCyan
  Say "  ==============================================================" -ForegroundColor DarkGray
  Say ""
  Say "       [1]   打开 UU 远程官网（下载最新版）" -ForegroundColor Gray
  Say "       [2]   打补丁" -ForegroundColor Gray
  Say "       [3]   去除补丁" -ForegroundColor Gray
  Say "       [4]   打开 GitHub 仓库" -ForegroundColor Gray
  Say "       [0]   退出" -ForegroundColor DarkGray
  Say ""
  $k = Read-Line "      请输入编号后回车"
  if ($null -eq $k) { return "0" }
  return ([string]$k).Trim()
}

function Invoke-MainFlow {
# 菜单里可以连着跑多次：每次进来重置进度条/计时状态
$script:Ui.Done = $false
$script:Ui.Started = $false
$script:Ui.Cur = 0
$script:Ui.Total = 6
$script:Ui.BarLen = 0
$script:Ui.T0 = Get-Date
# ============================================================ 主流程
$isAdmin = Test-Administrator

# 字体/尺寸必须在任何输出之前处理：探测失败时的报错也要能看清
Set-ConsoleFont
Ui-InitSize
Set-UiTitle

if (-not $script:FromMenu) {
Say ""
Say "  ==============================================================" -ForegroundColor DarkGray
Say "         UU 远程   一 体 化 补 丁" -ForegroundColor White
Say ("         " + $(if ($Revert) { "模式：全部还原" } elseif ($DryRun) { "模式：预检（只报告，不写入）" } else { "模式：打补丁" })) -ForegroundColor DarkCyan
Say "  ==============================================================" -ForegroundColor DarkGray
}
Ui-HideCursor

$root = $null
try { $root = Resolve-InstallDir $InstallDir }
catch { Bad $_.Exception.Message; $script:FlowExit = 1; return }

$binDir = Join-Path $root "bin"
$client = Join-Path $binDir "GameViewer.exe"

Say ("   安装目录  " + $root) -ForegroundColor Gray
Say ("   运行身份  " + $(if ($isAdmin) { "管理员" } else { "普通用户（可能写不进程序目录）" }) + "    控制台 " + $script:Cp) -ForegroundColor Gray

# ---------------------------------------------------------------- 还原
if ($Revert) {
  Step "[1/2] 还原文件"
  if (-not $DryRun -and -not $NoKill) {
    Stop-RemoteService
    [void](Stop-RemoteProcesses)
  }
  $n = 0
  foreach ($rel in $script:Targets) {
    $p   = Join-Path $root $rel
    $bak = $p + ".bak-orig"
    if (-not (Test-Path -LiteralPath $bak)) {
      if (Test-Path -LiteralPath $p) { Warn ("没有备份，无法还原：" + $rel + "（请重装官方客户端）") }
      else { Info ("文件与备份都不存在，跳过：" + $rel) }
      continue
    }
    if ($DryRun) { Info ("将还原：" + $rel); $n++; continue }
    try { Copy-Item -LiteralPath $bak -Destination $p -Force; Ok ("已还原：" + $rel); $n++ }
    catch { Bad ("还原失败：" + $rel + " —— " + $_.Exception.Message) }
  }

  Step "[2/2] 还原升级器与目录权限"
  $upgOff = Join-Path $binDir "Upgrade.exe.off"
  $upgExe = Join-Path $binDir "Upgrade.exe"
  if ((Test-Path -LiteralPath $upgOff) -and -not (Test-Path -LiteralPath $upgExe)) {
    if ($DryRun) { Info "将把 Upgrade.exe.off 改回 Upgrade.exe" }
    else { try { Rename-Item -LiteralPath $upgOff -NewName "Upgrade.exe" -Force; Ok "Upgrade.exe 已恢复" } catch { Warn ("恢复 Upgrade.exe 失败：" + $_.Exception.Message) } }
  }
  $off2 = Join-Path $binDir "Upgrade.exe.off2"
  if ((Test-Path -LiteralPath $off2) -and -not (Test-Path -LiteralPath $upgExe)) {
    if (-not $DryRun) { try { Rename-Item -LiteralPath $off2 -NewName "Upgrade.exe" -Force; Ok "Upgrade.exe 已从 .off2 恢复" } catch {} }
  }
  if (-not $NoPhysical) {
    if ($DryRun) { Info "将移除 Download 目录的 Everyone 拒绝规则" }
    else { [void](Unlock-DownloadDir (Join-Path $root "Download")) }
  }

  $st = Get-PatchStatus $root
  Say ""
  Say "  ---------- 校验 ----------" -ForegroundColor DarkGray
  if ($st.A) { Warn "A 强制更新：仍是补丁状态" } else { Ok "A 强制更新：已恢复原始逻辑" }
  if ($st.B) { Warn "B 闲时升级：仍是补丁状态" } else { Ok "B 闲时升级：已恢复原始逻辑" }
  if ($NoPhysical) {
    Info "C/D 层：已指定 -NoPhysical，未检查"
  } else {
    if ($st.UpgradeDisabled) { Warn "C 升级器：仍未恢复" } else { Ok "C 升级器：已恢复" }
    if ($st.DownloadLocked) { Warn "D 目录权限：仍有拒绝规则" } else { Ok "D 目录权限：已解除" }
  }
  Info ("版本号显示：" + $st.Version)
  if ($DryRun) { Ui-Done ""; Say "  预检完成，未写入任何字节。" -ForegroundColor Green; $script:FlowExit = 0; return }
  if ($st.A -or $st.B) { Ui-Done ""; Say "  还原未完全成功，见上方提示。" -ForegroundColor Yellow; $script:FlowExit = 2; return }
  Ui-Done ("  已还原 $n 个文件，全部完成。下次启动官方客户端可能提示更新，属正常。")
  $script:FlowExit = 0; return
}

# ---------------------------------------------------------------- 预检：进程
Step "[1/6] 关闭客户端"
if ($DryRun) { Info "预检模式：不关闭进程" }
elseif ($NoKill) { Info "已指定 -NoKill，跳过" }
else {
  Stop-RemoteService
  if (-not (Stop-RemoteProcesses)) {
    Warn "进程没退干净，继续尝试；若下面提示不可写再彻底退出后重跑。"
  }
}

if (-not (Test-Path -LiteralPath $client)) { Bad ("找不到 bin\GameViewer.exe：" + $client); $script:FlowExit = 1; return }

# ---------------------------------------------------------------- 读取组件
Step "[2/6] 读取组件"
$comps = @()
$unreadable = @()
foreach ($rel in $script:Targets) {
  $p = Join-Path $root $rel
  if (-not (Test-Path -LiteralPath $p)) { Info ("缺失，跳过：" + $rel); continue }
  try {
    $comps += [pscustomobject]@{
      Rel   = $rel
      Path  = $p
      Bytes = (Read-BytesShared $p)
      Bak   = $p + ".bak-orig"
    }
  } catch { $unreadable += $rel }
}
if ($unreadable.Count -gt 0) {
  Bad ("这些文件读不出来（被占用）：" + ($unreadable -join ", "))
  Bad "请从托盘彻底退出 UU 远程，或用管理员 PowerShell 重试。"
  $script:FlowExit = 1; return
}
if ($comps.Count -eq 0) { Bad "bin 下没有可补的组件"; $script:FlowExit = 1; return }

$notWritable = @()
foreach ($c in $comps) { if (-not (Test-Writable $c.Path)) { $notWritable += $c.Rel } }
if ($notWritable.Count -gt 0) {
  if ($DryRun) { Info ("预检：这些文件当前不可写（正式运行会失败）：" + ($notWritable -join ", ")) }
  else {
    Bad ("这些文件当前不可写：" + ($notWritable -join ", "))
    Bad "请彻底退出 UU 远程，或用管理员 PowerShell 重试。"
    $script:FlowExit = 1; return
  }
}
foreach ($c in $comps) { Info ("已读取：" + $c.Rel) }

# ---------------------------------------------------------------- 定位补丁点
Step "[3/6] 定位补丁点"
$main = $comps | Where-Object { $_.Rel -eq "bin\GameViewer.exe" } | Select-Object -First 1
$latin = $script:Enc.GetString($main.Bytes)
$secs  = Get-Sections $main.Bytes
if ($secs.Count -eq 0) { Warn "PE 节表解析失败，启发式可能不可用" }

$spotA = Find-SpotA $latin $secs $main.Bytes
$spotB = Find-SpotB $latin $secs $main.Bytes

if (-not $spotA) {
  $curVer = Get-VersionTag $main.Bytes
  Bad ("A 层没找到：没有识别出强制更新分支（当前版本：" + $(if ($curVer) { $curVer } else { "未知" }) + "）")
  Warn "常见原因：原生的 4.46 / 4.48 / 4.49 构建改了这个判断，4.45 的字节特征匹配不上。"
  Warn "建议路径：先装官方 4.45.0.4318，再用本脚本伪装版本。"
  Warn "如果装的确实是 4.45.0.4318，请提供 bin\GameViewer.exe 重新分析特征。"
  Say ""
  Bad "未做任何修改。"
  $script:FlowExit = 1; return
}
if ($spotB) { Info ("A 层 @0x" + $spotA.Off.ToString("X") + "（" + $spotA.How + "）  B 层 @0x" + $spotB.Off.ToString("X") + "（" + $spotB.How + "）") }
else { Warn "B 层没找到：只做 A 层和物理兜底（静默升级可能仍在）" }

# ---------------------------------------------------------------- 版本伪装计划
Step "[4/6] 版本伪装"
$spoofPlan = @()
if ($NoSpoof) {
  Info "已指定 -NoSpoof，跳过版本伪装"
} else {
  if ($Version.Length -ne 11 -or $Version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$') {
    Bad ("-Version 必须是 11 字符的 x.y.z.build，例如 4.49.0.6162（收到 '$Version'）")
    $script:FlowExit = 1; return
  }
  $tags = @{}
  foreach ($c in $comps) {
    $t = Get-VersionTag $c.Bytes
    if (-not $t) { Warn ("版本串没找到：" + $c.Rel); continue }
    $tags[$c.Rel] = $t
    Info ($c.Rel + " -> " + $t)
  }
  $distinct = @($tags.Values | Select-Object -Unique)
  if ($distinct.Count -gt 1) {
    Warn ("四组件版本串不一致：" + (($tags.GetEnumerator() | ForEach-Object { $_.Key + "=" + $_.Value }) -join ", "))
    if (-not $Force) {
      Say ""
      Bad "安装可能处于混合状态。请先重装官方安装包再打补丁；确认要继续请加 -Force。"
      $script:FlowExit = 1; return
    }
    Warn "已指定 -Force，继续。"
  }
  foreach ($c in $comps) {
    if (-not $tags.ContainsKey($c.Rel)) { continue }
    $cur = $tags[$c.Rel]
    if ($cur -eq $Version) { Info ("已是目标版本，跳过：" + $c.Rel); continue }
    $spoofPlan += [pscustomobject]@{ Rel = $c.Rel; From = $cur; To = $Version }
  }
}

# ---------------------------------------------------------------- 变更计划
$needA = ($main.Bytes[$spotA.Off] -ne 0xEB)
$needB = ($spotB -and ($main.Bytes[$spotB.Off] -ne 0xEB))

Say ""
Say "  ---------- 变更计划 ----------" -ForegroundColor DarkGray
if ($spoofPlan.Count -eq 0) { Say "   版本伪装    无需变更" -ForegroundColor Gray }
foreach ($s in $spoofPlan) { Say ("   版本伪装    " + (Short-Name $s.Rel) + "  " + $s.From + " -> " + $s.To) -ForegroundColor Gray }
Say ("   强制更新    " + $(if ($needA) { "写入 0x74 -> 0xEB" } else { "已是 0xEB，跳过" })) -ForegroundColor Gray
Say ("   静默升级    " + $(if (-not $spotB) { "未找到，跳过" } elseif ($needB) { "写入 0x74 -> 0xEB" } else { "已是 0xEB，跳过" })) -ForegroundColor Gray
if (-not $NoPhysical) {
  $upgExe = Join-Path $binDir "Upgrade.exe"
  $upgOff = $upgExe + ".off"
  if (-not (Test-Path -LiteralPath $upgExe)) { $upgState = "已不存在" }
  elseif (Test-Path -LiteralPath $upgOff) { $upgState = "删除 .exe（已有 .off）" }
  else { $upgState = "改名为 .off" }
  $dlState = "将锁定"
  $dl = Join-Path $root "Download"
  if (-not (Test-Path -LiteralPath $dl)) { $dlState = "目录不存在" }
  else {
    try { if (@((Get-Acl -LiteralPath $dl).Access) | Where-Object { $_.AccessControlType -eq "Deny" -and ([string]$_.IdentityReference) -like "*Everyone*" }) { $dlState = "已锁定" } } catch {}
  }
  Say ("   物理兜底    Upgrade.exe " + $upgState + "，Download " + $dlState) -ForegroundColor Gray
}
Say ""

if ($DryRun) { Ui-Done ""; Say "  预检完成，未写入任何字节。" -ForegroundColor Green; $script:FlowExit = 0; return }

# ---------------------------------------------------------------- 写入
Step "[5/6] 写入补丁"
$fail = 0
foreach ($c in $comps) {
  $plan = $spoofPlan | Where-Object { $_.Rel -eq $c.Rel }
  $isCli = ($c.Rel -eq "bin\GameViewer.exe")
  $writeA = $isCli -and $needA
  $writeB = $isCli -and $needB

  if (-not $plan -and -not $writeA -and -not $writeB) { Info ("无需改动：" + $c.Rel); continue }

  if (-not (Test-Path -LiteralPath $c.Bak)) {
    try { Copy-Item -LiteralPath $c.Path -Destination $c.Bak -Force; Info ("已备份：" + $c.Rel + " -> .bak-orig") }
    catch { Bad ("备份失败，放弃写入：" + $c.Rel + " —— " + $_.Exception.Message); $fail++; continue }
  }

  $changed = $false
  if ($plan) {
    $n = Set-VersionTag $c.Bytes $plan.From $plan.To
    if ($n -gt 0) { $changed = $true; Ok ("版本伪装 " + (Short-Name $c.Rel) + "  " + $n + " 处 -> " + $plan.To) }
    else { Warn ("版本伪装：在 " + $c.Rel + " 里没找到版本串"); $fail++ }
  }
  if ($writeA) { $c.Bytes[$spotA.Off] = 0xEB; $changed = $true; Ok ("强制更新已写入 0x" + $spotA.Off.ToString("X")) }
  if ($writeB) { $c.Bytes[$spotB.Off] = 0xEB; $changed = $true; Ok ("静默升级已写入 0x" + $spotB.Off.ToString("X")) }

  if (-not $changed) { continue }
  if (-not (Save-Bytes $c.Path $c.Bytes)) { $fail++ }
}

# ---------------------------------------------------------------- 物理层
if (-not $NoPhysical) {
  Step "[6/6] 物理兜底"
  if (-not (Disable-UpgradeExe $binDir)) { $fail++ }
  if (-not (Lock-DownloadDir (Join-Path $root "Download"))) { $fail++ }
} else {
  Step "[6/6] 物理兜底"
  Info "已指定 -NoPhysical，跳过"
}

# ---------------------------------------------------------------- 写后校验（重新读盘）
Say ""
Say "  ---------- 校验结果 ----------" -ForegroundColor DarkGray
$st = Get-PatchStatus $root
function Rep([string]$label, [bool]$ok, [string]$good, [string]$bad) {
  if ($ok) { Ok ($label + "  " + $good) } else { Warn ($label + "  " + $bad) }
}
Rep "A 强制更新弹窗" $st.A "已拦截" "未生效"
Rep "B 闲时静默升级" $st.B "已拦截" "未生效（可能该构建没有此点）"
if ($NoPhysical) {
  Say "          [--] C 升级器 Upgrade  已跳过（-NoPhysical）" -ForegroundColor DarkGray
  Say "          [--] D Download 目录  已跳过（-NoPhysical）" -ForegroundColor DarkGray
} else {
  Rep "C 升级器 Upgrade" $st.UpgradeDisabled "已禁用" "未禁用"
  Rep "D Download 目录" $st.DownloadLocked "已禁止写入" "未加限制"
}
Info ("版本号显示：" + $st.Version)

$okAll = $true
$coreOk = $st.A
if (-not $NoPhysical) { $coreOk = $coreOk -and $st.UpgradeDisabled -and $st.DownloadLocked }

if (-not $DryRun) {
  Start-RemoteService
  if ($Launch) {
    $boot = Join-Path $root "GameViewer.exe"
    if (Test-Path -LiteralPath $boot) { try { Start-Process -FilePath $boot; Ok "客户端已启动" } catch { Warn "启动失败，请手动双击 GameViewer.exe" } }
    else { Warn ("根目录引导器不存在：" + $boot) }
  }
}

Say ""
$bootPath = Join-Path $root "GameViewer.exe"
if ($fail -gt 0 -or -not $coreOk) {
  if ($fail -gt 0) { Warn ("完成，但有 $fail 项失败，见上方 [!] 行。") }
  else { Warn "有项目没生效，通常是文件还被占用。请彻底退出客户端后重跑一次。" }
  Ui-Done ""
  Show-Launch $bootPath
  $script:FlowExit = 2; return
}

Ui-Done "  全部完成：无强制更新弹窗、无闲时静默升级、版本已伪装。"
Show-Launch $bootPath
Say ""
$script:FlowExit = 0; return

$script:FlowExit = 0
return
}

# ============================================================ 入口
$cliGiven = ($script:CliGiven -or ($ArgLine -and $ArgLine.Trim().Length -gt 0) -or $Revert -or $DryRun -or $NoSpoof -or
             $NoPhysical -or $NoKill -or $Launch -or $Quiet -or $Detail -or $NoUi -or
             $InstallDir -or ($Version -ne '4.49.0.6162'))

# 带了命令行参数（或 -Menu 之外的开关）就按老方式直接跑，不进菜单
if ($cliGiven -and -not $Menu) {
  Invoke-MainFlow | Out-Null
  exit $script:FlowExit
}

# 交互菜单
Set-ConsoleFont
Ui-InitSize
Set-UiTitle

while ($true) {
  $pick = Show-Menu
  if ($pick -eq '1') { Open-Url $script:SiteUrl; continue }
  if ($pick -eq '4') { Open-Url $script:RepoUrl; continue }
  if ($pick -eq '2' -or $pick -eq '3') {
    $Revert = ($pick -eq '3')
    $DryRun = $false
    $script:FromMenu = $true
    Say ""
    Say ("  ---------- " + $(if ($Revert) { "去除补丁" } else { "打补丁" }) + " ----------") -ForegroundColor DarkCyan
    Invoke-MainFlow | Out-Null
    Say ""
    if ([Console]::IsInputRedirected) { exit $script:FlowExit }
    $again = Read-Line "      按回车返回菜单，输入 q 直接退出"
    if ($again -and ([string]$again).Trim().ToLower() -eq 'q') { exit $script:FlowExit }
    continue
  }
  if ($pick -eq '0' -or $pick -eq 'q' -or $pick -eq 'quit' -or $pick -eq '') { exit 0 }
  Say "      无效输入，请输入 0 - 4。" -ForegroundColor Yellow
}