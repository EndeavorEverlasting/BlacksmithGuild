@echo off
setlocal

rem The Blacksmith Guild - single entry point for blacksmithing and blacksmith stamina management.
rem Every agent, harness and lifecycle must use this entry point for smithing commands.
rem Usage: Smithing.cmd start ^| abort ^| status ^| mode ^| plan ^| run ^| measure ^| authorship

pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgSmithing.ps1" %*
exit /b %ERRORLEVEL%
