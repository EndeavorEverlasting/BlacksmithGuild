@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] ComputerUse-Tbg - repo-local computer-use adapter for BlacksmithGuild
echo Usage examples:
echo   ComputerUse-Tbg.cmd window-state
echo   ComputerUse-Tbg.cmd run-steps -StepsFile steps.json -GoalAuthorizesComputerUse -ObservedCaptureFile artifacts/latest/computer-use/map.png -ControlName "Hideout nameplate banner" -ActionKind UI_BANNER
echo.
echo window-state prints one compact JSON state with window identity, bounds, a full screenshot
echo and a scaled preview, plus live game status. Read-only; interop gate checked first.
echo run-steps runs JSON steps: move_cursor, click, key, hotkey, sleep, capture.
echo Every effect step passes the shared interop gate with the live 3000 ms operator-idle probe,
echo goal authorization, current-screen UI affordance, and window admission, then a 200 ms
echo double check before one bounded native input effect.
echo Effect steps need a fresh observation: -ObservedCaptureFile ^<png^> or a capture step earlier in the same batch.
echo The hard-denied alt+f4 chord is refused before the gate and sends no input.
echo Hideout pin flow: hover the banner text for 600 ms, capture the screen, find the pin circle
echo at the right end of the red banner, then click the circle center. Or use Pin-Hideout.cmd.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\TbgComputerUse.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] ComputerUse-Tbg failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] ComputerUse-Tbg finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
