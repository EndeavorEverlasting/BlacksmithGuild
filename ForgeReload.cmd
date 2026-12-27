@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] ForgeReload - save-verified close and reload of the latest mod build into the campaign
echo Requires a fresh single-use operator restart authorization: .\Authorize-TbgRestart.cmd (human-only).
echo -GoalIncludesRestart alone never authorizes a restart or close.
echo If the game is running: yields in battle/dialogue/trade/crafting, requires 3000 ms operator idle,
echo verifies a fresh operator save (non-AI-authored) stable on disk, then closes with a graceful
echo window close (never Alt+F4/kill). It never creates or accepts an AI-authored save for the close.
echo Then consumes the authorization, checks the restart gate, builds Release, installs, runs
echo ForgeContinue.cmd, and verifies installed-vs-built DLL hash plus fresh campaign-ready status.
echo Usage:
echo   Authorize-TbgRestart.cmd
echo   ForgeReload.cmd -OperatorSaved -GoalIncludesRestart
echo   ForgeReload.cmd -OperatorSaved -GoalIncludesRestart -OperatorSavedSinceUtc 2026-12-27T14:02:00Z
echo   ForgeReload.cmd -OperatorSaved -GoalIncludesRestart -DryRun
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\forge-reload.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] ForgeReload stopped with exit code %TBG_EXIT%.
if /i not "%FORGE_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
