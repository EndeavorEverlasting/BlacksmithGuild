---
name: moonwake-contract-adapters
description: Walk the upstream MoonWake contracts and skills (the Foundry, Twelfth-Gear, Foundry closers, and any other registered operator contract or skill) from TBG through Invoke-MoonWakeContract.cmd, with MoonWake read-only and no copied skill bodies.
---

# Skill: moonwake-contract-adapters

## Use when

- The operator asks for an upstream MoonWake contract or skill: the Foundry (`/the-foundry`), the Closers (`/the-closers`, `TheClosers.cmd`), Twelfth-Gear, the Foundry closers, or any contract listed in MoonWake `harness/contracts/operator-contracts.v1.json`.
- You need to resolve a contract, start a Fresh Foundry state for a parent issue, advance a Foundry stage with a receipt, or check Foundry run status.
- You need the canonical MoonWake `SKILL.md` for a skill, or the Twelfth-Gear `validate`/`route` source-structure check.
- Continuing to build BlacksmithGuild through an upstream MoonWake procedure.

## Do not use when

- The work can be done with a TBG skill already registered in `.tbg/skills/manifest.json` without an upstream contract.
- You intend to write, edit, or install files inside the MoonWake checkout; it is read-only upstream.
- You intend to start, stop, or restart Bannerlord; use the registered execution entry points and `docs/conventions/live-game-computer-use.md`.
- You would copy a MoonWake skill body into TBG instead of reading the canonical file by path.
- You would claim provider certification or independent proof from an agent-attested receipt.

## Read first

1. `AGENTS.md`
2. `docs/conventions/moonwake-contract-adapters.md` and `.tbg/workflows/moonwake-contract-adapters.contract.json`
3. `Invoke-MoonWakeContract.cmd list` and `Invoke-MoonWakeContract.cmd skill <name>` output
4. The canonical `skills/<name>/SKILL.md` path returned by `skill <name>` (for the Foundry: `skills/the-foundry/SKILL.md`)
5. `.tbg/skills/manifest.json`

## Owned scope

- Run `Invoke-MoonWakeContract.cmd` (`scripts/tbg/Invoke-TbgMoonWakeContract.ps1`): `help`, `list`, `skill <name>`, `resolve <contract>`, `start`, `advance`, `status`, `gear validate|route`.
- Read MoonWake contracts, scripts, and skills by absolute path.
- Write Foundry state files under `artifacts/latest/moonwake-contracts/` and receipts/evidence under `artifacts/latest/foundry/` or another caller-chosen TBG path.
- Validate with `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgMoonWakeContractAdapters.ps1`.

## Forbidden scope

- Writing anywhere inside the MoonWake checkout.
- Copying upstream skill bodies into TBG.
- Advancing a Foundry stage with invented facts, empty `evidence_refs`, or evidence that was not actually produced.
- Changing an acceptance file after implementation observation.
- Using the adapter for game, launcher, save, or deployment actions.
- Registering the adapter as a provider-certified proof source.

## Done gate

- The invocation ran through `Invoke-MoonWakeContract.cmd` and its output (JSON path or canonical skill path and sha256) is recorded.
- Upstream state changes only through real Foundry `start`/`advance` receipts; each receipt names real evidence and facts.
- `Test-TbgMoonWakeContractAdapters.ps1` reports `PASS` and writes `artifacts/latest/moonwake-adapters/moonwake-adapters.result.json`.
- `Test-TbgSkillRouting.ps1` passes with this skill registered in `.tbg/skills/manifest.json`.
- The report names what remains unproven: native host slash-skill installation, provider readback, independent review.
