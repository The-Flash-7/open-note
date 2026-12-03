#!/bin/bash
# OpenNote 数据重置脚本 (macOS)
# 清除所有应用数据，下次启动时将重新显示向导

echo "正在重置 OpenNote 数据..."

# 包名
BUNDLE_ID="net.zsdn.opennote"

# 1. 清除 SharedPreferences (UserDefaults)
defaults delete "$BUNDLE_ID" 2>/dev/null || true

# 2. 清除应用支持目录 (SQLite 数据库、模型文件等)
rm -rf ~/Library/Application\ Support/"$BUNDLE_ID" 2>/dev/null || true

# 3. 清除偏好设置文件
rm -rf ~/Library/Preferences/"$BUNDLE_ID".plist 2>/dev/null || true

# 4. 清除缓存
rm -rf ~/Library/Caches/"$BUNDLE_ID" 2>/dev/null || true

echo "✅ 数据重置完成！"
echo "下次启动 OpenNote 时将显示向导流程。"
