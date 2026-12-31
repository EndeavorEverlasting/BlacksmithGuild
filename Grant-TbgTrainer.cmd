@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Trainer Levers - caps, skills, food, stats, gold, settlements
echo Usage examples:
echo   Grant-TbgTrainer.cmd -AllSkills 250
echo   Grant-TbgTrainer.cmd -SkillLevels Trade=300,Crafting=300
echo   Grant-TbgTrainer.cmd -Gold 1000000 -AttributePoints 100 -FocusPoints 100
echo   Grant-TbgTrainer.cmd -SettlementFood town_A1=5000,town_B1=3000
echo   Grant-TbgTrainer.cmd -HealParty -CraftingMaterials -UnlockCraftingPieces
echo   Grant-TbgTrainer.cmd -Influence 1000 -Renown 1000
echo   Grant-TbgTrainer.cmd -ClanTier 6   (jump the player clan to tier 6 instantly; hidden backend)
echo   Grant-TbgTrainer.cmd -RenownTarget 2400   (set the player clan's exact renown instantly)
echo   Grant-TbgTrainer.cmd -ClanTier 4 -ViaInbox   (persist the tier lever in BlacksmithGuild_Trainer.json until -DisableTrainer)
echo   Grant-TbgTrainer.cmd -AddTroops "aserai_faris | 1" -AddItem "noble_horse_southern | null | 1"
echo   Grant-TbgTrainer.cmd -AutoGarrison   (fill every owned town/castle garrison to full size with Khan's Guard)
echo   Grant-TbgTrainer.cmd -ReplenishCavalry   (fill remaining main party capacity with Khan's Guard)
echo   Grant-TbgTrainer.cmd -ReplenishAll   (both at once)
echo Native console: tbg.auto_garrison | tbg.replenish_cavalry | tbg.replenish_all (after the new build reloads).
echo In-game hotkey: press Ctrl+Alt+A on the campaign map or in a settlement menu to fill all owned garrisons.
echo   Grant-TbgTrainer.cmd -AllSkills 500 -UnlockAllPerks -MaxSkillLevel 500 -ViaInbox
echo   Grant-TbgTrainer.cmd -FoodConsumptionMultiplier 0 -PartySizeBonus 200 -InventoryCapacityBonus 5000 -ViaInbox
echo   Grant-TbgTrainer.cmd -Attributes Vigor=20,Endurance=20 -ViaInbox
echo   Grant-TbgTrainer.cmd -PregnancyChance 50 -BirthCount 8 -ViaInbox   (high pregnancy odds; octuplets every birth)
echo   Grant-TbgTrainer.cmd -BirthCount 3 -BirthNow -ViaInbox   (deliver the current pregnancy immediately as triplets)
echo   Grant-TbgTrainer.cmd -BirthCount 8 -AutoBirth -ViaInbox   (one-shot: at next daily tick deliver octuplets once, then disarm)
echo   Grant-TbgTrainer.cmd -MakePregnant   (make main hero or spouse pregnant now)
echo   Grant-TbgTrainer.cmd -AttributePoints 5 -FocusPoints 5 -SkillLevels Crafting=200 -IncludeCompanions -ViaInbox
echo   Grant-TbgTrainer.cmd -Status
echo   Grant-TbgTrainer.cmd -DisableTrainer -ViaInbox   (vanilla behavior)
echo   Grant-TbgTrainer.cmd -Gold 1000 -ShowConsole   (force visible RGL console; debug only)
echo   Add -DryRun to any line to print commands/config without sending.
echo.
echo Native backend path (default) works on the campaign map now; skills cap at 300 and no reload is needed.
echo It sends commands through the hidden TBG mod backend, opens no RGL console, and does not steal focus.
echo Add -ShowConsole to force the visible RGL console; it closes after every command. Add -RestoreFocus with it to return focus to your previous window.
echo The TBG Home app (TbgHome.cmd) is the external local profile/settings home for these actions.
echo -ViaInbox writes BlacksmithGuild_Trainer.json and sends ApplyTrainerLevers (needs mod reload with the trainer build).
echo In-game hotkey: press Ctrl+Alt+H on the campaign map to apply the current BlacksmithGuild_Trainer.json (main hero and companions).
echo Save impact: changes main hero, party, models, settlements, inventory, or gold. Use a disposable save unless accepted.
echo Run on the campaign map with town/inventory screens closed. The game stays open.
echo Set TBG_NO_PAUSE=1 to skip the pause.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgTrainer.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Trainer helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Trainer helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
