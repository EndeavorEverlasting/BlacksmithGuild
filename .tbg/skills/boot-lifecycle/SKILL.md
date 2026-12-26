---
name: boot-lifecycle
description: Codify what to click to boot Bannerlord through Invoke-TbgBootPlan.cmd — deterministic rule table for preflight holds, crash reporter, Safe Mode, Module Mismatch, CAUTION, PLAY/CONTINUE, attach Default Start, interop gate decision, shadow parity, and provenance.
---

# Skill: boot-lifecycle

## Use when

- Booting Bannerlord (Play, Continue, or Attach) and you need the exact next action instead of judging launcher dialogs on screen.
- A launcher dialog (CAUTION, Safe Mode, Module Mismatch, crash reporter), loading wait, PLAY/CONTINUE click, or attach New Campaign Default Start appears.
- You need to prove why a boot step was taken: rule id, interop gate state, shadow parity, provenance record.
- You are changing or extending the boot decision table or launcher click policy.

## Do not use when

- You intend to close, quit, kill, or force-stop the game or launcher (`ForgeStop.cmd` only).
- The game is already running and you want to start another one: the planner holds with `BLOCKED_GAME_RUNNING`.
- You intend to click the Mods checkbox in `LauncherData.xml`: operator authority, planner holds with `BLOCKED_MOD_NOT_ENABLED`.
- The action is inside a running campaign: use live-game computer use governance and the interoperability gate.

## Read first

1. `AGENTS.md`
2. `docs/conventions/boot-lifecycle.md` and `.tbg/workflows/boot-lifecycle.contract.json`
3. `docs/conventions/interoperability-enforcement.md` and `docs/conventions/live-game-computer-use.md`
4. `docs/conventions/lifecycle-provenance.md`
5. `.tbg/skills/manifest.json`

## Owned scope

- Run `Invoke-TbgBootPlan.cmd` (`scripts/tbg/Invoke-TbgBootPlan.ps1`) with one observed boot state (`tbg.boot-state/v1`) and act only on `state` and `primitive`.
- Maintain `scripts/tbg/TbgBootPlanner.ps1`, docs, contract, rules `TBG-BOOT-00..15`, and this skill.
- Record boot decisions with `-RecordProvenance`.
- Validate with `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgStranglerBootProvenance.ps1`.

## Forbidden scope

- Executing a click when the planner returns `HOLD` or a yield state, or when interop state is not `RESUME_CANDIDATE`.
- Treating `RESUME_CANDIDATE` or planner output as effect authority: the host adapter owns the single bounded click.
- Heuristic window re-selection, clicking Play when `compatBlocked`, or clicking the Mods checkbox.
- Raw screenshots or UI text in tracked files or ledgers.

## Done gate

- The boot decision is deterministic: rule id, primitive, interop gate state, exit code recorded.
- Shadow parity matches the recorded baseline action where a baseline exists.
- `Invoke-LifecycleProvenance.cmd verify` is valid after recording.
- `Test-TbgStranglerBootProvenance.ps1` reports `PASS`; report names unproven dimensions (live launcher execution wiring and host certification are not claimed).
