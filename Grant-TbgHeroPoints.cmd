@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Grant Hero Progression - choose unspent attribute/focus amounts and/or direct skill levels
echo Usage: Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100
echo        Grant-TbgHeroPoints.cmd -SkillLevels Steward=25,Trade=300
echo        Grant-TbgHeroPoints.cmd -AllSkills 250
echo        Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -SkillLevels Steward=25 -ViaInbox
echo        Grant-TbgHeroPoints.cmd -AllSkills 250 -AttributePoints 5 -FocusPoints 5 -IncludeCompanions -ViaInbox
echo        Grant-TbgHeroPoints.cmd -AttributePoints 30 -FocusPoints 30 -IncludeCompanions
echo        Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -DryRun
echo        Grant-TbgHeroPoints.cmd -AttributePoints 1 -ShowConsole   (force visible RGL console; debug only)
echo Run on the campaign map with town/inventory screens closed.
echo Default sends commands through the hidden TBG backend; no RGL console opens and focus is not stolen.
echo Add -ShowConsole to force the visible RGL console for one transaction; it closes after the command.
echo Add -RestoreFocus with -ShowConsole to return focus to your previous window; receipts stay on the TBG console / in-game feed.
echo The TBG Home app (TbgHome.cmd) is the external local profile/settings home for these actions.
echo Native console: type "tbg.grant_party_points" for +30 attribute/+30 focus to the main hero and every companion or player-clan hero, including heroes away on missions (or "tbg.grant_party_points 50" / "tbg.grant_party_points 10 20").
echo -IncludeCompanions on the default path sends tbg.grant_party_points and gives points to every companion and player-clan hero too, including heroes away on missions; no RGL console opens.
echo Skills up to 300 work on the native console path. Use -ViaInbox for skills up to 1000. Companion skill levels still require -ViaInbox.
echo -ViaInbox writes BlacksmithGuild_PointsGrant.json and sends GrantProgressionPoints (needs mod reload).
echo In-game hotkey: press Ctrl+Alt+P on the campaign map to apply the current BlacksmithGuild_PointsGrant.json (main hero and companions).
echo Save impact: adds unspent attribute/focus points and sets skill levels on the current main hero (add -IncludeCompanions for every companion hero; point grants need no reload).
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
