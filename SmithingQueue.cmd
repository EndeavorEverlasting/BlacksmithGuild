@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Companion Smithing Queue - put every party companion in the smithy hero queue
echo Usage examples:
echo   SmithingQueue.cmd
echo   SmithingQueue.cmd -Show
echo   SmithingQueue.cmd -DryRun
echo.
echo Default: sends SyncCompanionSmithingQueue, writes BlacksmithGuild_CompanionSmithingQueue.json,
echo and prints main + companion visibility and stamina. The patch also runs automatically when
echo the smithy opens; this wrapper forces a queue check and records the report.
echo Save impact: yes - may initialize missing companion crafting stamina records and select a
echo valid active smith. It never grants materials, gold, inventory, or free stamina points.
echo Waits for 3 seconds of operator idle, keeps the game open, and preserves all saves.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgSmithingQueue.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Companion smithing queue helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Companion smithing queue helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
