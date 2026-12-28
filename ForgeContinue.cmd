@echo off
setlocal

echo.
echo The Blacksmith Guild - Forge Continue
echo.
echo Build + install + launcher PLAY, then exact in-game dev-save CONTINUE until map.
echo Watch mode: ForgeWatch.cmd or .\forge.ps1 -Watch
echo Noninteractive: set FORGE_NO_PAUSE=1 (used by ForgeReload.cmd).
echo.

pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0forge.ps1" -Launch -LaunchIntent continue -LaunchManual
set FORGE_EXIT=%ERRORLEVEL%
if %FORGE_EXIT% NEQ 0 (
    echo.
    echo Build failed. See messages above.
    if not defined FORGE_NO_PAUSE pause
    exit /b %FORGE_EXIT%
)

pwsh -NoProfile -ExecutionPolicy Bypass -Command ". '%~dp0scripts\bannerlord-paths.ps1'; $root = Get-BannerlordRootFromRepo -RepoRoot '%~dp0'; & '%~dp0scripts\write-launch-intent.ps1' -LaunchIntent continue -BannerlordRoot $root; & '%~dp0scripts\launcher-frozen-context-nav.ps1' -LaunchIntent play -BannerlordRoot $root -LauncherContextPath (Join-Path $root 'launcher-window-context.json') -PollMs 250 -LaunchSetup -AllowFocusSteal"
set FORGE_EXIT=%ERRORLEVEL%
if %FORGE_EXIT% NEQ 0 (
    echo.
    echo Frozen PLAY / exact in-game CONTINUE failed or needs operator action. See Launch.log.
    if not defined FORGE_NO_PAUSE pause
    exit /b %FORGE_EXIT%
)

echo.
echo Log tails: see paths printed above (Forge.log + Phase1 Documents and Steam root + Launch.log).
echo If install was blocked, close Bannerlord and run ForgeContinue.cmd again.
if not defined FORGE_NO_PAUSE pause
