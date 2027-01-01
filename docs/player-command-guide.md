# Player Command Guide

**What do I press? What command do I run? What JSON should I look at?**

**Launch paths and full doc index:** [launch-and-doc-index.md](launch-and-doc-index.md)

Evidence export (no screenshots needed):

```powershell
cd C:\Users\Cheex\Desktop\dev\Mods\Bannerlord\BlacksmithGuild
.\ExportTbgEvidence.cmd
```

Then paste `docs/evidence/latest/README.md` to any AI agent.

---

## Play now (skip cert ceremony)

**Load the latest mod DLL without typing a command:** double-click the desktop shortcut **TBG Load Latest DLL**. It runs the normal reload path (save, close, build, install, relaunch) and closes its own window when done. To recreate the shortcut, run `scripts\tbg\New-TbgLoadLatestShortcut.ps1`.

**Fastest path to gameplay on an existing save:**

```powershell
.\ForgeStop.cmd
.\ForgeContinue.cmd
```

Wait for **campaign map** (not character creation). Press **F7** — confirm `campaignReady: true`.

**Play loop (no cert CMD files):**

1. **Ctrl+Alt+M** on map → trade action plan (read-only)
2. Enter town → Trade manually
3. **Ctrl+Alt+R** or **Ctrl+Alt+G** → forge/guild advisory (read-only)
4. Enter smithy → craft manually

**Skip unless you explicitly want them:** `RunCharacterBuildVisibleCert.cmd`, `RunStageCCharcoalCert.cmd`, `RunStageBSmithingCert.cmd`, catalog/matrix scripts, Sprint 001/002 harness checks in Status.json.

See [checkpoints/play-now-cert-triage.md](checkpoints/play-now-cert-triage.md).

---

## Inbox commands require campaign map

`.\forge.ps1 -Command <Name> -Wait` only works when:

- Mod is loaded and **campaign map is ready** (`campaignReady: true` in F7 / `BlacksmithGuild_Status.json`)
- `session.canPollFileInbox: true`

Commands **do not run** during character creation, main menu, or loading. A stale `BlacksmithGuild_CommandAck.json` used to cause false PASS; `Send-ForgeCommand` now clears the ack file and requires matching `command` name.

If `-Wait` times out, you are not on the map yet — use **hotkeys** (Ctrl+Alt+M/R/G) instead, or finish `ForgeContinue.cmd` first.

**Settlement interior (006A):** tavern commands poll when `session.canPollFileInbox: true` on the **campaign map or inside a town**. Check F7 / `BlacksmithGuild_Status.json` for `settlementReady`, `tavernReady`, `locationId`.

---

## Quick reference

| Goal | In-game input | PowerShell command | Output JSON | What it proves |
|------|---------------|-------------------|-------------|----------------|
| Status | **F7** | `.\forge.ps1 -Command ShowForgeStatus -Wait` | `BlacksmithGuild_Status.json` | Mod loaded, map phase, cert state, last command |
| Command list | **F8** (`ListScenarios`) | — (F8 writes surface) | `BlacksmithGuild_CommandSurface.json` | All hotkeys + inbox commands + Stage D exposed |
| Hero progression (instant) | wrapper / TBG console (`TbgHome.cmd`) on campaign map, settlement menu, or Character screen | `.\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -SkillLevels Steward=25,Trade=300` / `-AllSkills 250` | TBG console receipt log; check Character screen | Adds chosen unspent attribute/focus points and sets chosen skill levels now via hidden TBG backend (skills ≤ 300); RGL console is internal transport only, hidden by default and only forced by explicit `-ShowConsole`; waits for 3 s operator idle; no reload needed |
| Party points (native console) | Bannerlord developer console: `tbg.grant_party_points` (default +30 attribute/+30 focus) or `tbg.grant_party_points 10 20` | — | `BlacksmithGuild_PartyPointGrant.json` | Deterministic, no-agent grant for the main hero and every companion or player-clan hero, including companions away on missions; validates before writing and verifies after totals; no reload per use once the build is loaded |
| Troops (native console) | Bannerlord developer console: `tbg.spawn_troops <troop> <count>` (for example `tbg.spawn_troops khans guard 500`) | — | `BlacksmithGuild_TroopSpawn.json` | Deterministic spawn into the party roster (Soldier/Gangster) or prisoner roster (bandit); accepts exact ids, display names, and friendly aliases; `Spawn-TbgTroops.cmd` prefers it and falls back to legacy commands on older mod builds |
| Weapon sell comparison (read-only) | Bannerlord developer console: `tbg.weapon_sell [item]` or `.\Smithing.cmd weapon-sell [item]` | `.\Smithing.cmd weapon-sell [item]` | `BlacksmithGuild_WeaponSellComparison.json` | Compares one crafted weapon native Worth and native town sale quote across every town, with ratio, town gold, affordability, distance and hostile state; selects the highest-Worth crafted weapon in inventory when no item is given |
| High-value weapon specifications (read-only) | Bannerlord developer console: `tbg.high_value_specs [maxEvaluations] [topCount]` or `.\Smithing.cmd specs [maxEvaluations] [topCount]` | `.\Smithing.cmd specs [maxEvaluations] [topCount]` | `BlacksmithGuild_HighValueSpecifications.json`; `.tbg/workflows/blacksmithing-high-value-specifications.catalog.json` | Samples every weapon template, piece combination and Size slider with native preview items, ranks by native Worth, reconciles settlement quotes/material cost/difficulty, and codifies the most expensive specifications for reuse in order and ladder design search |
| Defense (native console) | Bannerlord developer console: `tbg.auto_garrison`, `tbg.replenish_cavalry`, or `tbg.replenish_all` (optional troop, default `khans guard`) | — (`Grant-TbgTrainer.cmd -AutoGarrison` / `-ReplenishCavalry` / `-ReplenishAll`) | `BlacksmithGuild_SettlementDefense.json` | Fill every owned town/castle garrison to its full size limit and fill remaining main-party capacity with cavalry on demand; automatic post-reload and conquest fills run on safe idle |
| War response (native console) | Bannerlord developer console: `tbg.war_response on / off / toggle / status` | — | `BlacksmithGuild_WarResponse.json` | Autonomous only in auto mode while Bannerlord is unfocused (operator absent): detects owned towns/castles under siege and owned villages being raided, moves the main party there, and takes the native defender option (`join_siege_event`) or the encounter attack option against the raiders. While the operator is in Bannerlord, the main party stays under operator travel control |
| Party and caravan rescue (native console) | Bannerlord developer console: `tbg.party_rescue on / off / toggle / status`; high-risk attack prompt answers: **Y** send rescue, **N** decline | — | `BlacksmithGuild_PartyRescue.json` | Detects player-owned parties and caravans under attack, sends an idle clan party or army to the fight, reports 90% confidence intervals for severity and helper win chance, and leaves the main party on its workflow; when loss risk is at least 60%, shows a center-screen `A Cry for Help` trait-choice-style prompt with trait-change sound and Y/N hotkeys instead of a right-side alert |
| Granular activity log (native console) | Bannerlord developer console: `tbg.activity_log [tail [count] | status | help]` | — | `BlacksmithGuild_ActivityTrace.jsonl`, `BlacksmithGuild_ActivityTrace.json` | Records every detailed trade, route, forge and rest step: goods, quantity, unit/average price, profitability margin, next town/village, hero, target, stamina, elapsed rest and stop reason; only rare outcomes show right-side notices (max 6 TBG icons, duplicates suppressed for 10 s, neutral `armycreation` style and `army_created` sound, never newborn/child_born) |
| Clear right-side notifications | **Ctrl+Alt+U** (clears all) or Bannerlord developer console: `tbg.notifications clear` (all) / `tbg.notifications clear tbg` (mod only) / `tbg.notifications status` | — | `BlacksmithGuild_Phase1.log` (`[TBG NOTIFY] cleared ...`) | Removes the right-side map notification pile in one action through the native `MapNotificationVM.RemoveAllNotifications`; no clicking each X |
| Lifecycle mode (native console / wrapper) | Bannerlord developer console: `tbg.lifecycle_mode auto / tandem / toggle / status`; wrapper `.\Smithing.cmd mode auto / tandem / toggle / status` | `.\Smithing.cmd mode ...` | `BlacksmithGuild_LifecycleMode.json` | Natural map travel is the default and **tandem is the default mode**: the operator travels the world and the mod auto-iterates at visited settlements without moving the main party. **auto** may request auto-travel only through the center prompt and only when the auto-travel setting is on and the operator answers yes; otherwise it waits for natural travel. No teleport |
| Auto-travel setting (native console / wrapper) | Bannerlord developer console: `tbg.auto_travel on / off / toggle / status`; wrapper `.\Smithing.cmd auto-travel on / off / toggle / status` | `.\Smithing.cmd auto-travel ...` | `BlacksmithGuild_AutoTravel.json` | **On by default.** Natural map traversal is the default; auto-travel starts only when this setting is on and the operator answers YES in the center trait-style prompt (`Auto-Travel?`, trait-change sound, **Y** = auto-travel now, **N** = traverse naturally). Off, decline or timeout leaves the party in place for natural travel; no teleport |
| Execution protection (native console) | Bannerlord developer console: `tbg.protect_clan on / off / toggle / status` | — | `BlacksmithGuild_ClanProtection.json` | Blocks native execution actions against the player clan, companions, spouse, children, and player-owned party/caravan leaders |
| Dynasty family spawn (native console) | Bannerlord developer console: `tbg.spawn_dynasty_family 8 spc_wanderer_empire_10 20` | `.\forge.ps1 -Command SpawnDynastyFamily -Wait` | `BlacksmithGuild_DynastyFamilySpawn.json` | Spawns multiple leveled clan/family heroes with main-hero armor, attributes, skill levels, focus and perks |
| Settlement build queue (native console) | Bannerlord developer console: `tbg.build_queue on / off / toggle / status / run / all` | — | `BlacksmithGuild_SettlementBuildQueue.json` | On each visit to an owned town or castle: fills an empty build queue with the best available projects and sets the daily default (Train Militia unless the garrison is full, then Festival and Games, Irrigation or Housing) |
| Battle orders (native console) | Bannerlord developer console: `tbg.battle_orders on / off / toggle / status` | — | `BlacksmithGuild_BattleOrders.json` | Autonomous battle orders: before Ready, sets Cavalry to Skein (F2, F6), Ranged and horse archers to Loose, Infantry to Shield Wall, then auto-presses Ready when deployment configuration is complete; selects all and gives Charge (F1, F1); on first enemy contact or after 3 kills switches to Circle and gives Charge again; gives Charge again when reinforcements arrive; in a siege assault holds fire on the approach, then gives Fire at Will and Charge when the force is 1/3 to 1/2 inside the walls |
| Defense (in-game hotkey) | **Ctrl+Alt+A** on the campaign map or in a settlement menu | — | `BlacksmithGuild_SettlementDefense.json` | Runs `AutoGarrisonOwnedFiefs`: fills every owned town and castle garrison to full size with Khan's Guard, same as `tbg.auto_garrison` |
| Battle (in-game hotkey) | **Ctrl+Alt+E** in the siege or encounter menu; also on the deployment screen | — | `BlacksmithGuild_Status.json` | Runs `StartBattleHotkey`: starts the enabled siege assault or encounter attack, and presses Ready on the deployment screen |
| Hero progression (in-game hotkey) | **Ctrl+Alt+P** on the campaign map | — | `BlacksmithGuild_PointsGrant.json` | Runs `GrantProgressionPoints` in-game; add `"includeCompanions": true` to grant points and skill levels to the main hero and every companion |
| Become a kingdom (native console) | Bannerlord developer console (Alt + `): `tbg.found_kingdom` or `tbg.operate_as_kingdom` | `.\forge.ps1 -Command OperateAsKingdom -Wait` (open map) | `BlacksmithGuild_PlayerKingdom.json` | Founds a kingdom for the player clan through the vanilla kingdom creation path on any campaign save where the clan has none; `tbg.operate_as_kingdom` also opens the Kingdom screen; no wrapper, hotkey, or agent needed; optional name override in `BlacksmithGuild_Kingdom.json` (`"kingdomName": "..."`) |
| Become a kingdom (in-game hotkey) | **Ctrl+Alt+N** on the open campaign map (no menu) | `.\forge.ps1 -Command FoundPlayerKingdom -Wait` (open map) | `BlacksmithGuild_PlayerKingdom.json` | Runs `OperateAsKingdom`: founds a kingdom for the player clan through the vanilla kingdom creation path if it has none, then opens the Kingdom screen; optional name override in `BlacksmithGuild_Kingdom.json` (`"kingdomName": "..."`) |
| Hero progression (TBG inbox) | — | `.\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -SkillLevels Steward=25,Trade=300 -ViaInbox` | `BlacksmithGuild_PointsGrant.json` | Grants chosen points and sets skill levels (1..1000) through `GrantProgressionPoints` after mod reload |
| Trainer levers (instant) | wrapper / TBG console (`TbgHome.cmd`) on campaign map | `.\Grant-TbgTrainer.cmd -AllSkills 250` / `-Gold 1000000` / `-SettlementFood town_A1=5000` | TBG console receipt log / status | Hidden TBG backend grants now with no RGL popup; explicit `-ShowConsole` forces RGL and closes it after send; skills ≤ 300, food stocks, gold, heal, crafting, influence, renown; no reload |
| Trainer levers (mod/inbox) | — | `.\Grant-TbgTrainer.cmd -AllSkills 500 -MaxSkillLevel 500 -UnlockAllPerks -FoodConsumptionMultiplier 0 -PartySizeBonus 200 -InventoryCapacityBonus 5000 -ViaInbox` | `BlacksmithGuild_Trainer.json` / `BlacksmithGuild_Status.json` | Custom campaign models: skill/attribute/focus caps, learning rate, food, party/inventory, attribute/skill targets, all perks; requires reload |
| Trainer status / disable | — | `.\Grant-TbgTrainer.cmd -Status` / `.\Grant-TbgTrainer.cmd -DisableTrainer -ViaInbox` | `BlacksmithGuild_Status.json` | Read trainer state / disable trainer levers (vanilla behavior) |
| Trade advice / market intel | **Ctrl+Alt+M** | `.\Run-MarketIntel.cmd` or `.\forge.ps1 -Command MarketSnapshotNow -Wait` | `BlacksmithGuild_MarketIntel.json` | Nearest 5-8 towns, where to sell carried goods, buy-here/sell-there action plan |
| Horse market intel | — | `.\forge.ps1 -Command AnalyzeHorseMarket -Wait` | `BlacksmithGuild_HorseMarketIntel.json` | Read-only capacity buffer + pack/war mount buy/hold/sell advice |
| Horse market replay | — | `.\forge.ps1 -Command ShowHorseMarketIntel -Wait` | Same (cached) | Re-displays last scan on **campaign map** without re-scan |
| Forge rank | **Ctrl+Alt+R** | `.\forge.ps1 -Command RankForgeCandidates -Wait` | `BlacksmithGuild_ForgeRecommendations.json` | Real/stub source honesty, top craft, material gaps |
| Smithing crew | — | `.\forge.ps1 -Command RunSmithingAdvisoryNow -Wait` | `BlacksmithGuild_SmithingAdvisory.json` | Crew roles, reserves, refine/craft prep |
| Guild loop | **Ctrl+Alt+G** | `.\forge.ps1 -Command RunGuildLoopNow -Wait` | `BlacksmithGuild_GuildLoopReport.json` | Unified market + forge + crew + action plan |
| Abort automation | **Ctrl+Alt+B** | `.\forge.ps1 -Command AbortAutonomousGuildLoopNow -Wait` | `BlacksmithGuild_AutonomousGuildLoop.json` | Stops guild loop / cohesion / map trade / auto-travel |
| Stage C refine | — | `.\RunStageCCharcoalCert.cmd` | `BlacksmithGuild_SmithingSafeAction.json` | One headless hardwood→charcoal mutation (Tier 3) |
| Stage D rest plan | — (inbox only) | `.\forge.ps1 -Command RunSmithingRestPlanNow -Wait` | `BlacksmithGuild_SmithingRestPlan.json` | Read-only rest recommendation (no time mutation) |
| Character doctrine | — | `.\forge.ps1 -Command ShowCharacterDoctrine -Wait` | `BlacksmithGuild_CharacterDoctrine.json` | VanillaLegit + Aserai Trade-Smith doctrine |
| Choice catalog (008C) | — | `.\scripts\run-character-build-catalog.ps1` | `BlacksmithGuild_CharacterChoiceCatalog.json` | Live menu options + parsed rewards |
| Variant matrix (008C) | — | `.\RunCharacterBuildVariantMatrix.cmd -NoPause` | `character_runs/BlacksmithGuild_CharacterBuildRun_*.json` | Sequential VanillaLegit variant runs |
| Best build (008C) | — | `.\forge.ps1 -Command SelectCharacterBuildBestNow -Wait` | `BlacksmithGuild_CharacterBuildBest.json` | Winner among clean VanillaLegit runs |
| **Visible personal cert (008C-Fix)** | — | `.\RunCharacterBuildVisibleCert.cmd` | `BlacksmithGuild_CharacterVisibleReplay.json` | **Required gate for TBGPersonalAserai001** |
| Legitimacy assert (read-only) | — | `.\scripts\assert-character-legitimacy.ps1 -PersonalCert` | stdout JSON | Provenance + Phase1 session checks |
| Blacksmith automation | — | `.\forge.ps1 -Command RunBlacksmithAutomationNow -Wait` | `BlacksmithGuild_BlacksmithAutomation.json` | One bounded safe action (charcoal refine or clean block) |
| Blacksmithing (single entry point) | **Ctrl+Alt+J** start · **Ctrl+Alt+K** abort · native console `tbg.blacksmithing_loop on / off / toggle / status` | `.\Smithing.cmd start` / `abort` / `status` / `plan` / `run` / `measure` | `BlacksmithGuild_BlacksmithingLoop.json`, `BlacksmithGuild_BlacksmithingPlan.json` | Enforced entry point for all blacksmithing and stamina work: spend all usable stamina, stop waiting at 100% stamina or mission return, smelt the most expensive weapons first, travel to the next town and buy expensive weapons when out of smeltables; passes the interop gate (lifecycle `blacksmithing-stamina`) |
| Blacksmithing plan | — | `.\Smithing.cmd plan` | `BlacksmithGuild_BlacksmithingPlan.json` | Read-only plan for Smelt, Forge and Refine tabs across the whole party; stamina lock, targets, quest orders |
| Blacksmithing run | — | `.\Smithing.cmd run` | `BlacksmithGuild_BlacksmithingPlan.json` | Bounded multi-hero Smelt/Refine steps with per-step stamina and currency deltas; failed smelt targets are skipped, not blocking |
| Auto-travel choices | — | `.\forge.ps1 -Command ShowAutoTravelChoices -Wait` | Phase1 `[TBG TRAVEL]` lines | Read-only ranked town/village list (campaign map required) |
| Auto-travel move | — | `.\forge.ps1 -Command AutoTravelChoice1 -Wait` | Phase1 `[TBG TRAVEL] auto-travel started` | Tier 2 mutation — main party map movement + hostile pause monitor |
| Hideout hunt | — | see [`conventions/hideout-discovery.md`](conventions/hideout-discovery.md) | — | Reveal hideouts by moving the party near them (teleport arrival counts while paused, no Play needed); hotspots: west coast Drapand/Drapand Castle to Galend, Ostican ("Ostakam") coast, top-right map. Teleport target can be any party, town/castle/village, or terrain the native cursor accepts: `Teleport-Tbg.cmd -ProbeCursor` checks, `-Cursor` or Alt+Click moves; mountains/water are refused. Pin only new hideouts; never click operator-pinned markers |
| Tavern hero intel | — | `.\RunTavernHeroIntelCert.cmd` or `AnalyzeTavernHeroes` | `BlacksmithGuild_TavernHeroIntel.json` | Read-only wanderer scan + doctrine scoring (settlement/tavern) |
| Tavern hero recruit | — | `.\RunTavernHeroRecruitCert.cmd` (disposable) | `BlacksmithGuild_TavernHeroRecruitment.json` | Tier 2 visible vanilla hire — no direct injection |
| Export evidence | — | `.\ExportTbgEvidence.cmd` | `docs/evidence/latest/README.md` | Repo-local snapshot for agents |

### Trainer levers and economy fallback

Use `Grant-TbgTrainer.cmd -DryRun` to preview commands/config. Instant path (no reload): `-AllSkills 250`, `-SkillLevels Trade=300,Crafting=300`, `-Gold <N>`, `-AttributePoints <N>`, `-FocusPoints <N>`, `-SettlementFood <SettlementId>=<Value>`, `-HealParty`, `-CraftingMaterials`, `-UnlockCraftingPieces`, `-Influence <N>`, `-Renown <N>`, `-RenownTarget <N>` (exact player-clan renown), `-ClanTier <T>` (instant clan tier; opt-in, skip to play normal mechanics). Mod path (`-ViaInbox`, reload required): `-MaxSkillLevel <N>` (up to 1000), `-LearningRateMultiplier <N>`, `-FoodConsumptionMultiplier 0`, `-PartySizeBonus <N>`, `-InventoryCapacityBonus <N>`, `-MaxAttribute <N>`, `-MaxFocusPerSkill <N>`, `-Attributes Vigor=20,Endurance=20`, `-SkillLevels Trade=500`, `-UnlockAllPerks`, `-AutoBirth -BirthCount 8 -PregnancyTargetName Corein` (first daily tick delivers octuplets for the named hero, then disarms).

Where to trade: press **Ctrl+Alt+M** on the campaign map or run `Run-MarketIntel.cmd` to print a readable plan. It compares the nearest 5 towns (nearest 8 if needed), lists the best town to sell your carried goods, and shows what to buy at the nearest town and where to sell it. Read `BlacksmithGuild_MarketIntel.json` for full details, then enter the recommended town and trade manually. For food, run `Run-FoodAdvisory.cmd` (read-only; does not buy), then refill settlements with `-SettlementFood` or use trainer food levers if native trading fails. Full reference: [trainer-levers.md](trainer-levers.md).

---

## Starting a real Aserai Trade-Smith save

**Do not save `TBGPersonalAserai001` after catalog/matrix scripts** — those use AgentHeadless (invisible, 12 steps/tick). That path is agent-only.

### Certified personal baseline (recommended)

1. Close Bannerlord.
2. Run `.\RunCharacterBuildVisibleCert.cmd` (or `.\Forge.cmd` — also writes UserVisible config).
3. Watch culture/upbringing choices (visible traversal; ~750ms pause; lower-left `TBG:` notices).
4. Confirm Aserai selected in Phase1: `culture auto-selected: Aserai` and `visible traversal: on`.
5. Reach campaign map.
6. Press **F7**.
7. Confirm:
   - mode: VanillaLegit + Assistive
   - build: AseraiTradeSmith
   - culture: Aserai
   - postMapInjection: off
8. Run `.\scripts\assert-character-legitimacy.ps1 -PersonalCert` — must PASS.
9. Save as `TBGPersonalAserai001`.

### Quick launch (Forge.cmd)

1. Close Bannerlord.
2. Run `.\Forge.cmd`.
3. Watch culture/upbringing choices (visible traversal; ~750ms pause between steps).
4. Confirm Aserai selected in Phase1: `culture auto-selected: Aserai`.
5. Reach campaign map.
6. Press **F7**.
7. Confirm:
   - mode: VanillaLegit + Assistive
   - build: AseraiTradeSmith
   - culture: Aserai
   - postMapInjection: off
8. Save as `TBGPersonalAserai001`.

Inspect JSON:

- `BlacksmithGuild_CharacterBuildProvenance.json` — `visibleTraversalUsed`, `upbringingChoices`, verdict
- `BlacksmithGuild_CharacterVisibleReplay.json` — cert completion (`completed: true`)
- `BlacksmithGuild_CharacterDoctrine.json` — doctrine axes

---

## Blacksmith automation

Run:

```powershell
.\forge.ps1 -Command RunBlacksmithAutomationNow -Wait
```

Expected:

- Refines one charcoal if hardwood exists and charcoal is low.
- Blocks cleanly if hardwood is missing (`BuyMaterialsFirst`).
- Recommends manual craft if crafting mutation is not yet proven (`CraftManual`).
- Does **not** auto-buy, auto-rest, or loop unbounded.

Regression for Stage C alone: `.\RunStageCCharcoalCert.cmd`

---

## Tavern hero automation (006A)

**Tier 1 (read-only intel):**

```powershell
# Manual — game in town or tavern
.\RunTavernHeroIntelCert.cmd

# AutoLoop — launch Continue, travel, enter tavern, analyze
.\scripts\run-tavern-hero-intel-cert.ps1 -Mode AutoLoop -Launch
```

**Tier 2 (visible recruit — disposable save only):**

```powershell
.\RunTavernHeroRecruitCert.cmd
# or
.\scripts\run-tavern-hero-recruit-cert.ps1 -Mode AutoLoop -Launch
```

**Agent iteration toggle:**

```powershell
.\scripts\write-agent-iteration-config.ps1 -Mode Manual   # stop at gates
.\scripts\write-agent-iteration-config.ps1 -Mode AutoLoop # chain cert steps
.\forge.ps1 -Launch -IterationMode AutoLoop
```

**Inbox commands (settlement or map):**

| Command | Mutation? | JSON |
|---------|-----------|------|
| `AnalyzeTavernHeroes` | No | `BlacksmithGuild_TavernHeroIntel.json` |
| `ShowTavernHeroIntel` | No | Re-displays last intel |
| `ProbeTavernRecruitmentApi` | No | `BlacksmithGuild_TavernHeroRecruitmentProbe.json` |
| `NavigateToSettlementTavernNow` | No (visible traversal) | Phase1 `[TBG TAVERN]` |
| `RecruitTavernHeroVisibleNow` | **Yes** (risky gate) | `BlacksmithGuild_TavernHeroRecruitment.json` |

Doctrine setters: `SetTavernHeroDoctrineSmithingCrew`, `SetTavernHeroDoctrineScoutQuartermaster`, `SetTavernHeroDoctrineCombatEscort`.

Plan: [plans/006a-tavern-hero-visible-recruitment.plan.md](plans/006a-tavern-hero-visible-recruitment.plan.md)

---

## Fallback hotkeys (when F-keys swallowed)

| Input | Command |
|-------|---------|
| Ctrl+Alt+7 | ShowForgeStatus (F7) |
| Ctrl+Alt+8 | ListScenarios (F8) |
| Ctrl+Alt+9 | AdvanceOneDay (F9) |
| Ctrl+Alt+D | AdvanceOneDay (daily tick — **not** Stage D) |

**Stage D has no hotkey** in this build. Use inbox: `RunSmithingRestPlanNow`.

---

## Typical agent workflow

1. On campaign map, press **Ctrl+Alt+G** (guild loop) and **F8** (refresh command surface).
2. From PowerShell:

```powershell
.\forge.ps1 -Command RunSmithingRestPlanNow -Wait
.\ExportTbgEvidence.cmd
```

3. Paste to agent:

```text
docs/evidence/latest/README.md
docs/evidence/latest/BlacksmithGuild_GuildLoopReport.json
docs/evidence/latest/BlacksmithGuild_SmithingRestPlan.json
```

---

## JSON locations

Runtime files are written to the **Bannerlord install folder** (see `GameFolder` in csproj):

```text
C:\Program Files (x86)\Steam\steamapps\common\Mount & Blade II Bannerlord\
```

Committed copies live at:

```text
docs/evidence/latest/
```

Collect full cert bundle (stdout, for paste): `CollectCertLogs.cmd`

---

## Launch Control (Desktop / Start Menu)

After merge of PR #3, install shortcuts once:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/LaunchControl/Install-LaunchControl.ps1
```

Then use Desktop **Blacksmith Guild** shortcut (New/Continue menu) or `tools/LaunchControl/Launch-Control.cmd`.

Evidence: `BlacksmithGuild_LaunchControlLastRun.json`

---

## Strategic Cohesion Engine

Read-only analyze:

```powershell
.\forge.ps1 -Command AnalyzeCohesionOpportunities -Wait
```

Visible player movement (mutation — disposable save):

```powershell
.\forge.ps1 -Command RunVisibleCohesionMoveNow -Wait
.\forge.ps1 -Command ShowCohesionPlan -Wait
```

JSON: `BlacksmithGuild_CohesionOpportunities.json`, `BlacksmithGuild_CohesionMove.json`

---

## Autonomous Map Trade

```powershell
.\forge.ps1 -Command AnalyzeMapTradeRouteSafety -Wait
.\forge.ps1 -Command RunAutonomousVisibleTradeRouteNow -Wait
.\forge.ps1 -Command ShowMapTradeRouteStatus -Wait
```

Aliases: `AnalyzeTacticalConvergence` → cohesion analyze; `ShowTacticalConvergence` → cohesion plan.

JSON: `BlacksmithGuild_MapTradeRouteSafety.json`, `BlacksmithGuild_MapTradeCert.json`

---

## Autonomous Guild Loop (one bounded cycle)

Primary sprint entrypoint after map is ready:

```powershell
.\ForgeContinue.cmd
# F7: campaignReady true
.\forge.ps1 -Command RunAutonomousGuildLoopNow -Wait
.\ExportTbgEvidence.cmd
```

JSON: `BlacksmithGuild_AutonomousGuildLoop.json` — check `capabilities` block for honest trade/smelt/capacity gaps.

Note: `RunGuildLoopNow` (Ctrl+Alt+G) remains **advisory-only** (market + forge rank). Do not confuse with `RunAutonomousGuildLoopNow`.

### Background operation

The mod holds Bannerlord's native **Stop Game on Focus Lost** option off (`BannerlordConfig.StopGameOnFocusLost = false`) across module load, game/campaign load, missions, options/config changes, focus changes, and shutdown while TBG is loaded with DevTools enabled and `keepGameRunningWhenUnfocused` is true (both default). It also suppresses the focus-loss handlers on `MapScreen` and the mission escape menu and reports `ScreenManager.IsWindowFocused` true while the hold is active. You can use Chrome, FreeBuff, or other apps without the game opening its pause menu or showing `Return to Game`; after the mod reloads, `BlacksmithGuild_Status.json` shows `focusContinuity.active: true`, `stopGameOnFocusLost: false`, `gameWindowFocused: true`, and `patchesInstalled: true`. `write-agent-iteration-config.ps1` preserves the switch by default; pass `-FocusContinuity off` to disable it. When starting the assist runner while you use other apps, add `-AllowBackgroundOperator` so expected foreground loss does not stop the loop (default behavior still stops on foreground loss). See [automation-playbook.md](automation-playbook.md#background-operation-operator-uses-chrome--freebuff).

### Stop automation (safe exit)

On the **open campaign map** (close panels first if hotkey is swallowed):

- **Ctrl+Alt+B** — abort all TBG movement automation (guild loop, cohesion, map trade, auto-travel)
- Inbox: `.\forge.ps1 -Command AbortAutonomousGuildLoopNow -Wait`
- **Emergency:** `.\ForgeStop.cmd` (kills game — unsaved progress)

Full exit ladder: [automation-playbook.md](automation-playbook.md) § Stopping automation.

---

## Party speed (large party, herding, surplus goods)

Use the read-only party speed plan when herding or cargo is slowing a large party. It reads the native speed breakdown, protects the 7-day food reserve and fastest mounts, and ranks town-trade-first disposal.

```powershell
.\Run-PartySpeedAdvisor.cmd
.\forge.ps1 -Command AnalyzePartySpeed -Wait
.\forge.ps1 -Command ShowPartySpeedPlan -Wait
```

Output: `BlacksmithGuild_PartySpeedPlan.json`. Selling surplus is disposal only; profit trading is deprioritized. Never use the discard-panel Take All double-arrow. Full rule: [party-speed-management.md](conventions/party-speed-management.md).

---

## Horse market (capacity / pack animals)

**Read-only advisory** — no auto buy/sell. Analyzes settlement market roster for pack animals, war mounts, herd pressure.

### Location rules

| State | `AnalyzeHorseMarket` | `ShowHorseMarketIntel` | Feed |
|-------|---------------------|------------------------|------|
| Campaign map at town gate | Yes | Yes (replay) | Full colored report |
| Inside settlement (market UI) | Yes | No — exit to map first | Compact summary + JSON |
| Open map, not at town | Blocked | Replay only if prior scan cached | — |

```powershell
# At town on map or inside marketplace
.\forge.ps1 -Command AnalyzeHorseMarket -Wait

# After interior scan — exit to map, then:
.\forge.ps1 -Command ShowHorseMarketIntel -Wait
```

**JSON cert fields:** `sessionPhase`, `settlementResolveMethod` (`partyCurrentSettlement` | `playerEncounter`).

Full context matrix: [automation-playbook.md](automation-playbook.md).

---

## Clan Patrol and Friendly Clans

**Clan Patrol** — spawn several auto-leveled clan heroes at once, each leading a party that patrols your fiefs:

```text
tbg.clan_patrol [count] [troopsPerParty]
```

Example: `tbg.clan_patrol 4 25` spawns 4 patrol parties of 25 troops each. Defaults: 3 parties, 20 troops each. Inbox: `.\forge.ps1 -Command SpawnClanPatrol -Wait`. Patrol orders are re-issued hourly and saved with the campaign.

**Friendly Clans** — create new NPC clans with good traits, high goodwill (relation 100), a lord party, and a trade caravan:

```text
tbg.friendly_clan [count] [player|auto|none]
```

Example: `tbg.friendly_clan 3 auto`. The clans join your kingdom when you have one; otherwise `auto` joins the largest kingdom of your culture. Vanilla war AI then handles their wars and castle captures. Inbox: `.\forge.ps1 -Command CreateFriendlyClan -Wait`.

Results: `BlacksmithGuild_ClanPatrol.json` and `BlacksmithGuild_FriendlyClan.json`. Full contract: [conventions/clan-patrol.md](conventions/clan-patrol.md).

---

## Related docs

- [functionality-status.md](functionality-status.md) — what is certified
- [certification-doctrine.md](certification-doctrine.md) — Tier 0–3 cert rules
- [in-game-surfaces.md](in-game-surfaces.md) — feed channels and hotkey gates
