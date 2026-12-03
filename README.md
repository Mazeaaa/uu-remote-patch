# uu-remote-patch

去掉网易 UU 远程（GameViewer）的**强制更新弹窗**，阻断**闲时静默升级**，并可把版本号伪装成官方已发布的新版本。

仓库里是补丁源码与逆向笔记，可直接使用的成品（exe / 脚本 / 安装包 / 安卓包）都在 [Releases](https://github.com/Mazeaaa/uu-remote-patch/releases/latest)。

> 安装包基线是官方 **4.48.2.5754**，伪装目标 **4.49.0.6162**。补丁点用「精确字节特征 + 字符串引用回溯」两级定位，4.45 – 4.49 的构建都能自动找到。

## 背景

UU 远程有两套更新行为：

1. **强制更新弹窗** —— 启动时命中 `UpdateForce` 分支，弹出只有「重启软件 / 关闭应用」的拦截页，不更新就无法使用。
2. **静默升级** —— 设置项「自动更新（开启后会在电脑闲时自动更新，避免打扰）」默认开启，客户端会后台下载安装包并静默安装。

安装日志 `C:\ProgramData\Netease\GameViewer\log\install-*.log` 里的证据：

```
Start setup silent
Param: /S /mode=5 /targetversion=4.48.4.6020 /currentversion=4.48.1.5606 ...
```

历史上 4.46 / 4.48 / 4.48.1 / 4.48.4 都是这样被静默装上的。所以只去掉弹窗**挡不住**它，本工具同时处理这两条路径。

## 下载（v1.3.0）

最新版：[Releases · v1.3.0](https://github.com/Mazeaaa/uu-remote-patch/releases/tag/v1.3.0)

| 文件 | 大小 | 说明 |
|---|---|---|
| [`0.UURemote_full_patch.zip`](https://github.com/Mazeaaa/uu-remote-patch/releases/download/v1.3.0/0.UURemote_full_patch.zip) | 123 MB | **完整包**，含下面 1~5 号与两份说明，一次下完 |
| [`1.UURemote_Android_4.49.0_spoof.apk`](https://github.com/Mazeaaa/uu-remote-patch/releases/download/v1.3.0/1.UURemote_Android_4.49.0_spoof.apk) | 27.6 MB | 安卓端补丁包，已去强制更新，版本号 4.49.0 |
| [`2.UURemote_Setup_4.48.2.5754.exe`](https://github.com/Mazeaaa/uu-remote-patch/releases/download/v1.3.0/2.UURemote_Setup_4.48.2.5754.exe) | 98.4 MB | 网易官方安装包，**未做任何修改** |
| [`3.UURemotePatch.exe`](https://github.com/Mazeaaa/uu-remote-patch/releases/download/v1.3.0/3.UURemotePatch.exe) | 124 KB | **图形界面补丁**，双击即用，推荐 |
| [`4.Run_patch.cmd`](https://github.com/Mazeaaa/uu-remote-patch/releases/download/v1.3.0/4.Run_patch.cmd) | 1.3 KB | 命令行启动器，双击出菜单 |
| [`5.patch-uu-remote-all.ps1`](https://github.com/Mazeaaa/uu-remote-patch/releases/download/v1.3.0/5.patch-uu-remote-all.ps1) | 54 KB | 命令行逻辑本体，必须与 4 号放同一目录 |
| [`v1.3.0_release_notes.txt`](https://github.com/Mazeaaa/uu-remote-patch/releases/download/v1.3.0/v1.3.0_release_notes.txt) | 5.7 KB | 完整说明（离线可读） |

校验值（SHA-256）：

```
9DFE450685885042806AE3AD0DA04EC766CCDAC0D7FB70833DB3F4A24A4FB339  0.UURemote_full_patch.zip
BF583D184671A2F93EDE0321DFE334AB35590A3E02B1B70F432862B72E177D81  1.UURemote_Android_4.49.0_spoof.apk
951A8D695C7D1B90FBFE151E9E4F78C8088BED1DF77401B2A1C308788BFE4EA1  2.UURemote_Setup_4.48.2.5754.exe
B643B3F74518BBE86533CC225EA814CECCF728B8609DE60F2F6965B4F26E8EC1  3.UURemotePatch.exe
6D452D88AEE503D34D6224BD365B7707AA912D07E6EFFFB1058E58219DD19F8B  4.Run_patch.cmd
729853A86037029AE9B3740CE3830D2DD5B615F3EC68B36DF8B2424885D9A431  5.patch-uu-remote-all.ps1
974FB6781CA8AC625115A9C6FCE50A76D9CD2B85C1913F5793B8F90090306781  v1.3.0_release_notes.txt
```

> **关于文件名前面的数字**：只是为了在文件夹里按顺序排好，改名不影响使用。`4.*` 会在同目录自动找 `*patch-uu-remote-all.ps1`，编号变了也照样能跑。
>
> **关于 `4.Run_patch.cmd` 和 `4.点击执行.cmd`**：GitHub 的 Release 资产名不支持中文，会被自动清洗成 ASCII，所以单独下载时叫 `4.Run_patch.cmd`；压缩包里它保留中文名 `4.点击执行.cmd`。两个文件内容完全一致（同一份 1,264 字节）。

Android 版与官方签名不同，安装前需先卸载官方版本。

## 补丁内容（4 层 + 版本伪装）

| 层 | 位置 | 改动 | 作用 |
|---|---|---|---|
| 0 | `bin` 下四个二进制的版本串（每个文件 ASCII 1 处 + UTF-16LE 2 处） | 等长替换为目标版本号 | 版本显示为目标版本，**四组件必须一起改** |
| A | `bin\GameViewer.exe` | `74 11` → `EB 11` | `UpdateForce` 分支不再进入强制更新页 |
| B | `bin\GameViewer.exe` | `74 0D` → `EB 0D` | 闲时自动升级不再执行安装动作 |
| C | `bin\Upgrade.exe` | 改名为 `Upgrade.exe.off` | 升级器无法启动，安装包无法执行 |
| D | `Download` 目录 | 拒绝 `Everyone` 写入 | 升级包无法落地 |

A/B 先匹配精确字节特征（4.48.2 上是偏移 `0x21470D` / `0x81DCD8`），失败再回退到「`UpdateForce` / `idle_upgrade_check` 字符串的 RIP 相对引用回溯」启发式，换构建也能定位。两处跳转的反汇编、定位签名与证据见 [ANALYSIS.md](ANALYSIS.md)。

## 三种用法

### 1. `UURemotePatch.exe`（推荐）

双击即可，会请求管理员权限。**无边框沉浸式界面**，浅色扁平风格，默认 1040×800、可自由拉伸（最小 940×720）：

- 左上：两个矩形链接框 —— `GitHub：Mazeaaa / uu-remote-patch`、`网易 UU 远程：uuyc.163.com/download`，可点击跳转
- 右上：最小化 / 最大化（还原）/ 关闭（自绘；窗口四边可拉伸、标题栏可拖动、双击标题栏最大化、贴边分屏，最大化时自动避开任务栏）
- 标题左侧是 UU 远程官方图标（构建时从已安装客户端里提取并写进 exe，任务栏 / 资源管理器同样显示）
- 两张**大卡片**：`打补丁` / `去除补丁`
- 卡片正下方一行 **4 个等宽矩形块**：`自动扫描` / `运行安装包` / `一键卸载` / `启动客户端`
- 状态条：4 个圆角矩形状态块（强制更新 / 静默升级 / 升级器 / 目录权限）+ 右侧同样式的「伪装版本」输入框，统一 30 高、圆角 8、白底细描边，聚焦时描边变蓝
- 底部是执行日志（按级别着色，卡片底边有细进度条），窗口拉高时多出来的高度全部给日志区

**安装目录是自动找的**，不用你翻文件夹：启动时先静默找一遍，没找到就在后台再深扫一次；点 `自动扫描` 会按下面的顺序逐级找，找到多个会让你选一个：

1. 正在运行的 `GameViewer*.exe` 进程路径（最快最准）
2. 服务注册项 `HKLM\SYSTEM\CurrentControlSet\Services\*` 的 `ImagePath`
3. 卸载注册表 `Uninstall` 下的 `DisplayIcon` / `InstallLocation`（HKLM / HKCU / WOW6432Node 都看）
4. 环境变量拼出来的常见位置（Program Files、ProgramData、LocalAppData、AppData、用户目录）
5. 各磁盘按目录名剪枝遍历（`Netease` / `GameViewer` / `UU` / `网易` 之类的名字才往里走，最多 3 层）

全都找不到才会弹文件夹选择框让你手工指定；扫描结果会列在日志里。

「伪装版本」默认 `4.49.0.6162`，必须 11 个字符四段。`运行安装包` 会优先执行当前目录下的 `UURemote_Setup_4.48.2.5754.exe`，没有则取最新的 `UURemote_Setup_*.exe`。`一键卸载` 读取注册表 `UninstallString` 调用官方卸载程序（`Uninstall.exe`），经典 NSIS 的 `uninst.exe` 额外加 `/S` 静默。

命令行参数（可选）：

```bat
UURemotePatch.exe "D:\Program Files\Netease\GameViewer"   :: 直接指定安装目录
UURemotePatch.exe --selftest "<目录>" [--revert] [--dry]  :: 自检，结果写同目录 selftest.log
UURemotePatch.exe --shot out.png ["<目录>"] [--busy] [--size 1280x900]
```

### 2. 命令行版（双文件，不需要 .NET）

`4.Run_patch.cmd`（压缩包里叫 `4.点击执行.cmd`）与 `5.patch-uu-remote-all.ps1` **必须放在同一目录**；`.cmd` 会自己按名字找同目录下的 `*patch-uu-remote-all.ps1`，所以编号、改名都不影响。

**直接双击就是交互菜单**（不带任何参数时进入）：

```
  ==============================================================
         UU 远程   一 体 化 补 丁
         v3  ·  版本伪装 + 拦截强制更新 / 静默升级
  ==============================================================

       [1]   打开 UU 远程官网（下载最新版）
       [2]   打补丁
       [3]   去除补丁
       [4]   打开 GitHub 仓库
       [0]   退出
```

选 2 / 3 跑完会自动回到菜单，可以接着做下一步（回车返回菜单，输入 `q` 退出）。

带参数时**不进菜单**，直接按参数执行，适合做快捷方式或批处理：

```bat
4.Run_patch.cmd patch       :: 直接打补丁（不进菜单）
4.Run_patch.cmd dry         :: 只报告，不写任何字节
4.Run_patch.cmd revert      :: 全部还原
```

完整参数：`-Version -InstallDir -NoSpoof -NoPhysical -NoKill -Revert -Menu -DryRun -Launch -Quiet -NoElevate -Force -Detail -NoUi`

> 加 `-Menu` 可以强制进菜单；`-NoUi` 会关掉彩色进度条之类的高级显示，适合管道重定向。

### 3. 单文件 `patch-uu-remote-all.onefile.cmd`（可选）

Base64 载荷内嵌，只有一个文件，但**会被杀软按 `HEUR:PS.NetLoader` 报毒**（Base64 + 动态脚本执行的典型特征），仅在确认要加白名单时使用：

```powershell
work\build\build.ps1 -OneFile
```

## 版本伪装：为什么四个组件必须一起改

如果服务端 / 手机端因为"被控端版本过低"拒绝会话，可以让客户端上报一个**真实发布过**的新版本号，程序本体不变（功能、会员策略仍是原版），只是版本标识变了。

要点：

- 版本号必须是 **11 个字符**（`x.y.z.build`），且必须是官方**真实发布过**、且不低于服务端要求的最低版本（如 `4.49.0.6162`）。
  用编造的版本（`4.49.0.0000`、`4.49.9.9999`）会让客户端启动 1~2 秒后自行退出。
- 文件属性里的「文件版本」也会同步变成伪装版本（与运行时一致，不再是矛盾的）。
- `revert` / `去除补丁` 会从 `*.bak-orig` 恢复成纯原版（版本号一并还原）。

### 为什么 v1 的伪装会崩（重要）

v1 只替换客户端的 **1 处** ASCII 常量，客户端会在启动约 1 秒后 `exit(-1)`：没有窗口、没有崩溃 dump、事件日志也查不到 Application Error，很容易误判成"脚本写坏了"。真实原因三条：

1. 版本串在**每个 exe 里有 3 份**：1 份 ASCII 常量 + 2 份 UTF-16 资源字段（`FileVersion` / `ProductVersion`）。只改 ASCII 会让文件属性与运行时自报版本互相矛盾。
2. 客户端会和本地 `GameViewerServer.exe` / `GameViewerHealthd.exe` / `GameViewerLauncher.exe` 协商版本，**四个二进制必须一起改**，只改客户端同样 `exit(-1)`。
3. 必须用根目录的 `GameViewer.exe` 引导器启动；直接运行 `bin\GameViewer.exe` 无论是否打补丁都会 `exit(-1)`。

现在的实现按这三条重写：四个二进制的 ASCII + UTF-16 版本串全部**等长**替换，再叠加 A/B 两处跳转，四组件读数不一致会明确告警并中止。

> 提醒：只想知道是否打上了，看状态条的 4 个块即可；版本串不一致时宁可报错也不要写盘。

## 管理员权限

写 `Program Files`、改目录 ACL 都需要管理员：

- `.cmd` 用 `fltmc` 判断是否管理员，不是就 `Start-Process -Verb RunAs` 重启自己
- exe 用清单里的 `requireAdministrator`，双击直接弹 UAC
- 取消 UAC → 直接退出，不会在写不进文件的状态下硬跑
- 提权成功 → 新窗口执行，原窗口退出

```text
┌─ UAC ──────────────────────────┐
│ 是否允许此应用对你的设备进行更改？      │
│  Windows PowerShell            │
└────────────────────────────────┘
              ↓ 允许
    新窗口以管理员运行，原窗口退出
```

> **为什么 `.cmd` 而不是直接双击 `.ps1`？** Windows 默认把 `.ps1` 关联到记事本，双击只是打开文本，不会执行；即使关联到 PowerShell，执行策略也可能拦住。`.cmd` 解决的是「保证被执行 + 带 `-ExecutionPolicy Bypass` + 出错不闪退」，提权本身由脚本完成。

## 运行要求

打完补丁后**从根目录启动**：

```text
D:\Program Files\Netease\GameViewer\GameViewer.exe
```

> 不要直接跑 `bin\GameViewer.exe`，那样不管打没打补丁都会 `exit(-1)`。

工具会自己关客户端（含托盘），不需要先手动退出。

> **不会乱码**：payload 启动时执行 `chcp` 读出窗口**真实**代码页，再把 `[Console]::OutputEncoding` 设成同一个 —— 只读不改，所以 936 窗口输出 GBK、65001 窗口输出 UTF-8，两边永远对得上。运行时第一行会打印 `[i] patch build ...`，可以用它确认跑的是不是最新版。
>
> 如果仍然看到乱码但**复制出来是正常中文**，那是终端字体不支持中文 —— 右键窗口标题栏 → 属性 → 字体，换成「新宋体」或「微软雅黑」。

## 卸载 / 升级

- 想恢复原样：界面点 `去除补丁`，或命令行 `revert`。会同时恢复 `Upgrade.exe` 名字、`Download` 目录权限与版本号。
- 想正常升级：先「去除补丁」，升级完再重新打一次（新构建会重新定位补丁点）。
- 首次写盘会在同目录留 `*.bak-orig` 备份，还原依赖它，**不要手动删除**。
- 想彻底卸载 UU 远程本身：界面点 `一键卸载`，或走系统「应用和功能」。

## 构建

不需要 Visual Studio / .NET SDK，用系统自带的 .NET Framework 4.x 编译器：

```powershell
# 1) 编译图形界面版
work\build\build-exe.cmd

# 2) 生成 cmd + ps1 双文件版
powershell -ExecutionPolicy Bypass -File work\build\build.ps1
```

两份源码：`work\build\gui\UUPatch.cs` + `MainForm.cs`（图形界面与全部引擎逻辑，编译成 `UURemotePatch.exe`）、`work\build\payload.ps1`（无界面版，`build.ps1` 会把它复制成根目录的 `patch-uu-remote-all.ps1` 并生成配套 `.cmd`）。图标由 `work\build\make-icon.ps1` 生成：从已安装的 `GameViewer.exe` 里抽出 16/20/24/32/40/48/64/128/256 九种尺寸，合成 `work\build\gui\uu.ico`，构建时用 `/win32icon` 写进 exe。

两个坑记录在这里，改构建脚本时别踩：

- **`.ps1` 必须存成 UTF-8 with BOM**。没有 BOM 时中文注释在 PowerShell 5.1 下会吞掉换行，`Add-Type` 之类整段代码被当成注释，报错信息还很难看出真正原因。
- **打压缩包不要用 `Compress-Archive` / `tar -a`**：它们把中文条目名按 GBK 写入且不置 UTF-8 标志，解压后文件名乱码。用 `work\build\build_zip.py`（Python `zipfile`，显式设 `flag_bits 0x800`）。

## 注意

- 改过的 exe 数字签名失效，不影响运行，但官方修复 / 安装工具可能提示文件被改动。
- Release 里的 Windows 安装包是**官方原文件、未做任何修改**，所有改动都由本地工具完成；APK 为修改版，签名与原版不同。
- 四个组件的版本串必须一致，不一致会直接中止（只改客户端会让它启动 1~2 秒后静默 `exit(-1)`）。
- 修改本地客户端属于个人使用范畴，请自行评估风险。

## 文件说明

| 文件 | 位置 | 作用 |
|---|---|---|
| `work\build\gui\UUPatch.cs` + `MainForm.cs` | 仓库 | **图形界面 + 引擎源码**：无边框界面、自动扫描、4 层补丁、版本伪装、自检 |
| `work\build\gui\app.manifest` / `uu.ico` | 仓库 | 管理员清单（`requireAdministrator`）与应用图标 |
| `work\build\payload.ps1` | 仓库 | **无界面版源码**：菜单、参数解析、四组件伪装 + A/B/C/D，自动结束占用进程、写入重试、幂等 |
| `work\build\build.ps1` / `build-exe.ps1` | 仓库 | 构建脚本：生成 `.cmd` + `.ps1` 双文件版 / 编译 exe |
| `work\build\make-icon.ps1` | 仓库 | 从已安装客户端提取图标，合成多尺寸 `.ico` |
| `work\build\build_zip.py` | 仓库 | 打 Release 压缩包（保证中文文件名不乱码） |
| `patch-uu-remote-all.ps1` | 仓库根目录 | **当前版本源码**：由 `build.ps1` 从 `work\build\payload.ps1` 生成，与 Release 里 `5.patch-uu-remote-all.ps1` 内容一致 |
| `patch-uu-remote-all.cmd` | 仓库根目录 | **当前版本启动器**：菜单式，与 Release 里 `4.Run_patch.cmd` 内容一致 |
| `patch-uu-remote-v2.ps1` | 仓库根目录 | **旧脚本**：四组件版本伪装 + A/B 跳转，偏移写死在 4.45.0.4318 上 |
| `patch-uu-remote.ps1` | 仓库根目录 | **旧脚本（v1）**：只改 1 处版本串，会 `exit(-1)`，仅作资料保留 |
| `watch-version.ps1` | 仓库根目录 | **可选守护脚本**：比对 `bin\GameViewer.exe` 哈希，发现被替换可自动回滚 |
| `ANALYSIS.md` | 仓库根目录 | 逆向笔记：两处跳转的反汇编、定位签名与启发式规则 |
