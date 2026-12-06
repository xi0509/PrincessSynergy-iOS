@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

echo ============================================================
echo   PrincessSynergy - 局域网试玩（不需要签名、不需要装 App）
echo ============================================================
echo.
echo   1. 手机和这台电脑连同一个 Wi-Fi
echo   2. 看下面打印的 "iPhone:" 那一行，用 Safari 打开
echo   3. 分享菜单 - 添加到主屏幕  => 全屏无地址栏
echo   4. 首次进入点一下屏幕解锁声音，右下角是虚拟手柄
echo.
echo   存档会同时写进 build\SaveWeb\（.rpgsave，和 PC 版同格式）
echo   关掉这个窗口就停止服务
echo ============================================================
echo.

set "PY=python"
where python >nul 2>nul || set "PY=D:\tools\python.exe"

"%PY%" scripts\serve_web.py --root build\www --port 8099

echo.
echo 服务已停止
pause
