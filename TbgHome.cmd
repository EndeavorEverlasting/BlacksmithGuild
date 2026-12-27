@echo off
setlocal
cd /d "%~dp0"
if /i "%~1"=="stop" (
  pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Start-TbgHome.ps1" -Stop
  exit /b %ERRORLEVEL%
)
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Start-TbgHome.ps1" -OpenBrowser
exit /b %ERRORLEVEL%
