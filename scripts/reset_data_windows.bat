@echo off
REM OpenNote 数据重置脚本 (Windows)
REM 清除所有应用数据，下次启动时将重新显示向导

echo 正在重置 OpenNote 数据...

REM 1. 清除应用支持目录 (SQLite 数据库、模型文件等)
if exist "%APPDATA%\net.zsdn.opennote" (
    rmdir /s /q "%APPDATA%\net.zsdn.opennote"
    echo 已清除: %%APPDATA%%\net.zsdn.opennote
)

REM 2. 清除本地应用数据
if exist "%LOCALAPPDATA%\net.zsdn.opennote" (
    rmdir /s /q "%LOCALAPPDATA%\net.zsdn.opennote"
    echo 已清除: %%LOCALAPPDATA%%\net.zsdn.opennote
)

REM 3. 清除缓存
if exist "%LOCALAPPDATA%\net.zsdn.opennote\Cache" (
    rmdir /s /q "%LOCALAPPDATA%\net.zsdn.opennote\Cache"
)

echo.
echo 数据重置完成！
echo 下次启动 OpenNote 时将显示向导流程。
echo.
pause
