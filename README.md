# uu-remote-patch

去掉网易 UU 远程（GameViewer）的**强制更新弹窗**，并阻断**闲时静默升级**。仓库内是补丁脚本与分析文档，安装包在 [Releases](https://github.com/Mazeaaa/uu-remote-patch/releases/latest) 里。

> 面向 4.45.0.4318 构建验证；脚本用字节特征 + 启发式定位，换构建通常也能找到。

## 背景

UU 远程有两套更新行为：

1. **强制更新弹窗** —— 启动时命中 `UpdateForce` 分支，弹出只有「重启软件 / 关闭应用」的拦截页，不更新就无法使用。
2. **静默升级** —— 设置项「自动更新（开启后会在电脑闲时自动更新，避免打扰）」默认开启，客户端会后台下载安装包并静默安装。

安装日志 `C:\ProgramData\Netease\GameViewer\log\install-*.log` 里的证据：

```
Start setup silent
Param: /S /mode=5 /targetversion=4.48.4.6020 /currentversion=4.48.1.5606 ...
```

所以只去掉弹窗并不够，升级仍会在后台发生。本脚本同时处理这两条路径。

## 补丁内容（4 层）

| 层 | 位置 | 改动 | 作用 |
|---|---|---|---|
| A | `bin\GameViewer.exe` 文件偏移 `0x21470D` | `74 11` → `EB 11` | `UpdateForce` 分支不再进入强制更新页 |
| B | `bin\GameViewer.exe` 文件偏移 `0x81DCD8` | `74 0D` → `EB 0D` | 闲时自动升级不再执行安装动作 |
| C | `bin\Upgrade.exe` | 改名为 `Upgrade.exe.off` | 升级器无法启动，安装包无法执行 |
| D | `Download` 目录 | 拒绝 `Everyone` 写入 | 升级包无法落地 |

A/B 的具体含义、定位方法与证据见 [ANALYSIS.md](ANALYSIS.md)。

## 下载

Release 提供三个文件（[v1.2.0](https://github.com/Mazeaaa/uu-remote-patch/releases/latest)）：

| 平台 | 文件 | 说明 |
|---|---|---|
| Windows x64 | [`UURemote_Setup_4.45.0.4318_gwqd.exe`](https://github.com/Mazeaaa/uu-remote-patch/releases/latest/download/UURemote_Setup_4.45.0.4318_gwqd.exe) | 官方 4.45.0.4318 安装包（未修改） |
| Windows 补丁 | [`patch-uu-remote-all.cmd`](https://github.com/Mazeaaa/uu-remote-patch/releases/latest/download/patch-uu-remote-all.cmd) | **推荐**：单文件自包含，双击即用，自动提权并打完全部补丁 |
| Android | [`UURemote_Android_4.49.0_spoof.apk`](https://github.com/Mazeaaa/uu-remote-patch/releases/latest/download/UURemote_Android_4.49.0_spoof.apk) | 4.44 本体 + 4.49 版本号，已去强制更新弹窗 |

校验值（SHA-256）：

```
49C9EAC9566C528FA46C736E705EDA5F7D9EA760CB6349BF9DB81BAAB7B939AA  UURemote_Setup_4.45.0.4318_gwqd.exe
ED1CD2D4F924F74152A7E5042D2892C756F8BB3A394F475FE4508FF890C76409  patch-uu-remote-all.cmd
04BD7BC41959132FBA716FECBE7C7AD35E1ADA7239CD0611C925FFF88167E346  UURemote_Android_4.49.0_spoof.apk
```

> **补丁只发一个文件。** `patch-uu-remote-all.ps1` 是同一份代码的可读源码，留在仓库根目录（[查看](patch-uu-remote-all.ps1)），不随 Release 分发；`patch-uu-remote-v2.ps1` / `patch-uu-remote.ps1` 是历史脚本，同样只在仓库里。

Android 版与官方签名不同，安装前需先卸载官方版本。

## 版本伪装（4.45 本体 + 新版本号）

如果服务端/手机端因为“被控端版本过低”拒绝会话，可以让 4.45 客户端上报一个**真实发布过**的新版本号，
程序本体不变（功能、会员策略仍是 4.45），只是版本标识变了。

```powershell
powershell -ExecutionPolicy Bypass -File .\patch-uu-remote.ps1 -SpoofVersion 4.49.0.6162
```

要点：

- 版本号必须是 **11 个字符**（`x.y.z.build`），且必须是官方真实发布过的版本（如 `4.49.0.6162`）。
  用编造的版本（`4.49.0.0000`、`4.49.9.9999`）会让客户端启动 1~2 秒后自行退出。
### 为什么 v1 的伪装会崩（重要）

v1 只替换客户端的 **1 处** ASCII 常量，客户端会在启动约 1 秒后 `exit(-1)`：没有窗口、没有崩溃 dump、事件日志也查不到 Application Error，很容易误判成“脚本写坏了”。真实原因三条：

1. 版本串在**每个 exe 里有 3 份**：1 份 ASCII 常量 + 2 份 UTF-16 资源字段（`FileVersion` / `ProductVersion`）。只改 ASCII 会让文件属性与运行时自报版本互相矛盾。
2. 客户端会和本地 `GameViewerServer.exe` / `GameViewerHealthd.exe` / `GameViewerLauncher.exe` 协商版本，**四个二进制必须一起改**，只改客户端同样 `exit(-1)`。
3. 必须用根目录的 `GameViewer.exe` 引导器启动；直接运行 `bin\GameViewer.exe` 无论是否打补丁都会 `exit(-1)`。

v2 脚本（`patch-uu-remote-v2.ps1`）就是按这三条重写的：四个二进制的 ASCII + UTF-16 版本串全部等长替换，再叠加 A/B 两处跳转。实测 `4.49.0.6162` 下启动正常、无更新页、设备列表可正常加载。

- 版本号必须是 **11 个字符**（`x.y.z.build`），且必须是官方真实发布过、且不低于服务端要求的最低版本。
- 文件属性里的“文件版本”也会同步变成伪装版本（与运行时一致，不再是矛盾的）。
- `-Revert` 会从 `*.bak-orig` 恢复成纯原版（版本号一并还原）。

## 一个文件，双击就行

`patch-uu-remote-all.cmd` 是**单文件自包含**的：PowerShell 逻辑全部内嵌在文件尾部（`#PS_BEGIN` 之后），下载它一个就够，不需要另外放 `.ps1`。

双击后它按顺序做完：

```text
检测是否管理员  →  不是就弹 UAC 提权
  → 关闭 UU 远程（含托盘）
  → 备份 4 个 exe 为 .bak-orig
  → 版本伪装（Client / Server / Healthd / Launcher）
  → A 层：强制更新弹窗   JZ → JMP
  → B 层：闲时静默升级   JZ → JMP
  → C 层：禁用 Upgrade.exe
  → D 层：Download 目录禁止写入
  → 窗口暂停，让你看清结果
```

相比旧脚本修掉了三处问题：

- **进程占用不再抛异常**：默认自动结束客户端（含托盘），结束不掉给明确指引；文件被独占时只提示、不崩溃。
- **C 层真的会禁用升级器**：`Upgrade.exe` 与 `.off` 同时存在时，v1 会误报 `already disabled`，新脚本比对哈希后删除 `.exe`。
- **版本串不写死**：按「ASCII 1 处 + UTF-16 2 处」特征自动探测，四组件读数不一致会明确告警。

## 使用

### 1. 下载一个文件

[`patch-uu-remote-all.cmd`](https://github.com/Mazeaaa/uu-remote-patch/releases/latest/download/patch-uu-remote-all.cmd)（约 29 KB）

**不需要 `.ps1`**。`patch-uu-remote-all.ps1` 只是同一份代码的可读源码，想审计或改逻辑时才下。

### 2. 双击它

```text
双击  →  UAC 点「是」  →  自动跑完  →  窗口停在结果行
```

成功标志：

```text
[OK] 全部完成：无强制更新弹窗、无闲时静默升级、版本已伪装。
```

### 3. 从根目录启动

```text
D:\Program Files\Netease\GameViewer\GameViewer.exe
```

> 不要直接跑 `bin\GameViewer.exe`，那样不管打没打补丁都会 `exit(-1)`。

脚本会自己关客户端，不需要先手动退出。

> **不会乱码**：payload 启动时执行 `chcp` 读出窗口**真实**代码页，再把 `[Console]::OutputEncoding` 设成同一个 —— 只读不改，所以 936 窗口输出 GBK、65001 窗口输出 UTF-8，两边永远对得上。
>
> 两种终端都逐字节验证过。运行时第一行会打印 `[i] patch build ...`，可以用它确认跑的是不是最新版。
>
> 如果仍然看到乱码但**复制出来是正常中文**，那是终端字体不支持中文 —— 右键窗口标题栏 → 属性 → 字体，换成「新宋体」或「微软雅黑」。

## 常用参数（可选）

双击等价于「无参数 = 全量打补丁」。想预览或还原，给它加一个词：

| 命令 | 作用 |
|---|---|
| `patch-uu-remote-all.cmd` | 全量打补丁，默认伪装 `4.49.0.6162` |
| `patch-uu-remote-all.cmd dry` | 只预览会改哪里，不写任何字节 |
| `patch-uu-remote-all.cmd revert` | 全部还原（4 个 exe + `Upgrade.exe` + `Download` 权限） |

在文件所在目录的地址栏敲 `cmd` 回车，再敲上面的命令；或右键 `.cmd` 建快捷方式，在「目标」后面加 ` dry`。

## 管理员权限

写 `Program Files`、改目录 ACL 都需要管理员：

- `.cmd` 用 `fltmc` 判断是否管理员，不是就 `Start-Process -Verb RunAs` 重启自己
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

> **为什么不是直接双击 `.ps1`？** Windows 默认把 `.ps1` 关联到记事本，双击只是打开文本，不会执行；即使关联到 PowerShell，执行策略也可能拦住。`.cmd` 解决的是「保证被执行 + 带 `-ExecutionPolicy Bypass` + 出错不闪退」，提权本身由脚本完成。

## 进阶：用 .ps1（仓库源码）

需要 `-Version` / `-NoSpoof` / `-InstallDir` 这类精细控制时，用仓库里的 [`patch-uu-remote-all.ps1`](patch-uu-remote-all.ps1)（同一份代码），它也会自提权。

> **下载来的 `.ps1` 双击闪退？** 这是 Windows 执行策略 + 网络标记导致的：本机策略是 `RemoteSigned` 时，带 Mark-of-the-Web 的脚本会被拒绝执行，窗口一闪就关。
> 先解除锁定再跑：
>
> ```powershell
> Unblock-File .\patch-uu-remote-all.ps1
> ```
>
> 或者右键文件 → 属性 → 勾选「解除锁定」。这也是推荐用 `.cmd` 的原因：它自带 `-ExecutionPolicy Bypass`，且内嵌代码以 scriptblock 执行，不受文件策略限制。

```powershell
powershell -ExecutionPolicy Bypass -File .\patch-uu-remote-all.ps1 -DryRun
```

| 参数 | 作用 |
|---|---|
| （无参数） | 全量打补丁 |
| `-DryRun` | 只报告会改哪里 |
| `-Revert` | 全部还原 |
| `-Version <x.y.z.build>` | 目标版本号，必须 11 字符 |
| `-NoSpoof` | 跳过版本伪装，只做 A/B/C/D |
| `-NoPhysical` | 不动 `Upgrade.exe` / `Download` 权限 |
| `-NoKill` | 不自动结束进程（只诊断） |
| `-InstallDir <path>` | 安装目录不在默认位置时指定 |
| `-NoElevate` | 跳过自提权 |
| `-Launch` | 完成后启动客户端 |
| `-Quiet` | 精简输出 |

脚本会自动搜索安装路径（注册表卸载项 + 常见目录），找不到会明确报错、不会乱写；首次修改前自动备份为 `.bak-orig`。
## 卸载 / 升级

- 想恢复原样：`-Revert`。
- 想正常升级：先 `-Revert`，升级完再跑一次脚本（新构建会重新定位）。

## 注意

- 修改后的 exe 数字签名失效，不影响运行，但官方修复/安装工具可能提示文件被改动。
- Release 里的 Windows 安装包是**官方原文件、未做任何修改**，所有改动都由本地脚本完成；APK 为修改版，签名与原版不同。
- 修改本地客户端属于个人使用范畴，请自行评估风险。

## 文件说明

| 文件 | 位置 | 作用 |
|---|---|---|
| `patch-uu-remote-all.ps1` | 仓库根目录 + Release | **源码**：`.cmd` 内嵌的就是它。四组件版本伪装 + A/B 跳转 + C/D 物理兜底，自动结束占用进程、写入重试、幂等，全部参数可用 |
| `patch-uu-remote-all.cmd` | 仓库根目录 + Release | **单文件发行版**：内嵌完整 PowerShell 逻辑（`#PS_BEGIN` 之后），双击即提权并打补丁；支持 `dry` / `revert` 两个参数 |
| `patch-uu-remote-v2.ps1` | 仓库根目录 | **旧脚本**（仅版本伪装）：四组件版本串（ASCII + UTF-16）全量替换 + A/B 两处跳转，支持 `-Version` / `-DryRun` / `-Revert`，幂等 |
| `patch-uu-remote.ps1` | 仓库根目录 + Release | **旧脚本**（v1）：A 去强制更新弹窗、B 停闲时静默升级、C 禁用 `Upgrade.exe`、D 锁定 `Download` 目录；版本伪装只改 1 处会 `exit(-1)`，建议只用 A/B 两层 |
| `watch-version.ps1` | 仅仓库根目录 | **可选守护脚本**：比对 `bin\GameViewer.exe` 哈希，发现被替换可自动回滚 |
| `ANALYSIS.md` | 仓库根目录 | 逆向笔记：两处跳转的反汇编、定位签名与启发式规则 |
| `UURemote_Android_4.44.0_noforce.apk` | 仓库根目录 | 安卓 4.44.0，**仅去强制更新弹窗**（版本号仍为 4.44，历史版本，不随 Release 分发） |
| `UURemote_Setup_4.45.0.4318_gwqd.exe` | Release | 官方 Windows 4.45.0.4318 安装包（未修改） |
| `UURemote_Android_4.49.0_spoof.apk` | Release | 安卓 4.44 本体 + 4.49 版本号（去弹窗 + 伪装版本） |

> Release 资产共三个：Windows 安装包、单文件补丁（`.cmd`）、Android 伪装版。`.ps1` 源码留在仓库根目录，不随 Release 分发。

