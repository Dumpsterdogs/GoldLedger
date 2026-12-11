@echo off
rem Double-click to update your WoW Forever addons now (close WoW first).
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0schedule.ps1"
echo.
pause
