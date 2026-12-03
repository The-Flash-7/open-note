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

脚本会：

- 用 PyInstaller 生成 `dist/opennote-engine`
- 复制到 `assets/engine/opennote-engine`
- 同步刷新 `assets/engine.zip` 源码兜底包

`assets/engine/opennote-engine` 是构建产物，不提交；`assets/engine.zip` 需要提交。

## Linux / Debian 打包

```bash
./scripts/build_engine.sh
flutter build linux --release

dart pub global activate flutter_build_debian 0.0.1
export PATH="$PATH:$HOME/.pub-cache/bin"
flutter_build_debian build --build-version 3.2.14
bash debian/rename_deb.sh
```

产物在 `debian/packages/OpenNote-v3.2.14-linux_amd64.deb`。

当前 GitHub Actions 只自动构建 Linux 包；macOS DMG 和 Windows Inno Setup 安装包流程后续单独接入。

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

- push / PR：Flutter 分析、Flutter 测试、Python 包测试
- tag（`v*`）或手动触发：构建本地引擎、Flutter Linux、Debian 包并发布 Linux artifact

macOS / Windows 打包流水线暂未加入。
