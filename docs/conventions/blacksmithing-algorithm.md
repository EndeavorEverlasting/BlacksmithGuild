# Blacksmithing algorithm (Smelt, Forge, Refine)

**Problem:** the party needs one algorithm that uses every companion's Blacksmith stamina, keeps the smithing currencies flowing, produces targeted items, and takes the available quest orders from gang leaders, artisans and merchants. The three smithy tabs must work as one system at any town.

**Rule:** the planner in `src/BlacksmithGuild/Smithing/BlacksmithingAlgorithm.cs` is the single decision layer for all three tabs. It is deterministic and game-free. The game adapter reads the campaign, the runner executes only proven actions, and every decision is logged as `[TBG FORGE]`.

## Tabs and subsystems

| Tab | Subsystem | Execution |
|-----|-----------|-----------|
| Refine | `SmithingRefineApi.EnumerateFormulas` / `TryInvokeRefineFormula` — every refining formula the game offers for the hero | Executed headlessly |
| Smelt | `SmithingSmeltService.TrySmeltSpecificWeaponNow` — one selected loot weapon with a selected hero | Executed headlessly |
| Forge | `SmithingForgeApi.EnumerateOrders` + `EnumerateRecipes` — crafting orders and templates | Planned only until a proven headless craft path exists |
| Rest | Planner `ShouldRest` / `RestReason` | Reported; rest stays operator-driven |

## Stamina rule

- A hero can act while Blacksmith stamina is **at or above the lock threshold** (default **10**). Below 10 the hero cannot spend stamina and must rest.
- `MovementCapacity(stamina, cost)` returns how many actions a hero can still make before dropping below the lock: `(stamina - lock) / cost + 1` while `stamina >= lock`, else 0.
- The planner stops assigning work to a hero at 0 capacity and moves to the next party hero. That is the same as clicking the avatar and selecting another companion in the smithy selector.
- When every known hero is below the lock, `shouldRest` is true so the party rests before more stamina is wasted.
- Heroes with a faster stamina refresh perk are reported as `doubleRefresh`. `preferDoubleRefreshFirst` in the config spends them first when the operator wants their faster recovery to overlap the rest window.

### Stamina loop rule (enforced in code)

- Spend every usable point of stamina down to the lock before waiting.
- While waiting, do not wait for the earliest smith to reach the lock. Stop the wait as soon as any smith reaches **100% stamina** (`reached_full`). Never let a smith sit at full stamina.
- When a companion arrives from a mission (not in the wait-start roster) with stamina at or above the lock, the wait stops at once (`mission_return`). The loop spends that stamina, then waits again until the next smith reaches 100%. Repeat.
- When no executable smeltable work remains, the loop enters the **Resupply** phase: it travels to the next unvisited town that has an affordable weapon, buys affordable smeltable weapons (the current research-focus template first, then highest price, then tier, then value; `value` is the best proxy for parts and material yield), and smelts them. Resupply buys **every smeltable weapon type**, including daggers, javelins and the ranged/thrown column (`ItemTypeEnum.Thrown`: javelins, throwing axes, throwing knives with a crafting-template weapon design) and all tiers up to `SmithingSmeltMaxWeaponTier = 5`. `resupplyGoldFloor` (default 1000) is kept in reserve; `resupplyMaxWeaponsPerTown` (default 12) bounds one visit. If no town has an affordable weapon, the loop finishes (`Complete`).
- **Resupply travel safety (native crash protection).** Resupply travel starts only when a smith can act (`canAct`) and at least **60 real seconds** (`ResupplyMinTravelIntervalSeconds`) passed since the last resupply visit completed. When every smith is below the lock, the loop waits for stamina instead of traveling. While the 60 seconds run, the loop idles in `Decide` (detail `resting after the last resupply visit`). This prevents the town-to-town churn (teleport, buy, smelt, teleport every ~2 s) that crashed the game on 2026-12-29; see `docs/incidents/2026-12-29-blacksmith-loop-native-crash.md`.
- **Besieged towns are never targets.** A town under siege cannot offer its town menu: the game opens the `join_siege_event` map menu instead (assault the siege camp, break in, do not get involved). `TownTargetGuard.IsBesieged` (`Settlement.IsUnderSiege` or `SiegeEvent` set) is checked in nearest-town selection, resupply offers, resupply targets and order targets, so the loop never teleports into that menu. Order travel uses the same 60 real-second spacing between town hops as resupply.
- **The siege arrival menu is left in code.** If the loop is already in `join_siege_event` (for example after a reload or auto-travel), `TownTargetGuard.TryDismissSiegeArrivalMenu` runs the native leave option (`GetVirtualMenuOptionIsLeave`, "Don't get involved.") and the loop then travels to a non-besieged town (`LeaveSiegeArrivalMenuInLoop`). The autopilot treats this arrival menu as a safe surface. Any other map menu still yields to the operator. The war-response life cycle uses the defender option of the same menu (`TryChooseDefenderSide`) for an owned settlement under siege; see `docs/conventions/war-response-and-battle-orders.md`.
- **Looted villages are never targets.** A looted or raided village has no market menu: the game opens `village_looted` ("The village has been looted" / "Leave..."). `TownTargetGuard.IsLootedOrRaided` checks `Settlement.IsRaided`, `Settlement.IsUnderRaid` and `Village.VillageState` (`Looted`, `BeingRaided`). The trade circuit target selection, loop travel, auto travel choices and auto travel start all skip these settlements, so idle automation never routes the party into a looted village such as Odrysa. If the loop is already in `village_looted` in auto mode, `TownTargetGuard.TryDismissLootedVillageMenu` runs the native leave option and the loop travels to the nearest friendly smithy town (`LeaveLootedVillageMenuInLoop`). The autopilot treats this arrival menu as a safe surface. In tandem mode the loop yields to the operator.
- **Settlement build queue on visit.** Each town visit in the loop calls `SettlementBuildQueueService.TryConfigureOnVisit` once: on an owned town or castle it fills an empty build queue with the best available projects and sets the daily default (Train Militia while the garrison is not full; when the garrison is full, a beneficial alternative: Festival and Games, Irrigation or Housing). Toggle `tbg.build_queue`; see `docs/conventions/settlement-build-queue.md`.
- A smelt target that fails with an engine exception (for example the NullReference seen on stacked ammo) is skipped for the rest of the loop instead of blocking the queue.

- **Operator-first: never fight the operator; pause and wait for idle.** Clicking around in the foreground game (Bannerlord focused with input idle under 3000 ms) pauses the loop (`Paused`, reason `operator input active; paused and waiting for idle`). If the operator closes the town wait, opens another screen (smithy, tavern, arena, character sheet, inventory), opens a map menu, or leaves the town, the loop pauses at once and leaves the game exactly where the operator put it. It never re-enters the wait menu while the operator is active, never forces the town menu over the operator's screen, and never travels while the operator is active. When the operator takes over while automation owns the clock (auto-travel route active, loop travel or wait, or operator input active in auto mode), the loop holds the party and stops fast-forward and play through `CampaignClockResumeHelper.PauseAutomationClockForOperator`; the party stops and campaign time stops too, never triple speed. Natural operator travel in tandem mode is not touched. After 3000 ms of input idle on a legal surface it resumes (`ResumeLoopAfterOperator`); a phase interrupted in `Wait` re-evaluates in `Decide` so the loop chooses fresh work. `Smithing.cmd abort` always stops any town wait and fast-forward, even while paused.
- **Two lifecycle modes with one easy toggle; natural map travel is the default.** `OperatorModeService` owns the mode (`BlacksmithGuild_LifecycleMode.json`, schema `tbg.lifecycle-mode/v1`) and the shared presence gate. **tandem is the default.** World traversal belongs to the operator: the operator sees the parties move, picks destinations and seizes opportunities. **auto** (`auto-traverse`) may request auto-travel only while Bannerlord is unfocused, only after explicit opt-in (`Smithing.cmd mode auto`, which writes `explicitAutoTraverse: true`; an old bare `"mode":"auto"` file is treated as tandem), and only through `AutoTravelConsentService`: the auto-travel setting must be explicitly on (default off) and the operator must answer yes in the center trait-style inquiry; otherwise the loop waits for natural operator travel and does only in-place work at visited settlements. **tandem** (auto-iterate at visited settlements) never asks for or starts auto-travel; while the operator travels it waits, and at every settlement the operator visits it runs the trade pass, order completion, in-place resupply, ladder forge, research and smithing while the operator is idle. When all usable stamina is spent, tandem waits for the operator to travel to another town or rest instead of forcing a town wait. Toggle with `Smithing.cmd mode auto|tandem|toggle|status` or the native console `tbg.lifecycle_mode [auto|tandem|toggle|status]`. The loop report carries `lifecycleMode`, `lifecycleModeRule`, `autoTravelConsent`, `operatorPaused`, `operatorPauseReason` and `operatorPauseSeconds`.
- **Auto-travel consent: setting on (default off) plus a center-screen answer; no teleport.** `AutoTravelConsentService` owns the persisted auto-travel setting (`BlacksmithGuild_AutoTravel.json`, schema `tbg.auto-travel/v1`, default **off**; a missing or unreadable file means off) and toggles with `Smithing.cmd auto-travel on|off|toggle|status` or the native console `tbg.auto_travel [on|off|toggle|status]`. Natural map traversal is the default; the loop never teleports. When the loop must travel (resupply, order handover or circuit), it shows a center-screen native multi-selection inquiry like a personality-ledger choice (`trait_change` sound, title `Auto-Travel?`): **Y** = auto-travel now, **N** = traverse naturally. Native map travel starts only when the setting is explicitly on and the operator answers yes. A missing setting, decline, setting off, timeout or no answer leaves the main party in place; the loop pauses and waits for the operator to travel naturally to the next settlement. Critical-emergency war response asks the same question and also never moves during active operator input. Every autonomous mover (loop travel, war response, MapTrade, GuildLoop, Cohesion, order travel and assist travel through `AutoTravelService`) passes the same setting plus center-prompt consent; only the operator's own direct `ShowAutoTravelChoices`/`AutoTravelChoiceN`/`AutoTravel:<town>` commands are direct operator travel. `AutoTravelService` still refuses hostile and looted destinations.
- **Smithy hero parity.** The loop's smith list is the smithy screen's list: `CompanionSmithingQueueService.GetSmithyAvailableHeroes()` merges the native `Helpers.CraftingHelper.GetAvailableHeroesForCrafting` list (with the companion queue postfix) with all living, non-prisoner heroes in the main party. The loop never uses a narrower availability contract, so every hero with usable stamina is spent before any wait begins.

The default action stamina costs (refine 5, smelt 10, forge 15) are starting estimates. Each executed step records real before/after stamina and currency deltas in the report. Tune the costs in the config once the exact per-action numbers are confirmed.

## Decision priority

1. Available quest orders from gang leaders, artisans and merchants, in preferred-occupation order, then highest reward. A hero must meet the order's required skill.
2. Targeted currencies below their target amount. Refine formulas run first; smelt yields run when refining is not possible.
3. Targeted items to forge, with the highest-skill able smith.
4. Currency floors that must stay in reserve (charcoal and hardwood by default).
5. Grunt work: refine **hardwood into charcoal** whenever hardwood remains above its keep floor. The candidate repeats until the wood or the low-skill smiths' stamina runs out, so the loop performs the multi-click Refine action for the operator. `refineHardwoodToCharcoal` (default true) turns this on.
6. Smelt the **highest-value / highest-tier** loot weapon first (`Value` descending, then `Tier`), to unlock the most parts and give the most materials.

The loop decision layer adds the currency rule before grunt work: when the party has **no smeltable weapons at all**, another unvisited town has an affordable weapon, a smith can act, and the resupply cooldown elapsed, the loop travels there and buys weapons first (`HasResupplyCandidate`), then refines charcoal and smelts the new weapons, then waits for full stamina. That is the town-to-town lifecycle. The cooldown is 60 real seconds between resupply visits.

Grunt work (refine, smelt) goes to the lowest-skill able hero. Targeted items and quest orders go to the highest-skill able hero that meets the skill gate. Ties prefer the hero whose stamina will leave the least stranded above the lock, so more movements fit before rest.

## Target configuration

Optional file in the Bannerlord game root: `BlacksmithGuild_SmithingTargets.json`. Missing fields use doctrine defaults.

```json
{
  "staminaLock": 10,
  "refineStaminaCost": 5,
  "smeltStaminaCost": 10,
  "forgeStaminaCost": 15,
  "maxStepsPerRun": 40,
  "maxActionsPerRun": 10,
  "charcoalFloor": 2,
  "hardwoodFloor": 4,
  "refineHardwoodToCharcoal": true,
  "preferDoubleRefreshFirst": false,
  "resupplyWhenNoSmeltables": true,
  "resupplyGoldFloor": 1000,
  "resupplyMaxWeaponsPerTown": 12,
  "preferredQuestOccupations": ["GangLeader", "Artisan", "Merchant"],
  "targetedCurrencies": { "Charcoal": 20, "Iron": 10 },
  "currencyFloors": { "Charcoal": 2, "Hardwood": 4 },
  "targetedItems": ["Dagger"]
}
```

## Low-skill grunt work and automatic charcoal refinement

- Grunt work (refine and smelt) always goes to the **lowest-skill able hero** first (`SelectWorker`). That hero gains Smithing XP from charcoal refinement and smelting while the high-skill smiths keep their stamina for crafting orders.
- While hardwood is above its keep floor (`hardwoodFloor`, default 4), the planner keeps yielding the **hardwood → charcoal** refine step before any smelt step. `RunBlacksmithingNow` executes it click by click (up to `maxActionsPerRun` per call) and the stamina loop calls it again until the wood or the low-skill stamina is gone. This is the automatic multi-click Refine action.
- Currency management comes before grunt work: when the party has no smeltable weapons, the loop resupplies (teleport travel to the next town, buy the most expensive affordable weapons above `resupplyGoldFloor`) before refining or waiting.

## Item authorship and hero quality of work

- Every weapon a hero smiths gets the maker and the hero's smithing level at craft time in its title: **`<base title> forged by <Hero Name> (Smithing <level>)`**. The title itself carries the authorship and the level, so the player can tell who made each weapon and what level they were when they made it, without opening a separate report.
- The hook is a Harmony postfix on `CraftingCampaignBehavior.CreateCraftedWeaponInternal` (`BlacksmithItemAuthorshipPatches`), which covers free-build and crafting-order weapons. `BlacksmithItemAuthorshipService.ApplyAuthorship` renames the item through the crafting behavior and `ItemObject.Name`.
- Every authored item appends a record to `BlacksmithGuild_BlacksmithItemAuthorshipLog.jsonl`: hero, hero id, item id, authored title, quality (`ItemQuality`), quality rank, modifier, value, tier, crafting skill, difficulty, campaign day and UTC time.
- `BlacksmithGuild_BlacksmithItemAuthorship.json` summarizes the log: per-hero `itemsCrafted`, `averageQualityRank`, `bestQuality`, `latestQuality`, `qualityCounts`, `qualityOverTime`, `qualityTrend` and `qualityRankDelta`. This tracks each hero's quality of work over time. It also scans the party inventory for crafted items and reports `hasAuthorshipTitle` and `makerFromLedger`.
- `Smithing.cmd authorship` prints the authorship and quality summary through the single entry point.

## Hostile towns are never lifecycle targets (governance)

A settlement whose faction is at war with the player faction has **no town options**. The game only opens the hostile gate menu `town_outside` (approach the gates, disguise, besiege, leave). No smithy, no trade, no crafting order, no wait menu. Every relevant lifecycle enforces this through `HostileSettlementGuard.IsHostileToPlayer` (`src/BlacksmithGuild/DevTools/HostileSettlementGuard.cs`):

- **Blacksmithing loop:** `FindNearestTown` skips hostile towns and the current settlement. When the loop wakes at a `town_outside` gate menu (a hostile town arrival, not an operator screen), it leaves the gate and travels to the nearest friendly town; it does not abort. The wait/decide/run phases need the `town` menu, so they only run in a friendly town.
- **Crafting orders:** `FindBestDaggerOrder` skips orders in hostile towns (including the quest order fallback), and `TryStartTravelToOrderTown` refuses a hostile order town.
- **Resupply:** `BlacksmithingResupplyService.EnumerateOffers` returns no offers for a hostile town.
- **Auto travel:** `AutoTravelService` (command `AutoTravel:<town>` and `TryStartTravelToSettlement`) blocks a hostile destination with a clear message and emits `TravelBlocked`.

## Travel uses the teleport system

- The loop never travels to a town whose faction is at war with the player; it picks the nearest friendly smithy town. See "Hostile towns are never lifecycle targets (governance)" above.
- When the loop must travel to a new city (initial smithy town or resupply town), it leaves the current town menu, then calls the operator teleport system first: `TeleportService.TryTeleportTo(target.StringId)`. Teleport moves the party to the settlement gate at once, so game time is not spent on the road.
- If teleport is blocked, the loop falls back to `AutoTravelService.TryStartTravelToSettlement`. Both outcomes are recorded in the loop report `travels` array with `method` = `teleport` or `auto_travel`.
- Resupply buys all smeltable weapons that smelt in this build: one-handed, two-handed and polearm types, plus the thrown/ranged column (daggers, javelins, throwing axes, throwing knives) when the item has a crafting-template weapon design (`SmithingLootWeaponScanner.HasSmeltableWeaponDesign`). It never buys arrows, bolts, shields, bows or crossbows because native smelting throws a null reference on them (no crafting template). The crash guard sits in `SmithingSmeltApi.IsSmeltable` and in the scanner.
- Bought weapons are smelted before the loop travels again: the loop waits for stamina when needed, and it starts another resupply travel only when no smeltable work exists even with every smith at full stamina, a smith can act, and 60 real seconds passed since the last resupply visit.
- The loop report also carries an `authorship` block with the authorship report path, title rule, patch state and authored item count.

## Continuation across the land and across lifecycles (Strangler-coded)

The loop continues across towns and across lifecycles in code, not through an agent or script loop that restarts it. Contract block: `continuationRules` in `.tbg/workflows/blacksmithing-stamina.contract.json`.

- **Armed autopilot.** `Smithing.cmd start` arms the coded autopilot (`BlacksmithingAutopilotService`, report `BlacksmithGuild_BlacksmithingAutopilot.json`); `Smithing.cmd abort` disarms it. The armed flag is persisted to the report file, so it survives a close and relaunch.
- **Continuation rule.** While armed and the loop is not running, the mod restarts the loop in code after the finish cooldown: `Aborted` (operator yield) 15 s, `Blocked` 10 s, `Complete` 10 min, default 10 s. The restart needs a stable safe surface for at least 4000 ms: the campaign map, or the town menu (`town` or `town_outside`) of a friendly town. It never starts over an operator screen, map menu, conversation, trade, smithy, battle, or mission.
- **Focus rule.** In tandem mode the autopilot may restart when Bannerlord is focused with at least 3000 ms of system input idle (it only iterates at the settlement and never travels). In auto mode it restarts only when Bannerlord is unfocused (the operator is on another screen or app); foreground is operator-driven travel. Operator input on the other screen never interrupts the loop on Bannerlord's screen. While the loop is running, foreground operator input pauses it in every mode and resumes after idle on a legal surface.
- **Reload and resume.** After the ForgeReload save-close, relaunch and resume, the armed autopilot restarts the loop by itself when the campaign is ready and on a safe surface. No agent or script loop is needed.
- **Order completion in the loop.** In `Decide` the loop completes a satisfiable dagger order in its order town (`CraftingOrderService.TryRunLoopOrderCompletion`): the quest dagger order first, then any friendly town's dagger order whose unlocked parts satisfy it (`GetSatisfiableDaggerTarget`, cached 5 s; the first satisfiable target is picked, not only the alphabetically first order). When the satisfiable order is in another friendly town, the loop travels there first (`GetLoopOrderTown` → `TryStartOrderTravel`, same 60 s cooldown as resupply, enforced by `OrderTravelCooldownElapsed` and `_orderTravelLastUtc`; order travel arrives in `Decide` via `_orderTravelActive`, not in `Resupply`). The report mode is `loop-complete` with the loop source (`BlacksmithingAutopilot` when the autopilot drives it). A separate `Smithing.cmd complete-order` step between loop cycles is no longer needed.
- **Special Weapon Order pickup and handover in the loop.** On every friendly town visit in `Decide`, `TryAcceptSpecialWeaponOrderInTown` checks the town's gang leader notables for an available `GangLeaderNeedsSpecialWeaponsIssue` and starts it in code (`IssueManager.StartIssueQuest` plus the native `QuestAcceptedConsequences`) when no Special Weapon Order is active and the native conditions hold (relation at least -10, not at war, Crafting 30+). This happens by default during town traversal, not through a human conversation gate; the report mode is `issue-accepted`. When all requested daggers are complete, the native quest sets `_currentCraftingOrder` to null and waits for a conversation with the quest giver. The loop does not leave that return as a human gate: `IsDaggerQuestReadyForTurnIn` detects the completed-order state, `GetLoopOrderTown` returns the quest giver's friendly town if the party is elsewhere, and `TryRunLoopOrderCompletion` calls `TryCompleteDaggerQuestTurnIn` on arrival. That invokes the quest's native `SucceedQuest` (relation +8, power +15, success log) and writes the report with mode `quest-turn-in`. The loop also completes all six daggers by itself in the quest giver's town; no manual talk or `complete-order` call is needed.
- **Trading lifecycle in the town traversal loop.** On every town visit (`TickLoopDecide` → `RunTownTradePassForVisit`, once per town per loop run) the loop runs `TownTradeService.TryRunTownTradePass`: it evaluates the party's trade goods against the town and sells a stack only when the item's native price color is **red**. The red rule is the game's own `SPItemVM.GetProfitTypeFromDiff` / `UpdateProfitType` logic, replicated in `TradeProfitColorPolicy`: the native average purchase price is `-IPlayerTradeBehavior.GetProjectedProfit(element, sellPrice) + sellPrice` (the game's `TradeSkillCampaignBehavior` average), and red is the `HighProfit` band: average < sell price * 0.8 (sell price grossly above average). `Profit`, `Default`, `Loss` and `HighLoss` are never sold; an item with no native average purchase price has color `Default` and is never sold. The rule is enforced at the single sell chokepoint `MapTradeTradeActionReflection.TryExecuteSell`, which blocks any non-red sale and sells through the native `SellItemsAction.Apply` (seller-first: main party sells, settlement buys), verified by gold and inventory deltas and recorded as a proven trade iteration (`direction=sell`). **Town funds are taken at face value:** `Town.Gold` is read only, never edited (`ChangeGold` is never called), and a sale never exceeds the gold the town has at that time; the native sale moves the gold at the game's own price. The loop report carries a `trades` array (`settlement`, `townGoldBefore/After`, `heroGoldBefore/After`, `redCandidates`, `soldUnits`, `sold`, and `evaluated` with each good's `owned`, `sellPrice`, `averagePrice`, `nativeProfitType`, `redPrice`, `sold`) and `policy.tradeRule`.
- **Weapon valuation and settlement sale prices.** `WeaponValuationService` separates native base value (`ItemObject.Value`, `Worth`) from the actual settlement quote (`Town.GetItemPrice(item, party, isSelling: true)`). Native value grows as `100 * 2.75^tierf`, where crafted `tierf` blends the damage/speed/length melee score, piece tiers and metal grade. A weapon sale then applies the non-trade sell penalty `1.5 + max(0, tierf - 1) * 0.25`, Trade skill/perk modifiers and a town category price factor clamped to `0.8..1.3`; towns therefore pay different prices for the same base value. `ForgeRecipeEconomics` ranks with a real `Crafting.GenerateItem` preview, `ForgeAdvisor` uses the settlement sell estimate for net profit, and `TownTradeService` gates ladder sales on the real quote fitting town gold. The exact formulas are in `docs/conventions/weapon-valuation-and-settlement-prices.md`.
- **High-value weapon specifications and reconciliation.** `HighValueSpecificationService` samples every crafting template, piece combination and Size slider (`60..140`, step `5`, two passes) with native preview items, ranks by native Worth (`ItemObject.Value`), reconciles baseline/town sell quotes, material cost, design difficulty and value ratios, and codifies the most expensive observed and sampled specifications. Run it read-only with `Smithing.cmd specs [maxEvaluations] [topCount]` (native console `tbg.high_value_specs`); it writes `BlacksmithGuild_HighValueSpecifications.json` and updates `.tbg/workflows/blacksmithing-high-value-specifications.catalog.json`. `CraftingOrderService.FindBestDesign` and `LadderWeaponForgeService.FindClosestDesign` reuse the codified specs before their own search. Full rule: [`blacksmithing-high-value-specifications.md`](blacksmithing-high-value-specifications.md).
- **Named weapon price ladder.** `NamedWeaponPriceLadder` gives the money side of the trading lifecycle for towns with any fund level at face value: targets 5k, 10k, 20k, 30k, 40k, 50k ... stepping +10k up to 1,000k, deterministic names (`Guild Edge 5K`, `Guild Edge 10K`, `Guild Edge 20K`, ...), `SelectTargetForTownFunds(townGold)` (highest nominal base target that fits town gold, target <= town gold; this is a planning helper because the actual sell quote is lower) and `SelectRedTarget(averageValue)` (smallest target in the native red band: average < target * 0.8). Crafted designs target native base value, and the semantic title records both `Worth` (native base value) and `Sells` (native town quote, with the town name); the ladder report records both values.
- **Right-side notification discipline and clear-all.** Right-side map notifications are reserved for the most significant events: Party Rescue, Named Ladder forged, Blacksmithing forged or failed runs, Trade Route `mission_done`, and any warn/critical/fail notice. Routine rest, town trade, trade-circuit stops and route next-stop steps stay in the granular activity trace, `BlacksmithGuild_ActivityTrace.jsonl`, the lifecycle receipt JSON files and the native console (`tbg.activity_log [tail [count] | status | help]`); they do not add right-side icons or message-feed notices. Duplicate right-side notices within 10 seconds are suppressed and the mod keeps at most **6** TBG right-side notices visible (the oldest TBG notice is removed). The operator can clear the whole pile in one action with the native console `tbg.notifications clear` (all right-side notices), `tbg.notifications clear tbg` (TBG notices only), `tbg.notifications status`, or the hotkey **Ctrl+Alt+U** (clears all right-side map notifications through the native `MapNotificationVM.RemoveAllNotifications`).
- **Readback.** The loop report carries an `autopilot` block: armed, source, autoStarts, operatorYields, lastDecision, lastDecisionReason, safeSurfaceReason, gameForeground, systemIdleMs. `Smithing.cmd status` prints it.

## Single entry point (enforced)

All agents, harnesses and lifecycles use **`Smithing.cmd`** (`scripts/tbg/Invoke-TbgSmithing.ps1`) for blacksmithing and blacksmith stamina management. Direct mod commands outside `Smithing.cmd` are an error. `Smithing.cmd` passes `Invoke-InteropGate.cmd` first (lifecycle `blacksmithing-stamina`, primitive `BLACKSMITHING_LOOP`, entryPoint `Smithing.cmd`), and the gate holds with `HOLD_SMITHING_ENTRYPOINT_REQUIRED` or `HOLD_OPERATOR_NOT_IDLE`.

### Turn the life cycle on and off in game

The whole autonomous life cycle (town traversal, trading, blacksmithing, order completion, resupply and continuation) is one loop, and it is toggled in the game without a wrapper or an agent:

| Entry point | On | Off | Read |
|---|---|---|---|
| Native developer console (Alt + `) | `tbg.blacksmithing_loop on` (or `toggle`) | `tbg.blacksmithing_loop off` | `tbg.blacksmithing_loop status` |
| In-game hotkeys | **Ctrl+Alt+J** | **Ctrl+Alt+K** | — |
| Wrapper (agents and harnesses) | `Smithing.cmd start` | `Smithing.cmd abort` | `Smithing.cmd status` |

All three toggle the same loop and the same armed autopilot. `on` arms the coded continuation (`BlacksmithingAutopilotService`); `off` stops the loop, stops any town wait and fast-forward, and disarms the autopilot.

| Action | Command | Kind | Result |
|--------|---------|------|--------|
| `Smithing.cmd start` | `RunBlacksmithingLoopNow` | mutation, gate + idle | Runs the stamina loop: spend all usable stamina, wait for 100% or mission return, resupply when out of smeltables |
| `Smithing.cmd abort` | `AbortBlacksmithingLoopNow` | mutation, gate + idle | Stops the loop |
| `Smithing.cmd status` | read `BlacksmithGuild_BlacksmithingLoop.json` | read-only | Loop phase, cycles, waits, resupplies, lifecycle mode and pause state |
| `Smithing.cmd mode auto|tandem|toggle|status` | read/write `BlacksmithGuild_LifecycleMode.json` | config | Switch lifecycle mode (also native console `tbg.lifecycle_mode`) |
| `Smithing.cmd plan` | `PlanBlacksmithingNow` | read-only | `BlacksmithGuild_BlacksmithingPlan.json` with steps, forecasts and orders |
| `Smithing.cmd run` | `RunBlacksmithingNow` | mutation, gate + idle | Executes up to `maxActionsPerRun` planned Smelt/Refine steps, skipping failed smelt targets |
| `Smithing.cmd measure` | `MeasureStaminaRegenNow` | mutation, gate + idle | Measures in-town stamina recovery |
| `Smithing.cmd authorship` | read `BlacksmithGuild_BlacksmithItemAuthorship.json` | read-only | Item authorship titles (maker + Smithing level) and each hero's quality of work over time |
| `Smithing.cmd orders` | read `BlacksmithGuild_CraftingOrders.json` | read-only | Crafting orders, the gang leader dagger mission and delivery results |
| `Smithing.cmd order-inspect` | `InspectCraftingOrdersNow` | read-only | Writes the crafting orders report with required stats, unlocked and locked pieces |
| `Smithing.cmd complete-order` | `CompleteDaggerOrderNow` | mutation, gate + idle | Searches unlocked pieces + slider scales, crafts the dagger through the native order path and delivers it; travels to the order town by teleport first |
| `Smithing.cmd research` | `ResearchDaggerPartsNow` | mutation, gate + idle | Dagger part research: craft daggers from the newest (highest-tier) unlocked pieces (highest-skill smith), then smelt them (lowest-skill smith). Both native calls grant research points, so locked dagger parts unlock lowest tier first. Up to 8 actions per call. Research daggers get a semantic title before the craft finishes |
| `Smithing.cmd doctrine` | read `.tbg/workflows/blacksmithing-design-doctrine.contract.json` | read-only | Single entry point for the design and naming doctrine: newest parts unlock parts, order parts are chosen by stats (not newest), Size slider sweep, and pre-Done semantic naming with video provenance |

### Dagger part research (craft-and-smelt)

When the unlocked dagger parts cannot satisfy the gang leader dagger order, the loop and `Smithing.cmd research` build daggers from the **highest-quality unlocked piece per slot** in free-build mode (`CraftingCampaignBehavior.CreateCraftedWeaponInFreeBuildMode`), then smelt each one (`CraftingCampaignBehavior.DoSmelting`). Both calls add research points for the Dagger template, so `OpenNewPart` unlocks the lowest-tier locked part. The smith with the best Smithing skill and enough stamina crafts; the smith with the lowest Smithing skill and enough stamina smelts, so the grunt work levels the weakest smith. Each craft-and-smelt pair returns part of the materials, so the next dagger can be built from the same stock. The loop runs one craft+smelt step per decide (after resupply) while materials and stamina allow. It stops when `FindBestDesign` satisfies the active order or when no locked dagger parts remain, so unlocked parts also serve future dagger orders. When every dagger part is unlocked, `FindResearchTemplate` moves research on to the next weapon type in `ResearchTemplateOrder` in the operator's focus order — **Dagger → Pike → Javelin → two-handed weapons (`TwoHandedSword`, `TwoHandedAxe`, `TwoHandedMace`) → polearms (`TwoHandedPolearm`) → the rest (`OneHandedSword`, `OneHandedAxe`, `Mace`, `ThrowingAxe`, `ThrowingKnife`)** — that still has locked parts, with the same craft-and-smelt step. Resupply reads the focus template (`CraftingOrderService.GetResearchFocusTemplateId`) and buys weapons of that template first so the smelted volume raises the likelihood of unlocking parts of that type. The `research` block in `BlacksmithGuild_CraftingOrders.json` records `template`, `runs`, `crafted`, `smelted`, `unlockedParts`, `satisfiableNow`, `queuedDaggers` and `lastDetail`.

## Design doctrine: sliders, part choice and semantic naming before Done

Full doctrine and video provenance: [`blacksmithing-design-doctrine.md`](blacksmithing-design-doctrine.md) and `.tbg/workflows/blacksmithing-design-doctrine.contract.json`. Read it through `Smithing.cmd doctrine`.

- **Unlock with the newest parts.** Research (craft-and-smelt) uses the newest unlocked piece per slot to earn research points and unlock locked parts, lowest tier first.
- **Choose order parts by stats, not by newest.** The newest part is not always the best part: the older Faceted Oval Dagger Guard gave Swing Cut Damage 34 while the newer Broad-Armed Dagger Guard gave 32. `FindBestDesign` now ranks every unlocked piece by order stat contribution (`OrderPieceContribution`: swing cut and thrust pierce damage weigh 3x, other stats 1x; tier is only a tie-breaker), keeps up to `MaxPiecesPerSlot = 10` older parts per slot and searches up to `MaxCombos = 6000` combinations.
- **Size slider.** The headless planner sweeps piece scales in `60..140` with `ScaleStep = 5` via coordinate ascent to maximize the order satisfaction margin, matching the in-game Size slider procedure.
- **Semantic title before Done.** Crafted weapons carry semantic metadata in the title itself, set on the design and crafting logic before the craft finishes: `<Template> [Order] | Client: <owner> | <StatLabel crafted/required; ...> | Pieces: <p1>+<p2>+<p3>+<p4> | Size: <s1/s2/s3/s4>` (or `[Research]` with pieces and size). `ForgeDesignDoctrine.BuildSemanticOrderTitle` / `BuildSemanticResearchTitle` build it; the item-authorship hook then appends ` forged by <Hero Name> (Smithing <level>)`. Deliveries in `BlacksmithGuild_CraftingOrders.json` record both `title` and `semanticTitle`. In the live game UI the naming opportunity is the name text box on the **"Weapon Crafted!"** dialog at bottom-left, typed before pressing **Done**.

The machine-readable rule set is `.tbg/workflows/blacksmithing-stamina.contract.json` (plus the design doctrine contract), checked by `scripts/tbg/Test-TbgBlacksmithingStamina.ps1`.

## Files

- `src/BlacksmithGuild/Smithing/BlacksmithingModels.cs` — game-free state, policy, step and plan shapes.
- `src/BlacksmithGuild/Smithing/BlacksmithingConfig.cs` — target/policy file reader.
- `src/BlacksmithGuild/Smithing/BlacksmithingAlgorithm.cs` — deterministic planner.
- `src/BlacksmithGuild/Smithing/BlacksmithingStateBuilder.cs` — live campaign snapshot.
- `src/BlacksmithGuild/Smithing/BlacksmithingService.cs` — commands, bounded runner and report.
- `src/BlacksmithGuild/Forge/SmithingForgeApi.cs` — Forge-tab read-only reflection (orders, templates, smelt yields, perks).
- `src/BlacksmithGuild/Forge/SmithingRefineApi.cs` — generalized refining formulas.
- `src/BlacksmithGuild/Smithing/BlacksmithingStaminaLoopService.cs` — stamina loop: full-stamina wait stop, mission-return interrupt, resupply phase, order completion and order-town travel.
- `src/BlacksmithGuild/Smithing/BlacksmithingAutopilotService.cs` — coded loop continuation: armed flag, safe surface, focus rule, cooldown, auto-restart across towns and reload/resume.
- `src/BlacksmithGuild/DevTools/OperatorModeService.cs` — shared lifecycle mode (`auto` / `tandem`), mode file, native `tbg.lifecycle_mode` toggle and 3000 ms operator input presence gate.
- `src/BlacksmithGuild/DevTools/TbgMapNotificationService.cs` — custom right-side notification VM, significance cap, duplicate suppression, native `tbg.notifications clear [tbg]` and Ctrl+Alt+U clear-all.
- `src/BlacksmithGuild/Smithing/BlacksmithingResupplyService.cs` — town weapon offers (price/tier/value/template/type), budgeted buying of all smeltable weapons (research-focus template first, then most expensive).
- `src/BlacksmithGuild/MapTrade/TradeProfitColorPolicy.cs` — native price color rule (SPItemVM.GetProfitTypeFromDiff, HighProfit/red = grossly above average) replicated from the game assembly.
- `src/BlacksmithGuild/MapTrade/TownTradeService.cs` — trading lifecycle for the town visit pass: evaluates trade goods, sells only red-price stacks, reads town gold at face value.
- `src/BlacksmithGuild/MapTrade/MapTradeTradeActionReflection.cs` — `TryExecuteSell` (native SellItemsAction, profit-only red gate, town gold face value) and `TryExecuteBuy`.
- `src/BlacksmithGuild/MapTrade/NamedWeaponPriceLadder.cs` — named weapon price ladder 5k, 10k, 20k, 30k, 40k ... +10k for town-fund matching at face value.
- `src/BlacksmithGuild/Forge/SmithingSmeltService.cs` — selected-hero, selected-weapon smelt.
- `src/BlacksmithGuild/Forge/BlacksmithItemAuthorshipService.cs` — `forged by <Hero Name> (Smithing <level>)` titles, authorship ledger and hero quality-over-time report.
- `src/BlacksmithGuild/Forge/CraftingOrderService.cs` — crafting order inspection, stat-ranked dagger design/slider search, semantic title before crafting, native order crafting and delivery.
- `src/BlacksmithGuild/Forge/ForgeDesignDoctrine.cs` — game-free semantic title builder and stat labels for `[Order]` and `[Research]` weapons.
- `src/BlacksmithGuild/Forge/HighValueSpecificationService.cs` — high-volume template/piece/slider reconciliation, codified catalog, and reuse API for order and ladder design search.
- `docs/conventions/blacksmithing-design-doctrine.md` — sliders, part choice, pre-Done naming and recorded video provenance.
- `src/BlacksmithGuild/Forge/BlacksmithItemAuthorshipPatches.cs` — Harmony postfix on `CraftingCampaignBehavior.CreateCraftedWeaponInternal`.
- `src/BlacksmithGuild/DevTools/TownTargetGuard.cs` — besieged-town guard: a town under siege opens the `join_siege_event` map menu, so the loop, resupply and orders never target it.
- `Smithing.cmd` / `scripts/tbg/Invoke-TbgSmithing.ps1` — the single enforced entry point for smithing and stamina management; the same loop is toggled in game by the native console `tbg.blacksmithing_loop on|off|toggle|status` and the hotkeys Ctrl+Alt+J / Ctrl+Alt+K.

## Strangler provenance

The life cycle follows the Strangler Pattern: what a human can do, the agent is taught to do; what the agent then does by rule becomes code; what is bounded but non-deterministic becomes a decision model; only the open-ended remainder stays with an agent. No step of the loop needs an operator click, an agent, or a wrapper.

| Step | Strangler class | Coded owner | Gate removed |
|---|---|---|---|
| Town traversal (nearest friendly town, teleport, gate menus, besieged towns skipped) | deterministic code | `BlacksmithingStaminaLoopService` + `TownTargetGuard` | agent picked the next town and clicked through maps |
| Blacksmithing (smelt, refine, wait, stamina) | deterministic code | `BlacksmithingAlgorithm` + `BlacksmithingService` | agent ran the smithy tabs |
| Trading (native red price only, town gold at face value) | deterministic code | `TownTradeService` + `TradeProfitColorPolicy` + `MapTradeTradeActionReflection.TryExecuteSell` | agent compared prices and clicked sell |
| Resupply (all smeltable types incl. daggers, javelins, thrown) | deterministic code | `BlacksmithingResupplyService` + `SmithingLootWeaponScanner` | agent bought weapons |
| Order completion and part research | deterministic code | `CraftingOrderService` loop hooks | agent called `complete-order` between cycles |
| Loop continuation across reload/resume | deterministic code | `BlacksmithingAutopilotService` | agent restarted the loop |
| Named weapon price ladder (5k, 10k, 20k ... +10k) | decision model (policy) | `NamedWeaponPriceLadder` | agent matched items to town funds |
| New weapon designs and novel failures | agent | open | open-ended research stays with agents |

All three entry points (`Smithing.cmd`, the native console `tbg.blacksmithing_loop`, the hotkeys) toggle the same loop. The governance rule is in [`strangler-decision-taxonomy.md`](strangler-decision-taxonomy.md); the provenance ledger is `artifacts/strangler/events.jsonl` via `Invoke-WorkflowStrangler.cmd`.

## Proof boundary

Build and pure-planner checks pass. Live game behavior (real stamina costs, real smelt yields, real order fields, real headless refinement across companions) is not proven by a build. `RunBlacksmithingNow` is gated and should be certified on a disposable save before use on a main save.
