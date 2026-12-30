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
- When no executable smeltable work remains, the loop enters the **Resupply** phase: it travels to the next unvisited town that has an affordable weapon, buys the most expensive affordable weapons (highest price, then tier, then value; `value` is the best proxy for parts and material yield), and smelts them. `resupplyGoldFloor` (default 1000) is kept in reserve; `resupplyMaxWeaponsPerTown` (default 12) bounds one visit. If no town has an affordable weapon, the loop finishes (`Complete`).
- **Resupply travel safety (native crash protection).** Resupply travel starts only when a smith can act (`canAct`) and at least **60 real seconds** (`ResupplyMinTravelIntervalSeconds`) passed since the last resupply visit completed. When every smith is below the lock, the loop waits for stamina instead of traveling. While the 60 seconds run, the loop idles in `Decide` (detail `resting after the last resupply visit`). This prevents the town-to-town churn (teleport, buy, smelt, teleport every ~2 s) that crashed the game on 2026-12-29; see `docs/incidents/2026-12-29-blacksmith-loop-native-crash.md`.
- A smelt target that fails with an engine exception (for example the NullReference seen on stacked ammo) is skipped for the rest of the loop instead of blocking the queue.

- **Operator-first: never fight the operator.** The operator can stop the wait or leave town at any time. If the operator closes the town wait, opens another screen (smithy, tavern, arena, character sheet, inventory), opens a map menu, or leaves the town, the loop stops at once (`Aborted`, "operator took over; loop yielded and stopped") and leaves the game exactly where the operator put it. It never re-enters the wait menu after the operator closed it and never forces the town menu over the operator's screen. `Smithing.cmd abort` always stops any town wait and fast-forward, even if the loop already yielded.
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

## Travel uses the teleport system

- When the loop must travel to a new city (initial smithy town or resupply town), it leaves the current town menu, then calls the operator teleport system first: `TeleportService.TryTeleportTo(target.StringId)`. Teleport moves the party to the settlement gate at once, so game time is not spent on the road.
- If teleport is blocked, the loop falls back to `AutoTravelService.TryStartTravelToSettlement`. Both outcomes are recorded in the loop report `travels` array with `method` = `teleport` or `auto_travel`.
- Resupply buys only melee weapons that smelt in this build: one-handed, two-handed and polearm types. It never buys arrows, bolts, shields, bows or crossbows because native smelting throws a null reference on them.
- Bought weapons are smelted before the loop travels again: the loop waits for stamina when needed, and it starts another resupply travel only when no smeltable work exists even with every smith at full stamina, a smith can act, and 60 real seconds passed since the last resupply visit.
- The loop report also carries an `authorship` block with the authorship report path, title rule, patch state and authored item count.

## Single entry point (enforced)

All agents, harnesses and lifecycles use **`Smithing.cmd`** (`scripts/tbg/Invoke-TbgSmithing.ps1`) for blacksmithing and blacksmith stamina management. Direct mod commands outside `Smithing.cmd` are an error. `Smithing.cmd` passes `Invoke-InteropGate.cmd` first (lifecycle `blacksmithing-stamina`, primitive `BLACKSMITHING_LOOP`, entryPoint `Smithing.cmd`), and the gate holds with `HOLD_SMITHING_ENTRYPOINT_REQUIRED` or `HOLD_OPERATOR_NOT_IDLE`.

| Action | Command | Kind | Result |
|--------|---------|------|--------|
| `Smithing.cmd start` | `RunBlacksmithingLoopNow` | mutation, gate + idle | Runs the stamina loop: spend all usable stamina, wait for 100% or mission return, resupply when out of smeltables |
| `Smithing.cmd abort` | `AbortBlacksmithingLoopNow` | mutation, gate + idle | Stops the loop |
| `Smithing.cmd status` | read `BlacksmithGuild_BlacksmithingLoop.json` | read-only | Loop phase, cycles, waits, resupplies |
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

When the unlocked dagger parts cannot satisfy the gang leader dagger order, the loop and `Smithing.cmd research` build daggers from the **highest-quality unlocked piece per slot** in free-build mode (`CraftingCampaignBehavior.CreateCraftedWeaponInFreeBuildMode`), then smelt each one (`CraftingCampaignBehavior.DoSmelting`). Both calls add research points for the Dagger template, so `OpenNewPart` unlocks the lowest-tier locked part. The smith with the best Smithing skill and enough stamina crafts; the smith with the lowest Smithing skill and enough stamina smelts, so the grunt work levels the weakest smith. Each craft-and-smelt pair returns part of the materials, so the next dagger can be built from the same stock. The loop runs one craft+smelt step per decide (after resupply) while materials and stamina allow. It stops when `FindBestDesign` satisfies the active order or when no locked dagger parts remain, so unlocked parts also serve future dagger orders. The `research` block in `BlacksmithGuild_CraftingOrders.json` records `runs`, `crafted`, `smelted`, `unlockedParts`, `satisfiableNow`, `queuedDaggers` and `lastDetail`.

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
- `src/BlacksmithGuild/Smithing/BlacksmithingStaminaLoopService.cs` — stamina loop: full-stamina wait stop, mission-return interrupt, resupply phase.
- `src/BlacksmithGuild/Smithing/BlacksmithingResupplyService.cs` — town weapon offers (price/tier/value), budgeted buying of the most expensive weapons.
- `src/BlacksmithGuild/Forge/SmithingSmeltService.cs` — selected-hero, selected-weapon smelt.
- `src/BlacksmithGuild/Forge/BlacksmithItemAuthorshipService.cs` — `forged by <Hero Name> (Smithing <level>)` titles, authorship ledger and hero quality-over-time report.
- `src/BlacksmithGuild/Forge/CraftingOrderService.cs` — crafting order inspection, stat-ranked dagger design/slider search, semantic title before crafting, native order crafting and delivery.
- `src/BlacksmithGuild/Forge/ForgeDesignDoctrine.cs` — game-free semantic title builder and stat labels for `[Order]` and `[Research]` weapons.
- `docs/conventions/blacksmithing-design-doctrine.md` — sliders, part choice, pre-Done naming and recorded video provenance.
- `src/BlacksmithGuild/Forge/BlacksmithItemAuthorshipPatches.cs` — Harmony postfix on `CraftingCampaignBehavior.CreateCraftedWeaponInternal`.
- `Smithing.cmd` / `scripts/tbg/Invoke-TbgSmithing.ps1` — the single enforced entry point for smithing and stamina management.

## Proof boundary

Build and pure-planner checks pass. Live game behavior (real stamina costs, real smelt yields, real order fields, real headless refinement across companions) is not proven by a build. `RunBlacksmithingNow` is gated and should be certified on a disposable save before use on a main save.
