@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Grant Hero Points - choose any unspent attribute/focus amount
echo Usage: Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100
echo        Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -ViaInbox
echo        Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -DryRun
echo Run on the campaign map with town/inventory screens closed.
echo Native console path briefly focuses Bannerlord, sends commands, closes the console, and restores focus.
echo -ViaInbox writes BlacksmithGuild_PointsGrant.json and sends GrantProgressionPoints (needs mod reload).
echo Save impact: adds unspent attribute/focus points to the current main hero (capped at 1,000,000 per pool).
echo Set TBG_NO_PAUSE=1 to skip the pause. The game stays open.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgHeroPoints.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Hero points helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Hero points helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
