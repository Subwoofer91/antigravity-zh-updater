@echo off
chcp 65001 >nul
title Antigravity 还原官方英文原版
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-AntigravityZh.ps1" -Restore %*
echo.
pause
