---
name: the-closers
description: Compatibility shortcut for the upstream MoonWake Closers prompt-group walk. Delegate to the canonical MoonWake skill by path and run the adapter; never copy the upstream body.
---

# Skill: the-closers

## Use when

- The operator invokes `/the-closers`, `TheClosers.cmd`, or asks to walk the MoonWake Closers lifecycle (P83 → P03 → P141 → P124 → P04).
- You need `closers preflight`, `start`, `record`, `current`, `review`, or `closeout` through the TBG adapter.

## Do not use when

- You can complete the task with a TBG-only skill and no upstream Closers lifecycle.
- You intend to write inside the MoonWake checkout or copy its skill body into TBG.
- You intend to start, stop, restart, or mutate a live Bannerlord session.

## Read first

1. `docs/conventions/moonwake-contract-adapters.md`
2. `.tbg/skills/moonwake-contract-adapters/SKILL.md`
3. Run `TheClosers.cmd` help or `Invoke-MoonWakeContract.cmd skill the-closers`, then read the canonical MoonWake `skills/the-closers/SKILL.md` by returned path and sha256.

## Owned scope

- Run `TheClosers.cmd` (`preflight`, `start`, `record`, `current`, `review`, `closeout`) or the same subcommands through `Invoke-MoonWakeContract.cmd closers`.
- Write walk state and receipts under `artifacts/latest/closers/`.
- Validate with `scripts/tbg/Test-TbgMoonWakeContractAdapters.ps1`.

## Forbidden scope

- Editing MoonWake.
- Inventing receipts, facts, or evidence refs; marking a stage `EXECUTED` without real checks and typed evidence.
- Granting gameplay, desktop, save, close, or restart authority.
- Claiming native host slash registration or provider certification from this repo-local wrapper.

## Done gate

- The canonical MoonWake `the-closers` skill was resolved through the adapter and its path/sha256 recorded.
- Each Closers stage advanced only with a real receipt, real evidence refs, and `AGENT_REPORTED_NOT_INDEPENDENTLY_VERIFIED` proof ceiling.
- `Test-TbgMoonWakeContractAdapters.ps1` and `Test-TbgSkillRouting.ps1` pass.
- The report states what remains unproven, including live runtime behavior and native host slash registration.
