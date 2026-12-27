@echo off
setlocal
if "%~1"=="" goto usage
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgMoonWakeContract.ps1" %*
exit /b %ERRORLEVEL%
:usage
echo TheFoundry compatibility shortcut for the upstream MoonWake Foundry contract.
echo Usage: TheFoundry.cmd skill the-foundry ^| resolve the-foundry ^| start the-foundry -ParentId ^<issue^> ^| advance ... ^| status ...
echo This forwards to Invoke-MoonWakeContract.cmd; MoonWake stays read-only.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgMoonWakeContract.ps1" help
exit /b %ERRORLEVEL%
