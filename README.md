# uu-remote-patch

去掉网易 UU 远程（GameViewer）的**强制更新弹窗**，阻断**闲时静默升级**，并可把版本号伪装成官方已发布的新版本。

**[下载](#下载)** ｜ **[使用方法](#使用方法)**

## 背景

UU 远程有两套更新行为：启动时命中 `UpdateForce` 分支，弹只有「重启软件 / 关闭应用」的拦截页；设置项「自动更新」默认开启，客户端会后台下载并静默安装。

```
Start setup silent
Param: /S /mode=5 /targetversion=4.48.4.6020 /currentversion=4.48.1.5606 ...
```

4.46 / 4.48 / 4.48.1 / 4.48.4 都是这样被装上的，只去掉弹窗挡不住。

## 下载

最新版：[v1.3.0](https://github.com/Mazeaaa/uu-remote-patch/releases/tag/v1.3.0)（安装包基线 4.48.2.5754，伪装目标 4.49.0.6162）

| 文件 | 说明 |
|---|---|
| `0.UURemote_full_patch.zip` | 完整包，含下面 1~5 号 |
| `1.UURemote_Android_4.49.0_spoof.apk` | 安卓端补丁，已去强制更新 |
| `2.UURemote_Setup_4.48.2.5754.exe` | 网易官方安装包，未做修改 |
| `3.UURemotePatch.exe` | 图形界面补丁，**推荐** |
| `4.Run_patch.cmd` | 命令行启动器，双击出菜单 |
| `5.patch-uu-remote-all.ps1` | 命令行逻辑，与 4 号放同一目录 |

压缩包解开就是这几个文件：

<img src="docs/files.png" width="440" alt="压缩包内的文件">

> Release 资产名只支持 ASCII，所以 4 号单独下载叫 `4.Run_patch.cmd`；压缩包里是 `4.点击执行.cmd`，两者内容一致。文件名前的数字只用于排序，改名不影响使用。

Android 版签名与官方不同，安装前先卸载官方版本。

## 使用方法

### 方式一：图形界面（推荐）

1. 双击 `3.UURemotePatch.exe`，UAC 选「是」。
2. 安装目录会自动填好；没填上就点 `自动扫描`，多个候选会让你选一个。
3. 点 `打补丁`；要还原点 `去除补丁`。
4. 从**安装根目录**启动 `GameViewer.exe`，不要点 `bin` 下的那个。

<img src="docs/app.png" alt="主界面">

界面另有 `运行安装包` / `一键卸载` / `启动客户端` 三个方块；`伪装版本` 默认 `4.49.0.6162`，必须 11 个字符四段。

自动扫描顺序：运行中的 `GameViewer*.exe` → 服务 `ImagePath` → 卸载注册表 → 常见安装路径 → 各磁盘按目录名剪枝遍历，全都找不到才让你手动选文件夹。

### 方式二：命令行（不需要 .NET）

`4.Run_patch.cmd` 与 `5.patch-uu-remote-all.ps1` **放同一目录**，双击出菜单：

```
[1] 官网    [2] 打补丁    [3] 去除补丁    [4] GitHub 仓库    [0] 退出
```

<img src="docs/cli.png" width="620" alt="命令行输出">

带参数时不进菜单，适合快捷方式或批处理：

```bat
4.Run_patch.cmd patch     :: 打补丁
4.Run_patch.cmd dry       :: 只预检，不写任何字节
4.Run_patch.cmd revert    :: 全部还原
```

## 补丁内容

| 层 | 位置 | 作用 |
|---|---|---|
| 0 | 四个二进制的版本串（ASCII 1 处 + UTF-16LE 2 处 / 每个文件） | 版本显示为目标版本，四组件必须一起改 |
| A | `bin\GameViewer.exe`：`74 11` → `EB 11` | 不再进强制更新页 |
| B | `bin\GameViewer.exe`：`74 0D` → `EB 0D` | 闲时升级不再执行安装 |
| C | `bin\Upgrade.exe` → `Upgrade.exe.off` | 升级器无法启动 |
| D | `Download` 目录拒绝 `Everyone` 写入 | 升级包无法落地 |

A/B 先匹配精确字节特征，失败回退到字符串引用回溯，换构建也能定位；反汇编细节见 [ANALYSIS.md](ANALYSIS.md)。

## 注意

- 版本号必须是官方**真实发布过**的 11 字符版本（如 `4.49.0.6162`），编造的会让客户端启动 1~2 秒后 `exit(-1)`。
- 四个组件版本串必须一致，不一致会直接中止；只改客户端同样 `exit(-1)`。
- 必须用安装根目录的 `GameViewer.exe` 启动，直接跑 `bin\GameViewer.exe` 一定 `exit(-1)`。
- 想正常升级：先「去除补丁」，升级完再重新打一次。
- 改过的 exe 数字签名失效，可能被杀软误报；`*.bak-orig` 是还原用的备份，别手动删。

## 构建

用系统自带的 .NET Framework 4.x 编译器，不需要 VS / SDK：

```powershell
work\build\build-exe.cmd                                        # 编译图形界面版
powershell -ExecutionPolicy Bypass -File work\build\build.ps1    # 生成 cmd + ps1
```

源码：`work\build\gui\UUPatch.cs` + `MainForm.cs`（界面与引擎）、`work\build\payload.ps1`（无界面版）；图标由 `work\build\make-icon.ps1` 从已安装客户端提取。

> 改构建脚本注意两点：`.ps1` 必须存成 **UTF-8 with BOM**；打包别用 `Compress-Archive`（中文名会乱码），用 `work\build\build_zip.py`。
