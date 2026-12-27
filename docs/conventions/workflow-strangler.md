# Workflow Strangler governance (TBG adaptation of MoonWake)

Meaning: a TBG lifecycle step that still needs agent judgement is a strangler opportunity. Record the observation, annotate the mechanism, move the mechanism into deterministic code, shadow-run it against the manual baseline, certify it on the host, and only then approve cutover of the old path. The same philosophy applies to sprint closeouts: no sprint closes without an annotation for every judgement step it exercised.

Upstream source (read-only): MoonWake `docs/agent/WORKFLOW-STRANGLER-GOVERNANCE.md`, `harness/contracts/workflow-strangler.v1.json`, `scripts/workflow_strangler.py`, `skills/eleventh-gear/SKILL.md`, `skills/twelfth-gear/SKILL.md`.

Contract: `.tbg/workflows/workflow-strangler.contract.json` (`tbg.workflow-strangler-governance/v1`). CLI: `Invoke-WorkflowStrangler.cmd record|evaluate|close`. Skill: `.tbg/skills/workflow-strangler/SKILL.md`.

## Loop

1. OBSERVE WHILE WORKING — when a lifecycle step costs agent judgement, tokens, or repeated clicks, record it with `Invoke-WorkflowStrangler.cmd record`. Opaque ids only: no raw UI text, screenshots, client data, credentials, or private host paths.
2. ANNOTATE EVERY SPRINT — every sprint ends with at least one `OBSERVED` event (and/or an explicit `NO_OPPORTUNITY` event for pure read-only sprints). `close --sprint <id>` refuses a closeout with `STRANGLER_ANNOTATION_MISSING` (exit 3) when the sprint has no annotation. Annotation present is not completion proof.
3. CODE THE REPLACEMENT — implement the deterministic path in the owning repo, with a rule id and contract.
4. STRANGLE GRADUALLY — keep the manual baseline runnable, add shadow parity (planner decision vs observed manual action: `MATCH` / `MISMATCH`), handle exceptions and rollback, certify on the host, reconcile unknown effects before another input (never replay blindly), require independent readback before disabling the old path.
5. CUTOVER — only when the mechanism reaches `CUTOVER_APPROVED` after `HOST_CERTIFIED`, which requires `SHADOW_PARITY` and `TESTED`.

## Determinism-vs-judgment mechanism classes

The governance law across every life cycle is in [`strangler-decision-taxonomy.md`](strangler-decision-taxonomy.md) (contract `.tbg/workflows/strangler-decision-taxonomy.contract.json`, validator `scripts/tbg/Test-TbgStranglerDecisionTaxonomy.ps1`): **deterministic becomes code; non-deterministic becomes a decision model; anything harder goes to an agent. There are no human gates.** A known launcher dialog must clear in code within 2000 ms and is never `operator_action_required`. Operator-owned facts (saved, idle, Mods checkbox, restart authorization artifact) are inputs to code, not clicks automation asks the operator to perform.

| Class | Meaning | Default direction |
|---|---|---|
| `DETERMINISTIC_CODE` | Rule can be computed from observed state (clicks, dialog order, boot table) | Becomes code now, no human gate, <=2000 ms for launch dialogs |
| `EVIDENCE_ACQUISITION` | Needs fresh observation from host/logs/artifacts | Keep acquisition, remove judgement after it |
| `QUALIFIED_DECISION_MODEL` | Genuine bounded non-deterministic classification over evidence | Narrow input, fixed output set, record provenance |
| `AGENT` | Harder open-ended work that is neither deterministic nor a bounded decision model | Agent only; annotate `OBSERVED`, then strangler the deterministic parts |
| `OPERATOR_AUTHORITY` | Operator-owned facts and emergency authority (Mods checkbox, saves, force stop) | Inputs to code or human-only entry points; not a click gate for deterministic automation |

## Maturity ladder

`OBSERVED` -> `CODED` -> `TESTED` -> `SHADOW_PARITY` -> `HOST_CERTIFIED` -> `CUTOVER_APPROVED`.

`evaluate` enforces stepwise claims: a record at a higher rung without an earlier rung recorded for the same mechanism is a violation (`verdict: VIOLATIONS`, exit 2). Any rung above `OBSERVED` requires `evidenceRefs`. Recurrence is reported when the same `mechanismId` appears in two or more sprints.

## Ledger and token economics

- Private ledger: `artifacts/strangler/events.jsonl` (inside gitignored `artifacts/`). Event schema `tbg.workflow-strangler-event/v1`; one writer per branch.
- `tokensMeasured` is `null` (`UNKNOWN`) unless actually measured; `evaluate` reports `tokensMeasuredTotal` and `tokensUnknownCount` separately. Unknown is never zero.
- Proof ceiling of ledger content is agent-attested private observation, not independent live proof.

## Invariants

- `NO_UNAUTHORIZED_HOST_EFFECT` — this governance decides and records; it never clicks, launches, or stops anything.
- `NO_RAW_PRIVATE_DATA_IN_GIT` — opaque ids and digests only; raw fields are rejected at record time.
- `NO_UNKNOWN_EFFECT_REPLAY` — reconcile unknown effects with same-target readback before another input.
- `NO_PREMATURE_RETIREMENT` — the manual baseline stays available until `CUTOVER_APPROVED` with independent readback.
- `NO_NEW_DISPATCH_QUEUE` — no parallel work queue; annotations live beside the sprint they describe.
- `ONE_WRITER_PER_BRANCH` — one writer appends to the private ledger.

## Provenance link

Every coded replacement decision should also emit a lifecycle provenance record (`.tbg/skills/lifecycle-provenance` via `Invoke-LifecycleProvenance.cmd`), linking lifecycle stage, rule id, input digest, actor authority, shadow parity, and proof ceiling in a chained private ledger. Upstream reference: MoonWake `harness/contracts/workflow-strangler.v1.json`.
