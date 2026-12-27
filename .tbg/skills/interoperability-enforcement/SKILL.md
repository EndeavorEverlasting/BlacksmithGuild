---
name: interoperability-enforcement
description: Enforce the MoonWake-standard interoperability contracts across all TBG lifecycles through Invoke-InteropGate.cmd and TbgSessionGuard.ps1 — operator-first 3 s idle/yield arbitration, host-effect boundary, per-primitive window admission, hard-denied close/destructive primitives, no automation game termination, save-before-close, AI-authored save prefix TBG_AI_AUTHORED_, RGL console internal-transport-only never a user-facing overlay, parent-objective closeout refusal.
---

# Skill: interoperability-enforcement

## Use when

- Any TBG lifecycle acts on the shared desktop, the game or launcher window, or the game session (launcher start, launcher dialogs, New Campaign, character creation, campaign map, menus, stop, restart).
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

## Read first

1. `AGENTS.md`
2. `docs/conventions/interoperability-enforcement.md` and `.tbg/workflows/interoperability-enforcement.contract.json`
3. `.tbg/workflows/operator-idle-interop.contract.json`, `.tbg/workflows/host-effect-boundary.contract.json`, `.tbg/workflows/desktop-window-admission.contract.json`, `.tbg/workflows/parent-objective-continuity.contract.json`
4. `docs/conventions/live-game-computer-use.md`, `docs/conventions/execution-entry-points.md`, `docs/conventions/moonwake-contract-adapters.md`
5. `.tbg/skills/manifest.json`

## Owned scope

- Run `Invoke-InteropGate.cmd` (`scripts/tbg/Invoke-TbgInteropGate.ps1`) with a lifecycle request and act on its decision.
- Read and change the interoperability contracts, policy library `scripts/tbg/TbgInterop.ps1`, gate CLI, validator `scripts/tbg/Test-TbgInteropEnforcement.ps1`, and this skill.
- Update lifecycle docs and hooks so every lifecycle references the gate.
- Validate with `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgInteropEnforcement.ps1`.

## Forbidden scope

- Using computer use to close, quit, kill, or exit the game, launcher, or process (`HOLD_DESTRUCTIVE_PRIMITIVE_DENIED`).
- Closing or force-killing a running game through preflight, watchdog, F7, cert, or force-stop wrappers; soft `ForgeStop.cmd` never closes the game and `ForgeStop.cmd force` is human-only with interactive typed confirmation and 3 s idle.
- Stopping or restarting the game outside `ForgeStop.cmd` and the restart gate (operator has saved, operator is idle, goal set includes restart).
- Creating a save from an AI agent, script, mod automation, or runner without the `TBG_AI_AUTHORED_` prefix, or renaming/overwriting a human save.
- Treating idle presence or a bound contract as authority.
- Skipping a `HOLD_*`, replaying an `UNKNOWN_EFFECT`, or claiming completion after closing the game.
- Opening or typing into the RGL Command line console directly, pinning it open, or using the RGL overlay as the user-facing receipt (`HOLD_RGL_CONSOLE_NOT_TBG_ROUTED`, `HOLD_RGL_OVERLAY_LEFT_OPEN`, `HOLD_RGL_OVERLAY_NOT_USER_FACING`).
- Writing inside the MoonWake checkout.

## Done gate

- The gate decision for each lifecycle action is recorded with its state and exit code.
- `Test-TbgInteropEnforcement.ps1` reports `PASS` and writes `artifacts/latest/interoperability/interoperability-enforcement.result.json`.
- RGL console transport proof: `RGL_CONSOLE_TRANSPORT` policy checks pass; default wrappers use the hidden mod backend and never open RGL; `-ShowConsole` is the only explicit visible opt-in; wrappers/helper contain no `keepConsoleOpen` or pin-open path; RGL closes after every command; receipts route to TBG console or in-game feed; no RGL overlay remains over the game screen.
- `Test-TbgLiveGameComputerUse.ps1`, `Test-TbgExecutionEntryPoints.ps1`, `Test-TbgMoonWakeContractAdapters.ps1`, `Test-TbgSkillRouting.ps1`, `Test-TbgHarnessDoctrine.ps1`, `Test-TbgHarnessCompleteness.ps1` pass.
- The report names what remains unproven: live game close/restart behavior, real in-game human-input measurement, provider readback.
- `TbgSessionGuard.ps1` supplies `Get-TbgOperatorIdleMs`, `Assert-TbgNoRunningGameForAutomation`, `New-TbgAiAuthoredSaveName`, and `Assert-TbgAiAuthoredSaveName`; termination paths and save authors use them.
