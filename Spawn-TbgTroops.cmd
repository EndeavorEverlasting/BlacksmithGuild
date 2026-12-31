@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Spawn Troops - deterministic troop spawner for any Bannerlord troop type
echo Usage examples:
echo   Spawn-TbgTroops.cmd -List
echo   Spawn-TbgTroops.cmd -List -Culture battania
echo   Spawn-TbgTroops.cmd -List -Culture khuzait
echo   Spawn-TbgTroops.cmd -List -Culture bandit
echo   Spawn-TbgTroops.cmd -Troop "looters" -Count 20
echo   Spawn-TbgTroops.cmd -Troops "britannian archers | 10"
echo   Spawn-TbgTroops.cmd -Troops "khuzait best troops | 10"
echo   Spawn-TbgTroops.cmd -Troops "looters | 20; battanian archers | 10"
echo   Spawn-TbgTroops.cmd -Troops "aserai_faris | 5" -DryRun
echo   Add -DryRun to print resolved troop ids and commands without sending.
echo   Add -ShowConsole to force the visible RGL console for one transaction (debug only).
echo   Add -RestoreFocus with -ShowConsole to return focus to your previous window after sending.
echo.
echo Native console (in-game, after this mod build is loaded): type "tbg.spawn_troops khans guard 500" or "tbg.spawn_troops looters 20".
echo Native path uses tbg.spawn_troops through the hidden TBG backend, with automatic fallback to campaign.add_troops on older running mods; no RGL console opens.
echo The fallback legacy path uses campaign.add_troops / campaign.add_prisoner and needs no reload.
echo It waits for 3 seconds of operator idle, keeps the game open, and only shows RGL when -ShowConsole is explicit.
echo Friendly aliases: looters; battanian archers / britannian archers (Fian Champion); khuzait best troops / khans guard.
echo Save impact: adds troops to your party. Use a disposable save unless accepted.
echo For Gang Needs Recruits: bandit TROOPS are required (looters/bandits), not prisoners.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgSpawnTroops.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Troop spawn helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Troop spawn helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
