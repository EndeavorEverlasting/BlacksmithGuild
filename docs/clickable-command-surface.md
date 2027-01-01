# Clickable Command Surface

This file exists so humans and AI agents do not miss the click-first requirement.

The rule is simple:

> If a feature is meant for a human/operator to test repeatedly, prefer a root-level `.cmd` wrapper over asking the user to type `forge.ps1 -Command ...`.

`forge.ps1` remains the implementation path. Root `.cmd` files are the human surface.

Implementation roadmap: [plans/click-first-command-surface.plan.md](plans/click-first-command-surface.plan.md)

---

## Required posture for future agents

Before telling a user to run a PowerShell inbox command directly:

1. Check whether a root `.cmd` wrapper already exists.
2. If a wrapper exists, tell the user to double-click or run that wrapper.
3. If a wrapper does not exist and the command is useful to humans, add a thin wrapper and document it here.
4. Label save-impacting behavior clearly: movement, recruitment, trading, time, inventory, and gold changes.
5. Do not claim a wrapper certifies a feature. A wrapper is only a click surface unless its cert status says otherwise.

---

## Root click wrappers available now

| Wrapper | Underlying command/path | Save impact | Primary output | Purpose |
|---|---|---:|---|---|
| `TbgHome.cmd` | local app + `Invoke-TbgHeroPoints.ps1` / `Invoke-TbgTrainer.ps1` hidden backend or inbox receipts | Yes when live actions are sent | `%LOCALAPPDATA%\TheBlacksmithGuild\Home\profile.json`, `settings.json`, `receipts.jsonl`; TBG console / in-game receipt | External TBG console start surface for local profile/settings; hidden backend by default with no RGL popup; explicit `-ShowConsole` forces RGL and it closes after every command |
| `ForgeGameUpdate.cmd` | metadata-only compatibility updater | No | `artifacts/latest/game-compatibility/game-compatibility.result.json` | Compare upstream, installed, supported, source, built-DLL, and installed-DLL identities before launch proof |
| `ForgeContinue.cmd` | launch Continue path | Loads game | `BlacksmithGuild_Launch.log`, status JSON | Daily dev/play launch path |
| Desktop shortcut `TBG Load Latest DLL.lnk` | `ForgeReload.cmd -Shortcut` -> `scripts/forge-reload.ps1` -> `ForgeContinue.cmd` | Yes — double-click to build and load the latest mod DLL; no command prompt pause | `artifacts/latest/forge-reload/forge-reload.result.json`, `BlacksmithGuild_ResumeSave.json`, launch/status JSON | Operator shortcut for the latest DLL; same gates, clean close, build, install, relaunch and DLL hash readback as `ForgeReload.cmd`. Recreate with `scripts/tbg/New-TbgLoadLatestShortcut.ps1` |
| `ForgeReload.cmd` | `scripts/forge-reload.ps1` -> `ForgeContinue.cmd` | Loads game (save-verified close + reload latest build; also used by autonomous play) | `artifacts/latest/forge-reload/forge-reload.result.json`, `BlacksmithGuild_ResumeSave.json`, launch/status JSON | Deterministic save-verified close + reload lifecycle, no flags needed: waits for 3000 ms operator idle, checks `SAVE_VERIFIED_CLOSE` gate (all lifecycles), yields in battle/dialogue/trade/crafting, waits for a fresh status file and the operator's own fresh save (never an AI-authored save), writes `BlacksmithGuild_ResumeSave.json` so the relaunched game resumes that save instead of the disposable dev save, closes the window cleanly, builds Release + installs, launches Continue through `ForgeContinue.cmd`, verifies installed-vs-built DLL hash and fresh campaign-ready status |
| `Forge.cmd` | launch New/Play path | Creates/loads test path | launch + character/build JSON | Fresh bootstrap / visible character creation |
| `ForgeStop.cmd` | stop game process | Unsaved progress risk | process state | Emergency/cleanup stop |
| `Run-MarketIntel.cmd` | `MarketSnapshotNow` via `scripts/tbg/Invoke-TbgMarketIntel.ps1` | No | `BlacksmithGuild_MarketIntel.json` | Read-only trade advice: where to sell carried goods, what to buy here, and where to ride next |
| `Run-Suitors.cmd` | `AnalyzeMarriageCandidates` via `scripts/tbg/Invoke-TbgSuitors.ps1` (`forge.ps1 -Command suitors` also maps to it) | No | `BlacksmithGuild_MarriageCandidates.json` plus a printed top list (where each suitor is, trait levels, skills, clan risk, score) | Read-only suitor shortlist for courtship planning: shows the settlement or traveling party, trait levels, top skills and clan risk for the best matches |
| `Run-FoodAdvisory.cmd` | `AnalyzeFood` | No | `BlacksmithGuild_FoodAdvisory.json` | Direct read-only Food runway/diversity/candidate advisory |
| `Run-PartySpeedAdvisor.cmd` | `AnalyzePartySpeed` | No | `BlacksmithGuild_PartySpeedPlan.json` | Read-only speed-first party plan: native speed lines, herding/cargo waste, food and fastest mount keep-list, town-trade-first disposal actions; no profit trade |
| `Grant-TbgHeroPoints.cmd` | hidden backend `campaign.add_attribute_points_to_hero` / `campaign.add_focus_points_to_hero` / `tbg.grant_party_points` / `campaign.set_skill_player`, or `-ViaInbox` → `GrantProgressionPoints`; native console `tbg.grant_party_points` | Yes — adds unspent attribute/focus points and sets skill levels | TBG console receipt log / Character screen / `BlacksmithGuild_PartyPointGrant.json` / `BlacksmithGuild_PointsGrant.json` | Choose any N unspent attribute/focus points and/or direct skill levels for the main hero; add `-IncludeCompanions` to apply points to every companion and player-clan hero too, including companions away on missions (native path sends `tbg.grant_party_points`; companion skill levels still need `-ViaInbox`); no RGL popup by default, explicit `-ShowConsole` forces it and closes after send |
| `Grant-TbgTrainer.cmd` | hidden backend grants (`add_gold_to_hero`, `set_skill_player`, `set_food_of_settlement`, etc.), `tbg.auto_garrison` / `tbg.replenish_cavalry` / `tbg.replenish_all` via `-AutoGarrison` / `-ReplenishCavalry` / `-ReplenishAll`, or `-ViaInbox` → `ApplyTrainerLevers` / `ShowTrainerLevers` | Yes — hero, party, models, settlements, inventory, gold, owned garrisons, main-party cavalry | TBG console receipt log / `BlacksmithGuild_Trainer.json` / `BlacksmithGuild_Status.json` / `BlacksmithGuild_SettlementDefense.json` | Operator trainer levers: skill caps >300, all perks, attributes, food, party/inventory, gold; fill all owned fief garrisons to full size and refill main party with Khan's Guard cavalry on demand (automatic post-reload and conquest fills run on safe idle; daily hook stays off); no RGL popup by default, explicit `-ShowConsole` forces it and closes after send |
| `Spawn-TbgTroops.cmd` | `scripts/tbg/Invoke-TbgSpawnTroops.ps1` → `tbg.spawn_troops` via `Invoke-TbgTrainer.ps1 -SpawnTroops`, with Strangler fallback to `campaign.add_troops` / `campaign.add_prisoner`; native console `tbg.spawn_troops <troop> <count>` | Yes — adds troops to the player party | Resolved plan / TBG console receipt / `BlacksmithGuild_TroopSpawn.json` / party screen | Spawn any installed troop by friendly name, alias, or exact id (`looters`, `britannian archers`, `khuzait best troops`, `-List`); `-DryRun` never sends |
| `WorkshopEconomy.cmd` | `scripts/tbg/Invoke-TbgWorkshopEconomy.ps1` (`atlas`/`record`/`report`/`ingest`); native console `tbg.prices [item]` / `tbg.economy` | No — reads installed XML, the mod workshop watch and goods price watch logs/JSON, and local ledgers/reports only | `docs/evidence/economy/workshop-economy-atlas.json`, `workshop-economy-atlas.md`, `workshop-profit-ledger.jsonl`, `workshop-profitability-report.md`, `goods-price-ledger.jsonl`, `goods-price-trends.json`, `goods-price-report.md`; game root `BlacksmithGuild_WorkshopProfitLog.jsonl`, `BlacksmithGuild_WorkshopProfitWatch.json`, `BlacksmithGuild_GoodsPriceLog.jsonl`, `BlacksmithGuild_GoodsPriceWatch.json` | Static town/business/proximity atlas plus append-only observed workshop profitability, sales, warfare, and goods price/scarcity trend ledgers; `ingest` imports automatic mod-observed workshop profit deltas and town goods prices/stock (all-town snapshots, daily ticks, town entries), computes the economy phase (tightening, inflation, glut, deflation, stable), builds the deterministic goods price trend state, and ranks workshops only after 3 distinct output iterations |
| `Run-FoodGovernorCheck.cmd` | compatibility alias to `Run-FoodAdvisory.cmd` | No | `BlacksmithGuild_FoodAdvisory.json` | Backward-compatible old Food wrapper name |
| `Run-HorseMarketIntel.cmd` | `AnalyzeHorseMarket` | No | `BlacksmithGuild_HorseMarketIntel.json` | Read-only pack/horse/capacity intel |
| `Run-GuildLoopAdvisory.cmd` | `RunGuildLoopNow` | No | `BlacksmithGuild_GuildLoopReport.json` | Advisory market + forge + crew plan |
| `Run-AutonomousGuildLoop.cmd` | `RunAutonomousGuildLoopNow` | Yes / possible movement and supported vanilla actions | `BlacksmithGuild_AutonomousGuildLoop.json` | One bounded autonomous loop cycle; use disposable save unless accepted |
| (in-game hotkey / native console) | **Ctrl+Alt+J** → `RunBlacksmithingLoopNow`; **Ctrl+Alt+K** → `AbortBlacksmithingLoopNow`; native console `tbg.blacksmithing_loop on / off / toggle / status` | Yes — time passes, party may travel, inventory and stamina change | `BlacksmithGuild_BlacksmithingLoop.json` | Continuous blacksmith stamina loop: go to nearest smithy town, wait in the town wait menu (fast-forward) until the earliest smith recovers to the stamina lock, run `RunBlacksmithingNow`, repeat |
| (in-game hotkey / probe) | `MeasureStaminaRegenNow` (no hotkey) | Yes — passes in-game time in the town wait menu | `BlacksmithGuild_StaminaRegenProbe.json` | Measure real seconds and hourly stamina deltas from the current stamina to 100% for the avatar and companions |
| `Run-CohesionAnalyze.cmd` | `AnalyzeCohesionOpportunities` | No | `BlacksmithGuild_CohesionOpportunities.json` | Read-only cohesion/safety opportunity scan |
| `Run-CohesionMove.cmd` | `RunVisibleCohesionMoveNow` | Yes / movement | `BlacksmithGuild_CohesionMove.json` | Visible player-party cohesion move; disposable save unless accepted |
| `Run-AutoTravelChoices.cmd` | `ShowAutoTravelChoices` | No | Phase1 `[TBG TRAVEL]` lines / status | Read-only ranked travel choices |
| `Smithing.cmd` | single entry point for blacksmithing and stamina management (`scripts/tbg/Invoke-TbgSmithing.ps1`): `start`, `abort`, `status`, `plan`, `run`, `measure`, `specs`, `weapon-sell`, `doctrine`; passes `Invoke-InteropGate.cmd` (lifecycle `blacksmithing-stamina`) | Yes for `start`/`abort`/`run`/`measure` (time, travel, inventory, gold, stamina); `specs` is read-only | `BlacksmithGuild_BlacksmithingLoop.json`, `BlacksmithGuild_BlacksmithingPlan.json`, `BlacksmithGuild_HighValueSpecifications.json` | Enforced single entry point: spend all usable stamina, stop waiting at 100% stamina or mission return, smelt the most expensive weapons first, and when out of smeltables travel to the next town and buy the most expensive affordable weapons. `Smithing.cmd specs` samples all weapon templates, pieces and Size sliders for the most expensive specifications and updates the repository catalog |
| `SmithingQueue.cmd` | `SyncCompanionSmithingQueue` / `ShowCompanionSmithingQueue` | Yes — initializes missing companion crafting stamina records and may select a valid active smith; no materials, gold or free stamina | `BlacksmithGuild_CompanionSmithingQueue.json` | Companion smithing queue sync/audit + `Health/Stamina` visibility report |
| `Level-TbgTroop.cmd` | `LevelTroopNow` / `ShowTroopLevelingCandidates` | Yes — promotes selected party troops, grants targeted stack XP, or optionally charges gold | `BlacksmithGuild_TroopLeveling.json`, `BlacksmithGuild_TroopLevelingResult.json`, `BlacksmithGuild_PartyTroopLevels.json` | Choose any party troop stack and level it up on demand without battle RNG |
| `Teleport-Tbg.cmd` | hidden backend `tbg.teleport_to <name-or-id>` / `tbg.teleport_cursor` / `tbg.cursor_target` / `tbg.teleport_list` / `tbg.teleport_back` (native console also supports all five) | Yes — `-To`/`-Cursor` move the player party instantly; `-ProbeCursor` is read-only; backs up changed saves first | `BlacksmithGuild_TeleportResult.json`, `BlacksmithGuild_CursorTarget.json`, `BlacksmithGuild_Settlements.json`, `BlacksmithGuild_TeleportReturn.json`, save backup root | Teleport the main party to any town, castle, village, party, or native-traversable map point under the cursor without riding across the map; `-Back` undoes the last teleport |
| `Pin-Hideout.cmd` | hidden backend `tbg.pin_hideout [nearest|string-id|name]` (native console also supports it); passes `Invoke-InteropGate.cmd` (lifecycle `hideout-pinning`, primitive `HIDEOUT_PIN`) | Yes — pins a revealed hideout on the campaign map; pin-only, never unpins | `BlacksmithGuild_HideoutPin.json` | Pin a newly revealed hideout without clicking the nameplate; the mod also fixes the nameplate camera-jump glitch and pins untracked hideouts on nameplate click |
| (in-game native console) | `tbg.war_response on / off / toggle / status` | Yes — time passes, party travels, siege defense or raid attack menu option runs | `BlacksmithGuild_WarResponse.json` | Autonomous war response: detects owned sieges and village raids, travels there on operator idle, picks the defender option or attacks raiders |
| (in-game native console) | `tbg.build_queue on / off / toggle / status / run / all` | Yes — fills an empty settlement build queue and changes the daily default on owned fiefs | `BlacksmithGuild_SettlementBuildQueue.json` | Autonomous settlement build management on visit: queue best projects by need, Train Militia unless garrison full, then a beneficial alternative |
| (in-game native console) | `tbg.battle_orders on / off / toggle / status` | Yes — starts the battle automatically once deployment is configured and issues formation, fire and Charge orders | `BlacksmithGuild_BattleOrders.json` | Autonomous battle orders: before Ready sets Cavalry to Skein (F2, F6), Ranged and horse archers to Loose, Infantry to Shield Wall; auto-presses Ready when deployment configuration is complete (formation classes assigned); F1/F1 Charge; Circle + Charge on first enemy contact or after 3 kills; in a siege assault holds fire on the approach and gives Fire at Will + Charge when 1/3 to 1/2 inside the walls; Charge again on reinforcements |
| (in-game hotkey) | **Ctrl+Alt+A** → `AutoGarrisonOwnedFiefs` (same as `tbg.auto_garrison`) | Yes — fills every owned town and castle garrison to full size with Khan's Guard | `BlacksmithGuild_SettlementDefense.json` | Fill all owned garrisons from the campaign map or a settlement menu without typing the console command |
| (in-game hotkey) | **Ctrl+Alt+E** → `StartBattleHotkey` | Yes — starts the enabled siege assault or encounter attack; on the deployment screen presses Ready | `BlacksmithGuild_Status.json` | Start a battle and confirm deployment from the keyboard |
| (in-game hotkey) | **Ctrl+Alt+N** → `OperateAsKingdom`; inbox `FoundPlayerKingdom` | Yes — creates the player clan's kingdom if it has none | `BlacksmithGuild_PlayerKingdom.json` | Become a kingdom without restarting the campaign: uses vanilla `KingdomManager.CreateKingdom` for the player clan, then opens the Kingdom screen; optional name override in `BlacksmithGuild_Kingdom.json` (`"kingdomName": "..."`) |
| `ComputerUse-Tbg.cmd` | `window-state` (read-only capture + live game status) / `run-steps` (gated move_cursor, click, key, hotkey, sleep, capture); passes the interop gate for every effect step (lifecycle `tbg-computer-use`) | No for `window-state`; `run-steps` sends input only after the live idle probe and 200 ms double check | `artifacts/latest/computer-use/window-state.png`, `window-state.preview.jpg`, `run-steps.result.json` | Repo-local Bannerlord computer-use adapter: hover the hideout banner until the pin circle appears, capture, then click the circle center |
| `Run-TickCostProfilerSmoke.cmd` | `ShowForgeStatus`, then `ExportTbgEvidence.cmd` | No | `BlacksmithGuild_TickCostProfiler.json` if slow ticks occurred | Confirms command polling and exports profiler/status evidence |
| `Run-ExportEvidence.cmd` | `ExportTbgEvidence.cmd` | No | `docs/evidence/latest/README.md` | Root alias for evidence export |
| `ExportTbgEvidence.cmd` | evidence export path | No | `docs/evidence/latest/` | Existing evidence snapshot command |
| `CollectCertLogs.cmd` | cert/log collection path | No | cert/log bundle | Raw cert and troubleshooting bundle |
| `CollectDiagnostics.cmd` | diagnostics collection path | No | diagnostics bundle | Crash/log diagnostics |
| `BackupSaves.cmd` | save backup path | No | backup copy | Save protection before risky runs |

---

## Where to trade (market intel)

Use `Run-MarketIntel.cmd` or press **Ctrl+Alt+M** on the campaign map. The scan compares the nearest 5 towns (nearest 8 if no route is found), lists the best town to sell all carried trade goods, and shows what to buy at the nearest town to sell elsewhere:

```powershell
.\Run-MarketIntel.cmd
```

Read the printed plan: `DO THIS NEXT`, `WHERE TO SELL WHAT YOU CARRY`, `WHERE TO BUY AT <town> AND SELL NEXT`, and `OTHER CROSS-TOWN SPREADS`. The JSON report is `BlacksmithGuild_MarketIntel.json`; `inventoryTownTotals` ranks towns by total sale value for your current inventory. This is read-only advice; it never buys, sells, or moves your party.

---

## Blacksmith stamina loop and recovery math

The game recovers blacksmithing stamina once per in-game hour through `CraftingCampaignBehavior.HourlyTick`, and only while the party is inside a settlement (`hero.CurrentSettlement != null`). No recovery happens on the campaign map.

- Max stamina: `100 + round(craftingSkill * 0.5)`.
- Hourly recovery: `5 + round(craftingSkill * 0.025)`, plus the Athletics `Stamina` perk bonus when owned (`rate = rate + Round(rate * perk.PrimaryBonus)`).
- Waiting in a town uses the vanilla town wait menu (`GameMenu.SwitchToMenu("town_wait_menus")`), which runs the campaign clock at fast-forward; returning to `town` stops the wait.

**Ctrl+Alt+J** starts the continuous loop (`RunBlacksmithingLoopNow`). It spends every usable point of stamina in the nearest smithy town, then waits in the town wait menu until the earliest party smith reaches **100% stamina** (or a companion returns from a mission with usable stamina, which stops the wait at once), smelts the **most expensive** loot weapon first, and when no smeltable work remains travels to the next town and buys the most expensive affordable weapons to smelt. It repeats until no executable work and no affordable town remain or the user presses **Ctrl+Alt+K** (`AbortBlacksmithingLoopNow`). All agents and harnesses use the single enforced entry point **`Smithing.cmd`** (`Smithing.cmd start`, `abort`, `status`, `plan`, `run`, `measure`); do not call the mod command directly. Both hotkeys work on the campaign map and in the town menu. The report is `BlacksmithGuild_BlacksmithingLoop.json` (cycles, actions, each wait with hour/real-time/stamina deltas, each run, and each resupply purchase).

Use `MeasureStaminaRegenNow` in a town menu to record hourly samples with real timestamps from the current stamina to 100%: `BlacksmithGuild_StaminaRegenProbe.json` holds per-hero start/end stamina, native and formula hourly rates, observed hours and real seconds to full, and the per-hour sample list.

**Measured live (Revyl, 2026-12-28, town wait menu at fast-forward):**

| Hero | Crafting skill | Max stamina | Hourly recovery (observed = native = formula) | Probe: hours / real seconds to 100% |
|---|---|---|---|---|
| Cheeks McClappeth (Athletics Stamina perk, PrimaryBonus 0.5) | 207 | 204 | **15** (base 10 + round(10 × 0.5)) | 12.75 h / 13.11 s (predicted 13 h / 13.51 s) |
| Gudra the Accursed | 61 | 130 | **7** (base 5 + round(1.525)) | 17.75 h / 18.50 s (predicted 18 h / 18.71 s) |
| Voleos the Scholar | 60 | 130 | **7** | 18.75 h / 19.48 s (predicted 19 h / 19.75 s) |

The probe waited 18.75 in-game hours in 19.48 real seconds: **about 1.04 real seconds per in-game hour** at `UnstoppableFastForward` in the town wait menu (a later 44-wait loop run measured 0.89–1.77 s, average 1.08 s per hour). Recovery lands on the game's hourly clock boundary, so the first tick after a wait starts comes between 0 and 1 in-game hour later; this is why observed hours to full are one tick-phase fraction under the integer tick count (`ceil((max − stamina) / rate)`).

In the live loop run (46 cycles, 215 smelt actions, 44 completed waits, 0 failed runs, then `AbortBlacksmithingLoopNow`), every completed wait added exactly +15 / +7 / +7 stamina for Cheeks / Gudra / Voleos (44 of 44 waits each), 43 waits were 1 in-game hour and the first was 0.75 h. A fourth smith who joined mid-run (skill 103) recovered +12 per hour = 8 + round(8 × 0.5), matching the same formula. Each smelt step costs 10 stamina, so a party recovers `sum(hourlyRate) / 10` smelt actions per in-game hour (about 3 smelts/h for this party, roughly 3 real seconds of waiting) beyond what is already in reserve; the loop spends the reserve down to the stamina lock (10), then waits only until the earliest smith crosses the lock again.

---

## Companion smithing queue

Use `SmithingQueue.cmd` to put every living party companion in the smithy hero queue and inspect their own Blacksmith stamina:

```powershell
.\SmithingQueue.cmd
.\SmithingQueue.cmd -Show
.\SmithingQueue.cmd -DryRun
```

The Harmony postfix runs automatically when the smithy opens; the wrapper forces a sync/audit and prints the result. See [conventions/companion-smithing-queue.md](conventions/companion-smithing-queue.md). Report: `BlacksmithGuild_CompanionSmithingQueue.json`.

---

## Troop leveling

Use `Level-TbgTroop.cmd` to choose a party troop stack and level it up without waiting for battle performance:

```powershell
.\Level-TbgTroop.cmd -List
.\Level-TbgTroop.cmd -Troop "Imperial Recruit"
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 5 -Target "Imperial Infantryman"
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Mode GrantXp -Xp 500
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 1 -DryRun
```

See [conventions/troop-leveling.md](conventions/troop-leveling.md). Save impact: changes party roster composition, may add troop XP, and may deduct gold with `-ChargeGold`.

---

## Hideout pin

Use `Pin-Hideout.cmd` (or `tbg.pin_hideout` in the native Bannerlord console) to pin the nearest revealed hideout without clicking the nameplate:

```powershell
.\Pin-Hideout.cmd
.\Pin-Hideout.cmd hideout_123
.\Pin-Hideout.cmd -DryRun
```

It is pin-only: an already-pinned hideout returns `AlreadyPinned` and is left unchanged. The wrapper passes the interop gate (lifecycle `hideout-pinning`, primitive `HIDEOUT_PIN`, live 3000 ms idle probe) before it sends the hidden backend command. The mod fixes the nameplate click glitch: clicking an unpinned hideout nameplate pins it instead of jumping the camera, and a pinned hideout is never unpinned by that fix. On screen, hover the red banner where "Hideout" is written until the pin circle appears at the right end, then click the circle. See [conventions/hideout-discovery.md](conventions/hideout-discovery.md) and [conventions/tbg-computer-use-adapters.md](conventions/tbg-computer-use-adapters.md).

---

## Teleport

Use `Teleport-Tbg.cmd` to move your party straight to a town, castle, or village when a quest sends you across the map:

```powershell
.\Teleport-Tbg.cmd -List
.\Teleport-Tbg.cmd -To "Sargot"
.\Teleport-Tbg.cmd -To "Varagos Castle"
.\Teleport-Tbg.cmd -To town_A1
.\Teleport-Tbg.cmd -Back
.\Teleport-Tbg.cmd -To "Sargot" -DryRun
```

It also works from town/encounter menus and the Character, Inventory, Party, Quests, Clan, and Kingdom menus. Missions, conversations, battles, trade, and crafting screens stay blocked. Teleport is blocked while a save is in progress and records an undo snapshot for `-Back`. The wrapper backs up changed saves before moving and fails closed if the backup or its hash check fails, unless `-SkipSaveBackup` is explicit. Quick-save and autosave after teleport store the new position.

In the Bannerlord console you can also type `tbg.teleport_list`, `tbg.teleport_to <name-or-id>`, `tbg.teleport_cursor`, `tbg.cursor_target`, and `tbg.teleport_back`. Matching ignores case, spaces, and hyphens, and accepts the display name or string id. Ambiguous names fail and list candidates. Cursor targets use the native campaign cursor traversability check (`NavigationHelper.CanPlayerNavigateToPosition`): any party, any town/castle/village, or traversable terrain is accepted; mountains, rocks, and water are refused. `-ProbeCursor` / `tbg.cursor_target` is read-only and writes `BlacksmithGuild_CursorTarget.json`. See [conventions/teleport.md](conventions/teleport.md). Save impact: `-To`/`-Cursor` moves the player party on the campaign map.

---

## Party speed plan

Use `Run-PartySpeedAdvisor.cmd` or `AnalyzePartySpeed` for a large party with herding and surplus cargo. This is read-only; it does not sell, discard, buy, move, or add troops. It ranks town-trade-first disposal actions and protects the food reserve and fastest mounts.

```powershell
.\Run-PartySpeedAdvisor.cmd
.\forge.ps1 -Command AnalyzePartySpeed -Wait
.\forge.ps1 -Command ShowPartySpeedPlan -Wait
```

Output: `BlacksmithGuild_PartySpeedPlan.json`. Full rule: [conventions/party-speed-management.md](conventions/party-speed-management.md).

---

## Food-specific note

Food now has a direct read-only inbox command and root wrapper.

Use:

```powershell
.\Run-FoodAdvisory.cmd
.\Run-ExportEvidence.cmd
```

Underlying command:

```powershell
.\forge.ps1 -Command AnalyzeFood -Wait
```

Inspect:

- `BlacksmithGuild_FoodAdvisory.json`
- `verdict`
- `food.quantityStatus`
- `food.diversityStatus`
- `food.forecastStatus`
- `plan.procurementNeeded`
- `plan.foodShortfall`
- `plan.uniqueFoodTypeShortfall`
- `candidates.items[]`
- `marketStock.status`
- `marketMatches.status`
- `executionGate.status`
- `buyFoodSupported`

Current limit: Food can analyze runway, diversity, candidates, read-only market stock, matches, and proof gates. It still does not perform automated food acquisition. Do not promise food provisioning until a proven vanilla food action path exists.

`Run-FoodGovernorCheck.cmd` remains only as a compatibility alias. New work should prefer `Run-FoodAdvisory.cmd` and `AnalyzeFood`.

---

## Hero progression (attributes / focus / skills)

**Native console (no wrapper, no agent):** type `tbg.grant_party_points` for +30 attribute and +30 focus to the main hero and every companion or player-clan hero, including companions away on missions. Use `tbg.grant_party_points 50` for +50/+50, or `tbg.grant_party_points 10 20` for +10 attribute and +20 focus. See [conventions/party-point-grants.md](conventions/party-point-grants.md).

Use `Grant-TbgHeroPoints.cmd` to choose unspent attribute/focus amounts and/or direct skill levels:

```powershell
.\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100
.\Grant-TbgHeroPoints.cmd -AttributePoints 30 -FocusPoints 30 -IncludeCompanions
.\Grant-TbgHeroPoints.cmd -SkillLevels Steward=25,Trade=300
.\Grant-TbgHeroPoints.cmd -AllSkills 250
.\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -SkillLevels Steward=25 -ViaInbox
.\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -DryRun
```

**In-game hotkeys:** **Ctrl+Alt+P** runs `GrantProgressionPoints` (reads `BlacksmithGuild_PointsGrant.json`, including companions when `"includeCompanions": true`). **Ctrl+Alt+H** runs `ApplyTrainerLevers` (reads `BlacksmithGuild_Trainer.json`, including companions when `"includeCompanions": true`). No external command is needed; the receipt appears in the in-game feed.

The default path sends Bannerlord console commands `campaign.add_attribute_points_to_hero <N>`, `campaign.add_focus_points_to_hero <N>`, and `campaign.set_skill_player <Skill> | <Level>` (or `tbg.grant_party_points <attributePoints> <focusPoints>` when `-IncludeCompanions` is set) through the TBG console transport from a console-safe campaign screen (campaign map, settlement menu, or Character screen); the RGL console is internal transport only and closes after every command, the game stays open on its normal screen, and receipts stay on the TBG console / in-game feed. Native console skill levels accept `1..300`. Before input, the wrapper waits for 3 seconds of operator input idle and yields without sending if you are active. `-ViaInbox` writes `BlacksmithGuild_PointsGrant.json` and sends TBG command `GrantProgressionPoints` (requires reload); it sets skill levels `1..1000` directly and selects preferred perks. Each point pool accepts 1,000,000 per call. See [in-game-surfaces.md](in-game-surfaces.md#choose-progression-points-and-skill-levels).

---

## Trainer levers (caps, skills, food, stats, gold)

Use `Grant-TbgTrainer.cmd` when you want trainer-style leverage over vanilla limits:

```powershell
.\Grant-TbgTrainer.cmd -AllSkills 250
.\Grant-TbgTrainer.cmd -SkillLevels Trade=300,Crafting=300
.\Grant-TbgTrainer.cmd -Gold 1000000 -SettlementFood town_A1=5000
.\Grant-TbgTrainer.cmd -AllSkills 500 -MaxSkillLevel 500 -UnlockAllPerks -FoodConsumptionMultiplier 0 -PartySizeBonus 200 -InventoryCapacityBonus 5000 -ViaInbox
.\Grant-TbgTrainer.cmd -Attributes Vigor=20,Endurance=20 -ViaInbox
.\Grant-TbgTrainer.cmd -Status
.\Grant-TbgTrainer.cmd -DisableTrainer -ViaInbox
```

The default path sends native console commands (skills ≤ 300, gold, points, settlement food, heal, crafting materials/pieces, influence, renown, and the hidden-backend `tbg.set_clan_renown` / `tbg.set_clan_tier` lever for exact renown or instant clan tier) with no reload. `-ViaInbox` writes `BlacksmithGuild_Trainer.json` and sends `ApplyTrainerLevers` (requires a reload with the trainer build) to install model wrappers for `maxSkillLevel` (up to 1000), learning rate, food consumption, party size, inventory capacity, attribute targets, clan renown/tier targets, and all-perk unlock. `-Status` sends read-only `ShowTrainerLevers`. See [trainer-levers.md](trainer-levers.md).

---

## Troop spawning (any troop type)

Use `Spawn-TbgTroops.cmd` to spawn any installed Bannerlord troop type into your party without remembering internal ids:

```powershell
.\Spawn-TbgTroops.cmd -List -Culture battania
.\Spawn-TbgTroops.cmd -Troop "looters" -Count 20
.\Spawn-TbgTroops.cmd -Troops "britannian archers | 10; khuzait best troops | 10"
.\Spawn-TbgTroops.cmd -Troops "aserai_faris | 5" -DryRun
```

**Easiest in-game path (native console):** after the mod build with `tbg.spawn_troops` is loaded, open the developer console and type:

```text
tbg.spawn_troops khans guard 500
tbg.spawn_troops looters 20
```

The last argument is the count (`1..10000`); earlier words form the troop name, so `khans guard` works. Soldier/Gangster troops go to the party roster; bandits go to the prisoner roster. The wrapper now prefers `tbg.spawn_troops` through the hidden backend and automatically falls back to legacy `campaign.add_troops` / `campaign.add_prisoner` when the running mod build is older.

The resolver reads installed game XML (`spnpccharacters.xml` and `bandits.xml`) and fails closed on unknown or ambiguous names. Friendly aliases map `looters` -> `looter`, `britannian archers` / `battanian archers` -> `battanian_fian_champion`, and `khuzait best troops` / `khans guard` -> `khuzait_khans_guard`. The live path reuses the trainer transport: 3000 ms operator-idle wait, TBG console transport, RGL console closes after every command, game stays open. `-DryRun` sends nothing. For **Gang Needs Recruits**, bandit **troops** are required (not prisoners). See [conventions/troop-spawn.md](conventions/troop-spawn.md).

---

## Workshop economy (business profitability tracking)

Use `WorkshopEconomy.cmd` for the campaign's long-term business atlas and profitability ledger:

```powershell
.\WorkshopEconomy.cmd -Mode report
.\WorkshopEconomy.cmd -Mode atlas
.\WorkshopEconomy.cmd -Mode record -Town Sanala -Business Brewery -Iteration 1 -ProfitPerDay 180 -OutputQuantity 12 -SalesCount 2 -OutputPrice 50 -WarState none -Source operator_observation
```

The wrapper reads installed XML and local files only; it sends no game input and has no save impact. The generated report is `docs/evidence/economy/workshop-profitability-report.md`; the goods price trend state is `docs/evidence/economy/goods-price-trends.json` and its report is `docs/evidence/economy/goods-price-report.md`. Static candidate rankings are a cycle-0 hypothesis, not live profit; a business is confirmed only after 3 distinct recorded output iterations. In the native Bannerlord console, type `tbg.prices` for the goods price trend and scarcity phase, `tbg.prices <item>` for one good by town, or `tbg.economy` for the phase plus top workshop purchase candidates; these commands take a read-only sample and need no agent. See [conventions/workshop-economy.md](conventions/workshop-economy.md).

---

## Still not click-clean enough

These areas either need more wrappers or should be made clearer before normal users test them repeatedly.

| Area | Current state | Next wrapper/doc action |
|---|---|---|
| Food provisioning | Direct Food advisory exists; automated food action is not built | No action wrapper until a real vanilla food action path exists |
| Auto-travel movement choices | `Run-AutoTravelChoices.cmd` is read-only, but movement choices still require inbox commands like `AutoTravelChoice1-5` | Add separate `Run-AutoTravelChoice1.cmd` etc. only after save-impact warning is explicit |
| Clan intel | `Run-ClanIntelCert.cmd` exists for cert, but everyday read-only wrappers for each clan-intel command are not root-level | Add `Run-ClanContext.cmd`, `Run-NobleNetwork.cmd`, etc. if the feature becomes user-facing |
| Tavern hero commands | Cert wrappers exist; everyday wrappers are incomplete | Keep recruit wrapper disposable-save labeled; add read-only shortcuts if used often |
| Character build catalog/matrix | Cert/matrix wrappers exist, but these are agent/test-save surfaces | Do not present as normal personal-save click paths |
| Stage D rest/time mutation | Read-only rest plan exists; no wait/rest mutation | Do not add mutation wrapper until proof gate exists |
| Headless safe craft mutation | Blocks with `CraftManual` until API proven | No craft wrapper until safe craft mutation is proven |
| Multi-cycle guild loop | One cycle only | Do not imply continuous autonomous loop support |

---

## Thin wrapper pattern

For read-only inbox commands:

```bat
@echo off
setlocal
cd /d "%~dp0"
echo [TBG] <Feature Name> - read-only
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0forge.ps1" -Command <CommandName> -Wait
set "TBG_EXIT=%ERRORLEVEL%"
pause
exit /b %TBG_EXIT%
```

For save-impacting commands, add a visible warning before the PowerShell call:

```bat
echo WARNING: This can change campaign state. Use a disposable save unless accepted.
```

---

## Agent checklist

When adding a new user-facing feature:

- [ ] Is there a root-level `.cmd` wrapper?
- [ ] Does the wrapper pause so the user can read the result?
- [ ] Does the wrapper preserve the PowerShell exit code?
- [ ] Does the wrapper state save impact clearly?
- [ ] Is the output JSON named in the wrapper and docs?
- [ ] Is this file updated?
- [ ] Is `scripts/verify-clickable-command-surface.ps1` updated?
