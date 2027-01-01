# War response and battle orders (autonomous life cycles)

This document defines two code-only life cycles (Strangler: deterministic code, no agent,
no model, no script loop). Both have one in-game toggle and a report file in the game folder.

## 1. War response — owned sieges and village raids

`WarResponseService` (`src/BlacksmithGuild/DevTools/WarResponseService.cs`) detects threats
to the player faction every tick (1 s real time):
- **Siege**: an owned town or castle with `Settlement.IsUnderSiege` or `SiegeEvent` set
  (`TownTargetGuard.IsBesieged`). Owned = player clan, or a clan of the player kingdom.
- **Village raid**: a `MapEvent` with `IsRaid` whose `MapEventSettlement` is an owned village.

When the operator is not playing (3000 ms idle gate while Bannerlord is in the foreground;
other-app activity never blocks), the service:
1. picks a siege first, then a raid, and records `detected:<type>:<name>`;
2. moves the main party to that settlement (teleport, auto-travel fallback) for at most 30 s;
3. uses the native menu options when the arrival menu opens:
   - owned siege -> `join_siege_event` defender option ("Break in to help the defenders",
     `TownTargetGuard.TryChooseDefenderSide`);
   - village raid -> the encounter attack option (`BattleStartService.TryStartEncounterAttack`);
   - any other `join_siege_event` (not an owned siege) -> native leave option.

The operator's own menus are never touched. The life cycle is on by default and can be
turned on or off in game with the native console: `tbg.war_response on | off | toggle | status`.
Report: `BlacksmithGuild_WarResponse.json` (`phase`, `targetName`, `threats`, `events`).

## 2. Battle orders — skein charge, contact switch to circle, reinforcements

`BattleOrderService` + `BattleOrderMissionBehavior`
(`src/BlacksmithGuild/Deployment/BattleOrderService.cs`), added to every mission from
`SubModule.OnMissionBehaviorInitialize`:
- On the deployment screen, `AutoDeployFormationClasses` fills missing formation classes
  (Infantry, Ranged, Cavalry, HorseArcher) so Ready unlocks.
- When the operator presses Ready or Enter (`OnDeploymentFinished`), the mod sets every
  formation to the Skein arrangement (`ArrangementOrderSkein`, the F2, F6 skein order).
  The horse archers are included.
- Then it selects all formations and gives Charge (`SelectAllFormations` +
  `SetOrder(Charge)`, the same effect as the F1, F1 charge order). The units charge at
  once, so the battle can auto-start while the men are already charging.
- When player units make contact with the enemy (any active player-team agent within 6.0 m
  of an active enemy-team agent, checked every 250 ms after deployment finish), the mod
  switches every formation from Skein to Circle (`ArrangementOrderCircle`) and gives
  Charge again, so the units encircle the enemy after the Skein contact.
- When reinforcements arrive (player team unit count grows by 3 or more), it selects all
  formations again and gives Charge again, so new units engage at once.
- The mod never overrides later operator orders; it issues Charge only once at deployment
  finish, once at the first contact switch, and once per reinforcement batch.

Toggle: native console `tbg.battle_orders on | off | toggle | status` (on by default).
Report: `BlacksmithGuild_BattleOrders.json` (`enabled`, `ordersIssued`, `lastDetail`).

## 3. Reload rule for every life cycle

If the operator is active in Bannerlord (foreground), the life cycles wait for the 3000 ms
idle gate. Only when a new DLL must be installed does the flow save, close, install and
relaunch through the registered entry point (`ForgeReload.cmd`). If no install is needed,
the life cycle runs in place without save/close/relaunch.

## 4. Contract and validator

- Contract: `.tbg/workflows/war-response.contract.json`
- Validator: `scripts/tbg/Test-TbgWarResponse.ps1`
- Strangler rows: `docs/conventions/strangler-decision-taxonomy.md`
