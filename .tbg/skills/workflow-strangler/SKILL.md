---
name: workflow-strangler
description: Apply MoonWake Strangler Pattern governance to TBG lifecycles — annotate election/judgement observations, guard sprint closeout, graduate mechanisms from OBSERVED to CUTOVER_APPROVED, and emit chained lifecycle provenance records.
---

# Skill: workflow-strangler

## Use when

- A lifecycle step still needs agent judgement, repeated clicks, or repeated token spend and should become deterministic code.
- You are closing a sprint and must annotate Strangler observations (`OBSERVED` or `NO_OPPORTUNITY`) before a closeout claim.
- You are evaluating mechanism maturity, recurrence, shadow parity, or promotion violations.
- You are recording or verifying lifecycle provenance with `Invoke-LifecycleProvenance.cmd`.

## Do not use when

- You want the tool to click, launch, stop, or mutate the live game: this governance only records and decides.
- You intend to store raw UI text, screenshots, credentials, or client data in the ledger.
- You intend to skip the manual baseline or claim `CUTOVER_APPROVED` without `HOST_CERTIFIED` evidence.
- The task is a pure read-only file check with no judgement mechanism involved (still record `NO_OPPORTUNITY` for the sprint close).

## Read first

1. `AGENTS.md`
2. `docs/conventions/workflow-strangler.md` and `.tbg/workflows/workflow-strangler.contract.json`
3. `docs/conventions/lifecycle-provenance.md` and `.tbg/workflows/lifecycle-provenance.contract.json`
4. MoonWake `docs/agent/WORKFLOW-STRANGLER-GOVERNANCE.md` and `skills/twelfth-gear/SKILL.md` (read-only)
5. `.tbg/skills/manifest.json`

## Owned scope

- Record events: `Invoke-WorkflowStrangler.cmd record` (JSON on stdin or `-EventJson`/`-EventFile`).
- Evaluate: `Invoke-WorkflowStrangler.cmd evaluate [-SprintId]`.
- Guard closeout: `Invoke-WorkflowStrangler.cmd close -SprintId <id>`.
- Record/verify provenance: `Invoke-LifecycleProvenance.cmd record|verify|show`.
- Maintain the Strangler/provenance docs, contracts, CLI, private ledgers under `artifacts/strangler/` and `artifacts/provenance/`, and this skill.
- Validate with `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgStranglerBootProvenance.ps1`.

## Forbidden scope

- Any host effect (click, launch, stop, close, save mutation) through this governance.
- Raw private data in tracked files or ledgers; opaque ids, digests, and evidence refs only.
- Writing to MoonWake.
- Claiming ledger content as independent live proof; the proof ceiling is agent-attested private observation.

## Done gate

- Every sprint has at least one recorded annotation and `close -SprintId` returns `SPRINT_CLOSEOUT_ANNOTATED`.
- `evaluate` reports `PASS` (exit 0) with recurrence and token-unknown counts.
- `Invoke-LifecycleProvenance.cmd verify` returns `valid: true`.
- `Test-TbgStranglerBootProvenance.ps1` reports `PASS`; report names unproven dimensions (live host certification, independent review).
