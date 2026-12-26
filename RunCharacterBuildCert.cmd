@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\run-character-build-cert.ps1" %*
set EXITCODE=%ERRORLEVEL%
if not defined TBG_NO_PAUSE pause
exit /b %EXITCODE%
