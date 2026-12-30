# Blacksmith Guild Agent Governance Contract

## P00/P01/P04 — settled cross-repository product ownership
AgentSwitchboard is a retired product (donor/verified old callers only). TokenCorridor owns the product control plane. Technical cleanup does not reopen retirement. Never assign new orchestration, policy or website work to AgentSwitchboard.


`AGENTS.md` is the single source of truth for agent operations in `EndeavorEverlasting/BlacksmithGuild`. Keep executable sequence and done gates in `.tbg/workflows/**`. Canonical execution doctrine: [`docs/harness-doctrine.md`](docs/harness-doctrine.md), enforced by `.tbg/harness/policies/harness-doctrine.policy.json` and `scripts/tbg/Test-TbgHarnessDoctrine.ps1`.

---

## 1. Agent Operating Principles
1. Evidence before action. 2. Floor before furniture. 3. Bounded sprints with declared scope. 4. One writer per branch. 5. Reuse before replacing (do not reimplement existing utilities). 6. No completion without proof — a plan-only closeout is invalid unless an exact blocker prevents safe work.

## 2. Instruction Precedence
When instructions conflict: (a) platform/security/legal/repo-owner instructions; (b) this governance contract; (c) current source/scripts/schemas/workflow contracts; (d) current evidence and state packets; (e) `.tbg/skills/<id>/SKILL.md`; (f) client adapters (`CLAUDE.md`); (g) task prompts; (h) generic defaults and stale docs.

## 3. Sprint Declaration
Every writing sprint must state before mutation: repo, branch, lane, mission, owned scope, forbidden scope, expected artifacts, validation commands, proof ceiling. Honor any user-specified validation order.

## 4. Completion Standard
Complete only when: (a) changed files are named; (b) validation actually ran and passed; (c) commit SHA exists; (d) push or PR state is reported; (e) one exact next command is given. Checkpoint coherent tracked progress before broad validation, long diagnostics, refactoring expansion, or switching agents or environments. Include owned untracked files; a checkpoint proves preservation only.

## 5. Forbidden Behaviors
Acknowledgment without mutation. Plans without execution. Summaries without proof. Completion claims without running checks. Secret/credential exposure. Reimplementing existing utilities. Save/game/launcher mutation without workflow authority. An external tool, trigger, coordinator, or prompt may route work, but it does not grant destructive, runtime, deployment, merge, secret, or live-target authority.

## 6. Runtime Safety
Every action target must be identity-frozen (exact PID/HWND preferred; unique process name or S1/S2 delta allowed). Multitasking must remain background-safe and mouse-independent by default. The window observer may retire only after a same-run runtime-observer attachment is acknowledged. Campaign readiness requires campaignReady:true, canPollFileInbox:true, and a fresh 60-second stable map-ready interval — readiness cascade grants no gameplay authority. ForgeContinue, Auto Launch Nav, new-game, Steam-mediated, and future launch paths share one observer-first run context across Play/Continue, calibration, Safe Mode, Caution, Steam broker, other launcher windows, and game handoff; every correlated surface is recorded, action identity freezes per surface, Steam and unknown windows stay observation-only, and fresh transition evidence is required before success. For crash diagnosis, treat the last marker as a boundary rather than a cause; require correlated pre-state, post-state, and external evidence. Process presence is context, not zombie proof — an active human, foreign, or ambiguous session must not be terminated. Cross-agent diagnosis uses a sanitized bounded runtime-context capsule; raw runtime evidence stays ignored/local.

## 7. PowerShell Governance
Scripts are authored for **PowerShell Core 7+** (`pwsh`). The shebang `#!/usr/bin/env pwsh` is authoritative. From `.cmd` files use `pwsh`, NOT `powershell` — `Get-FileHash` fails in Windows PowerShell nested-invocation contexts. After script edits run `pwsh scripts\tools\Add-Utf8Bom.ps1 -Fix`. PowerShell Core success alone is not Windows PowerShell 5.1 proof.

## 8. Standard Process Detection

Live sessions start, run and stop only through the registered execution entry points in [`docs/conventions/execution-entry-points.md`](docs/conventions/execution-entry-points.md) (contract `.tbg/workflows/execution-entry-points.contract.json`, validator `scripts/tbg/Test-TbgExecutionEntryPoints.ps1`): `Forge.cmd`, `ForgeContinue.cmd`, `RunCharacterBuildAttach.cmd`, `ForgeStop.cmd`. Never launch the game with a raw Steam link, launcher exe or desktop click; never start a second Bannerlord instance while one is open (a different game such as The Sims 4 running on the host does not count and does not block a Bannerlord launch); never close a session with Alt+F4 or a process kill; never force-enable the mod in `LauncherData.xml`. The agent may choose and launch Bannerlord itself through the registered entry points when the operator is idle for at least 3000 ms and no Bannerlord instance is running; no separate workflow-contract grant is required, and the interop gate remains the single enforcement point. When the operator is active on another screen or app (for example playing The Sims 4), agents and repo lifecycles continue: only Bannerlord game-session effects wait for the 3000 ms idle gate; other-app activity is not a Bannerlord session and does not stall repo work, builds, tests, commits, or non-game lifecycles. All agents and scripts keep other apps and games open: they never close, quit, or kill any app or game other than Bannerlord, and they never close the user's other game (for example The Sims 4). Computer use inside an existing game is allowed across all life cycles under [`docs/conventions/live-game-computer-use.md`](docs/conventions/live-game-computer-use.md) (contract `.tbg/workflows/live-game-computer-use.contract.json`, validator `scripts/tbg/Test-TbgLiveGameComputerUse.ps1`). The TBG application and mod may restart the game, reload the latest mods, or autonomously play the game only when the operator is idle for 3000 ms, the game is on a safe screen, and a save is verified on disk (a fresh operator save or a mod auto-save `TBG_AI_AUTHORED_Reload_*`). There is no human authorization file and no goal-set gate. Upstream MoonWake contracts and skills (the Foundry, Twelfth Gear, others) are walked through [`docs/conventions/moonwake-contract-adapters.md`](docs/conventions/moonwake-contract-adapters.md) and `Invoke-MoonWakeContract.cmd`; MoonWake stays read-only. **Single enforcement point:** run `Invoke-InteropGate.cmd` (policy `scripts/tbg/TbgInterop.ps1`, validator `scripts/tbg/Test-TbgInteropEnforcement.ps1`, doc [`docs/conventions/interoperability-enforcement.md`](docs/conventions/interoperability-enforcement.md)) before any game-session effect: reload/close, launch, desktop input, or console transport. The gate itself probes the real operator input idle time (3000 ms) and the live game status; caller-supplied idle or game-screen claims are ignored unless a synthetic test passes `-UseSuppliedObservation`. Act on its decision: `allowed=false` / `yield=true` means wait and rerun the gate; `HOLD_*` (exit 2) means do not act and do not sidestep. Do not add a separate idle check or explain these rules to another agent; point the agent at `Invoke-InteropGate.cmd`. Close and destructive primitives are hard-denied to agents in every lifecycle (`HOLD_DESTRUCTIVE_PRIMITIVE_DENIED`); operator-first 3000 ms idle arbitration, per-primitive window admission, and closeout refusal apply across all lifecycles. Preflight, watchdog, F7, and cert paths fail closed with `BLOCKED_GAME_RUNNING`; soft `ForgeStop.cmd` never closes the game; the only automated close is the registered `ForgeReload.cmd` save-verified close (`SAVE_VERIFIED_CLOSE`): it requires 3000 ms operator idle and a safe screen, verifies a fresh operator save or the mod auto-save `TBG_AI_AUTHORED_Reload_*`, and closes cleanly only then; no human authorization file is needed; Alt+F4, process kill, and all other close/exit primitives stay hard-denied; `ForgeStop.cmd force` is human-only with interactive typed confirmation and 3s idle. Any save created by an AI agent, script, mod automation, or runner must use the semantic prefix `TBG_AI_AUTHORED_`; human saves stay untouched. The game boot surface is deterministic code: `Invoke-TbgBootPlan.cmd` maps one observed boot state to one rule id and next primitive (preflight holds, crash reporter, Safe Mode, Module Mismatch, CAUTION, PLAY/CONTINUE, attach Default Start) with interop gate and provenance; agents do not judge launcher clicks ([`docs/conventions/boot-lifecycle.md`](docs/conventions/boot-lifecycle.md)). Launcher dialogs are wired into the live launch path (`scripts/tbg/TbgLauncherDialogs.ps1`, `Invoke-FrozenLauncherDialogSweep` in `scripts/launcher-frozen-context-nav.ps1`) and must clear in code within 2000 ms. Decision taxonomy for all life cycles ([`docs/conventions/strangler-decision-taxonomy.md`](docs/conventions/strangler-decision-taxonomy.md)): deterministic becomes code, non-deterministic becomes a decision model, anything harder goes to an agent; there are no human gates. Lifecycle judgement is governed by the Strangler Pattern and provenance ledger: annotate every sprint with `Invoke-WorkflowStrangler.cmd`, close only with annotation, and chain decision records with `Invoke-LifecycleProvenance.cmd` ([`docs/conventions/workflow-strangler.md`](docs/conventions/workflow-strangler.md), [`docs/conventions/lifecycle-provenance.md`](docs/conventions/lifecycle-provenance.md)).
Do not generate inline `Get-Process -Name 'Bannerlord'`. Use `Get-BannerlordProcessDetection` from `scripts/bannerlord-paths.ps1`. Before any launch/stop/build/install, classify processes through `.tbg/workflows/runtime-context-continuity.contract.json`.

### 8.1 Party Inventory and Herd Disposal (all lifecycles)
Any lifecycle that disposes of surplus party items or animals follows [`docs/conventions/party-disposal-governance.md`](docs/conventions/party-disposal-governance.md): **town trade first** — open a settlement Trade menu, preferably with a town, and sell everything the merchant can buy before discarding. If no settlement/trade menu is reachable or the merchant cannot buy the remainder, fall back to discarding only the amount needed to restore party function and herd balance. Preserve the fastest reserve mounts, never click the discard-panel Take All double-arrow (move named unwanted stacks only), and do not add troops to dilute herding. Validator: `scripts/verify-party-disposal-governance-contract.ps1`.

### 8.2 Single blacksmithing and stamina entry point (all lifecycles)
Every agent, harness and lifecycle uses **`Smithing.cmd`** (`scripts/tbg/Invoke-TbgSmithing.ps1`) for blacksmithing and blacksmith stamina management. Direct `RunBlacksmithingNow`, `PlanBlacksmithingNow`, `RunBlacksmithingLoopNow`, `AbortBlacksmithingLoopNow` or `MeasureStaminaRegenNow` calls outside `Smithing.cmd` are an error. `Smithing.cmd` passes `Invoke-InteropGate.cmd` first (lifecycle `blacksmithing-stamina`, primitive `BLACKSMITHING_LOOP`, entryPoint `Smithing.cmd`); the gate holds with `HOLD_SMITHING_ENTRYPOINT_REQUIRED` or `HOLD_OPERATOR_NOT_IDLE`. The enforced algorithm: spend every usable point of stamina before waiting; stop the town wait the moment any smith reaches 100% stamina (`reached_full`) or a companion returns from a mission with usable stamina (`mission_return`), spend it, then wait again; smelt the most expensive weapons first (value, then tier) to unlock the most parts and materials; when no smeltable work remains, travel to the next town and buy the most expensive affordable weapons (gold floor kept) and smelt them. Contract: `.tbg/workflows/blacksmithing-stamina.contract.json`; validator: `scripts/tbg/Test-TbgBlacksmithingStamina.ps1`; doctrine: `docs/conventions/blacksmithing-algorithm.md`. Sliders, part choice and pre-Done semantic naming are codified in `.tbg/workflows/blacksmithing-design-doctrine.contract.json` (`docs/conventions/blacksmithing-design-doctrine.md`): use the newest unlocked parts to research and unlock new parts, pick order parts by client stats (not by newest), sweep the Size slider, and set the semantic metadata title on the weapon before the craft finishes (before Done). Read it through `Smithing.cmd doctrine`; do not re-explain it in another harness.

## 9. Entry Sequence
1. Identify repo/branch/sprint scope. 2. Inspect `git status`, `git log -5`. 3. Load `CODEBASE_MAP.md`. 4. Select primary skill from `.tbg/skills/manifest.json`. 5. Use fresh artifact state. 6. Require mutation+proof for install/setup/build/execute/deploy/merge/release. For composed proof and continuation, use `.tbg/workflows/end-to-end-validation.contract.json` and `.tbg/workflows/tbg-sprint-capsule.contract.json`; consumer handoffs include AgentSwitchboard and SysAdminSuite without proof promotion.

## 10. Proof Discipline
Proof levels: `contract -> harness -> static test -> build -> launcher -> command ACK -> behavior observed -> live runtime`. Do not collapse levels. Stale evidence is not completion.

## Lane router
| Lane | Skill |
|---|---|
| harness maturity | `harness-maturity` |
| repo floor/hygiene | `repo-floor-hygiene` |
| skills/prompts/refactoring | `agent-skill-factoring` |
| local artifact engine | `local-artifact-engine` |
| evidence certification | `runtime-evidence-certification` |
| crash/incident triage | `runtime-incident-triage` |
| ForgeStop/build/launch/Continue | `launcher-lifecycle` |
| window lifecycle | `window-lifecycle-runtime` |
| campaign/route/trade | `route-visible-trade` |
| hotkeys/toggles/inbox | `operator-control-surface` |
| commit/push/PR/release | `implementation-completion` |
| stale PR recovery | `stale-pr-cherry-pick` |
| Continuum export | `continuum-interoperability` |
| compendium/long annotations | `compendium-preservation` |
| external coordinators | `agentic-operations` |
| terminal ergonomics | `operator-terminal-environment` |
| upstream MoonWake contracts/skills | `moonwake-contract-adapters` |
| interoperability enforcement/all lifecycles | `interoperability-enforcement` |
| Strangler annotation/provenance chain | `workflow-strangler` |
| game boot/click decision table | `boot-lifecycle` |
| hideout discovery/pinning | `hideout-discovery` |

Compatibility aliases only. Map: A=Cert/Evidence/Git/PR; B=Runtime/Readiness; C=Launcher/lifecycle/window; D=Docs/atlas. Runner owns evidence capture.

## 12. Current-State Pointers
Mutable state resolved from: `artifacts/latest/tbg-chat-packet.json`, `artifacts/latest/tbg-sprint-capsule.json`, `artifacts/latest/artifact-engine/artifact-engine.handoff.md`, `docs/handoff/blacksmithguild-agent-coordination.md`, `docs/handoff/runtime-state-routing.md`, and current Git state.

## 13. Completion Report
Name: completed work, files changed, artifacts, validation output, skipped checks, blockers, risks, Git/PR state, exact next command. For interrupted work: checkpoint SHA, preserved/excluded files, last completed validation, first pending validation. Use sprint capsule for cross-agent continuation. No completion without SHA, validated proof, or exact blocker.
