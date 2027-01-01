@echo off
setlocal
cd /d "%~dp0"
set "TBG_RELOAD_ARGS=%*"
if /i "%~1"=="-Shortcut" (
  set "FORGE_NO_PAUSE=1"
  set "TBG_RELOAD_ARGS=%TBG_RELOAD_ARGS:~10%"
)
echo.
echo [TBG] ForgeReload - automation-save close and reload of the latest mod build (restart and autonomous play)
echo No flags needed. No human authorization file. No goal-set gate.
echo If the game is running (any non-battle screen): writes the PrepareReloadCloseNow command.
echo If a battle or mission is active: holds and leaves the game open. The close never fires by itself when the battle ends.
echo The mod creates a fresh TBG_AI_AUTHORED_Reload_* save, verifies it, writes
echo BlacksmithGuild_ReloadSave.json and quits the engine cleanly. ForgeReload verifies the save,
echo writes BlacksmithGuild_ResumeSave.json so the relaunched game resumes THAT save, then builds
echo Release, installs, runs ForgeContinue.cmd, and verifies installed-vs-built DLL hash plus fresh status.
echo Usage:
echo   ForgeReload.cmd
echo   ForgeReload.cmd -Shortcut   (desktop shortcut use: no pause at end)
echo   ForgeReload.cmd -DryRun
echo   ForgeReload.cmd -OperatorSavedSinceUtc 2026-12-27T14:02:00Z
echo Legacy switches -OperatorSaved and -GoalIncludesRestart are accepted but change nothing.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\forge-reload.ps1" %TBG_RELOAD_ARGS%
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] ForgeReload stopped with exit code %TBG_EXIT%.
if /i not "%FORGE_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
