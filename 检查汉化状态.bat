@echo off
chcp 65001 >nul
title Antigravity 检查汉化状态
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-AntigravityZh.ps1" -CheckOnly %*
echo.
pause
