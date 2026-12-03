#!/bin/bash
# OpenNote 数据重置脚本 (Linux)
# 清除所有应用数据，下次启动时将重新显示向导

echo "正在重置 OpenNote 数据..."

# 包名
BUNDLE_ID="net.zsdn.opennote"

# 1. 清除应用数据目录 (SQLite 数据库、模型文件等)
if [ -d "$HOME/.local/share/$BUNDLE_ID" ]; then
    rm -rf "$HOME/.local/share/$BUNDLE_ID"
    echo "已清除: ~/.local/share/$BUNDLE_ID"
fi

# 2. 清除配置目录 (SharedPreferences 等)
if [ -d "$HOME/.config/$BUNDLE_ID" ]; then
    rm -rf "$HOME/.config/$BUNDLE_ID"
    echo "已清除: ~/.config/$BUNDLE_ID"
fi

# 3. 清除缓存
if [ -d "$HOME/.cache/$BUNDLE_ID" ]; then
    rm -rf "$HOME/.cache/$BUNDLE_ID"
    echo "已清除: ~/.cache/$BUNDLE_ID"
fi

# 4. 清除旧路径 (如果有)
if [ -d "$HOME/.local/share/open_note" ]; then
    rm -rf "$HOME/.local/share/open_note"
    echo "已清除: ~/.local/share/open_note"
fi

if [ -d "$HOME/.config/open_note" ]; then
    rm -rf "$HOME/.config/open_note"
    echo "已清除: ~/.config/open_note"
fi

echo ""
echo "✅ 数据重置完成！"
echo "下次启动 OpenNote 时将显示向导流程。"
