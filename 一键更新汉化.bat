@echo off
chcp 65001 >nul
title Antigravity 一键更新汉化
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-AntigravityZh.ps1" %*
echo.
if %ERRORLEVEL% EQU 2 (
    echo [提示] 社区暂未发布当前版本的预制补丁。如需尝试基于最新源码本地构建，可运行：
    echo        powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-AntigravityZh.ps1" -AllowLocalBuild
)
pause
