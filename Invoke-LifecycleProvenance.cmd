@echo off
setlocal
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgLifecycleProvenance.ps1" %*
exit /b %ERRORLEVEL%
