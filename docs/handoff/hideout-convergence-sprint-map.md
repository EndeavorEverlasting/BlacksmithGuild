# Hideout convergence sprint map (P04)

Date: 2026-12-29. Repo: `EndeavorEverlasting/BlacksmithGuild`. Branch: `main`. Head at this map: `ec04eac`.

Primary plan artifact for the hideout pinning and village opportunity work. The P04 prompt expects `Outputs/prompt-parallel-dispatch/manifest.json` and `harness/contracts/prompt-parallel-dispatch.v1.json` plus `scripts/prompt_parallel_dispatch.py`; those files are absent in this repository (verified by glob), so that executable contract cannot be validated here. This map and `docs/handoff/hideout-convergence-dispatch.manifest.json` are the smallest durable repo-owned replacements.

## Launch order

1. Floor and live-runtime gate: verify `main` is pushed and no tracked dirt remains.
2. Parallel group A (repo-safe, read-only): PR #168 review lane and village opportunity design lane. Both were dispatched to native subagents and returned.
3. Next implementation lane (write, single owner): village opportunity read-only slice per issue #180. Do not start until lane A completes; the design lane output is its input.
4. Operator runtime lane (blocked now): save-verified reload and live pin verification. Holds while PID 81440 runs the old DLL and status reports `campaignReady=false`, activity `UNKNOWN`.
5. Final convergence: commit, push, validate, record Strangler and provenance entries, run Closers closeout verdict.

## Runtime partition

| Surface | Host | Provider/adapter | Evidence inputs (sanitized) | Notes |
|---|---|---|---|---|
| Repo implementation, validators, git | `LOCAL_AGENT_RUNTIME` | local shell, native `freebuff-projects-subagent` | commit SHAs, file paths, validator output, issue/PR refs | Owns all mutations |
| Live game reload and pin check | `OPERATOR_OR_PHYSICAL_RUNTIME` | `ForgeReload.cmd`, `Pin-Hideout.cmd`, `ComputerUse-Tbg.cmd` | `BlacksmithGuild_Status.json`, `BlacksmithGuild_HideoutPin.json`, `forge-reload.result.json` | Blocked until operator idle 3000 ms, safe screen, verified save; never Alt+F4 or unpin |
| CI/remote | none available | none | `gh` check summaries only | Not used for dispatch |

Providers are not hosts; native subagents are provider/adapter routes under `LOCAL_AGENT_RUNTIME`.

## Lanes

| Lane | Status | Host/adapter | Owned surfaces | Forbidden | Expected artifact | Validation | Convergence owner |
|---|---|---|---|---|---|---|---|
| `pr168-review` | DISPATCHED-COMPLETED (read-only) | `LOCAL_AGENT_RUNTIME` / native subagent | none; read-only PR review | editing PR branch, merging | review comment on PR #168 | `gh pr view 168`, `git merge-tree` | `implementation-completion` |
| `village-opportunity-design` | DISPATCHED-COMPLETED (read-only) | `LOCAL_AGENT_RUNTIME` / native subagent | none; read-only design | editing source | implementation checklist in issue #180 comment | source inspection | P07 |
| `village-opportunity-slice` | READY FOR P07 | `LOCAL_AGENT_RUNTIME` / P07 writer | new `HideoutOpportunityService.cs`, minimal `NativeConsoleTransportService.cs` hook, wrapper, contract/docs/skill, fixture validator | `HideoutPinService` pin semantics, unpin paths, party movement, quest/notable mutation | `city` receipt fixture + `BlacksmithGuild_HideoutOpportunities.json` contract | `dotnet build -c Debug`, `Test-TbgInteropEnforcement.ps1`, clickable surface, skill routing | P07 |
| `live-pin-reload` | BLOCKED | `OPERATOR_OR_PHYSICAL_RUNTIME` / `ForgeReload.cmd` | none until gate passes | Alt+F4, process kill, unpin, raw launch | `artifacts/latest/forge-reload/forge-reload.result.json`, live `BlacksmithGuild_HideoutPin.json` | gate probe + live receipt readback | P07 |
| `closeout-verification` | IN PROGRESS | `LOCAL_AGENT_RUNTIME` / shell | this map, dispatch manifest, Strangler/provenance artifacts | new PRs, unpin | P04 receipt, Strangler closeout, provenance verify | Strangler close, provenance verify, Closers closeout | Closers |

## Collision map

- Hot files serialized to the single writer: `HideoutPinService.cs`, `HideoutPinUiPatch.cs`, `NativeConsoleTransportService.cs`, `docs/conventions/hideout-discovery.md`, `.tbg/workflows/hideout-discovery.contract.json`, `scripts/verify-clickable-command-surface.ps1`.
- `village-opportunity-slice` must add only a small dispatch hook to `NativeConsoleTransportService.cs`; do not combine the deferred transport split.
- `live-pin-reload` writes no repo source; it only produces runtime evidence. It must not run while the operator is active or the screen is unsafe.
- PR #168 lane is read-only and does not write the repo. Its follow-up fix belongs on its own PR branch after rebase.

## Deferred work

- Split `NativeConsoleTransportService.cs` command families (P124 ledger DEFER).
- Split `scripts/tbg/TbgComputerUse.ps1` after live adapter verification (P124 ledger DEFER).
- Shared opportunity receipt serialization across Cohesion/MapTrade/Tavern/Hideout (P141 thesis 4 WEAKENED).
- PR #168 merge until its fail-closed Escape-surface issue is fixed and the branch is rebased.

## Proof ceiling

Current proof: static and build proof for commits `2065de8`, `fdfe73f`, `ec04eac`; independent subagent reviews; live runtime pin/UI behavior NOT_RUN because the installed DLL is the old build and the running game reports `campaignReady=false` with activity `UNKNOWN`. Village opportunity slice is codified and issued (#180), not implemented. No CONVERGED claim is made beyond committed repo evidence.
