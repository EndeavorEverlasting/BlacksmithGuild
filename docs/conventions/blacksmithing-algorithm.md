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

The default action stamina costs (refine 5, smelt 10, forge 15) are starting estimates. Each executed step records real before/after stamina and currency deltas in the report. Tune the costs in the config once the exact per-action numbers are confirmed.

## Decision priority

1. Available quest orders from gang leaders, artisans and merchants, in preferred-occupation order, then highest reward. A hero must meet the order's required skill.
2. Targeted currencies below their target amount. Refine formulas run first; smelt yields run when refining is not possible.
3. Targeted items to forge, with the highest-skill able smith.
4. Currency floors that must stay in reserve (charcoal and hardwood by default).
5. Smelt the lowest-tier loot weapon to keep metal currencies flowing.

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
  "preferDoubleRefreshFirst": false,
  "preferredQuestOccupations": ["GangLeader", "Artisan", "Merchant"],
  "targetedCurrencies": { "Charcoal": 20, "Iron": 10 },
  "currencyFloors": { "Charcoal": 2, "Hardwood": 4 },
  "targetedItems": ["Dagger"]
}
```

## Commands

| Command | Kind | Result |
|---------|------|--------|
| `PlanBlacksmithingNow` | read-only | `BlacksmithGuild_BlacksmithingPlan.json` with steps, forecasts and orders |
| `RunBlacksmithingNow` | mutation, risky gate | Executes up to `maxActionsPerRun` planned Smelt/Refine steps, re-reading state after each step |

Run: `.\forge.ps1 -Command PlanBlacksmithingNow -Wait` or `.\forge.ps1 -Command RunBlacksmithingNow -Wait`.

## Files

- `src/BlacksmithGuild/Smithing/BlacksmithingModels.cs` — game-free state, policy, step and plan shapes.
- `src/BlacksmithGuild/Smithing/BlacksmithingConfig.cs` — target/policy file reader.
- `src/BlacksmithGuild/Smithing/BlacksmithingAlgorithm.cs` — deterministic planner.
- `src/BlacksmithGuild/Smithing/BlacksmithingStateBuilder.cs` — live campaign snapshot.
- `src/BlacksmithGuild/Smithing/BlacksmithingService.cs` — commands, bounded runner and report.
- `src/BlacksmithGuild/Forge/SmithingForgeApi.cs` — Forge-tab read-only reflection (orders, templates, smelt yields, perks).
- `src/BlacksmithGuild/Forge/SmithingRefineApi.cs` — generalized refining formulas.
- `src/BlacksmithGuild/Forge/SmithingSmeltService.cs` — selected-hero, selected-weapon smelt.

## Proof boundary

Build and pure-planner checks pass. Live game behavior (real stamina costs, real smelt yields, real order fields, real headless refinement across companions) is not proven by a build. `RunBlacksmithingNow` is gated and should be certified on a disposable save before use on a main save.
