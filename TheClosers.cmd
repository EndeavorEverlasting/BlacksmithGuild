@echo off
setlocal
if "%~1"=="" goto usage
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgMoonWakeContract.ps1" closers %*
exit /b %ERRORLEVEL%
:usage
echo TheClosers compatibility shortcut for the upstream MoonWake Closers prompt-group walk.
echo Usage: TheClosers.cmd preflight ^| start -Context ^<text^> [-State ^<path^>] ^| record -Receipt ^<path^> ^| current ^| review -Decision ^<d^> -Reason ^<text^> -Evidence ^<text^> ^| closeout
echo This forwards to Invoke-MoonWakeContract.cmd closers; MoonWake stays read-only.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgMoonWakeContract.ps1" help
exit /b %ERRORLEVEL%
