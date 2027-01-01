# Boot lifecycle: deterministic game boot decisions

The boot surface is code. Agents do not judge what to click to boot Bannerlord: given one observed boot state, `Invoke-TbgBootPlan.cmd` returns the exact next coded primitive with a rule id, an interoperability gate decision, shadow-parity comparison, and a provenance record input. The launcher scripts (`scripts/launcher-auto-nav.ps1`, `scripts/launcher-frozen-context-nav.ps1`) implement the same rules; the planner is the single authority for which rule applies next.

Contract: `.tbg/workflows/boot-lifecycle.contract.json` (`tbg.boot-lifecycle/v1`). Planner: `scripts/tbg/TbgBootPlanner.ps1`. CLI: `Invoke-TbgBootPlan.cmd` (`-StateJson`, `-StateFile`, stdin, `-RecordProvenance`). Skill: `.tbg/skills/boot-lifecycle/SKILL.md`.

## Decision table (strict precedence)

| Rule | Condition on observed state | Outcome | State / primitive |
|---|---|---|---|
| `TBG-BOOT-00` | schema is not `tbg.boot-state/v1` or mode not play/continue/attach | HOLD (exit 1) | `HOLD_INVALID_STATE`, `NONE` |
| `TBG-BOOT-01` | mode not attach and game or launcher process running | HOLD (exit 2) | `BLOCKED_GAME_RUNNING`, `NONE` |
| `TBG-BOOT-02` | compatibility gate blocked and not operator manual-launch | HOLD (exit 2) | `BLOCKED_GAME_BUILD_UNVALIDATED`, `NONE` |
| `TBG-BOOT-03` | BlacksmithGuild not selected in LauncherData.xml | HOLD (exit 2) | `BLOCKED_MOD_NOT_ENABLED`, `NONE` |
| `TBG-BOOT-04` | crash reporter dialog visible | EXECUTE | `CLICK_CRASH_REPORTER_NO` |
| `TBG-BOOT-05` | Safe Mode dialog visible | EXECUTE | `CLICK_SAFE_MODE_NO` (No / Alt+N decline) |
| `TBG-BOOT-06` | Module Mismatch dialog visible | EXECUTE | `CLICK_MODULE_MISMATCH_YES` |
| `TBG-BOOT-07` | CAUTION dialog visible | EXECUTE | `CLICK_CAUTION_CONFIRM` |
| `TBG-BOOT-08` | mode attach and New Campaign start dialog visible | EXECUTE | `CLICK_NEW_CAMPAIGN_DEFAULT_START` |
| `TBG-BOOT-09` | game spawned | WAIT | `READY_HOTKEYS` (phase1Ready) or `WAITING_FOR_PHASE1_READY`, `NONE` |
| `TBG-BOOT-10` | operator manual-launch mode | WAIT | `OPERATOR_PLAY_CLICK_REQUIRED`, `NONE` |
| `TBG-BOOT-11` | launcher window target not bound | WAIT | `WAIT_LAUNCHER_WINDOW`, `NONE` |
| `TBG-BOOT-12` | launcher bound, load wait below 6000 ms | WAIT | `WAIT_LAUNCHER_LOAD`, `NONE` |
| `TBG-BOOT-13` | mode continue, click attempts below max (default 2) | EXECUTE | `CLICK_LAUNCHER_CONTINUE` |
| `TBG-BOOT-14` | mode play/attach, click attempts below max | EXECUTE | `CLICK_LAUNCHER_PLAY` |
| `TBG-BOOT-15` | click attempts exhausted without game spawn | HOLD (exit 2) | `CLICK_UNVERIFIED_HOLD` (`operator_action_required`), `NONE` |

Dialog precedence follows the observed dialog stack: crash reporter, Safe Mode, Module Mismatch, CAUTION. After any dialog click, re-observe and call the planner again. Never guess a window, never re-select a different launcher target, never click the Mods checkbox (operator authority).

## Existing script mapping

| Primitive | Existing implementation |
|---|---|
| `CLICK_CRASH_REPORTER_NO` | `Invoke-LauncherSafeModeAndCrashDialogs` / `ClickCrashReporterNo` in `scripts/launcher-auto-nav.ps1` |
| `CLICK_SAFE_MODE_NO` | `ClickSafeModeNo` in `scripts/launcher-auto-nav.ps1`; `Invoke-FrozenSafeModeDecline` (Alt+N) in `scripts/launcher-frozen-context-nav.ps1` |
| `CLICK_MODULE_MISMATCH_YES` | `Invoke-ModuleMismatchClick` / `ClickModuleMismatchYes` in `scripts/launcher-auto-nav.ps1` |
| `CLICK_CAUTION_CONFIRM` | `ClickCautionConfirm` in `scripts/launcher-auto-nav.ps1` |
| `CLICK_LAUNCHER_PLAY` / `CLICK_LAUNCHER_CONTINUE` | `Invoke-FrozenLauncherClick` in `scripts/launcher-frozen-context-nav.ps1`; launcher click path in `scripts/launcher-auto-nav.ps1` |
| `CLICK_NEW_CAMPAIGN_DEFAULT_START` | New Campaign start surface; prior sprint used agent screen judgement (see `docs/evidence/character-rules/aserai-trade-smith-commander/`) |

## Interoperability gate and effect boundary

Every EXECUTE primitive is a desktop click candidate on lifecycle `launcher-dialogs` (launcher surface: dialogs and PLAY/CONTINUE) or `main-menu-new-campaign` (attach Default Start). The planner sends a `tbg.interop-gate.request/v1` request (`primitive: CLICK`) to `Get-TbgInteropGateDecision` and maps the gate:

- `RESUME_CANDIDATE` -> plan state `EXECUTE_PRIMITIVE`, exit 0, candidate primitive only; the host adapter still owns the single bounded click with its 200 ms double check. `allowed` stays false to prevent callers from treating a decision as effect authority.
- yield states (`YIELD_OPERATOR_INPUT`, `WAIT_FOR_3000MS_IDLE`) -> outcome WAIT, state equals gate state, `yield: true`, candidate retained, exit 0; re-observe and re-poll.
- `HOLD_*` -> outcome HOLD, state equals gate state, exit 2; do not click.
- `ALLOW_READ_ONLY` is never returned for `CLICK`; if it ever is, it is handled as plan `EXECUTE_PRIMITIVE` with `allowed: true` only for read-only.

The planner never closes, stops, or kills anything; close and destructive primitives remain hard-denied to agents in every lifecycle.

## Shadow parity (Strangler graduation)

A recorded agent/manual action is supplied as `shadowObservedPrimitive` in the state. The planner returns `shadowParity: MATCH` when the manual action equals the planned primitive, `MISMATCH` otherwise, `NOT_RUN` when absent. A match on recorded fixtures is `TESTED` evidence, not live host certification: live host certification requires observing the deterministic path on the real launcher.

## Provenance

`Invoke-TbgBootPlan.cmd -RecordProvenance` appends a chained record (`stage: boot-decision`, `actorAuthority: DETERMINISTIC_CODE`, `ruleId: TBG-BOOT-*`, `effect: ONE_BOUNDED_CLICK_CANDIDATE_NOT_EXECUTED` for clicks) to `artifacts/provenance/lifecycle-provenance.jsonl` via `Invoke-LifecycleProvenance.cmd verify`.

## State input (`tbg.boot-state/v1`)

```json
{
  "schema": "tbg.boot-state/v1",
  "mode": "play",
  "parentRef": "issue-175",
  "preflight": { "gameOrLauncherRunning": false, "compatBlocked": false, "modSelected": true, "manualLaunch": false },
  "launch": { "targetBound": true, "loadWaitElapsedMs": 7000, "attempts": 0, "maxAttempts": 2 },
  "dialogs": { "crashReporter": false, "safeMode": true, "moduleMismatch": false, "caution": false, "newCampaignDefaultStart": false },
  "game": { "spawned": false, "phase1Ready": false },
  "observed": {
    "gameContext": { "activity": "LAUNCHER_DIALOG", "missionActive": false, "battleActive": false, "conversationActive": false, "dialogueActive": false, "tradeActive": false, "craftingActive": false, "inventoryActive": false, "operatorInProgress": false },
    "ui": { "controlName": "Safe Mode No", "controlState": "ENABLED", "actionKind": "BUTTON", "observedFromCurrentScreen": true }
  },
  "goalSet": { "authorizesComputerUse": true, "operatorSaved": false, "operatorIdle": false, "restartWithLatestMods": false },
  "target": { "processName": "TaleWorlds.MountAndBlade.Launcher", "foregroundPid": 44112, "intendedPid": 44112, "foregroundHwnd": "0x1A2B", "intendedHwnd": "0x1A2B" },
  "interop": {
    "sessionRef": "console-1", "nowMs": 1000, "priorInputEpoch": 7, "scope": "SHARED_SESSION",
    "observation": { "session_ref": "console-1", "sampled_ms": 900, "input_epoch": 7, "idle_ms": 3200, "session_state": "ACTIVE", "operator_hold": false }
  }
}
```

The planner takes `gameContext` and `ui` only from `observed.gameContext` and `observed.ui` in this state. It never fills in a safe activity, `controlState: ENABLED`, or `observedFromCurrentScreen: true` by itself. If the observation is missing, disabled, or reports an in-progress activity, the gate holds or yields and no click is proposed.

## Deterministic dialog dialogs are wired into the live launcher dispatch

Known launcher dialogs are no longer waiting for a human click. `scripts/tbg/TbgLauncherDialogs.ps1` (`Get-TbgLauncherDialogDetection`, `Invoke-TbgLauncherDialogResponse`) detects and clicks the known dialog in the bound launcher process with a **2000 ms** response SLA:

| Dialog | Rule id | Code click |
|---|---|---|
| Crash reporter | `TBG-BOOT-04` | `No` |
| Safe Mode | `TBG-BOOT-05` | `No` |
| Module Mismatch | `TBG-BOOT-06` | `Yes` |
| CAUTION | `TBG-BOOT-07` | `Confirm` |

`scripts/launcher-frozen-context-nav.ps1` (used by `Forge.cmd`, `ForgeContinue.cmd`, and `install-mod.ps1 -Launch`) calls `Invoke-FrozenLauncherDialogSweep` before PLAY/CONTINUE, every 250 ms while waiting for spawn, and after spawn while waiting for Phase 1. If a dialog is already on screen before the PLAY click, the dialog is cleared and the launcher waits for spawn instead of clicking PLAY behind the dialog. Every response logs `LAUNCH_STATE=dialog_response ruleId=TBG-BOOT-04..07 dialog=... click=... clicked=... cleared=... elapsedMs=... slaMs=2000`. A known dialog that cannot be cleared is `HOLD_LAUNCHER_DIALOG_UNRESPONDED`; it is not an operator click gate. The host compiles under both Windows PowerShell 5.1 (`Forge.cmd`) and PowerShell 7. When the launcher is not the foreground window (for example another app covers it), the Confirm click is posted directly to the bound launcher window instead of sent as a real mouse click that would land on the covering window. After a dialog click, the clear check also accepts the window title change to the game title (`Singleplayer PID`), so a slow redraw does not count as an uncleared dialog. `scripts/launcher-auto-nav.ps1` keeps its existing scoped UIA handlers (`ClickCrashReporterNo`, `ClickSafeModeNo`, `ClickModuleMismatchYes`, `ClickCautionConfirm`) for the same four dialogs.

TBG adds no new launcher dialog art and no new warning screen. These are the existing vanilla dialogs, and they are routed to their solution in code: the launcher path auto-confirms Module Mismatch (`Yes`), the in-game quickstart service `ModuleMismatchAutoConfirmService` auto-confirms the same inquiry when a new build is loaded, and the operator sees no confirmation gate. A new build must not present a module mismatch warning as an operator problem.

Governance: [`strangler-decision-taxonomy.md`](strangler-decision-taxonomy.md) — deterministic -> code, non-deterministic -> decision model, harder -> agent, no human gates.

## Proof ceiling and remaining gap

The planner is source-level deterministic policy with static tests and CLI fixtures. The UIA dialog host is tested against an off-screen synthetic WinForms window (never visible over the operator desktop) and is wired into the live launcher dispatch. The proof ceiling remains live launcher certification: one real `ForgeContinue.cmd` run that records `LAUNCH_STATE=dialog_response`, `dialog_cleared`, `game_spawned`, and `hotkeys_ready` in `BlacksmithGuild_Launch.log`. Until that run, the wiring is `TESTED`, not `HOST_CERTIFIED`.
