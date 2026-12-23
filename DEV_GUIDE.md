# OpenNote 开发指南

## 环境

- Flutter **3.41.7** / Dart **3.11.5**
- Python **3.10+**（本地引擎、CLI、MCP）
- macOS：Xcode 及 CocoaPods
- Linux：GTK 3、CMake、Ninja、`libayatana-appindicator3-dev`
- Windows：Visual Studio 2022，Desktop development with C++

iOS / Android 端暂不发布，源码也不纳入当前公开仓库。

## 初始化

```bash
git clone https://github.com/The-Flash-7/open-note.git
cd open-note
flutter pub get
```

Python 开发环境：

```bash
python3 -m venv .venv
. .venv/bin/activate
pip install -r engine/requirements.txt
pip install -e packages/open-note-core -e packages/open-note-cli -e packages/open-note-mcp
```

## 运行

```bash
flutter run -d macos
flutter run -d windows
flutter run -d linux
```

首次启动按引导配置模型服务商。桌面端关闭主窗口后进程仍驻留，使用菜单栏/托盘中的
「退出 OpenNote」才会真正退出。

## 检查与测试

```bash
./scripts/check.sh
```

它包含：

- `flutter analyze --no-fatal-infos`
- `flutter test`
- 引擎 Python 文件编译检查
- CLI 版本检查
- `packages/tests` 的 unittest

单独运行：

```bash
flutter test
flutter analyze --no-fatal-infos
python3 -m unittest discover -s packages/tests -v
```

## 本地引擎

`engine/` 提供向量、文档解析和重排；应用在引擎不可用时自动降级为 FTS5 全文检索。

开发模式直接运行源码：

```bash
cd engine
python3 -m venv .venv
. .venv/bin/activate
pip install -r requirements.txt
python main.py --port 8765 --token dev-token \
  --model-dir "$HOME/Library/Application Support/net.zsdn.opennote/models/embedding-gemma/fp16"
```

构建发布用单文件引擎：

```bash
./scripts/build_engine.sh
```

Windows 上不需要 Git Bash，用 Miniforge Prompt 或 PowerShell 运行：

```bat
scripts\build_engine.bat
```

或直接调用 Python：

```bat
python scripts\build_engine.py
```

脚本会：

- 用 PyInstaller 生成 `dist/opennote-engine[.exe]`
- 复制到 `assets/engine/opennote-engine[.exe]`
- 同步刷新 `assets/engine.zip` 源码兜底包
- 启动新二进制并等待 `/health`，启动失败会直接让构建失败

`assets/engine/opennote-engine` 是构建产物，不提交；`assets/engine.zip` 需要提交。

源码兜底只在没有 `.exe` 时使用：设置 `OPENNOTE_PYTHON` 指向已安装
`engine/requirements.txt` 的解释器，否则使用 PATH 中的 `python` / `python3`。

## 桌面安装包

版本号统一从 `pubspec.yaml` 读取。

### macOS DMG

```bash
./scripts/package_macos_dmg.sh
```

产物按当前机器架构命名：

```text
dist/OpenNote-v3.2.14-mac_arm64.dmg
dist/OpenNote-v3.2.14-mac_x86_64.dmg
```

脚本会构建本地引擎、Flutter Release、校验版本，并使用仓库内 `build_assets/` 的 DMG 背景和
协议页。背景图是 1360×1000、144 DPI（对应 680×500 pt 内容区）；窗口高度额外预留 28 pt
标题栏，避免 Finder 裁掉底部。`MACOS_SIGN_IDENTITY` 可选，当前没有自动 notarization。

### Windows Inno Setup

```powershell
choco install innosetup -y
pwsh ./scripts/package_windows_installer.ps1
```

产物：

```text
dist/OpenNote-v3.2.14-windows_x86_64_setup.exe
```

Windows 上不需要 Git Bash：`build_engine.bat` / `build_engine.py` 会直接构建引擎。
仓库内 `build_assets/license.rtf` 会作为安装协议页加入。

### Linux / Debian

```bash
./scripts/build_engine.sh
flutter build linux --release

VERSION="$(awk -F'[+ ]' '/^version:/{print $2; exit}' pubspec.yaml)"
dart pub global activate flutter_build_debian 0.0.1
export PATH="$PATH:$HOME/.pub-cache/bin"
flutter_build_debian build --build-version "$VERSION"
bash debian/rename_deb.sh
```

产物在 `debian/packages/OpenNote-v3.2.14-linux_amd64.deb`。

GitHub Actions 在 tag 或手动触发时构建三个桌面包：macOS DMG、Windows Inno Setup 安装程序和
Linux Debian 包。CI 直接使用仓库内 `build_assets/`，因此 DMG 背景、EULA 和 Windows 协议页
与本地打包保持一致。

## Python 包

```bash
./scripts/build_packages.sh
python3 -m unittest discover -s packages/tests -v
./scripts/publish_packages.sh --dry-run
```

正式发布需要 `PYPI_TOKEN`，具体见 `packages/README.md`。

## 目录

```text
lib/          Flutter UI、Agent、存储与服务
engine/       本地 Python 引擎（RAG / 解析 / 重排）
packages/     open-note-core / cli / mcp
macos/        macOS 原生工程
windows/      Windows 原生工程
linux/        Linux 原生工程
docs/         MCP 安装说明与 README 截图
scripts/      构建、检查与发布脚本
test/         Flutter 测试
```

## CI

`.github/workflows/build.yml` 包含：

- push / PR：Flutter 分析、Flutter 测试、Python 引擎/包测试（含发布脚本测试）
- tag（`v*`）：构建 Linux、macOS、Windows 安装包并创建 GitHub Release
- 手动触发：可选是否构建 Windows CUDA 加速包（`build_cuda`）；未选 tag 时只产出 workflow artifact

Windows CUDA 加速包默认跳过，避免每次发布都重跑约 40 分钟的编译。只有在
whisper.cpp / CUDA 版本、目标架构、编译参数、打包脚本或主程序调用方式变化后，
才需要打开开关：

- tag 发布：在仓库 Settings → Secrets and variables → Actions → Variables 中把
  `BUILD_WINDOWS_CUDA` 设为 `true`，发布完成后改回 `false`
- 手动运行：在 Run workflow 中勾选「同时构建 Windows CUDA 加速包」

开关关闭时，`release` job 会从最近一个仍包含 CUDA 包的已发布 Release 取下载链接，
写入 Release Note；客户端下载当前版本资产失败时也会回退到该历史资产，不需要复制
700 MB 的 zip。如果找不到任何历史 CUDA 资产，发布会在创建 Release 前失败并提示打开开关。
这段说明由 `scripts/release_cuda_note.py` 生成并放在自动说明前面；发布后如果手工
替换 Release 正文，记得保留这一节。

## Agent 首轮快速通道

`AgentHarness.run` 只对**新建的 Agent 会话的第一条用户消息**走首轮路由：

- 用当前 provider 的 `fastModel` 调一次 `AgentPrompts.firstTurnRouterSystem`，同时携带角色、自定义指令和长期偏好；
- 返回 `chat` 时直接保存并显示 `reply`，不进入需求改写、RAG、工具目录和主模型；
- 返回 `task` 时复用同一响应里的需求契约，不再调用第二次 `RequirementRewriter.rewrite`；
- 路由失败、返回格式错误或需要确认时回退原流程；带附件、显式技能或界面指令时直接按任务处理；
- 已有会话、问答模式和规划模式不受影响。

新增测试在 `test/first_turn_router_test.dart`、`test/first_turn_harness_test.dart`
和 `test/embedding_warmup_test.dart`。
