@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Troop Leveling - choose one party troop and level it up on demand
echo Usage examples:
echo   Level-TbgTroop.cmd -List
echo   Level-TbgTroop.cmd -Troop "Imperial Recruit"
echo   Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 5
echo   Level-TbgTroop.cmd -Troop "Imperial Recruit" -Target "Imperial Infantryman"
echo   Level-TbgTroop.cmd -Troop "Imperial Recruit" -Mode GrantXp -Xp 500
echo   Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 1 -ChargeGold
echo   Level-TbgTroop.cmd -Troop "Borrowed Troop" -Count 20   (Train Troops quest: converts all borrowed troops)
echo   Level-TbgTroop.cmd -Troop "imperial_recruit" -Count 1 -DryRun
echo.
echo Default action: promotes the selected troop stack along its upgrade path.
echo Promote supplies only the XP the native upgrade needs and does not charge gold unless you add -ChargeGold.
echo The upgrade converts the roster like the native party screen and raises PlayerUpgradedTroops, so quest progress such as Train Troops updates.
echo Native gold and XP costs are reported in BlacksmithGuild_TroopLevelingResult.json.
echo It waits for 3 seconds of operator idle, keeps the game open, and never edits game files.
echo Save impact: yes - changes party roster composition, may add troop XP, and may deduct gold with -ChargeGold.
echo Use a disposable save unless accepted.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgLevelTroop.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Troop leveling helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Troop leveling helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
