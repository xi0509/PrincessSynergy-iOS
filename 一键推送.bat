@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

echo ============================================
echo   PrincessSynergy-iOS  -  push to GitHub
echo ============================================
echo.

set "OWNER=%~1"
if "%OWNER%"=="" set /p OWNER=GitHub username:

if "%OWNER%"=="" (
    echo [!] username is empty, abort.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\push-to-github.ps1" -Owner "%OWNER%"
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo [+] done. open: https://github.com/%OWNER%/PrincessSynergy-iOS/actions
) else (
    echo [!] exit code %RC%
)
pause
