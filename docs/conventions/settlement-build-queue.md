# Settlement build queue on visit (autonomous life cycle)

`SettlementBuildQueueService` (`src/BlacksmithGuild/DevTools/SettlementBuildQueueService.cs`)
configures the owned town or castle the avatar visits. The blacksmithing loop calls it once
per town visit (`TickLoopResolve`, town menu). The war-response life cycle calls it on a
`town` menu visit. Deterministic code only.

## What it does on a visit (owned fortifications only)
1. **Build queue** — when the queue is empty and no project is in construction, it queues up
   to four available projects (not at max level) with the best need score:
   - food effect (`FoodProduction`, `FoodStock`, `FoodConsumption`) when food is low;
   - `Loyalty` when loyalty is low; `SecurityPerDay` when security is low;
   - `GarrisonCapacity`, `WallRepairSpeed`, `Militia` when the town is under siege;
   - then construction per day, prosperity, tax, tariff, influence and experience.
   A non-empty queue is never replaced.
2. **Daily default** (active when no project is under construction):
   - `Train Militia` while the garrison is not full (the operator's usual pick);
   - when the garrison is full and militia is already useful (>= 100, or >= garrison size),
     militia training is redundant and the service switches to the best alternative:
     Festival and Games (loyalty below 40 or falling), else Irrigation (food negative or
     food stock below 100), else Housing (prosperity).
   The default is changed through the native `ChangeDefaultBuilding` only when it differs.

Queue changes use the native `BuildingHelper.ChangeCurrentBuildingQueue`. Boosting a project
with gold (reserve) is not automated.

## Toggle and report
- Native console: `tbg.build_queue on | off | toggle | status | run | all`
  (`run` = current settlement, `all` = every owned fief now).
- Report: `BlacksmithGuild_SettlementBuildQueue.json` (`visits`, `lastSettlement`,
  `lastDetail`, `events`).

## Contract and validator
- Contract: `.tbg/workflows/settlement-build-queue.contract.json`
- Validator: `scripts/tbg/Test-TbgSettlementBuildQueue.ps1`
