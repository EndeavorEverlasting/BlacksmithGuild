---
name: interoperability-enforcement
description: Enforce the MoonWake-standard interoperability contracts across all TBG lifecycles through Invoke-InteropGate.cmd — operator-first 3 s idle/yield arbitration, host-effect boundary, per-primitive window admission, hard-denied close/destructive primitives, parent-objective closeout refusal.
---

# Skill: interoperability-enforcement

## Use when

- Any TBG lifecycle acts on the shared desktop, the game or launcher window, or the game session (launcher start, launcher dialogs, New Campaign, character creation, campaign map, menus, stop, restart).
- Any lifecycle is about to close out, report done, or end the parent: run the closeout gate first.
- You need to know whether a primitive is allowed, held, or yielded for a lifecycle.
- You are changing computer-use governance, execution entry points, the MoonWake adapters, or the pre-push hook.
- Bringing TBG behaviour in line with MoonWake interoperability contracts (operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity).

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
- Stopping or restarting the game outside `ForgeStop.cmd` and the restart gate (operator has saved, operator is idle, goal set includes restart).
- Treating idle presence or a bound contract as authority.
- Skipping a `HOLD_*`, replaying an `UNKNOWN_EFFECT`, or claiming completion after closing the game.
- Writing inside the MoonWake checkout.

## Done gate

- The gate decision for each lifecycle action is recorded with its state and exit code.
- `Test-TbgInteropEnforcement.ps1` reports `PASS` and writes `artifacts/latest/interoperability/interoperability-enforcement.result.json`.
- `Test-TbgLiveGameComputerUse.ps1`, `Test-TbgExecutionEntryPoints.ps1`, `Test-TbgMoonWakeContractAdapters.ps1`, `Test-TbgSkillRouting.ps1`, `Test-TbgHarnessDoctrine.ps1`, `Test-TbgHarnessCompleteness.ps1` pass.
- The report names what remains unproven: native Windows human-input proof, real host consumption in live scripts, provider readback.
