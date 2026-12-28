@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Teleport - move your party straight to a town, castle, or village
echo Hotkey: on the plain campaign map, Alt+LeftClick or Ctrl+LeftClick anywhere: any party, a town/castle/village icon, or traversable ground (same native check as the map cursor). Mountains and water are refused.
echo Usage examples:
echo   Teleport-Tbg.cmd -List
echo   Teleport-Tbg.cmd -ProbeCursor
echo   Teleport-Tbg.cmd -Cursor
echo   Teleport-Tbg.cmd -To "Sargot"
echo   Teleport-Tbg.cmd -To "Varagos Castle"
echo   Teleport-Tbg.cmd -To town_A1
echo   Teleport-Tbg.cmd -Back
echo   Teleport-Tbg.cmd -To "Sargot" -DryRun
echo.
echo -List prints every town, castle, and village with its id.
echo -To accepts a settlement or hero name or id; matching ignores case, spaces, and hyphens.
echo Works from the campaign map, town/encounter menus, and campaign menus (character, inventory, party, quests, clan, kingdom).
echo It waits for 3 seconds of operator idle, keeps the game open, and never edits game files.
echo In the Bannerlord console you can also type: tbg.teleport_to ^<name-or-id^> and tbg.teleport_list
echo Safeguard: changed .sav files are backed up before every move; add -SkipSaveBackup to skip that.
echo -Back restores your party to the position saved before the last teleport, then consumes the snapshot.
echo Teleport is blocked while a save is in progress.
echo Quick-save and autosave after teleport will store the new position.
echo Save impact: yes - moves your party on the campaign map instantly.
echo Use a disposable save unless accepted.
echo.
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgTeleport.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Teleport helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Teleport helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
