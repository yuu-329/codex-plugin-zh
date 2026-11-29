# Codex 插件页中文助手

在 Windows 版 Codex 里打开插件目录或详情页，助手会在旁边显示简体中文。它可以翻译插件介绍、示例提示和页面里可见的应用、技能说明，英文原文仍可阅读。

例如，tldraw 的示例 *draw a sequence diagram of what happens when a user logs in* 会显示为「画一张时序图，展示用户登录时各环节的交互。」

## 安装

适用于 **Windows x64** 和使用**简体中文界面**的 Codex 桌面应用。当前版本识别 Microsoft Store 包 `OpenAI.Codex_2p2nqsd0c76g0`，它在部分系统的托盘中显示为 ChatGPT。

1. 在本仓库页面点绿色的 **Code → Download ZIP**，将 ZIP 完整解压。
2. 双击 **Install.cmd**。首次安装需要联网下载约 116 MiB 的翻译模型和运行环境，完成后约占 215 MiB 磁盘空间。
3. 照常打开 Codex，进入 **插件**，或点开一个插件的详情页。中文面板会自动出现。平时不用开着终端。

安装文件保存在当前 Windows 用户的 `%LOCALAPPDATA%\Programs\CodexPluginZh`。下载内容通过 SHA-256 校验，安装无须管理员权限。更新时，解压新版 ZIP 并再次运行 **Install.cmd**。

## 使用

- **从托盘打开**。如果 Codex 随 Windows 登录后留在托盘，点它原来的图标即可。从托盘恢复时，助手会随窗口唤起。
- **暂停或退出**。右击「Codex 插件中文」的托盘图标可以暂停翻译、继续或退出。直接关掉翻译面板，会收起当前插件的译文。
- **后台占用**。Codex 收回托盘后，翻译面板和引擎会退出，只留小程序等待窗口恢复。一次 Windows 实测中，这个进程的专用工作集约 0.5 MiB，含共享内存的总工作集约 7.6 MiB。完全退出 Codex 后，等待程序也会退出。
- **卸载**。双击 **Uninstall.cmd**。它在解压目录和安装目录各有一份。卸载会移除当前用户的启动任务和本程序的安装文件。

## 数据和兼容性

安装时从 Python、PyPI 和 Argos 的上游站点下载依赖。使用时通过 Windows 辅助功能接口读取插件页，在本机完成翻译。译文缓存位于 `%LOCALAPPDATA%\CodexPluginChinese\translations-v2.sqlite3`。卸载后可以自行删除这个缓存文件。

已在 Windows 上从真实的通知区域图标恢复 Codex，并在 tldraw 详情页验证了中文介绍和登录时序图示例。后台启动、窗口隐藏后首次显示和完整退出也经过独立测试。整机重启后的首次托盘打开尚未单独实测。桌面应用更新若改变插件页结构，可能需要更新识别规则。

## 从源码构建

发布目录 `app/` 自带两个 Windows x64 程序。要自行重建，请准备 .NET Framework 4.x 的 64 位 C# 编译器、WPF 程序集和 x86-64 MinGW-w64 GCC。将 GCC 加入 PATH 后，在仓库根目录运行构建脚本。

```powershell
.\build.ps1
```

`src/TrayWatcher.c` 等待 Codex 窗口出现。`src/Start.cs` 管理托盘和翻译面板。`app/translate.py` 使用 SentencePiece 和 CTranslate2 进行离线英译中。依赖版本、来源和散列值见 [dependencies.json](dependencies.json)，模型来源见 [第三方说明](THIRD_PARTY.md)。
