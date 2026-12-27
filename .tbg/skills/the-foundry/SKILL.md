---
name: the-foundry
description: Compatibility shortcut for the upstream MoonWake Foundry contract. Delegate to the canonical MoonWake skill by path and run the adapter; never copy the upstream body.
---

# Skill: the-foundry

## Use when

- The operator invokes `/the-foundry`, `TheFoundry.cmd`, or asks to walk the MoonWake Foundry contract across meanings, invariants, build/certification, and parent reconciliation.
- You need Foundry `resolve`, `start`, `advance`, or `status` through the TBG adapter.

## Do not use when

- You can complete the task with a TBG-only skill and no upstream Foundry lifecycle.
- You intend to write inside the MoonWake checkout or copy its skill body into TBG.
- You intend to start, stop, restart, or mutate a live Bannerlord session.

## Read first

1. `docs/conventions/moonwake-contract-adapters.md`
2. `.tbg/skills/moonwake-contract-adapters/SKILL.md`
3. Run `TheFoundry.cmd skill the-foundry` (or `Invoke-MoonWakeContract.cmd skill the-foundry`) and read the canonical MoonWake `skills/the-foundry/SKILL.md` by returned path and sha256.

## Owned scope

- Run `TheFoundry.cmd` or `Invoke-MoonWakeContract.cmd`: `list`, `skill the-foundry`, `resolve the-foundry`, `start`, `advance`, `status`.
- Write Foundry state under `artifacts/latest/moonwake-contracts/` and receipts/evidence under `artifacts/latest/foundry/`.
- Validate with `scripts/tbg/Test-TbgMoonWakeContractAdapters.ps1`.

## Forbidden scope

- Editing MoonWake.
- Inventing receipts, facts, or evidence refs; changing an acceptance file after implementation observation.
- Granting gameplay, desktop, save, close, or restart authority.
- Claiming native host slash registration or provider certification from this repo-local wrapper.

## Done gate

- The canonical MoonWake skill was resolved through the adapter and its path/sha256 recorded.
- Foundry stages advanced only with real receipts, real evidence refs, and `AGENT_ATTESTED` status.
- `Test-TbgMoonWakeContractAdapters.ps1` and `Test-TbgSkillRouting.ps1` pass.
- The report states what remains unproven, including live runtime behavior and native host slash registration.
