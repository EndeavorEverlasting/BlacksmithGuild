@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Pin-Hideout - pin a newly revealed hideout (pin-only, never unpins)
echo Usage examples:
echo   Pin-Hideout.cmd                     (pin the nearest revealed hideout to your party)
echo   Pin-Hideout.cmd hideout_123         (pin by hideout string id)
echo   Pin-Hideout.cmd "Hideout"           (pin by name when only one revealed hideout has that name)
echo   Pin-Hideout.cmd -DryRun
echo.
echo In the native Bannerlord console you can also type: tbg.pin_hideout [nearest^|string-id^|name]
echo The command uses the same native tracker registration as clicking the hideout pin circle.
echo UI fix: clicking the banner/nameplate of an UNPINNED hideout now pins it instead of jumping the camera.
echo A pinned hideout stays pinned: this helper and the console command never unpin.
echo Run it on the campaign map when the hideout banner is visible. It waits for 3 seconds of operator idle.
echo Prefer the command or this helper over clicking an already-pinned hideout circle.
echo Save impact: yes - adds a pin marker to the campaign map; saved on your next save.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgHideoutPin.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Pin-Hideout helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Pin-Hideout helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
