@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Authorize-TbgRestart - HUMAN ONLY
echo This writes a single-use, short-lived operator restart authorization for ForgeReload.cmd.
echo Agents must never run this command or write the authorization file.
echo Save the campaign in the game before you continue.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Authorize-TbgRestart.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
exit /b %TBG_EXIT%
