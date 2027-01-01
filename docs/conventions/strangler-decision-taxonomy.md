# Strangler decision taxonomy (all life cycles)

This is the governance rule for every TBG life cycle. It removes agent and operator judgement from steps that do not need it.

Contract: `.tbg/workflows/strangler-decision-taxonomy.contract.json` (`tbg.strangler-decision-taxonomy/v1`). Validator: `scripts/tbg/Test-TbgStranglerDecisionTaxonomy.ps1`. Related: [`workflow-strangler.md`](workflow-strangler.md) · [`boot-lifecycle.md`](boot-lifecycle.md) · [`execution-entry-points.md`](execution-entry-points.md) · [`interoperability-enforcement.md`](interoperability-enforcement.md).

## The law

1. **Deterministic -> code.** If the same observed input always maps to the same action, that action is code. It runs without agent judgement and without a human gate. The default budget for a deterministic launch response is **2000 ms** from detection.
2. **Non-deterministic -> decision model.** If the action needs bounded classification over fresh evidence, use a decision model. Give it a narrow input, a fixed output set, and a provenance record. Do not hand it to an agent or a person.
3. **Anything harder -> agent.** Only work that is neither deterministic nor a bounded decision model goes to an agent. Mark it with a Strangler `OBSERVED` annotation and move the next deterministic piece into code.
4. **No human gates.** Never ask the operator to press a button, confirm a dialog, or approve a deterministic step. A known launcher dialog is never `operator_action_required`. Operator-owned facts (the operator saved, the operator is idle, the Mods checkbox) are inputs to code, not clicks the operator must perform for automation. A fail-closed `HOLD_*` is a safety stop, not a request for a human click.

## Determinism is measured by the input

A step is deterministic when the observed state selects one action by rule. Examples: a visible CAUTION dialog maps to `CLICK_CAUTION_CONFIRM`; a visible Module Mismatch dialog maps to `CLICK_MODULE_MISMATCH_YES`; a visible Safe Mode dialog maps to `CLICK_SAFE_MODE_NO`; a visible crash reporter maps to `CLICK_CRASH_REPORTER_NO`; a bound launcher window maps to `CLICK_LAUNCHER_PLAY` or `CLICK_LAUNCHER_CONTINUE`. The rule id is `TBG-BOOT-*` in `scripts/tbg/TbgBootPlanner.ps1`.

A decision model is bounded non-determinism: for example classifying an unrecognised surface into a fixed set of hold/yield states from fresh observation. It is not an agent prompt and not a human question.

An agent handles open research, design, and novel failures. It never handles a known launcher dialog.

## Live launcher wiring

The deterministic dialog host is `scripts/tbg/TbgLauncherDialogs.ps1` (`Get-TbgLauncherDialogDetection`, `Invoke-TbgLauncherDialogResponse`). It detects and clicks the known dialog in the launcher process and proves the dialog cleared within 2000 ms. TBG adds no new launcher dialog UI: the existing Module Mismatch warning is auto-confirmed (`Yes`) in the launch path and by the in-game `ModuleMismatchAutoConfirmService`; it is routed to a solution and never turns into an operator warning. Test fixtures are off-screen and are not product art.

`scripts/launcher-frozen-context-nav.ps1` (used by `Forge.cmd`, `ForgeContinue.cmd`, and `install-mod.ps1 -Launch`) calls `Invoke-FrozenLauncherDialogSweep` before PLAY/CONTINUE, every 250 ms while waiting for spawn, and after spawn while waiting for Phase 1. Every response logs `LAUNCH_STATE=dialog_response ruleId=TBG-BOOT-04..07 dialog=... elapsedMs=... slaMs=2000`. A known dialog that cannot be cleared is `HOLD_LAUNCHER_DIALOG_UNRESPONDED`. `scripts/launcher-auto-nav.ps1` keeps its existing scoped UIA handlers for the same four dialogs on its launch path.

## Life cycle matrix

| Life cycle | Classification | Deterministic owner / rule |
|---|---|---|
| `launcher-start` | `DETERMINISTIC_CODE` | `Forge.cmd`, `ForgeContinue.cmd`, `install-mod.ps1 -Launch`, `launcher-frozen-context-nav.ps1`; boot rules `TBG-BOOT-00..15` |
| `launcher-dialogs` | `DETERMINISTIC_CODE` | `TbgLauncherDialogs.ps1` + `launcher-frozen-context-nav.ps1` + `launcher-auto-nav.ps1`; `TBG-BOOT-04..07`, 2000 ms SLA |
| `main-menu-new-campaign` | `DETERMINISTIC_CODE` | Mod quickstart (`MainMenuAutoLauncher`, `CampaignSetupStateTracker`); boot rule `TBG-BOOT-08` for attach Default Start |
| `blacksmithing-stamina` | `DETERMINISTIC_CODE` | `Smithing.cmd` + `BlacksmithingStaminaLoopService` + native console / hotkey toggle |
| `game-screen-config` | `DETERMINISTIC_CODE` | `TbgDisplaySettings.ps1` `SET_GAME_SCREEN` write only while no Bannerlord instance or launcher runs |
| `hideout-pinning` | `DETERMINISTIC_CODE` | `Pin-Hideout.cmd` + hideout pin services |
| `tbg-computer-use` | `DETERMINISTIC_CODE` | `ComputerUse-Tbg.cmd` + `TbgComputerUse.ps1` under `Invoke-TbgInteropGate` |
| `character-creation` | `DETERMINISTIC_CODE` | Mod character-build automation and `RunCharacterBuildAttach.cmd`; no manual picks |
| `campaign-map` | `DETERMINISTIC_CODE` | Mod campaign governors and command inbox; computer use only through the interop gate |
| `blacksmithing-stamina-loop` | `DETERMINISTIC_CODE` | `Smithing.cmd` for agents; native console `tbg.blacksmithing_loop on / off / toggle / status` and hotkeys Ctrl+Alt+J / Ctrl+Alt+K in game; `BlacksmithingStaminaLoopService` + `BlacksmithingAutopilotService` |
| `town-trading-red-price` | `DETERMINISTIC_CODE` | `TownTradeService` + `TradeProfitColorPolicy` + `MapTradeTradeActionReflection.TryExecuteSell`; native red price only, town gold at face value |
| `town-target-guard` | `DETERMINISTIC_CODE` | `TownTargetGuard.IsBesieged` + `HostileSettlementGuard.IsHostileToPlayer`; hostile and besieged towns are never targets |
| `siege-arrival-menu-leave` | `DETERMINISTIC_CODE` | `TownTargetGuard.TryDismissSiegeArrivalMenu` (native leave option) + `BlacksmithingStaminaLoopService.LeaveSiegeArrivalMenuInLoop`; loop leaves `join_siege_event` and goes to a non-besieged town |
| `war-response-sieges-and-raids` | `DETERMINISTIC_CODE` | `WarResponseService`: owned siege (`IsUnderSiege`/`SiegeEvent`) and village raid (`MapEvent.IsRaid`) detection, travel, defender option (`TryChooseDefenderSide`), encounter attack; toggle `tbg.war_response` |
| `settlement-build-queue-on-visit` | `DETERMINISTIC_CODE` | `SettlementBuildQueueService`: owned settlement visit fills an empty queue by need score (native `ChangeCurrentBuildingQueue`) and sets the daily default (Train Militia unless garrison full, then Festival and Games, Irrigation or Housing; native `ChangeDefaultBuilding`); toggle `tbg.build_queue` |
| `battle-orders-deployment-skein-charge-circle-reinforce` | `DETERMINISTIC_CODE` | `BattleOrderService` + `BattleOrderMissionBehavior`: all formations (including horse archers) take Skein (F2/F6), then SelectAllFormations + Charge; on first enemy contact switch to Circle + Charge; Charge again on reinforcements; in a siege assault hold fire on the approach and unleash FireAtWill + Charge between 1/3 and 1/2 inside the walls (progress 0.38, contact Circle switch skipped); `AutoDeployFormationClasses` presses Ready automatically once the deployment configuration is complete; toggle `tbg.battle_orders` |
| `named-weapon-price-ladder` | `QUALIFIED_DECISION_MODEL` | `NamedWeaponPriceLadder`; fixed 5k, 10k, 20k ... +10k targets matched to town funds at face value |
| `menus-dialogs` | `DETERMINISTIC_CODE` | Scoped current-screen affordance rules in `TbgInterop` (`HOLD_UI_CONTROL_DISABLED`, `YIELD_OPERATOR_DIALOGUE_ACTIVE`) |
| `session-stop` | `DETERMINISTIC_CODE` | `ForgeStop.cmd` soft stop; `ForgeStop.cmd force` is human-only emergency authority |
| `restart-reload` | `DETERMINISTIC_CODE` | `ForgeReload.cmd` closes on 3000 ms operator idle + fresh status + the operator's own fresh save (never `TBG_AI_AUTHORED_*`), resumes that save, no authorization file and no goal-set gate; all dialog handling is code |
| `upstream-contract-walk` | `QUALIFIED_DECISION_MODEL` | `Invoke-MoonWakeContract.cmd` read-only contract adapter; MoonWake stays read-only |
| `git-evidence-commit-push` | `DETERMINISTIC_CODE` | Git hooks and validators; no human gate |
| `closeout-report` | `QUALIFIED_DECISION_MODEL` | Parent-objective closeout evaluator in `TbgInterop`; never claims completion on close |

## Strangler provenance (one entry point per life cycle)

The Strangler Pattern removes the human gate in three moves: what a human can do is taught to the agent, the agent's deterministic work becomes code, and the bounded non-deterministic part becomes a decision model. Only the open-ended gap stays with an agent. Each life cycle therefore has one entry point that runs the deterministic path without an operator, an agent, or a wrapper:

- **Blacksmithing life cycle** (town traversal + trading + smithing + order completion + resupply + continuation, one loop): `Smithing.cmd start|abort|status` for agents and harnesses, native developer console `tbg.blacksmithing_loop on / off / toggle / status` and hotkeys Ctrl+Alt+J (on) / Ctrl+Alt+K (off) in game. See [`blacksmithing-algorithm.md`](blacksmithing-algorithm.md) §Single entry point and §Strangler provenance.
- **Boot and launcher**: `Forge.cmd`, `ForgeContinue.cmd`, `ForgeReload.cmd` (row `launcher-start`, `launcher-dialogs`, `restart-reload` above).
- **Single enforcement point**: `Invoke-InteropGate.cmd` before any game-session effect.

Every coded replacement records its maturity (`OBSERVED -> CODED -> TESTED -> SHADOW_PARITY -> HOST_CERTIFIED -> CUTOVER_APPROVED`) in `artifacts/strangler/events.jsonl` through `Invoke-WorkflowStrangler.cmd`; see [`workflow-strangler.md`](workflow-strangler.md).

## Evidence and proof ceiling

Unit tests cover the planner truth table, the UIA dialog responder against a synthetic window, and the live-wiring source checks. The proof ceiling for the launch code is live launcher certification: one real `ForgeContinue.cmd` run that shows `LAUNCH_STATE=dialog_response`, `dialog_cleared`, `good_spawn`, and `hotkeys_ready` in `BlacksmithGuild_Launch.log`. Until that run is recorded, the launch wiring is `TESTED`, not `HOST_CERTIFIED`.
