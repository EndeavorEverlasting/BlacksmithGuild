@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Trade Advice - read-only market scan and where-to-sell plan
echo Requires: Bannerlord campaign loaded with the mod command inbox polling.
echo Scans the nearest towns, then prints what to sell from your inventory and what to buy here to sell elsewhere.
echo Output: BlacksmithGuild_MarketIntel.json
echo Save impact: none - read-only advice; does not buy, sell, or move your party.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgMarketIntel.ps1" -Command MarketSnapshotNow %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
echo [TBG] Trade Advice wrapper finished with exit code %TBG_EXIT%.
echo.
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
