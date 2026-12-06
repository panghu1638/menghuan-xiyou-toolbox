@echo off
chcp 65001 >nul
cd /d "%~dp0"

if not exist "喊话对准器.pyw" (
    echo [错误] 当前目录下找不到 喊话对准器.pyw
    echo 请把本 bat 和它放在同一个文件夹里再运行。
    pause
    exit /b 1
)

where pyw.exe >nul 2>nul
if not errorlevel 1 (
    start "" pyw.exe "喊话对准器.pyw"
    goto :eof
)

where pythonw.exe >nul 2>nul
if not errorlevel 1 (
    start "" pythonw.exe "喊话对准器.pyw"
    goto :eof
)

where python.exe >nul 2>nul
if not errorlevel 1 (
    start "" python.exe "喊话对准器.pyw"
    goto :eof
)

echo [错误] 没检测到 Python 运行环境。
pause
