---
name: interoperability-enforcement
description: Enforce the MoonWake-standard interoperability contracts across all TBG lifecycles through Invoke-InteropGate.cmd and TbgSessionGuard.ps1 — operator-first 3 s idle/yield arbitration, yield during battle/mission/dialogue/trade/crafting/inventory, current-screen enabled-only UI affordances, never click disabled/grayed controls or NPC dialogue options, host-effect boundary, per-primitive window admission, hard-denied close/destructive primitives, no automation game termination, save-before-close, AI-authored save prefix TBG_AI_AUTHORED_, RGL console internal-transport-only never a user-facing overlay, parent-objective closeout refusal.
---

# Skill: interoperability-enforcement

**Single enforcement point:** `Invoke-InteropGate.cmd` (`scripts/tbg/Invoke-TbgInteropGate.ps1`) is the one gate every agent runs before a game-session effect. By default it probes the real operator input idle time (3000 ms threshold) and the live game status itself, and it ignores caller-supplied idle or game-screen claims for game-session primitives. `-UseSuppliedObservation` exists only for synthetic tests. Run the gate and obey its decision: `allowed=false` / `yield=true` means wait and rerun; `HOLD_*` (exit 2) means do not act and do not sidestep. Do not add a separate idle check.

## Use when

- Any TBG lifecycle acts on the shared desktop, the game or launcher window, or the game session (launcher start, launcher dialogs, New Campaign, character creation, campaign map, menus, stop, restart).
- The agent may choose and launch Bannerlord itself through the registered entry points (`Forge.cmd`, `ForgeContinue.cmd`, `RunCharacterBuildAttach.cmd`) when the operator is idle for at least 3000 ms and no Bannerlord instance is running; a different game on the host does not block; no separate workflow-contract grant is required; the interop gate is the single enforcement point.
- When the operator is active on another screen or app, agents and repo lifecycles continue: only Bannerlord game-session effects wait for the 3000 ms idle gate; other-app activity is not a Bannerlord session and does not stall repo work, builds, tests, commits, or non-game lifecycles. All agents and scripts keep other apps and games open: they never close, quit, or kill any app or game other than Bannerlord, and they never close the user's other game (for example The Sims 4).
- You are about to click, press a key, type, or move the pointer in Bannerlord: read fresh game status (`Get-TbgLiveGameActivityFromStatus`) and the current screen first; yield for battle/mission/dialogue/trade/crafting/inventory; bind one named visible enabled control; never click a disabled/grayed item or select an NPC dialogue option.
- Any lifecycle is about to close out, report done, or end the parent: run the closeout gate first.
- You need to know whether a primitive is allowed, held, or yielded for a lifecycle.
- You are changing computer-use governance, execution entry points, the MoonWake adapters, or the pre-push hook.
- Bringing TBG behaviour in line with MoonWake interoperability contracts (operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity).
- Running or changing a live console transport (`RGL_CONSOLE_TRANSPORT`), wrapper receipt path, or TBG Home live action: the RGL Command line console is internal transport only and hidden by default; default native actions use the hidden mod backend (`RunNativeConsoleCommands`), and only explicit `-ShowConsole` forces the visible RGL console, which must close after every command; user-facing receipts stay on the TBG console or in-game feed.

## Do not use when

- The action is a pure read-only file or artifact check with no desktop, session, or closeout claim.
- You intend the gate to click, close, launch, or mutate anything: the gate only decides.
- You intend to treat `RESUME_CANDIDATE` or idle presence as authority; a trusted host adapter still owns the effect.
- You intend to sidestep a `HOLD_*` by choosing another interface, or replay an unknown effect.
- You intend to click a disabled/grayed control, select an NPC dialogue option, or send input while the operator is in a battle, mission, dialogue, trade, crafting, or inventory screen.

## Read first

1. `AGENTS.md`
2. `docs/conventions/interoperability-enforcement.md` and `.tbg/workflows/interoperability-enforcement.contract.json`
3. `.tbg/workflows/operator-idle-interop.contract.json`, `.tbg/workflows/host-effect-boundary.contract.json`, `.tbg/workflows/desktop-window-admission.contract.json`, `.tbg/workflows/parent-objective-continuity.contract.json`
4. `docs/conventions/live-game-computer-use.md`, `docs/conventions/execution-entry-points.md`, `docs/conventions/blacksmithing-algorithm.md` (contract `.tbg/workflows/blacksmithing-stamina.contract.json`; single entry point `Smithing.cmd`), `docs/conventions/moonwake-contract-adapters.md`
5. `.tbg/skills/manifest.json`

## Owned scope

- Run `Invoke-InteropGate.cmd` (`scripts/tbg/Invoke-TbgInteropGate.ps1`) with a lifecycle request and act on its decision.
- Read and change the interoperability contracts, policy library `scripts/tbg/TbgInterop.ps1`, gate CLI, validator `scripts/tbg/Test-TbgInteropEnforcement.ps1`, and this skill.
- Update lifecycle docs and hooks so every lifecycle references the gate.
- Validate with `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgInteropEnforcement.ps1`.

## Forbidden scope

- Using computer use to close, quit, kill, or exit the game, launcher, or process (`HOLD_DESTRUCTIVE_PRIMITIVE_DENIED`).
- Closing or force-killing a running game through preflight, watchdog, F7, cert, or force-stop wrappers; soft `ForgeStop.cmd` never closes the game and `ForgeStop.cmd force` is human-only with interactive typed confirmation and 3 s idle.
- Stopping or restarting the game outside `ForgeStop.cmd` and the save-verified close gate (`SAVE_VERIFIED_CLOSE`: 3000 ms operator idle, safe screen, verified save). There is no human authorization file and no goal-set gate.
- Closing or reloading while the operator is active, on an unsafe screen, or without a verified save (fresh operator save or mod auto-save `TBG_AI_AUTHORED_Reload_*`). Hold with `HOLD_OPERATOR_NOT_IDLE`, `HOLD_OPERATOR_IN_PROGRESS`, or `HOLD_RELOAD_SAVE_REQUIRED` and do not close or restart the game.
- Creating a save from an AI agent, script, mod automation, or runner without the `TBG_AI_AUTHORED_` prefix, or renaming/overwriting a human save.
- Sending input while the operator is in a battle, mission, tournament, conversation, town dialogue, trade, crafting, or inventory (`YIELD_OPERATOR_IN_PROGRESS`, `YIELD_OPERATOR_DIALOGUE_ACTIVE`). Let the operator finish a battle first; then re-observe.
- Selecting an NPC dialogue option or conversation choice on the operator's behalf (`HOLD_OPERATOR_DIALOGUE_ACTION_DENIED`).
- Clicking a disabled or grayed-out control, or retrying it with Escape, Space, Enter, or another key (`HOLD_UI_CONTROL_DISABLED`). Prefer named visible affordances such as the town menu `Leave` item or the bottom-left ellipsis menu button; read the current screen before every activation (`HOLD_UI_AFFORDANCE_REQUIRED`).
- Treating idle presence, a safe `gameContext`, or a bound contract as authority.
- Skipping a `HOLD_*`, replaying an `UNKNOWN_EFFECT`, or claiming completion after closing the game.
- Opening or typing into the RGL Command line console directly, pinning it open, or using the RGL overlay as the user-facing receipt (`HOLD_RGL_CONSOLE_NOT_TBG_ROUTED`, `HOLD_RGL_OVERLAY_LEFT_OPEN`, `HOLD_RGL_OVERLAY_NOT_USER_FACING`).
- Writing inside the MoonWake checkout.

## Done gate

- The gate decision for each lifecycle action is recorded with its state and exit code.
- `Test-TbgInteropEnforcement.ps1` reports `PASS` and writes `artifacts/latest/interoperability/interoperability-enforcement.result.json`.
- Gameplay-context and UI-affordance proof: `Test-TbgInteropEnforcement.ps1` covers battle/mission, dialogue, trade, crafting, inventory yields; missing/unknown context holds; disabled/grayed, unknown, unobserved, and dialogue-option UI holds; and `Get-TbgLiveGameActivityFromStatus` maps synthetic status fixtures to the same activities. Live screen reading remains unproven.
- RGL console transport proof: `RGL_CONSOLE_TRANSPORT` policy checks pass; default wrappers use the hidden mod backend and never open RGL; `-ShowConsole` is the only explicit visible opt-in; wrappers/helper contain no `keepConsoleOpen` or pin-open path; RGL closes after every command; receipts route to TBG console or in-game feed; no RGL overlay remains over the game screen.
- `Test-TbgLiveGameComputerUse.ps1`, `Test-TbgExecutionEntryPoints.ps1`, `Test-TbgMoonWakeContractAdapters.ps1`, `Test-TbgSkillRouting.ps1`, `Test-TbgHarnessDoctrine.ps1`, `Test-TbgHarnessCompleteness.ps1` pass.
- The report names what remains unproven: live game close/restart behavior, real in-game human-input measurement, provider readback.
- `TbgSessionGuard.ps1` supplies `Get-TbgOperatorIdleMs`, `Get-TbgLiveGameActivityFromStatus`, `Assert-TbgNoRunningGameForAutomation`, `New-TbgAiAuthoredSaveName`, and `Assert-TbgAiAuthoredSaveName`; termination paths, game-input callers, and save authors use them.
