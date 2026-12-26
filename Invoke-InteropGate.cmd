@echo off
setlocal
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgInteropGate.ps1" %*
exit /b %ERRORLEVEL%
