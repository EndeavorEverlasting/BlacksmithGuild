# TBG Trainer Levers

**Operator-controlled leverage over Bannerlord's native limits, without changing game files.**
TBG injects at native campaign entry points (console commands, campaign models, `HeroDeveloper`, and `Hero` APIs). When the mod is loaded, the operator chooses the posture: vanilla limits, raised caps, unlimited food, boosted party/inventory, or direct grants. Use a disposable save when testing trainer changes.

---

## What the vanilla game limits (checked in installed assemblies)

| Area | Native limit | TBG leverage |
|---|---|---|
| Console skill set | `campaign.set_skill_player` accepts levels `1..300` only | `Grant-TbgTrainer.cmd -AllSkills 250` / `-SkillLevels Trade=300,Crafting=300` now (no reload). For >300 use `-ViaInbox` + `-MaxSkillLevel` (up to 1000) after reload. |
| Skill XP | `campaign.add_skill_xp_to_hero` refuses named-skill XP once the skill is at `300` | Mod target sets skill directly via `HeroDeveloper.SetInitialSkillLevel`; native `set_skill_player` covers up to 300 immediately. |
| Skill development model | `DefaultCharacterDevelopmentModel`: `MaxAttribute=10`, `MaxFocusPerSkill=5`, learning ceiling around 330 at max attribute/focus; XP table tops out at 1024 | Custom development model raises `MaxAttribute`, `MaxFocusPerSkill`, `MaxSkillLevel` (learning limit), and `LearningRateMultiplier`. |
| Perks | Vanilla perks have `RequiredSkillValue` up to 300; console does not auto-select perks | `-UnlockAllPerks -ViaInbox` sets every non-trash perk on the main hero via `HeroDeveloper.AddPerk`. |
| Food | Settlements have finite food stocks; party consumption is fixed by native model | `campaign.set_food_of_settlement` refills a town/castle now; `FoodConsumptionMultiplier=0` reduces player main/clan party consumption to the game minimum (`-0.01/day`, effectively unlimited food). |
| Party size / inventory | Native party size and inventory limits depend on skills, perks, troops, mounts, and pack animals | `PartySizeBonus` adds extra main-party member cap; `InventoryCapacityBonus` adds extra main-party carrying capacity. |
| Gold / stats | Console has per-command caps and no direct attribute assignment | `Gold` grant (capped 100,000,000), `AddAttributePoints`, `AddFocusPoints`, and direct `AttributeTargets` up to `MaxAttribute` (default raised to the highest target). Add `-IncludeCompanions -ViaInbox` (or `includeCompanions: true`) to give the same points, attribute targets, skill targets and perks to every companion hero as well as the main hero. |
| Clan renown / tier | Native console only adds renown (`campaign.add_renown_to_clan`); it cannot set an exact renown value or jump tiers | `-RenownTarget <N>` sets the player clan's exact renown (0..10,000,000, up or down). `-ClanTier <T>` sets the clan to tier `T` (0..6) by setting renown to that tier's required renown. The game's own `ClanTierModel` recalculates the tier. Both levers are opt-in; skip them to play normal mechanics. |
| Pregnancy and births | Daily pregnancy chance is a small model value; `PregnancyModel` exposes only a twins probability, and `PregnancyCampaignBehavior.CheckOffspringToDeliver` hard-codes 1 or 2 children per birth; birth waits for the due date | `-PregnancyChance <multiplier>` scales the daily chance for every hero (0..1000, clamped to 1.0 = every day). `-BirthCount <N>` (1..16) sets the exact number of children for each birth (2 = twins, 3 = triplets, 4 = quadruplets, 8 = octuplets); 0 keeps vanilla 1-or-2. `-BirthNow` delivers the current pregnancy at once when applied, with the configured `-BirthCount` children, without waiting for the due date. `-AutoBirth` arms a one-shot daily birth: at the next daily tick it delivers one immediate litter with the configured `-BirthCount` children, conceives first only when the target is not pregnant and is within the game's pregnancy age limits with a living spouse, then disarms itself. `-MakePregnant` (native console) makes the main hero (or spouse) pregnant now. |

No installed game file is edited. Model wrappers live in the loaded BlacksmithGuild mod; console commands are native Bannerlord developer commands.

---

## Instant path: hidden TBG backend (game stays open, no reload)

Run on the **campaign map** with town/inventory screens closed. The helper starts from the TBG console wrapper/TBG Home and sends commands through the hidden mod-side backend (`RunNativeConsoleCommands`), so no RGL console overlay opens and focus is not stolen. The RGL console is an internal transport only and is never a user-facing receipt or pinned overlay; receipts stay on the TBG console and in-game feed. Add `-ShowConsole` to force the visible RGL console for one debug transaction; it closes after every command including errors. Add `-RestoreFocus` with `-ShowConsole` to return focus to your previous window. It refuses when status reports a non-map surface. `TbgHome.cmd` provides the external local profile/settings home and calls this same path.

```powershell
# All 18 skills to 250 immediately (native cap is 300)
.\Grant-TbgTrainer.cmd -AllSkills 250

# Specific skills to 300
.\Grant-TbgTrainer.cmd -SkillLevels Trade=300,Crafting=300

# Gold and unspent progression pools
.\Grant-TbgTrainer.cmd -Gold 1000000 -AttributePoints 100 -FocusPoints 100

# Refill food stocks in player towns/castles (settlement StringIds)
.\Grant-TbgTrainer.cmd -SettlementFood town_A1=5000,town_B1=3000

# Quality-of-life native trainer commands
.\Grant-TbgTrainer.cmd -HealParty -CraftingMaterials -UnlockCraftingPieces

# Make the main hero (or spouse) pregnant now (native cheat; needs a spouse)
.\Grant-TbgTrainer.cmd -MakePregnant

# Influence and renown
.\Grant-TbgTrainer.cmd -Influence 1000 -Renown 1000

# Jump the player clan to a tier, or set exact renown (instant, hidden backend)
.\Grant-TbgTrainer.cmd -ClanTier 6
.\Grant-TbgTrainer.cmd -RenownTarget 2400

# Persist the clan tier lever in the trainer config (off again with -DisableTrainer -ViaInbox)
.\Grant-TbgTrainer.cmd -ClanTier 4 -ViaInbox

# Add a specific troop or item (native console syntax after the command name)
.\Grant-TbgTrainer.cmd -AddTroops "aserai_faris | 1" -AddItem "noble_horse_southern | null | 1"

# Print without sending
.\Grant-TbgTrainer.cmd -AllSkills 250 -DryRun
```

Native path command mapping:

- `-Gold` → `campaign.add_gold_to_hero <N>`
- `-AttributePoints` → `campaign.add_attribute_points_to_hero <N>`
- `-FocusPoints` → `campaign.add_focus_points_to_hero <N>`
- `-AllSkills` / `-SkillLevels` → `campaign.set_skill_player <Skill> | <Level>` (levels ≤ 300)
- `-SettlementFood` → `campaign.set_food_of_settlement <SettlementId> | <Value>`
- `-HealParty` → `campaign.heal_player_party`
- `-MakePregnant` → `campaign.make_pregnant`
- `-CraftingMaterials` → `campaign.add_crafting_materials`
- `-UnlockCraftingPieces` → `campaign.unlock_all_crafting_pieces`
- `-Influence` → `campaign.add_influence <N>`
- `-Renown` → `campaign.add_renown_to_clan <N>`
- `-RenownTarget` → `tbg.set_clan_renown <N>` (hidden TBG backend command; sets exact player-clan renown and recalculates tier; use `-ClanTier` or `-RenownTarget`, not both; hidden backend only, not `-ShowConsole`)
- `-ClanTier` → `tbg.set_clan_tier <T>` (hidden TBG backend command; sets player-clan renown to `GetRequiredRenownForTier(T)` so the tier becomes `T`, 0..6)
- `-AddTroops` → `campaign.add_troops <TroopId> | <Count>` (Soldier/Gangster occupation; optional third party name)
- `-AddPrisoners` → `campaign.add_prisoner <TroopId> | <Count>` (bandit occupation; recruit in the Party screen; `add_troops` rejects Bandit)
- `-AddItem` → `campaign.add_item_to_player_party <ItemId> | <ModifierId> | <Amount>`

For friendly troop names and aliases, use `Spawn-TbgTroops.cmd` (for example `Spawn-TbgTroops.cmd -Troops "looters | 20"`, `"britannian archers | 10"`, `"khuzait best troops | 10"`, or `-List`). It resolves names against installed game XML and reuses this trainer transport. In the native console you can also type `tbg.spawn_troops khans guard 500` directly after the mod build with that command is loaded. See [conventions/troop-spawn.md](conventions/troop-spawn.md).

For settlement defense and cavalry replenishment, use `Grant-TbgTrainer.cmd -AutoGarrison`, `-ReplenishCavalry`, or `-ReplenishAll`, or type `tbg.auto_garrison`, `tbg.replenish_cavalry`, or `tbg.replenish_all` in the native console (optional troop, default `khans guard` = `khuzait_khans_guard`). Operators can also press **Ctrl+Alt+A** on the campaign map or in a settlement menu to fill all owned garrisons with Khan's Guard. `tbg.auto_garrison` fills each owned town/castle garrison to its full size limit (default Khan's Guard); `tbg.replenish_cavalry` fills only the remaining main-party capacity. Automatic post-reload and conquest fills are enabled on safe idle; the daily-tick hook stays off by default. See [conventions/settlement-defense.md](conventions/settlement-defense.md).

Skill aliases are accepted (`Smithing` maps to `Crafting`, `Two-Handed` to `TwoHanded`, and so on). Settlement names with spaces also work through the console parser, but StringIds are safer for scripts.

---

## Mod path: config + model levers (`-ViaInbox`, reload required)

`-ViaInbox` writes `<Bannerlord install>\BlacksmithGuild_Trainer.json` and sends TBG inbox command `ApplyTrainerLevers`. The trainer model wrappers are installed automatically whenever the config is `enabled: true` while the campaign is loaded.

```powershell
# Raise learning limit to 500, unlock every perk, and set all skills to 500
.\Grant-TbgTrainer.cmd -AllSkills 500 -MaxSkillLevel 500 -UnlockAllPerks -ViaInbox

# Faster learning and raised attribute/focus caps
.\Grant-TbgTrainer.cmd -MaxAttribute 30 -MaxFocusPerSkill 10 -LearningRateMultiplier 5 -ViaInbox

# Direct attribute targets (also raises maxAttribute as needed)
.\Grant-TbgTrainer.cmd -Attributes Vigor=20,Endurance=20 -ViaInbox

# Unlimited food (game minimum consumption), larger party, and more inventory
.\Grant-TbgTrainer.cmd -FoodConsumptionMultiplier 0 -PartySizeBonus 200 -InventoryCapacityBonus 5000 -ViaInbox

# Combined grant
.\Grant-TbgTrainer.cmd -Gold 1000000 -AttributePoints 100 -FocusPoints 100 -SkillLevels Trade=400,Crafting=400 -UnlockAllPerks -MaxSkillLevel 400 -ViaInbox

# Apply points, attribute/skill targets and perks to the main hero and every companion
.\Grant-TbgTrainer.cmd -AttributePoints 5 -FocusPoints 5 -SkillLevels Crafting=200 -Attributes Endurance=10 -IncludeCompanions -ViaInbox

# Very high pregnancy chance and octuplets every birth (2 = twins, 3 = triplets, 4 = quadruplets, 8 = octuplets, max 16)
.\Grant-TbgTrainer.cmd -PregnancyChance 50 -BirthCount 8 -ViaInbox

# Deliver the current pregnancy immediately as triplets (no due-date wait)
.\Grant-TbgTrainer.cmd -BirthCount 3 -BirthNow -ViaInbox

# One-shot armed birth: at the next daily tick deliver octuplets once, then disarm
.\Grant-TbgTrainer.cmd -BirthCount 8 -AutoBirth -ViaInbox

# Disarm AutoBirth before it fires (any -ViaInbox call without -AutoBirth disarms it)
.\Grant-TbgTrainer.cmd -PregnancyChance 1 -BirthCount 0 -ViaInbox

# Inspect current trainer state (read-only)
.\Grant-TbgTrainer.cmd -Status

# Disable trainer levers and return wrappers to vanilla behavior
.\Grant-TbgTrainer.cmd -DisableTrainer -ViaInbox

# Print config without writing or sending
.\Grant-TbgTrainer.cmd -AllSkills 500 -MaxSkillLevel 500 -ViaInbox -DryRun
```

Config fields (`BlacksmithGuild_Trainer.json`):

```json
{
  "enabled": true,
  "maxAttribute": 20,
  "maxFocusPerSkill": 5,
  "maxSkillLevel": 500,
  "learningRateMultiplier": 1.0,
  "foodConsumptionMultiplier": 1.0,
  "pregnancyChanceMultiplier": 1.0,
  "multipleBirthCount": 0,
  "deliverBirthNow": false,
  "autoBirth": false,
  "partySizeBonus": 0,
  "inventoryCapacityBonus": 0,
  "gold": 0,
  "addAttributePoints": 0,
  "addFocusPoints": 0,
  "renownTarget": -1,
  "clanTier": -1,
  "unlockAllPerks": false,
  "includeCompanions": false,
  "attributeTargets": { "Vigor": 20, "Endurance": 20 },
  "skillTargets": { "Trade": 500, "Crafting": 500 }
}
```

**In-game hotkey:** put `BlacksmithGuild_Trainer.json` in the Bannerlord folder, load the campaign map, and press **Ctrl+Alt+H**. The game runs `ApplyTrainerLevers` itself with no external command. Add `"includeCompanions": true` to include every companion. Model levers (caps, learning rate, food, party/inventory) also load on campaign start when the config is `enabled: true`.

Rules:

- `maxSkillLevel`: `1..1000`; when above the vanilla learning ceiling, `CalculateLearningLimit` is extended so XP keeps flowing. Skill targets above the current value also raise it automatically.
- `learningRateMultiplier`: `0..1000` (1.0 = vanilla; 0 stops XP gain).
- `foodConsumptionMultiplier`: `0..1000`; applies to the main party and player-clan leader parties; `0` pins daily consumption to the game minimum (`-0.01/day`), not a divide-by-zero.
- `pregnancyChanceMultiplier` (`0..1000`, 1.0 = vanilla; 0 stops pregnancy): scales `PregnancyModel.GetDailyChanceOfPregnancyForHero` for every hero and is clamped to 1.0 (every nearby day succeeds). It applies to all heroes, not only the player clan.
- `multipleBirthCount` (`0..16`, 0 = vanilla 1-or-2): when 1 or higher, every birth delivers exactly that many children; the vanilla 3% twins roll is replaced. The mod-side Harmony prefix on `PregnancyCampaignBehavior.CheckOffspringToDeliver` creates all children with `HeroCreator.DeliverOffSpring` and raises the native `OnGivenBirth` event once with the full list, so childbirth log entries, notifications, and encyclopedia entries work for each child. The vanilla stillbirth and maternal mortality rolls still apply per birth (stillbirth rolls per child).
- `deliverBirthNow` (one-shot, default false): `-BirthNow` delivers the current pregnancy at once during `ApplyTrainerLevers`, without waiting for the due date. Target order: the main hero if female and pregnant, then the main hero's spouse if pregnant, then another pregnant living female hero in the player clan. Uses `multipleBirthCount` children when set, otherwise 1. It fails and reports when no pregnant target is found. Like gold grants, the script resets it to false on the next `-ViaInbox` call unless `-BirthNow` is passed again.
- `autoBirth` (default false): `-AutoBirth` arms a one-shot birth, not a daily loop. It does not deliver during `ApplyTrainerLevers`. At the next daily tick, `BlacksmithGuildCampaignBehavior.OnDailyTick` runs one step: if the target is already pregnant, it delivers the configured `-BirthCount` children at once; if she is not pregnant, it first checks the game's pregnancy age limits (`PregnancyModel.IsHeroAgeSuitableForPregnancy`, vanilla 18..45) and requires a living spouse, makes her pregnant, then delivers the configured litter in the same tick. On success it disarms itself in memory and rewrites `autoBirth: false` in `BlacksmithGuild_Trainer.json`. If the target is outside the age limits or has no living spouse, it stays armed and waits. Target is the main hero if female, otherwise the main hero's spouse. Vanilla stillbirth and maternal mortality rolls apply. The script writes `autoBirth: false` on any `-ViaInbox` call that does not pass `-AutoBirth`, and `-DisableTrainer -ViaInbox` clears it too. Use a disposable save: large litters add many heroes.
- `partySizeBonus` (`0..100000`) and `inventoryCapacityBonus` (`0..10000000`) apply to the main party only.
- `unlockAllPerks`: sets every non-trash perk on the main hero. Vanilla `AfterLoad` clears perks whose required skill is above the hero's skill, so combine it with skill targets of at least 300 if you want them to persist through save/load.
- `includeCompanions`: when true, additive points, attribute targets, skill targets and `unlockAllPerks` also apply to every companion hero (living, non-prisoner party or clan heroes). Gold still goes to the main hero only. `-IncludeCompanions` requires `-ViaInbox`.
- `attributeTargets` / `skillTargets`: direct targets; unknown names fail the command and report in `BlacksmithGuild_Phase1.log` / `BlacksmithGuild_Status.json` under test `ApplyTrainerLevers`.
- Additive grants (`gold`, `addAttributePoints`, `addFocusPoints`) are reset to 0 unless passed in the current `-ViaInbox` call, so saving model config does not accidentally re-grant gold.
- `renownTarget` (`0..10000000`) and `clanTier` (`0..20`, validated against the game's `MinClanTier`/`MaxClanTier`) set the player clan's renown or tier when `ApplyTrainerLevers` runs; `-1` (default) leaves the lever off. `-ClanTier` takes priority if both are set in the config. Use one, not both, on the command line.
- `-DisableTrainer -ViaInbox` sets `enabled:false`, clears targets/grants (including `renownTarget`, `clanTier`, `pregnancyChanceMultiplier`, `multipleBirthCount`, `deliverBirthNow`, and `autoBirth`), and trainer wrappers return vanilla behavior on the next tick/command.
- Model changes require a mod reload with the build that contains `ApplyTrainerLevers`; until then, use the native console path above. Reload only when the operator's restart gate allows it.

---

## Food across provinces and the economy

- **Settlement food (instant):** `Grant-TbgTrainer.cmd -SettlementFood <SettlementId>=<Value>` uses native `campaign.set_food_of_settlement`; run it for each town/castle you want supplied. Vanilla daily consumption still applies, so rerun when stocks drop.
- **Party food (mod):** `-FoodConsumptionMultiplier 0 -ViaInbox` stops meaningful party food use and combines with `-PartySizeBonus` / `-InventoryCapacityBonus` to carry more food and troops across provinces.
- **Existing read-only trade and economy machinery (no trainer required):**

| Surface | Command / wrapper | What it gives you |
|---|---|---|
| Market intel | `Run-MarketIntel.cmd` / `MarketSnapshotNow` (`Ctrl+Alt+M`) | Nearest towns, spreads, and buy/sell action plan in `BlacksmithGuild_MarketIntel.json` |
| Food advisory | `Run-FoodAdvisory.cmd` / `AnalyzeFood` | Food runway, diversity, forecast, procurement candidates, and read-only market stock in `BlacksmithGuild_FoodAdvisory.json`; does **not** auto-buy food |
| Horse/capacity intel | `Run-HorseMarketIntel.cmd` / `AnalyzeHorseMarket` | Pack/war mount buy/hold/sell advice and capacity buffer |
| Guild/forge loop | `Run-GuildLoopAdvisory.cmd` / `RunGuildLoopNow` (`Ctrl+Alt+G`) | Unified market + forge + crew advisory |
| Bounded automation | `Run-AutonomousGuildLoop.cmd` / `RunAutonomousGuildLoopNow` | One bounded cycle; save-impacting; disposable save unless accepted |
| Travel and route safety | `Run-AutoTravelChoices.cmd` / `ShowAutoTravelChoices`; `AnalyzeMapTradeRouteSafety`; `RunAutonomousVisibleTradeRouteNow` | Ranked travel choices, route safety analysis, visible movement automation |
| Native trade probes | `ProbeVanillaTradeExecutionNow`, `ProbeFoodBuyNow`, `ProbePackAnimalBuyNow` | Guarded probes for vanilla trade actions; use disposable saves |
| Smithing money path | `RankForgeCandidates` (`Ctrl+Alt+R`), `RunSmithingAdvisoryNow`, `RunSmithingRestPlanNow` | Forge recommendations, crew plan, rest plan; manual craft/sale remains the native path |

Where to trade: press **Ctrl+Alt+M** or run `Run-MarketIntel.cmd`, inspect the action plan in `BlacksmithGuild_MarketIntel.json`, then enter the recommended town and trade manually. If native trading or food buying fails abysmally, the operator can fall back to `Grant-TbgTrainer.cmd -Gold <N>` and `-SettlementFood ...` now, or raise skills/food/party levers through `-ViaInbox`. Trainer grants are intentionally operator-chosen; they do not replace the market/advisory proof paths and are not sprint certification evidence.
