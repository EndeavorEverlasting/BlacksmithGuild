# Lifecycle provenance ledger

Every TBG lifecycle decision that replaces agent judgement (a boot-click decision, a gate decision, an upstream contract route) emits a typed provenance record. Provenance answers: which parent objective, which lifecycle and stage, which rule and rule version, over which input digest, by which actor authority, with which baseline and shadow parity, with which effect and readback status, under which proof ceiling, and chained to the record before it.

Contract: `.tbg/workflows/lifecycle-provenance.contract.json` (`tbg.lifecycle-provenance/v1`). Library: `scripts/tbg/TbgLifecycleProvenance.ps1`. CLI: `Invoke-LifecycleProvenance.cmd record|verify|show`.

## Record shape

Fields: `schema`, `parentRef`, `lifecycle`, `stage`, `ruleId`, `ruleVersion`, `inputDigest`, `observedStateDigest`, `decision`, `actorAuthority`, `baseline`, `shadowParity`, `effect`, `readbackStatus`, `proofCeiling`, `evidenceRefs`, `prevRecordDigest`, `recordedUtc`, `recordId`, `recordDigest`.

- `inputDigest` and `observedStateDigest` are SHA-256 hex digests of the canonical JSON input state (sorted keys, compact). Raw state text is never stored.
- `actorAuthority` is one of `DETERMINISTIC_CODE`, `QUALIFIED_DECISION_MODEL`, `OPERATOR_AUTHORITY`, `AGENT_ATTESTED`.
- `shadowParity` is one of `NOT_APPLICABLE`, `NOT_RUN`, `MATCH`, `MISMATCH`.
- `readbackStatus` is one of `NOT_OBSERVED`, `OBSERVED`, `UNKNOWN`.
- `prevRecordDigest` is `GENESIS` for the first record, otherwise the previous record's `recordDigest`. `recordDigest` is the SHA-256 of the canonical JSON of the record without `recordDigest`. Any edit, deletion, or reordering breaks the chain and `verify` fails (exit 2).

## Private ledger and privacy boundary

- Ledger path: `artifacts/provenance/lifecycle-provenance.jsonl` (gitignored `artifacts/`), one JSON record per line, UTF-8 without BOM, append-only, one writer per branch.
- Records carry opaque ids, rule ids, digests, and evidence refs only. Forbidden raw fields are rejected at record time (exit 1; unknown fields fail closed): `rawUiText`, `screenshot`, `screenshotBase64`, `windowTitle`, `credentials`, `secret`, `token`, `clientData`, `privatePath`, `apiKey`.
- Proof ceiling recorded by default: `SOURCE_LEVEL_POLICY_NOT_LIVE_HOST_CERTIFICATION`. Recording a decision is not live proof of the effect.

## CLI

```
Invoke-LifecycleProvenance.cmd record  # input JSON (schema tbg.lifecycle-provenance.input/v1) on stdin or -RecordJson/-RecordFile
Invoke-LifecycleProvenance.cmd verify  # validates schema, chain continuity, and every recordDigest; exit 0 valid, 2 invalid
Invoke-LifecycleProvenance.cmd show -Tail 5
```

Input fields: `schema`, `parentRef`, `lifecycle`, `stage`, `ruleId`, `ruleVersion`, `decision`, `actorAuthority`, `baseline`, `shadowParity`, `effect`, `readbackStatus`, `proofCeiling`, `evidenceRefs`, plus `input` (object, digested) or `inputDigest` (64 hex), and `observedState`/`observedStateDigest`.

## Producers

- Boot planner: `Invoke-TbgBootPlan.cmd ... -RecordProvenance` appends one record for every evaluated boot state (stage `boot-decision`, rule id `TBG-BOOT-*`, actor authority `DETERMINISTIC_CODE`, shadow parity from the observed manual action).
- Sprint closeout: record the Twelfth-Gear route or contract walk decision with the route artifact as an opaque evidence ref.

## Upstream standard

MoonWake twelfth-gear requires provenance with real effects and honest proof ceilings; MoonWake Strangler governance forbids raw private data in git (`docs/agent/WORKFLOW-STRANGLER-GOVERNANCE.md`). This ledger implements both for TBG lifecycles.
