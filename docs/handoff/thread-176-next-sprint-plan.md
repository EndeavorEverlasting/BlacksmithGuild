# Thread #176 — next sprint plan and dispatch manifest (P04)

Date: 2026-12-26. Repo: `C:/Users/CheeksMcClappeth/dev/TBG/repo` (EndeavorEverlasting/BlacksmithGuild). Branch: `claude/wonderful-fermi-vyq4rd`. Main: `4694b0a` after this plan is committed. Parent thread outcome: platform-agnostic convergence for background focus continuity and live trade automation, no new PRs, issues and contributions, code review, direct merge to main.

## 1. LAUNCH ORDER

1. **Coordinator (this thread)**: proof gate — confirm main HEAD contains 4694b0a, issues #176/#177 hold the handoff, no new PR.
2. **Lane TRADE-P07-177** (panel 1, only dependency-ready mutation lane; serial because graph width is 1): P07 bounded trade-path work for issue #177. Adapter: native subagent API (`freebuff_projects_subagent`) at runtime ladder rung 1.
3. **Operator gate for #176** (waiting lane, not agent-executable): operator saves and goes idle; restart Bannerlord through `ForgeStop.cmd`/`ForgeContinue.cmd` to load 4694b0a; then coordinator reads Status and runs `scripts/run-autonomous-assist-session.ps1 -AllowBackgroundOperator -SkipBuild -SkipLaunch`.
4. **Convergence**: comment results on #176/#177, update issues, keep Foundry/Closers proof ceiling honest (live runtime only after operator restart).

PARALLEL EXECUTION: NOT_APPLICABLE — dependency graph width is 1. The only remaining TBG-owned actionable mutation lane is #177; #176 needs an operator/physical restart and the upstream Closers bare-CLI drift is out of repo and read-only.

## 2. PARALLEL DISPATCH MANIFEST

Machine-readable artifact: `docs/handoff/prompt-parallel-dispatch/thread-176.manifest.json` (schema `prompt-parallel-dispatch/v1`, derived from MoonWake sample `harness/dispatch/p04-parallel-dispatch.v1.json`). Upstream validator `MoonWake/scripts/prompt_parallel_dispatch.py` and contract `harness/contracts/prompt-parallel-dispatch.v1.json` are absent from the read-only MoonWake checkout, so upstream validation is NOT_RUN; the JSON is parsed locally instead.

- `lane_id`: TRADE-P07-177
- `dependencies`: none
- `owned mutation surfaces`: trade probe/selector/reserve policy in `src/BlacksmithGuild`, related scripts/tests/docs
- `forbidden surfaces`: live game launch/restart/stop, working save data, MoonWake, #176 focus continuity files, new PRs
- `adapter / rung`: native subagent (`freebuff_projects_subagent`), rung 1
- `launch action`: start subagent with the bounded P07 brief in the manifest
- `return contract`: issue #177 contribution comment plus commit SHA or exact API blocker
- `validation`: Debug/Release builds, session regression, related trade validators, `git diff --check`; live cert NOT_RUN until operator gate
- `convergence owner`: this thread coordinator
- `status`: PLANNED

## 3. COMPACT COORDINATION PREAMBLE

Repo floor: main `4694b0a`, clean single worktree, direct push to main only for verified changes, no new PRs. Waves: wave 1 = TRADE-P07-177; waiting lane = operator restart gate for #176. Collision owners: #177 owns trade files; #176 owns focus continuity files and is code-complete pending runtime. Safety boundary: no ad-hoc launch/stop/restart, one Bannerlord at a time, MoonWake read-only, never fabricate runtime proof. Proof ceiling: offline static/build/test plus independent agent review; live runtime proof requires the operator restart gate.

## 4. PORTABILITY FALLBACK SPRINT PANEL — PANEL 1

```text
TRADE-P07-177 — Map trade buy path (issue #177)
Repo: C:/Users/CheeksMcClappeth/dev/TBG/repo | Branch: claude/wonderful-fermi-vyq4rd | Main base: 4694b0a | No new PRs
Hard dependencies: none. Safe parallel work: none (graph width 1); do not edit focus-continuity files owned by #176.
Owned scope: inspect trade probe/selector and reserve policy for map trade on game build v1.5.7.125802; fix reflected buy API detection or affordable first-buy fallback for the pack-animal mission; add/update tests; update docs if the behavior contract changes.
Forbidden scope: live game launch/restart/stop, working save data, MoonWake, focus continuity files, new pull requests.
Expected artifacts: verified commit pushed to main; issue #177 comment with SHA and evidence, or exact API blocker with smallest patch/diff.
Mission: make a real first buy possible (gold delta < 0, inventory delta > 0) or prove the exact API/policy blocker; offline proof only until the operator restart gate opens.
Read first: issue #177; BlacksmithGuild_MapTradeProbe.json; BlacksmithGuild_MapTradePackAnimalProbe.json; docs/conventions/execution-entry-points.md; trade probe/selector source under src/BlacksmithGuild; trade-related scripts/tests.
Preflight: git status --short; git rev-parse HEAD; git log -5 --oneline; git fetch origin main; gh issue view 177 --comments; reread probe artifacts.
Tasks: (1) inspect existing trade probe/selector/reserve code and exact reflection signatures; (2) choose the minimal supported path: correct BuyItemsAction/SellItemsAction usage or affordable ordinary-goods fallback when spendable gold < pack price; (3) add regression tests; (4) build Debug+Release; (5) run affected validators and git diff --check; (6) commit and push to main only if checks pass; (7) comment on issue #177.
Safety: no ad-hoc input to Bannerlord, no save mutation, no live restart; report NOT_RUN for live cert while old DLL/restart HOLD.
Validation order: unit/regression -> dotnet build Debug -> Release -> contract verifiers -> git diff --check.
Commit/push contract: direct push to origin HEAD:main and claude/wonderful-fermi-vyq4rd with Freebuff footer; no PR.
Proof level / ceiling: static + build + test; live trade delta is NOT_RUN until operator-authorized reload.
Final response: findings, files changed, commit SHA, checks with results, NOT_RUN live checks, blockers, exact next command.
Exact next command: cd C:/Users/CheeksMcClappeth/dev/TBG/repo && git show --stat HEAD
```

## 5. SUPPORTING FACTORING LEDGER

### Preflight
- Repo: `C:/Users/CheeksMcClappeth/dev/TBG/repo`; branch `claude/wonderful-fermi-vyq4rd`; main/HEAD `4694b0a` (focus decision helper commit); clean worktree; one worktree; origin `EndeavorEverlasting/BlacksmithGuild`.
- Open PRs: only #168 (route pause recovery, 2/5 failing checks, not this thread). No PR for this thread.
- Recent center of gravity: MoonWake/Strangler/interop contracts -> focus continuity (`26b7e88`, `828c7f2`) -> readability extraction (`4694b0a`).
- Active sprint: none running; waiting on operator restart for #176 and on P07 for #177.
- Stale/missing context: upstream MoonWake Closers bare invocation drift; MoonWake `prompt_parallel_dispatch.py` and contract missing from checkout; game DLL still 16:04 (pending reload marker `blockedByRunningGame`).

### Runtime partition (placement precedes adapter selection)

| work unit | host | provider routes | required capabilities | inherited evidence | proof ceiling |
|---|---|---|---|---|---|
| TRADE-P07-177 | LOCAL_AGENT_RUNTIME | none (GitHub push/issue via gh) | repo read/write, dotnet, pwsh, gh | issue #177, probe artifacts, trade source/tests | static/build/test offline; live NOT_RUN |
| LIVE-176 | OPERATOR_OR_PHYSICAL_RUNTIME (operator restart) then LOCAL_AGENT_RUNTIME (Status + runner readback) | none | saved+idle operator, Bannerlord restart entry points, Status JSON | 4694b0a, pending reload marker, issue #176 | live runtime only after operator action |
| UPSTREAM-CLOSERS-DRIFT | UNKNOWN_RUNTIME / MoonWake owner (out of repo) | none | MoonWake write authority (not available) | CLI error, MoonWake run records | blocked |

### Topics found
- feature: #177 trade buy path (OPEN, dependency-ready); #176 focus continuity code (complete, runtime gate).
- harness spine: MoonWake Foundry/Closers adapters and walker; dispatch validator absent upstream.
- validation: session regression, execution entry points, interop, MoonWake adapter validators all pass on 4694b0a base.
- runtime proof: operator-gated Bannerlord reload; no live proof yet.
- release/PR hygiene: no new PRs; pre-existing PR #168 is out of scope.

### Harness factoring
- Keep: `Get-TbgBackgroundOperatorForegroundDecision` helper + `Get-TbgFocusContinuityStatus` retry wrapper; validators; MoonWake contract adapters.
- Create: durable P04 plan + manifest (this commit).
- Route/retain: upstream `OPERATOR_COLON_GRAMMAR_SOURCE_DRIFT` to MoonWake owner; no TBG harness change.

### Application logic factoring
- Trade probe/selector/reserve policy owns #177; focus continuity service/runner policy owns #176; no shared files between lanes (so no collision once operator gate is separate).

### Sprint candidates
1. TRADE-P07-177 — title "Trade buy path closure"; why now: blocks economic loop; owned scope as manifest; forbidden as above; files to inspect: trade probe/selector and reserve policy source/tests; expected outputs: commit + tests or exact blocker; validation: builds/session/trade validators; dependencies: none; parallel safety: width 1; risk: medium (game API/policy); proof ceiling: offline.
2. LIVE-176 gate — title "Operator-authorized reload and live focus verification"; why now: code merged; owned scope: operator restart + Status/runner verification; forbidden: ad-hoc restart; validation: Status `focusContinuity.active=true`, no pause menu while Chrome/FreeBuff focused; dependency: operator saved+idle; risk: low; proof ceiling: live runtime.
3. Upstream Closers CLI drift — deferred to MoonWake owner (out of repo).

### Recommended execution order
1) Publish this plan/manifest and issue handoffs; 2) execute TRADE-P07-177 when picked up; 3) when operator is saved and idle, run the LIVE-176 gate; 4) converge issues and keep proof ceilings separate.

### Collisions / parallel safety
Single mutation lane; live lane does not touch repo; upstream lane read-only. No two agents write the same files.
