# Interoperability enforcement (all lifecycles)

**Problem:** TBG had live-game computer-use and entry-point rules, but it had no interoperability contracts. A lifecycle could close the game or act on the shared desktop without operator-first idle arbitration, without per-primitive window admission, and without a closeout gate. MoonWake already proves this standard; TBG now adopts it.

**Rule:** Every TBG lifecycle consults one deterministic gate: `Invoke-InteropGate.cmd` (`scripts/tbg/Invoke-TbgInteropGate.ps1`, policy `scripts/tbg/TbgInterop.ps1`). The gate decides; it never clicks, closes, launches, or mutates anything. The RGL Command line console is an internal transport only, started from the TBG console path and always closed after every command; it is never a user-facing overlay or receipt surface. Close and destructive primitives are hard-denied to agents in every lifecycle. Automation never closes or kills a running Bannerlord or launcher: preflight, watchdog, F7, and cert paths fail closed with `BLOCKED_GAME_RUNNING` instead of terminating it. A human operator saves in game before closing; soft `ForgeStop.cmd` never closes the game. Any save created by an AI agent, script, mod automation, or runner must use the prefix `TBG_AI_AUTHORED_` so its authorship cannot be confused with human-created saves; human saves stay untouched. The game stops only through a human-confirmed `ForgeStop.cmd`, restarts only through the restart gate (operator has saved, operator is idle, goal set includes restart), and closing the game is never completion.

Machine-readable contracts: `.tbg/workflows/interoperability-enforcement.contract.json` plus `.tbg/workflows/operator-idle-interop.contract.json`, `.tbg/workflows/host-effect-boundary.contract.json`, `.tbg/workflows/desktop-window-admission.contract.json`, and `.tbg/workflows/parent-objective-continuity.contract.json`. Validator: `scripts/tbg/Test-TbgInteropEnforcement.ps1`. Skill: `.tbg/skills/interoperability-enforcement/SKILL.md`.

Related: [`live-game-computer-use.md`](live-game-computer-use.md) · [`execution-entry-points.md`](execution-entry-points.md) · [`moonwake-contract-adapters.md`](moonwake-contract-adapters.md) · `AGENTS.md`

---

## 1. Upstream standard (MoonWake, read-only)

MoonWake is the read-only upstream for these interoperability contracts (commit `5996f21d`): `harness/contracts/operator-idle-interop.v1.json`, `host-effect-boundary.v1.json`, `desktop-window-admission.v1.json`, `harness-surface-registry.v1.json`, `harness-environment-identity.v1.json`, `parent-objective-continuity.v1.json`, `computer-use-affordance.v1.json`, and the canonical ontology `moonwake-ontology.v1.json`. TBG owns local contracts with the same semantics and TBG schemas. Binding an upstream contract never fuses its authority into TBG or into the gate.

Canonical terms reused from the MoonWake ontology: `desktop-idle-signal` (presence evidence only, never authority), `desktop-action-admission`, `host-effect-observation`, `parent-objective`, `work-lane`, `unknown-effect`, `recovery-avenue`, `proof-boundary`.

## 2. Operator-first cooperative session arbitration

When the operator touches the keyboard or mouse, or resumes active use of the shared computer, the next safe checkpoint yields the desktop. Resume eligibility is 3000 ms of continuous input inactivity, then revalidate session, target and authority and perform one bounded action. Repeat for every desktop-bound step.

| Element | Value |
|---|---|
| Continuous idle | `3000 ms` |
| Probe freshness | `500 ms` |
| Double check before one effect | `200 ms`, same input epoch, under the shared lock |
| User active | `WAIT_FOR_3000MS_IDLE` or `YIELD_OPERATOR_INPUT`; no effect |
| Confirmation interrupted | `YIELD_OR_RECHECK`; no effect |
| Stop, lock, stale probe, session changed | `HOLD_*`; no effect, never sidestepped |
| Effect callback returned | one bounded effect ran; host still needs independent readback |
| Callback threw or readback failed | `UNKNOWN_EFFECT_NO_RETRY`; next step is null |

A **yield** is a checkpoint, not a failure: it consumes no attempt budget and blocks no other lane. A **hold** is a host, session or authority gate: never sidestep it by choosing another interface. Idle presence is never authority: `RESUME_CANDIDATE` carries `can_execute_effect=false`, and the trusted host owns the probe, lock, authority and effect.

## 3. Host-effect boundary and hard-denied primitives

Active-desktop input routes to screen admission. Close and destructive primitives are hard-denied in **every** lifecycle and **every** operator state, including when the operator is idle and the goal set authorizes computer use:

`CLOSE_WINDOW`, `CLOSE_GAME`, `CLOSE_LAUNCHER`, `QUIT_GAME`, `QUIT_LAUNCHER`, `QUIT_BROWSER`, `KILL_PROCESS`, `ALT_F4`, `CLICK_EXIT`, `EXIT_GAME`, `DELETE_SAVE`, `DELETE_FILE`, `FORCE_KILL`, `TASKKILL`, `STOP_PROCESS`, `ARCHIVE_CHAT`, `DELETE_CHAT`.

The refusal state is `HOLD_DESTRUCTIVE_PRIMITIVE_DENIED`.

| Operation on the game session | Disposition |
|---|---|
| `FORGE_STOP` through `ForgeStop.cmd` | allowed operator soft stop; never closes the game |
| `FORGE_STOP_FORCE` through `ForgeStop.cmd force` | human-only emergency: interactive typed confirmation, operator idle >= 3000 ms, and explicit emergency authority (`HOLD_OPERATOR_CONFIRMATION_REQUIRED` / `HOLD_OPERATOR_NOT_IDLE` otherwise) |
| `RESTART_GAME` or `RELOAD_MODS` | `HOLD_RESTART_NOT_AUTHORIZED` unless operator has saved, operator is idle, and the goal set includes restart; entry must be `ForgeStop.cmd` or a registered launch entry |
| `LAUNCH_GAME` | registered launch entry only (`Forge.cmd`, `ForgeContinue.cmd`, `RunCharacterBuildAttach.cmd`); `HOLD_GAME_RUNNING` when a game is running |
| Computer-use click/keys near Exit or Close | hard-denied; agent input never confirms a stop or restart |

Closing out work means a proven closeout. It never means closing, quitting, or killing the game, launcher, window, or process.

### 3.1 Save-before-close and AI-authored save names

- **Never close while the user is playing.** Automated paths (`Invoke-TbgFreshTestLaunchPreflight`, `Run-Tbg...`, F7 loops, live certs, launcher stall watchdog) throw `BLOCKED_GAME_RUNNING` and leave Bannerlord running. They never call `Stop-Process`, `CloseMainWindow`, or `taskkill` on Bannerlord or its launcher.
- **Save before any operator close.** The human operator saves in game before closing; emergency `ForgeStop.cmd force` requires an interactive console, 3000 ms idle, and the exact typed confirmation phrase. Noninteractive/agent attempts fail closed (`HOLD_OPERATOR_CONFIRMATION_REQUIRED`).
- **Authorship is semantic.** Every save written by the mod, a script, a runner, or a clone helper uses the prefix `TBG_AI_AUTHORED_` (for example `TBG_AI_AUTHORED_DevStart` or `TBG_AI_AUTHORED_...`). Legacy human and approved disposable saves remain readable but are never renamed or overwritten. Central helpers: `scripts/tbg/TbgSessionGuard.ps1`; runtime mirror: `DevSaveResolver.EnsureAiAuthoredSaveName` and `SaveSafetyClassifier`.
- **3-second idle before any game effect.** Scripted game commands and desktop effects wait for 3000 ms of continuous operator input idle (`Get-TbgOperatorIdleMs`); active input yields instead of acting.

### 3.2 RGL console is internal transport only — never a user-facing overlay

**Incident (2026-12-27):** an agent typed live commands directly into the raw **RGL Command line console** over the game screen and left that overlay visible as the receipt. That breaks the game experience and the interoperability contracts. The RGL console is an internal transport only and is hidden by default. Default TBG native commands use the hidden mod-side backend (`RunNativeConsoleCommands`), which calls Bannerlord's command dispatcher directly and never opens, focuses, or leaves RGL on screen. Only an explicit `-ShowConsole` opt-in may force the visible RGL console for one bounded transaction.

| Rule | Requirement |
|---|---|
| Start path | A live command must start from a registered TBG console path (`TBG_CONSOLE`: TBG Home, `Grant-TbgHeroPoints.cmd`, `Grant-TbgTrainer.cmd`, or their wrappers). Agents never open or type into RGL directly. |
| Default hidden backend | Default TBG native commands go through `NativeConsoleTransportService` (`RunNativeConsoleCommands`) and `scripts/tbg/TbgNativeConsoleTransport.ps1`. The mod executes whitelisted native commands in-process via `CommandLineFunctionality.CallFunction`; no RGL overlay is opened or focused, and the operator's focus is not stolen. |
| Explicit visible opt-in | `-ShowConsole` on the hero, trainer, or spawn wrappers is the only path that forces the visible RGL console, and only for one bounded transaction. It is never the default. |
| Transport primitive | The admitted RGL use is gate primitive `RGL_CONSOLE_TRANSPORT` with `consoleRoute.startedBy` in `TBG_CONSOLE`, `TBG_HOME`, `TBG_WRAPPER`. |
| Close after every command | The same TBG transaction opens RGL only for the explicit bounded transport and closes it completely in a `finally` path, including errors. There is no `keepConsoleOpen` / pin-open option. |
| User-facing receipts | Receipts stay on the **TBG console** (TBG Home local receipt log/app) or the **in-game feed** (`InformationManager.DisplayMessage`, `NativeConsoleReceipt`). `RGL_OVERLAY` is a forbidden receipt surface. |
| Restore normal screen | After transport the game remains open on its normal screen with no RGL overlay; closeout reports if an RGL overlay remains. |
| Gate holds | `HOLD_RGL_CONSOLE_NOT_TBG_ROUTED` (missing/unknown starter), `HOLD_RGL_OVERLAY_LEFT_OPEN` (`closeAfterCommand` not true), `HOLD_RGL_OVERLAY_NOT_USER_FACING` (`rawRglOverlay` true or `receiptSurface` not `TBG_CONSOLE` / `IN_GAME_FEED`). |

Enforced in `src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs` (hidden default, no RGL toggle), `scripts/tbg/TbgNativeConsoleTransport.ps1` (default wrapper transport), `scripts/tbg/TbgNativeConsole.cs` (explicit `-ShowConsole` only; always closes RGL in `finally`), `scripts/tbg/TbgInterop.ps1` (`Get-TbgRglConsoleTransportDecision`), the wrappers, TBG Home, and `Test-TbgInteropEnforcement.ps1` / `Test-TbgHome.ps1`.

## 4. Desktop window admission

Admission is per primitive and re-checked after every step: the foreground PID equals the intended target PID; the foreground HWND equals the intended HWND when several windows exist; the process is on the allowlist (`Bannerlord`, `TaleWorlds.MountAndBlade.Launcher`, `TaleWorlds.MountAndBlade`, `MountAndBlade`); the lifecycle is a registered desktop lifecycle; the goal set authorizes computer use; and the idle interop returns `RESUME_CANDIDATE` with a fresh probe and the double check. A missing target is `HOLD_TARGET_UNOBSERVED`; a non-allowlisted process is `HOLD_TARGET_NOT_ALLOWED`; a PID/HWND mismatch is `HOLD_TARGET_MISMATCH`. A window title, tab, screenshot or remembered location is never identity.

## 5. Parent-objective continuity and closeout refusal

Lanes carry a decision (`AUTHORIZED`, `HOLD`, `NOT_SELECTED`, `NEEDS_DECISION`) and an execution state (`VERIFIED_DONE`, `NOT_STARTED`, `RECOVERY_REQUIRED`, `ELIGIBILITY_RESEARCH`, `UNKNOWN_EFFECT`, `EXTERNAL_BLOCKED`). A request for `PAUSE` or `DONE` runs through the closeout gate:

| Situation | Verdict | Exit |
|---|---|---|
| Any lane has `UNKNOWN_EFFECT` | `HOLD_RECONCILE_UNKNOWN_EFFECT` — readback first, never replay | 2 |
| An authorized lane has `NOT_STARTED`, `RECOVERY_REQUIRED`, or `ELIGIBILITY_RESEARCH` | `REJECTED_PREMATURE_TERMINATION`; return the next lane | 3 |
| All lanes `VERIFIED_DONE` with complete coverage | `REQUIRES_PROVIDER_FINAL_VERIFICATION`; candidate only, not live completion | 0 |
| Lanes held, unselected, or coverage incomplete | `REQUIRES_EXTERNAL_GATE_REVIEW`; closing the game or task is not completion | 0 |

Closing the game is never completion. A tool, visibility, or window failure affects its lane; an independent ready lane must still be returned.

## 6. Lifecycle enforcement table (all lifecycles)

| Lifecycle | Kind | Owner doc | Required interop |
|---|---|---|---|
| `launcher-start` | host-entry | `docs/conventions/execution-entry-points.md` | host-effect-boundary, desktop-window-admission, parent-objective-continuity |
| `launcher-dialogs` | desktop | `docs/conventions/live-game-computer-use.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity |
| `main-menu-new-campaign` | desktop | `docs/conventions/live-game-computer-use.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity |
| `character-creation` | desktop | `docs/conventions/live-game-computer-use.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity |
| `campaign-map` | desktop | `docs/conventions/live-game-computer-use.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity |
| `menus-dialogs` | desktop | `docs/conventions/live-game-computer-use.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity |
| `session-stop` | host-entry | `docs/conventions/execution-entry-points.md` | host-effect-boundary, parent-objective-continuity |
| `restart-reload` | host-entry | `docs/conventions/live-game-computer-use.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity |
| `upstream-contract-walk` | isolated | `docs/conventions/moonwake-contract-adapters.md` | host-effect-boundary, parent-objective-continuity |
| `git-evidence-commit-push` | isolated | `docs/conventions/interoperability-enforcement.md` | host-effect-boundary, parent-objective-continuity |
| `closeout-report` | closeout | `docs/conventions/interoperability-enforcement.md` | parent-objective-continuity |

## 7. Gate command

```text
Invoke-InteropGate.cmd -RequestJson "<json>"
Invoke-InteropGate.cmd -RequestFile <path>
<request.json> | Invoke-InteropGate.cmd
```

Request: `{"schema":"tbg.interop-gate.request/v1","lifecycle":"character-creation","primitive":"CLICK","goalSet":{"authorizesComputerUse":true,"operatorSaved":false,"operatorIdle":false,"restartWithLatestMods":false},"target":{"processName":"Bannerlord","foregroundPid":44112,"intendedPid":44112,"foregroundHwnd":"0x1A2B","intendedHwnd":"0x1A2B"},"sessionRef":"console-1","nowMs":1000,"observation":{"session_ref":"console-1","sampled_ms":900,"input_epoch":7,"idle_ms":3200,"session_state":"ACTIVE","operator_hold":false},"priorInputEpoch":7}`

Exit codes: `0` no hold (allowed decision or yield checkpoint; check `allowed`, `yield`, `state`); `1` invalid request; `2` `HOLD_*` or `HOLD_RECONCILE_UNKNOWN_EFFECT`; `3` `REJECTED_PREMATURE_TERMINATION`.

## 8. Hook-up points and proof boundary

The gate is referenced by `AGENTS.md`, the live-game computer-use contract, the execution-entry-points contract, the MoonWake adapter contract, `.githooks/pre-push`, and the `interoperability-enforcement` CI workflow. Validation covers static contracts, a policy truth table, synthetic host callbacks, and gate CLI fixtures for every lifecycle.

Proof ceiling: source-level policy, synthetic callbacks, and central guard scripts. NOT proven here: live game close/restart behavior, real in-game 3000 ms input measurement, provider readback. The running Bannerlord PID is not touched by validation.
