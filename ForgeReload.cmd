@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] ForgeReload - save-verified close and reload of the latest mod build (restart and autonomous play)
echo No flags needed. No human authorization file. No goal-set gate.
echo If the game is running: waits for 3000 ms operator input idle, yields in battle/dialogue/trade/crafting,
echo requires a safe screen, then verifies a save on disk: a fresh operator save, or the mod saves
echo TBG_AI_AUTHORED_Reload_[time] via PrepareReloadCloseNow and verifies it before a clean quit
echo (Utilities.QuitGame). Older builds fall back to the newest verified save and a clean window close
echo (never Alt+F4/kill). Then builds Release, installs, runs ForgeContinue.cmd, and verifies
echo installed-vs-built DLL hash plus fresh campaign-ready status.
echo Usage:
echo   ForgeReload.cmd
echo   ForgeReload.cmd -DryRun
echo   ForgeReload.cmd -OperatorSavedSinceUtc 2026-12-27T14:02:00Z
echo Legacy switches -OperatorSaved and -GoalIncludesRestart are accepted but change nothing.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\forge-reload.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] ForgeReload stopped with exit code %TBG_EXIT%.
if /i not "%FORGE_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
