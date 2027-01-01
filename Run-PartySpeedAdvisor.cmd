@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Party Speed Advisor - read-only plan
echo This does NOT sell, discard, or buy items.
echo Output: BlacksmithGuild_PartySpeedPlan.json
echo Includes: native speed lines, herding/cargo waste, food and fastest mount keep-list, and town-trade-first disposal plan.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0forge.ps1" -Command AnalyzePartySpeed -Wait
set "TBG_EXIT=%ERRORLEVEL%"
echo.
echo [TBG] Party Speed Advisor wrapper finished with exit code %TBG_EXIT%.
echo.
pause
exit /b %TBG_EXIT%
