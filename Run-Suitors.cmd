@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Suitors - read-only suitor list: where each match is, traits, skills, clan risk
echo Requires: Bannerlord campaign loaded on the map with the mod command inbox polling.
echo Prints the top matches from BlacksmithGuild_MarriageCandidates.json.
echo Usage: Run-Suitors.cmd [-Top 10] [-RestoreFocus]
echo Save impact: none - read-only advice; does not move your party or start courtship.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgSuitors.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
echo [TBG] Suitors wrapper finished with exit code %TBG_EXIT%.
echo.
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
