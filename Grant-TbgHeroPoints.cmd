@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Grant Hero Progression - choose unspent attribute/focus amounts and/or direct skill levels
echo Usage: Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100
echo        Grant-TbgHeroPoints.cmd -SkillLevels Steward=25,Trade=300
echo        Grant-TbgHeroPoints.cmd -AllSkills 250
echo        Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -SkillLevels Steward=25 -ViaInbox
echo        Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -DryRun
echo Run on the campaign map with town/inventory screens closed.
echo TBG console transport focuses Bannerlord, sends commands, and always closes the RGL console overlay after every command.
echo Add -RestoreFocus to return focus to your previous window; receipts stay on the TBG console / in-game feed.
echo The TBG Home app (TbgHome.cmd) is the external local profile/settings home for these actions.
echo Skills up to 300 work on the native console path. Use -ViaInbox for skills up to 1000.
echo -ViaInbox writes BlacksmithGuild_PointsGrant.json and sends GrantProgressionPoints (needs mod reload).
echo Save impact: adds unspent attribute/focus points and sets skill levels on the current main hero.
echo Attribute/focus pools cap at 1,000,000 per call; skill levels accept 1..1000.
echo Set TBG_NO_PAUSE=1 to skip the pause. The game stays open.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgHeroPoints.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Hero progression helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Hero progression helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
