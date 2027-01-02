# War response and battle orders (autonomous life cycles)

This document defines two code-only life cycles (Strangler: deterministic code, no agent,
no model, no script loop). Both have one in-game toggle and a report file in the game folder.

## 1. War response — owned sieges and village raids

`WarResponseService` (`src/BlacksmithGuild/DevTools/WarResponseService.cs`) detects threats
to the player faction every tick (1 s real time):
- **Siege**: an owned town or castle with `Settlement.IsUnderSiege` or `SiegeEvent` set
  (`TownTargetGuard.IsBesieged`). Owned = player clan, or a clan of the player kingdom.
- **Village raid**: a live `MapEvent` with `IsRaid`, not `IsFinalized`, and `State != MapEventState.WaitingRemoval`
  (`WarResponseService.IsLiveRaid`), whose `MapEventSettlement` is an owned village. Ended raid events
  stay in `MapEventManager.MapEvents` for a while and must never be treated as threats; this stale
  event was the cause of the Bog Beth travel loop.

This is a critical-emergency path. It never teleports. It runs only while the operator is idle for 3000 ms (or Bannerlord is unfocused), and it never moves the main party during active operator input. Every trip asks the operator in the center trait-style inquiry (`trait_change` sound, title `Auto-Travel?`, Y = auto-travel, N = traverse naturally) and starts native map travel only when the auto-travel setting is explicitly on (default off) and the operator answers yes. A decline or setting off leaves the main party in place. When it runs, it:
1. picks a siege first, then a raid, and records `detected:<type>:<name>`;
2. requests auto-travel in the center prompt and moves the main party on the native map to that settlement for at most 30 s after approval;
3. uses the native menu options when the arrival menu opens:
   - owned siege -> `join_siege_event` defender option ("Break in to help the defenders",
     `TownTargetGuard.TryChooseDefenderSide`);
   - village raid -> the encounter attack option (`BattleStartService.TryStartEncounterAttack`);
   - any other `join_siege_event` (not an owned siege) -> native leave option.
4. revalidates the current target while any settlement menu is open; if the threat ended, it
   drops the target without touching the operator's menu.
5. after a 30 s travel timeout, suppresses that same settlement for a 60 s cooldown so an
   unreachable threat cannot redraw the party to the same place every tick.

The operator's own menus are never touched. The life cycle is on by default and can be
turned on or off in game with the native console: `tbg.war_response on | off | toggle | status`.
Auto-travel consent is documented in `docs/conventions/interoperability-enforcement.md` (section 3.7).
Report: `BlacksmithGuild_WarResponse.json` (`phase`, `targetName`, `autoTravelConsent`, `threats`, `events`).

## 2. Battle orders — per-type formations before Ready, circle on contact or kills, reinforcements, siege fire hold

`BattleOrderService` + `BattleOrderMissionBehavior`
(`src/BlacksmithGuild/Deployment/BattleOrderService.cs`), added to every mission from
`SubModule.OnMissionBehaviorInitialize`:
- On the deployment screen, `AutoDeployFormationClasses` fills missing formation classes
  (Infantry, Ranged, Cavalry, HorseArcher) so Ready unlocks. It then sets each formation
  arrangement by troop type before Ready: Cavalry takes Skein (`ArrangementOrderSkein`,
  the F2, F6 skein order), Ranged and HorseArcher (archery) take Loose
  (`ArrangementOrderLoose`), and Infantry takes Shield Wall (`ArrangementOrderShieldWall`).
- When Ready is enabled and the formation classes are complete, the mod presses Ready automatically after 750 ms (the native `ExecuteBeginMission` action), so the pre-battle configuration finishes and the battle begins at once. `tbg.battle_orders off` stops this auto start and the arrangements.
- When the operator presses Ready or Enter (`OnDeploymentFinished`), the mod applies the
  same per-type arrangements again (fallback for a manual Ready or no deployment screen).
- Then it selects all formations and gives Charge (`SelectAllFormations` +
  `SetOrder(Charge)`, the same effect as the F1, F1 charge order). The units charge at
  once, so the battle can auto-start while the men are already charging.
- In an open battle, the mod switches every formation to Circle (`ArrangementOrderCircle`)
  and gives Charge again when the units engage. It detects engagement two ways, checked
  every 250 ms after deployment finish: proximity (any active player-team agent within
  6.0 m of an active enemy-team agent), or a kill fallback (3 enemy kills when proximity
  is not detected, inside the 3 to 5 range). The units then encircle the enemy.
- When reinforcements arrive (player team unit count grows by 3 or more), it selects all
  formations again and gives Charge again, so new units engage at once.
- **Siege assault** (`Mission.IsSiegeBattle` and the player team is the attacker): at
  deployment finish the mod gives HoldFire together with Charge, so the men advance to the
  walls with their fire held. It measures progress from the attacker start position toward
  the defender start position. When the attacking force is a third to half inside the walls
  (progress 0.38, between 1/3 and 1/2), the mod gives FireAtWill and Charge again, so the
  men unleash at a safe point inside the walls. The contact switch to Circle is skipped in
  a siege assault. Reinforcement charges keep HoldFire while the fire hold is active. Siege
  defense keeps the normal orders.
- The mod never overrides later operator orders; it issues orders only once at deployment
  finish, once at the first contact switch (or siege fire release), and once per
  reinforcement batch.

Toggle: native console `tbg.battle_orders on | off | toggle | status` (on by default).
Report: `BlacksmithGuild_BattleOrders.json` (`enabled`, `ordersIssued`, `lastDetail`).

## 3. Reload rule for every life cycle

If the operator is active in Bannerlord (foreground), the life cycles wait for the 3000 ms
idle gate. Only when a new DLL must be installed does the flow save, close, install and
relaunch through the registered entry point (`ForgeReload.cmd`). If no install is needed,
the life cycle runs in place without save/close/relaunch.

## 4. Contract and validator

- Contract: `.tbg/workflows/war-response.contract.json`
- Validator: `scripts/tbg/Test-TbgWarResponse.ps1` (includes stale-raid, menu-revalidation and
  timeout-cooldown regression checks)
- Strangler rows: `docs/conventions/strangler-decision-taxonomy.md`
