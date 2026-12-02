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

预构建包在 [Releases](https://github.com/Mazeaaa/uu-remote-patch/releases/latest)：

| 平台 | 文件 | 说明 |
|---|---|---|
| Windows x64 | [`UURemote_Setup_4.45.0.4318_gwqd.exe`](https://github.com/Mazeaaa/uu-remote-patch/releases/latest/download/UURemote_Setup_4.45.0.4318_gwqd.exe) | 官方 4.45.0.4318 安装包，装完再运行本仓库脚本 |
| Android | [`UURemote_Android_4.44.0_noforce.apk`](https://github.com/Mazeaaa/uu-remote-patch/releases/latest/download/UURemote_Android_4.44.0_noforce.apk) | 4.44.0，已去除强制更新弹窗 |

校验值：

```
49C9EAC9566C528FA46C736E705EDA5F7D9EA760CB6349BF9DB81BAAB7B939AA  UURemote_Setup_4.45.0.4318_gwqd.exe
8A64B176CE1AC7D1F74B022B145286A7EBE6EEC1AD5EC9833CF1C531755E4801  UURemote_Android_4.44.0_noforce.apk
```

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
- 只改 `.rdata` 里的版本常量；文件属性里的“文件版本”仍是安装包的版本。
- 伪装后 A/B 补丁仍可正常应用，实测 `4.49.0.6162 + A + B` 启动正常。
- `-Revert` 会恢复成纯原版（版本号一并还原）。

## 使用

先右键托盘图标退出 UU 远程（`bin\GameViewer.exe` 不能被占用）。

```powershell
# 只报告会改哪里
powershell -ExecutionPolicy Bypass -File .\patch-uu-remote.ps1 -DryRun

# 应用全部四层
powershell -ExecutionPolicy Bypass -File .\patch-uu-remote.ps1

# 全部还原（exe / Upgrade.exe / Download 权限）
powershell -ExecutionPolicy Bypass -File .\patch-uu-remote.ps1 -Revert
```

参数：

| 参数 | 说明 |
|---|---|
| `-ExePath <path>` | 安装目录不在默认位置时显式指定 `bin\GameViewer.exe` |
| `-NoIdlePatch` | 只做 A（保留自动升级逻辑） |
| `-NoPhysical` | 只改 exe，不动 `Upgrade.exe` / `Download` |
| `-Heuristic` | 强制走启发式定位 |
| `-Quiet` | 减少输出 |

脚本会自动搜索安装路径（注册表卸载项 + 常见目录），找不到会明确报错，不会乱写；首次修改前自动备份为 `GameViewer.exe.bak-orig`。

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
| `patch-uu-remote.ps1` | 仓库根目录 / Release 资产 | **核心补丁脚本**，单文件即可运行：A 去强制更新弹窗、B 停闲时静默升级、C 禁用 `Upgrade.exe`、D 锁定 `Download` 目录，另支持 `-SpoofVersion` 版本伪装。 |
| `uu-remote-patch-v1.1.0.zip` | Release 资产 | **补丁包**，内容 = `patch-uu-remote.ps1` + `README.md` + `ANALYSIS.md`。适合离线分发、不想 clone 仓库时一次性拿走。 |
| `watch-version.ps1` | 仅仓库根目录 | **可选守护脚本**：常驻比对 `bin\GameViewer.exe` 哈希，发现被替换可自动回滚。不随 Release 资产分发。 |
| `ANALYSIS.md` | 仓库根目录 | 逆向笔记：两处跳转的反汇编、定位签名与启发式规则、已验证事实。 |
| `UURemote_Setup_4.45.0.4318_gwqd.exe` | Release 资产 | 官方 Windows 4.45.0.4318 安装包（未修改） |
| `UURemote_Android_4.44.0_noforce.apk` | Release 资产 | 安卓 4.44.0，仅去强制更新弹窗（版本号仍是 4.44） |
| `UURemote_Android_4.49.0_spoof.apk` | Release 资产 | 安卓 4.44 本体 + 4.49 版本号（去弹窗 + 伪装版本） |

### zip 和 ps1 有什么区别

- **`patch-uu-remote.ps1`**：只有脚本本体（约 12 KB）。只需要打补丁、不需要文档时下这个。
- **`uu-remote-patch-v1.1.0.zip`**：脚本 + 文档打包（约 9 KB）。里面是同一份 `patch-uu-remote.ps1`，外加 `README.md` 与 `ANALYSIS.md`。

**两者功能完全一致**，zip 只是多带了文档；解压后运行方式与单独下载 ps1 相同。
