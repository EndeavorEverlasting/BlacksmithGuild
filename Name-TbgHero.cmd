@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Name Hero - set the main hero name through the TBG inbox
echo Usage examples:
echo   Name-TbgHero.cmd
echo   Name-TbgHero.cmd -Name "Cheeks McClappeth"
echo   Name-TbgHero.cmd -Show
echo   Name-TbgHero.cmd -Name "Cheeks McClappeth" -DryRun
echo.
echo Default name convention: Cheeks McClappeth.
echo Writes BlacksmithGuild_HeroNaming.json and sends ApplyHeroNaming; no reload of code is needed after the naming build is loaded.
echo Waits for 3 seconds of operator idle, keeps the game open, and preserves all saves.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgHeroNaming.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Hero naming helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Hero naming helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
