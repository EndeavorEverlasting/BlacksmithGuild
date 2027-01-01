# Interoperability enforcement (all lifecycles)

**Problem:** TBG had live-game computer-use and entry-point rules, but it had no interoperability contracts. A lifecycle could close the game or act on the shared desktop without operator-first idle arbitration, without per-primitive window admission, and without a closeout gate. MoonWake already proves this standard; TBG now adopts it.

**Rule:** Every TBG lifecycle consults one deterministic gate: `Invoke-InteropGate.cmd` (`scripts/tbg/Invoke-TbgInteropGate.ps1`, policy `scripts/tbg/TbgInterop.ps1`). The gate decides; it never clicks, closes, launches, or mutates anything. No desktop effect is admitted while the operator is in a battle/mission, conversation/dialogue, town dialogue, trade, crafting, inventory, or any operator-owned in-progress state: automation yields and sends no input until the operator finishes and the game returns to a safe surface. Every activation must bind one visible, named control read from the current screen whose state is explicitly `enabled`; a disabled or grayed-out control is never clicked, and agent input never selects an NPC dialogue option. The RGL Command line console is an internal transport only, started from the TBG console path and always closed after every command; it is never a user-facing overlay or receipt surface. Close and destructive primitives are hard-denied to agents in every lifecycle. The single bounded exception is gate primitive `SAVE_VERIFIED_CLOSE` through `ForgeReload.cmd`, available in every lifecycle (restart and autonomous play): it may close the game only after 3000 ms of operator input idle, a safe screen, and a save verified on disk (the operator's own fresh save on disk; the mod never auto-saves or quits for the close), and never with Alt+F4, `Stop-Process`, or `taskkill`. There is no human authorization file and no goal-set gate. Preflight, watchdog, F7, and cert paths fail closed with `BLOCKED_GAME_RUNNING` instead of terminating the game; soft `ForgeStop.cmd` never closes the game. Any save created by an AI agent, script, mod automation, or runner must use the prefix `TBG_AI_AUTHORED_` so its authorship cannot be confused with human-created saves; human saves stay untouched. The game stops only through a human-confirmed `ForgeStop.cmd` or the save-verified close, and closing the game is never completion.

Machine-readable contracts: `.tbg/workflows/interoperability-enforcement.contract.json` plus `.tbg/workflows/live-game-computer-use.contract.json`, `.tbg/workflows/operator-idle-interop.contract.json`, `.tbg/workflows/host-effect-boundary.contract.json`, `.tbg/workflows/desktop-window-admission.contract.json`, and `.tbg/workflows/parent-objective-continuity.contract.json`. Validators: `scripts/tbg/Test-TbgInteropEnforcement.ps1` and `scripts/tbg/Test-TbgLiveGameComputerUse.ps1`. Skill: `.tbg/skills/interoperability-enforcement/SKILL.md`.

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

### 2.1 Operator-owned in-progress game states (battle, dialogue, trade, crafting, inventory)

**Incident (2026-12-27):** while the operator was playing, an agent sent blind Escape/Space/foreground-click input during a battle and through a town dialogue. It selected the NPC dialogue option "Sorry, I can't do that right now" and then tried to click the grayed-out "Save And Exit" item while the pause menu reported that the option was disabled due to an ongoing conversation. Idle input age alone was not enough: the operator was in active gameplay, not idle at a ready screen.

Every desktop effect must include `gameContext` read from the fresh `BlacksmithGuild_Status.json` through `Get-TbgLiveGameActivityFromStatus` (`scripts/tbg/TbgSessionGuard.ps1`) and checked by `Get-TbgLiveGameContextDecision` (`scripts/tbg/TbgInterop.ps1`). The request names `activity` and the in-progress flags (`missionActive`, `battleActive`, `conversationActive`, `dialogueActive`, `tradeActive`, `craftingActive`, `inventoryActive`, `operatorInProgress`). Missing context is `HOLD_GAME_CONTEXT_REQUIRED`; an unregistered activity is `HOLD_GAME_CONTEXT_UNKNOWN`; neither ever defaults to safe.

| Current game activity or flag | Decision | Exit | What automation does |
|---|---|---|---|
| Battle, mission, tournament (`isMissionActive`, `isBattle`, `isTournament`, `MISSION`, `BATTLE`) | `YIELD_OPERATOR_IN_PROGRESS` | 0 | Let the operator finish the battle. Send no input, do not open or close menus, do not press Escape or Space. Re-observe after it ends. |
| Conversation or town dialogue (`isConversation`, `DIALOGUE`, `CONVERSATION`, `conversationActive`) | `YIELD_OPERATOR_DIALOGUE_ACTIVE` | 0 | Wait until the operator ends the conversation. Never select an NPC dialogue option. |
| Trade, crafting/smithing, inventory, or `operatorInProgress=true` | `YIELD_OPERATOR_IN_PROGRESS` | 0 | Let the operator finish. Send no input. |
| Safe surface (`LAUNCHER_DIALOG`, `MAIN_MENU`, `CHARACTER_CREATION`, `CAMPAIGN_MAP`, `PAUSE_MENU`, `SETTLEMENT_MENU`, `SAVE_DIALOG`, `EXIT_CONFIRMATION`, `IN_GAME_NOTICE`) | `GAME_CONTEXT_SAFE`; continue to UI and idle checks | 0 | A safe context is not authority: UI affordance, target admission, 3000 ms idle, and goal authority must still pass. |
| Missing or unknown context | `HOLD_GAME_CONTEXT_REQUIRED` / `HOLD_GAME_CONTEXT_UNKNOWN` | 2 | Re-read status and the screen; send no input. |

Activity mapping from `BlacksmithGuild_Status.json`: `stateMachine.isConversation` or `ConversationState` -> `DIALOGUE`; `isMissionActive`, `isBattle`, `isTournament` -> `MISSION`; `isTrading` -> `TRADE`; `isSmithing` or `CraftingState` -> `CRAFTING`; `InventoryState` -> `INVENTORY`; `session.settlementMenuOpen` -> `SETTLEMENT_MENU`; `isMapMenuOpen` -> `PAUSE_MENU`; campaign map -> `CAMPAIGN_MAP`. Safe activities are also lifecycle-scoped: `launcher-dialogs` accepts `LAUNCHER_DIALOG` / `LAUNCHER` / `MAIN_MENU`; `main-menu-new-campaign` accepts `MAIN_MENU`; `character-creation` accepts `CHARACTER_CREATION`; `campaign-map` accepts `CAMPAIGN_MAP` / `PAUSE_MENU` / `SETTLEMENT_MENU`; `menus-dialogs` accepts `SAVE_DIALOG` / `EXIT_CONFIRMATION` / `IN_GAME_NOTICE` / `PAUSE_MENU` / `SETTLEMENT_MENU`. A safe activity for another lifecycle holds with `HOLD_GAME_CONTEXT_UNKNOWN`. Anyone may observe read-only. After a yield, return to the same lifecycle only after a fresh observation shows a safe activity, the operator has been idle for 3000 ms, and the save/restart preconditions are still true.

### 2.2 Current-screen UI affordance (enabled controls only; never dialogue options)

Every desktop activation primitive (`CLICK`, `DOUBLE_CLICK`, `RIGHT_CLICK`, `KEY`, `HOTKEY`, `TYPE`, `PASTE`, `MOVE`, `SCROLL`, `DRAG`, `SEND_KEYS`) must include a `ui` object read from the current screen: `controlName`, `controlState`, `actionKind`, and `observedFromCurrentScreen: true`. `Get-TbgUiAffordanceDecision` returns:

| UI state | Decision | Exit |
|---|---|---|
| `controlName` or `actionKind` missing, or `observedFromCurrentScreen` not true | `HOLD_UI_AFFORDANCE_REQUIRED` | 2 |
| `actionKind` is `DIALOGUE_OPTION`, `NPC_DIALOGUE_OPTION`, `DIALOGUE_CHOICE`, or `CONVERSATION_OPTION` | `HOLD_OPERATOR_DIALOGUE_ACTION_DENIED` | 2 |
| `controlState` is `disabled`, `grayed`, `grayed_out`, `inactive`, `blocked`, or `not_available` | `HOLD_UI_CONTROL_DISABLED` | 2 |
| `controlState` is missing or not explicitly `enabled` | `HOLD_UI_CONTROL_STATE_UNKNOWN` | 2 |
| Named control is explicitly `enabled` and observed on the current screen | `UI_AFFORDANCE_BOUND`; continue to target and idle checks | 0 |

Rules:

- **Read before acting.** Take a fresh screenshot or current-screen read for every activation. A remembered control, old screenshot, or tooltip is never current state.
- **Disabled means never actionable.** Do not click a grayed-out control. Do not "retry" it with Escape, Space, Enter, or another key. Do not click an enabled-looking dialogue item to dismiss a menu.
- **Never choose NPC dialogue options.** Dialogue choices belong to the operator. If a conversation is active, yield (`YIELD_OPERATOR_DIALOGUE_ACTIVE`). Even when the operator is idle, an action whose `actionKind` is a dialogue option is denied (`HOLD_OPERATOR_DIALOGUE_ACTION_DENIED`).
- **Prefer named visible affordances.** To leave a town menu, use its visible `Leave` item. To open the game menu, use the visible bottom-left ellipsis button. Do not fumble with repeated Escape/Space guesses. Save/exit menu items that are disabled by an ongoing conversation stay untouched; wait for the conversation to end and re-read the screen.
- **Click/exit authority is unchanged.** Hard-denied close/exit primitives remain denied; an enabled UI item does not override `HOLD_DESTRUCTIVE_PRIMITIVE_DENIED` or the save-verified close gate. The only non-hard-denied close path is `SAVE_VERIFIED_CLOSE` through `ForgeReload.cmd` after 3000 ms of operator idle, a safe screen with a fresh status file (a stale status file is unknown), and the operator's own fresh save on disk (never an AI-authored save). No human authorization file and no goal-set gate are needed.

## 3. Host-effect boundary and hard-denied primitives

Active-desktop input routes to screen admission. Close and destructive primitives are hard-denied in **every** lifecycle and **every** operator state, including when the operator is idle and the goal set authorizes computer use. The only bounded exception is the separate host-effect primitive `SAVE_VERIFIED_CLOSE`, which is limited to `ForgeReload.cmd` in every lifecycle after 3000 ms of operator idle, a safe screen with a fresh status file (a stale status file is unknown), and the operator's own fresh save on disk (never an AI-authored save). There is no human authorization file and no goal-set gate; `-GoalIncludesRestart` changes nothing. It never admits any of the hard-denied primitives below:

`CLOSE_WINDOW`, `CLOSE_GAME`, `CLOSE_LAUNCHER`, `QUIT_GAME`, `QUIT_LAUNCHER`, `QUIT_BROWSER`, `KILL_PROCESS`, `ALT_F4`, `CLICK_EXIT`, `EXIT_GAME`, `DELETE_SAVE`, `DELETE_FILE`, `FORCE_KILL`, `TASKKILL`, `STOP_PROCESS`, `ARCHIVE_CHAT`, `DELETE_CHAT`.

The refusal state is `HOLD_DESTRUCTIVE_PRIMITIVE_DENIED`.

| Operation on the game session | Disposition |
|---|---|
| `FORGE_STOP` through `ForgeStop.cmd` | allowed operator soft stop; never closes the game |
| `FORGE_STOP_FORCE` through `ForgeStop.cmd force` | human-only emergency: interactive typed confirmation, operator idle >= 3000 ms, and explicit emergency authority (`HOLD_OPERATOR_CONFIRMATION_REQUIRED` / `HOLD_OPERATOR_NOT_IDLE` otherwise) |
| `RESTART_GAME` or `RELOAD_MODS` | allowed when the operator is idle (3000 ms), a verified save exists, and the entry is `ForgeStop.cmd` or a registered launch entry; no goal-set gate; otherwise `HOLD_OPERATOR_NOT_IDLE`, `HOLD_RELOAD_SAVE_REQUIRED`, or `HOLD_RESTART_ENTRYPOINT_REQUIRED` |
| `SAVE_VERIFIED_CLOSE` | available in every lifecycle with entry `ForgeReload.cmd`; requires operator idle (3000 ms), a fresh status file and the operator's own fresh save (never an AI-authored save). No human authorization file and no goal-set gate. The implementation writes `BlacksmithGuild_ResumeSave.json` and then closes cleanly with a verified-save window close (WM_CLOSE); otherwise `HOLD_RESTART_ENTRYPOINT_REQUIRED`, `HOLD_RELOAD_SAVE_REQUIRED`, or `HOLD_OPERATOR_NOT_IDLE` |
| `LAUNCH_GAME` | registered launch entry only (`Forge.cmd`, `ForgeContinue.cmd`, `RunCharacterBuildAttach.cmd`); the agent may choose and launch Bannerlord itself through these entries when the operator is idle for at least 3000 ms and no Bannerlord instance is running; a different game running on the host (for example The Sims 4) does not set `GameRunning` and does not block the launch; `HOLD_GAME_RUNNING` only when a Bannerlord instance or its launcher is already running; `HOLD_LAUNCH_ENTRYPOINT_REQUIRED` for any other entry. `open-bannerlord-launcher.ps1` checks this gate before the screen preflight and before launcher context creation (`BLOCKED_LAUNCH_GATE` on hold). |
| `SET_GAME_SCREEN` | host config effect on `engine_config.txt` and the TBG Home screen preference; allowed only while no Bannerlord instance or launcher is running (`ALLOW_GAME_SCREEN_CONFIG`), otherwise `HOLD_GAME_RUNNING`. It never closes or launches the game. Checked by `Set-TbgEngineDisplayTarget` in `scripts/tbg/TbgDisplaySettings.ps1`; TBG Home and the launcher screen preflight use that function. |
| Computer-use click/keys near Exit or Close | hard-denied; agent input never confirms a stop or restart |

Closing out work means a proven closeout. It never means closing, quitting, or killing the game, launcher, window, or process.

### 3.0 Launch authority (agent chooses the game)

The agent may choose and launch Bannerlord itself through the registered entry points (`Forge.cmd`, `ForgeContinue.cmd`, `RunCharacterBuildAttach.cmd`) when the operator is idle for at least 3000 ms and no Bannerlord instance is running. No separate workflow contract or human authorization file needs to grant launch authority; the interop gate is the single enforcement point. A different game running on the host (for example The Sims 4) is not a Bannerlord session and does not set `GameRunning`; it does not block a Bannerlord launch. `HOLD_GAME_RUNNING` applies only when a Bannerlord instance or its launcher is already running, and the agent never closes or kills that instance to make room. `HOLD_LAUNCH_ENTRYPOINT_REQUIRED` applies to any non-registered entry. This rule is enforced across every lifecycle in the lifecycle enforcement table.

### 3.3 Cross-screen and cross-app continuity (agents and repo lifecycles continue)

When the operator is active on another screen or app (for example playing The Sims 4), agents and repo lifecycles continue. Only Bannerlord game-session effects wait for the 3000 ms operator idle gate; other-app activity is not a Bannerlord session and does not stall repo work, builds, tests, commits, or non-game lifecycles. A Bannerlord game-session effect waits for the 3000 ms idle gate only while the Bannerlord window is the foreground window. When the Bannerlord window is not the foreground window, the operator is in another app or on another screen: the mod needs no focused control of the Bannerlord window, and its background work (command inbox, blacksmithing loop, automation save and reload) proceeds while the operator plays a game, holds a meeting, or uses other applications. Desktop input primitives (click, key, type) still need Bannerlord in the foreground and 3000 ms idle. The operator may click, type, dictate, or play on the other screen without interrupting what happens on Bannerlord's screen (screen 2). The unfocused rule covers every game-session effect, including `SAVE_VERIFIED_CLOSE`, `AUTOMATION_SAVE_CLEAN_CLOSE`, `RELOAD_MODS`, `RESTART_GAME` and `FORGE_STOP_FORCE`: while Bannerlord is not the foreground window, the app can save, close, reboot, restart and continue its lifecycles on its own screen without interrupting the operator. Focus priority is operator first (see 3.6). A different game running on the host does not set `GameRunning` and does not block a Bannerlord launch; `HOLD_GAME_RUNNING` applies only when a Bannerlord instance or its launcher is already running. Repo work, lifecycle orchestration, and non-game automation proceed without waiting for operator idle; they never touch the game session and never bypass the interop gate for game-session effects. All agents and scripts keep other apps and games open: they never close, quit, or kill any app or game other than Bannerlord, and they never close the user's other game (for example The Sims 4). This rule is enforced across every lifecycle in the lifecycle enforcement table.

### 3.4 Hostile settlement exclusion (all lifecycles, governance)

**Incident (2026-12-31):** an order run teleported the party to a town whose faction was at war with the player (Dunglanys). The game opened the `town_outside` gate menu (approach, disguise, besiege, leave) with no town options; the blacksmithing loop read that as operator takeover and aborted, and the party was stuck there. 

**Rule:** a settlement whose faction is at war with the player faction is never a lifecycle target for travel, trade, resupply or crafting orders. Every relevant lifecycle checks `HostileSettlementGuard.IsHostileToPlayer(settlement)` (`src/BlacksmithGuild/DevTools/HostileSettlementGuard.cs`) and uses a friendly settlement instead: `AutoTravelService` blocks hostile destinations (`TravelBlocked`), `CraftingOrderService` skips orders in hostile towns and refuses to travel there, `BlacksmithingResupplyService` returns no offers in a hostile town, and the blacksmithing loop skips hostile towns in `FindNearestTown` and leaves a `town_outside` gate menu for the nearest friendly town (it is the game's arrival screen, not an operator screen; at real operator screens such as smithy, tavern, arena or inventory the loop pauses and resumes after 3000 ms idle on a legal surface). Contract: `.tbg/workflows/blacksmithing-stamina.contract.json` (`hostileSettlementRule`); validator: `scripts/tbg/Test-TbgBlacksmithingStamina.ps1`.

### 3.5 Leftmost-display coexistence (all lifecycles, governance)

**Incident (2026-12-31):** live blacksmithing certification ran while the operator played The Sims 4 on the right (primary) display. After `ForgeReload.cmd` closed and relaunched the game, the Bannerlord window stayed on the right display (0,0)-(1920,1080) and the game took the foreground from the user's game. The mod worked in the background, but the operator's screen was taken by Bannerlord.

**Rule:** on a multi-display computer the Bannerlord window lives on the **leftmost display** only while another game or app fills a non-leftmost display (the operator's main screen; for example The Sims 4 in fullscreen). When no game or app fills the main screen, Bannerlord uses the Windows **main (primary) display** instead of the leftmost display. This is governance across all lifecycles, not a one-time fix:

- **Condition.** The display that counts as busy is the Windows primary display (`Get-TbgCoexistenceBusyMonitors` in the helper). The helper looks for a visible, non-minimized, activatable top-level window of another process (not a Bannerlord process, not the shell) with a title whose visible part fills at least 98% of the primary monitor (true fullscreen). A maximized or nearly full window, such as a chat app or settings window that leaves the taskbar and border exposed, does not count. If it finds a fullscreen window, the target is the leftmost display (least desirable). If it finds none, the target is the Windows primary display. With three displays, the primary display is the middle display: a fullscreen app on the far-right display does not push Bannerlord to the leftmost display. The mod service and the PowerShell helper use the same condition (`Test-TbgWindowFillsMonitor` in the helper). The automation cursor overlay is **not** another game or app: its click-through helper window (`cua-driver`, class `Cua.AgentCursorOverlay*`, `WS_EX_TRANSPARENT`, `WS_EX_NOACTIVATE`, spanning the whole desktop) is ignored by both the mod service and the PowerShell helper, so it never sets `otherGameDetected` and never moves Bannerlord to the leftmost display.

- **One helper, one placement entry.** `scripts/tbg/TbgBannerlordDisplay.ps1` computes the display topology (`EnumDisplayMonitors`), detects another fullscreen game or app on a non-leftmost display, finds the live Bannerlord game window (process allowlist `Bannerlord`, `TaleWorlds.MountAndBlade.Launcher`, `TaleWorlds.MountAndBlade`, `MountAndBlade`; title `Singleplayer PID`), and moves it to the monitor with the minimum left edge through `Set-TbgBannerlordWindowOnLeftmostScreen`. `scripts/tbg/Ensure-TbgBannerlordLeftmostScreen.ps1` is the placement entry and writes `BlacksmithGuild_DisplayCoexistence.json`.
- **Every launch and reload lifecycle.** `scripts/launcher-frozen-context-nav.ps1` (used by `Forge.cmd`, `ForgeContinue.cmd` and `ForgeReload.cmd`) places the window in `Emit-PostHandoffReadiness`; `scripts/forge-reload.ps1` records a `leftmost-display` step; `scripts/run-character-build-attach.ps1` places the window after launch.
- **The mod enforces it for its whole life.** `DisplayCoexistenceService` (`src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs`) runs at module load, every named lifecycle hook (through `FocusContinuityService.OnLifecycle`), and every application tick; it reports `displayCoexistence` in `BlacksmithGuild_Status.json` and writes `BlacksmithGuild_DisplayCoexistence.json`.
- **Never take the operator's screen.** Placement uses `SWP_NOZORDER|SWP_NOACTIVATE` and never activates the game when it is unfocused; it never closes, kills, or relaunches the game. When a placement does find the game in the foreground (the launcher click just gave it focus), the operator's window on another display gets the focus back. On a single display placement is a no-op. A move is placement, not a game-session effect: it needs no idle gate and never bypasses the gate for any click, key, save, close or reload.
- **Evidence.** `BlacksmithGuild_DisplayCoexistence.json` and status `displayCoexistence` record `monitorCount`, `leftmostDisplay`, `targetDisplay`, `otherGameDetected`, `windowFound`, `onLeftmostDisplay`, `onTargetDisplay`, `placedByMod`, `applyCount`, `reason` and `windowRect`. `onLeftmostDisplay` is true only when the game window is on the leftmost display; when no other fullscreen app is present and the game is on the main display, it is false and `onTargetDisplay` is true. The live probe carries `leftmostDisplayRequired` and `gameWindowOnLeftmostDisplay`.

Contract: `leftmostDisplayCoexistence` in `.tbg/workflows/interoperability-enforcement.contract.json`; validator: `scripts/tbg/Test-TbgInteropEnforcement.ps1`.

### 3.7 Lifecycle mode and operator input pause (all lifecycles)

The in-game lifecycles share one mode and presence gate, `OperatorModeService` (`src/BlacksmithGuild/DevTools/OperatorModeService.cs`). The mode is stored in `BlacksmithGuild_LifecycleMode.json` (schema `tbg.lifecycle-mode/v1`) and toggled with `Smithing.cmd mode auto|tandem|toggle|status` or the native console `tbg.lifecycle_mode [auto|tandem|toggle|status]`.

- **auto** (`auto-traverse`): auto-traverse, trade, smith, complete orders and resupply while the operator is absent (Bannerlord unfocused or 3000 ms input idle).
- **tandem** (auto-iterate at visited settlements): the operator drives travel; the lifecycle waits on the map and iterates trade, resupply, order, research and smithing at each settlement the operator visits. It never teleports, auto-travels, starts the trade circuit or triggers order travel.
- **Pause on operator input in every mode.** When Bannerlord is in the foreground and input idle is below 3000 ms, `OperatorModeService.IsOperatorInputActive()` is true. The blacksmithing loop pauses (`Paused`) instead of aborting, stops fast-forward, and resumes after idle on a legal surface; it never closes, switches or forces an operator screen. Mutating campaign ticks are gated: `AutoTravelService`, `MapTradeAutonomousService`, `CohesionExecutionDriver`, `AutonomousGuildLoopService` and `CraftingOrderService` hold instead of acting. `MapTradeAutonomousService.HoldForOperator()` holds an active route. Background work continues while Bannerlord is unfocused.
- **Notification governance.** Right-side map notifications show only rare outcomes (Party Rescue resolved/helper_lost/timeout, Named Ladder forged, Trade Route mission_done, and critical/fail). Blacksmithing forged/run_failed, routine trade, rest, circuit and route steps stay in the activity trace, JSONL receipts and native console (`tbg.activity_log`). All TBG map notices use the neutral `armycreation` style and `army_created` sound (never the newborn icon or child_born sound). Duplicate right-side notices within 10 seconds are suppressed and at most 6 TBG right-side notices stay visible. Clear all in one action with `tbg.notifications clear` (all), `tbg.notifications clear tbg` (TBG only), `tbg.notifications status`, or hotkey `Ctrl+Alt+U` through native `MapNotificationVM.RemoveAllNotifications`. High-risk rescue warnings use the center-screen trait-choice-style inquiry with `trait_change` sound and Y/N hotkeys, not a right-side notice.
- **Operator travel governance.** The default lifecycle mode is `tandem`: the operator travels the world and sees parties move; the mod auto-iterates only at visited settlements. `auto` traverses only while Bannerlord is unfocused (operator absent). While Bannerlord is foreground, `WarResponseService`, `MapTradeAutonomousService`, `AutoTravelService` autonomous routes, `BlacksmithingAutopilotService` in auto mode and the loop's travel phase do not take the main party away from the operator.
- **Lightweight live certification.** `GuildLog` writes through one background queue with 32 MB log rotation, `GranularActivityService` appends trace JSONL asynchronously, throttles snapshot writes to at most one per second, and truncates event/notice detail; campaign tick refresh is coalesced (`GameSessionState.RefreshCoalesced`) instead of running the full refresh multiple times per tick. Routine forge scans and smelts do not post in-game notices.

Contract: `lifecycleModeRules` and `operatorYieldRules` in `.tbg/workflows/blacksmithing-stamina.contract.json`; validators: `scripts/tbg/Test-TbgBlacksmithingStamina.ps1`, `scripts/tbg/Test-TbgInteropEnforcement.ps1`.

### 3.6 Focus priority (operator first) — corrected 2026-12-31

**Correction:** an earlier AI-written rule was too rigid. It said that automation close, reload, restart and force stop always need 3000 ms of real operator input idle, even when the operator is active on another screen. That is wrong. The operator is allowed to click, type, and dictate on the other screen without interrupting what happens on Bannerlord's screen (screen 2).

**Rule:**

- **Input on the other screen is not a focus fight.** When Bannerlord is not the foreground window, the operator is working or playing elsewhere. Operator input there never interrupts the lifecycle on Bannerlord's screen: background work, save, close, reload, restart and continue all run without waiting for operator idle. The app can reboot, restart, and continue its lifecycles on its own screen while the operator continues.
- **Focus matters only when parties fight for focus.** Agents, the repository, and the operator compete for focus only when Bannerlord is (or becomes) the foreground window over what the operator is doing.
- **The operator always wins that fight.** Automation never takes focus from the operator's active app, never leaves Bannerlord in front of it, and never clicks, types, or sends keys into the operator's app. Placement uses `SWP_NOZORDER|SWP_NOACTIVATE`; a launch or reload that does bring Bannerlord to the foreground gives the operator's window on the other display the focus back (section 3.5).
- **Idle gate when the operator is in the game.** The 3000 ms real-idle gate (`HOLD_OPERATOR_NOT_IDLE`, `WAIT_FOR_3000MS_IDLE`, `YIELD_OPERATOR_INPUT`) applies only while the Bannerlord window is the foreground window, or when the probe cannot tell where focus is. Desktop input primitives (click, key, type) still need Bannerlord in the foreground and 3000 ms idle.

Enforced by `Get-TbgInteropGateDecision -LiveProbe` (`scripts/tbg/TbgInterop.ps1`): `gameWindowFocused=false` (`operatorInputOnOtherApp=true`) sets `operatorIdle` for every game-session primitive; `liveProbe.operatorRealIdle` still records the real input idle. Validator: `scripts/tbg/Test-TbgInteropEnforcement.ps1`.

### 3.1 Save-before-close and AI-authored save names

- **Never close while the user is playing.** Automated paths (`Invoke-TbgFreshTestLaunchPreflight`, `Run-Tbg...`, F7 loops, live certs, launcher stall watchdog) throw `BLOCKED_GAME_RUNNING` and leave Bannerlord running. They never call `Stop-Process`, `CloseMainWindow`, or `taskkill` on Bannerlord or its launcher. The only close path is `ForgeReload.cmd`: it yields on battle, mission, dialogue, trade, crafting, inventory, or unknown status, waits for 3000 ms of operator idle, checks the interop gate `SAVE_VERIFIED_CLOSE` (`Get-TbgInteropGateDecision -LiveProbe`, recorded in `closeGate`) before it closes, waits for a fresh status file and a verified save on disk: the operator's own fresh save (never an AI-authored save; the mod never auto-saves or quits for the close), writes `BlacksmithGuild_ResumeSave.json` so the relaunched game resumes that save instead of the disposable dev save, and closes only then; it never kills the process. A stale status file is unknown: the gate treats a status file older than 10 s as unknown (`HOLD_GAME_CONTEXT_REQUIRED`), never as a safe screen. A screen or config change never needs a close: `SET_GAME_SCREEN` writes `engine_config.txt` only while the game is closed and never closes the game itself.
- **Save before any close.** The save before a close is the operator's own fresh save on disk, written before the close starts; ForgeReload never runs a mod auto-save and never quits the game itself. There is no human authorization file and no goal-set gate; `-GoalIncludesRestart` and `-OperatorSaved` change nothing. Emergency `ForgeStop.cmd force` requires an interactive console, 3000 ms idle, and the exact typed confirmation phrase. Noninteractive/agent attempts fail closed (`HOLD_OPERATOR_CONFIRMATION_REQUIRED`).
- **Authorship is semantic.** Every save written by the mod, a script, a runner, or a clone helper uses the prefix `TBG_AI_AUTHORED_` (for example `TBG_AI_AUTHORED_DevStart` or `TBG_AI_AUTHORED_...`). Legacy human and approved disposable saves remain readable but are never renamed or overwritten. Central helpers: `scripts/tbg/TbgSessionGuard.ps1`; runtime mirror: `DevSaveResolver.EnsureAiAuthoredSaveName` and `SaveSafetyClassifier`.
- **3-second idle before any game effect.** Scripted game commands and desktop effects wait for 3000 ms of continuous operator input idle (`Get-TbgOperatorIdleMs`); active input yields instead of acting.

### 3.1.1 Fresh-save close coalescence (2026-12-29)

**Incident:** `ForgeReload.cmd` accepted a reload-save artifact left by an earlier close request and closed the game while the operator was playing a tournament and trading at Lycaron. The reload then resumed from an old save and that play was lost.

**Rule:** `SAVE_VERIFIED_CLOSE` is one coalesced decision, and all of its conditions must hold at the moment of close:

- the interop gate allows `SAVE_VERIFIED_CLOSE` for entry `ForgeReload.cmd` (live idle probe);
- the operator has been idle for at least 3000 ms and the game shows a safe screen;
- the save was **written for this close request** by the operator: a fresh operator save inside the grace window, never `TBG_AI_AUTHORED_*`, and its bytes, write time and sha256 stay unchanged through the final re-check;
- `ForgeReload` never asks the mod to auto-save, never reuses a reload-save artifact from an earlier request, never falls back to the newest save on disk, and never closes on a stale or AI-authored save;
- idle, safe screen (fresh status), gate decision and save freshness are re-checked immediately before the window close. A stale status file is unknown, never a safe screen.

When any condition fails the lifecycle holds (`HOLD_RELOAD_SAVE_REQUIRED`, `HOLD_SAVE_NOT_VERIFIED`, `HOLD_OPERATOR_NOT_IDLE`, `HOLD_OPERATOR_IN_PROGRESS`) and leaves the game running. The verified save is recorded in `BlacksmithGuild_ResumeSave.json`; on launch intent `continue` the mod loads that save (the operator's campaign), never the disposable dev save (`DevSaveResolver`). The shared evidence library lives in `scripts/tbg/TbgReloadSaveEvidence.ps1`; `scripts/forge-reload.ps1` uses its fresh save lookup with `-ExcludeAiAuthored` (the evidence check still validates artifacts of the dev command `PrepareReloadCloseNow`, which ForgeReload no longer uses) and `scripts/tbg/Test-TbgInteropEnforcement.ps1` proves it with synthetic saves (fresh accepted; stale save, stale artifact, missing request time, sha mismatch, byte mismatch and timestamp mismatch rejected). The contract block is `freshSaveCloseCoalescence` in `.tbg/workflows/interoperability-enforcement.contract.json`. Repo-wide, only `ForgeReload.cmd` -> `scripts/forge-reload.ps1` (through the gate), its close library, and the human-only `forge-stop.ps1 force` path may close Bannerlord; lifecycle entry scripts must not close, quit or kill a process.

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

Admission is per primitive and re-checked after every step: the foreground PID equals the intended target PID; the foreground HWND equals the intended HWND when several windows exist; the process is on the allowlist (`Bannerlord`, `TaleWorlds.MountAndBlade.Launcher`, `TaleWorlds.MountAndBlade`, `MountAndBlade`); the lifecycle is a registered desktop lifecycle; the goal set authorizes computer use; `gameContext` is a safe activity from current status (no battle, mission, dialogue, trade, crafting, inventory, or unknown state); `ui` binds one named visible control observed enabled on the current screen; and the idle interop returns `RESUME_CANDIDATE` with a fresh probe and the double check. A missing target is `HOLD_TARGET_UNOBSERVED`; a non-allowlisted process is `HOLD_TARGET_NOT_ALLOWED`; a PID/HWND mismatch is `HOLD_TARGET_MISMATCH`. A window title, tab, screenshot or remembered location is never identity. The gate checks only the supplied evidence; reading fresh status and the screen remains the caller's duty.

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
| `tbg-computer-use` | desktop | `docs/conventions/tbg-computer-use-adapters.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity; `ComputerUse-Tbg.cmd run-steps` gates every effect step with `Get-TbgInteropGateDecision -LiveProbe` (never bypassed) and owns one bounded effect after a 200 ms double check |
| `hideout-pinning` | host-entry | `docs/conventions/hideout-discovery.md` | operator-idle-interop, host-effect-boundary, parent-objective-continuity; primitive `HIDEOUT_PIN`, single entry point `Pin-Hideout.cmd`, pin-only (`tbg.pin_hideout` also callable in the native console) |
| `session-stop` | host-entry | `docs/conventions/execution-entry-points.md` | host-effect-boundary, parent-objective-continuity |
| `blacksmithing-stamina` | host-entry | `docs/conventions/blacksmithing-algorithm.md` | operator-idle-interop, host-effect-boundary, parent-objective-continuity; primitive `BLACKSMITHING_LOOP`, single entry point `Smithing.cmd` (contract `.tbg/workflows/blacksmithing-stamina.contract.json`) |
| `restart-reload` | host-entry | `docs/conventions/live-game-computer-use.md` | operator-idle-interop, host-effect-boundary, desktop-window-admission, parent-objective-continuity; ForgeReload checks `SAVE_VERIFIED_CLOSE` through `Get-TbgInteropGateDecision -LiveProbe` before it closes on the operator's fresh save, records the decision in `closeGate`, and writes `BlacksmithGuild_ResumeSave.json` for the relaunch |
| `game-screen-config` | host-entry | `docs/in-game-surfaces.md` | host-effect-boundary, parent-objective-continuity; primitive `SET_GAME_SCREEN` through `Set-TbgEngineDisplayTarget`; never closes or launches the game |
| `upstream-contract-walk` | isolated | `docs/conventions/moonwake-contract-adapters.md` | host-effect-boundary, parent-objective-continuity |
| `git-evidence-commit-push` | isolated | `docs/conventions/interoperability-enforcement.md` | host-effect-boundary, parent-objective-continuity |
| `closeout-report` | closeout | `docs/conventions/interoperability-enforcement.md` | parent-objective-continuity |

## 7. Gate command

```text
Invoke-InteropGate.cmd -RequestJson "<json>"
Invoke-InteropGate.cmd -RequestFile <path>
<request.json> | Invoke-InteropGate.cmd
```

Request: `{"schema":"tbg.interop-gate.request/v1","lifecycle":"character-creation","primitive":"CLICK","goalSet":{"authorizesComputerUse":true,"operatorSaved":false,"operatorIdle":false,"restartWithLatestMods":false},"gameContext":{"activity":"CHARACTER_CREATION","missionActive":false,"conversationActive":false,"tradeActive":false,"craftingActive":false,"inventoryActive":false,"operatorInProgress":false},"ui":{"controlName":"Final skills Done","controlState":"enabled","actionKind":"UI_BUTTON","observedFromCurrentScreen":true},"target":{"processName":"Bannerlord","foregroundPid":44112,"intendedPid":44112,"foregroundHwnd":"0x1A2B","intendedHwnd":"0x1A2B"},"sessionRef":"console-1","nowMs":1000,"observation":{"session_ref":"console-1","sampled_ms":900,"input_epoch":7,"idle_ms":3200,"session_state":"ACTIVE","operator_hold":false},"priorInputEpoch":7}`

`gameContext` and `ui` are required for every desktop effect except `RGL_CONSOLE_TRANSPORT` (which keeps its own route checks). For a battle or dialogue, the gate returns exit `0` with `yield=true` and `allowed=false`; poll again after the activity ends. For a grayed-out control it returns exit `2` with `HOLD_UI_CONTROL_DISABLED`.

Exit codes: `0` no hold (allowed decision or yield checkpoint; check `allowed`, `yield`, `state`); `1` invalid request; `2` `HOLD_*` or `HOLD_RECONCILE_UNKNOWN_EFFECT`; `3` `REJECTED_PREMATURE_TERMINATION`.

### 7.1 Single enforcement point: live idle probe

`Invoke-InteropGate.cmd` is the single enforcement point for every agent and lifecycle. By default the gate runs `Get-TbgLiveInteropProbe` (`scripts/tbg/TbgInterop.ps1`): it reads the real Windows operator input idle time through `Get-TbgOperatorIdleMs` and the live game activity from `BlacksmithGuild_Status.json` through `Get-TbgLiveGameActivityFromStatus`. For every game-session primitive (`CLICK`/`KEY`/other desktop input, `RGL_CONSOLE_TRANSPORT`, `SAVE_VERIFIED_CLOSE`, `RELOAD_MODS`, `RESTART_GAME`, `FORGE_STOP_FORCE`, `BLACKSMITHING_LOOP`, `HIDEOUT_PIN`), the gate replaces caller-supplied `goalSet.operatorIdle`, desktop `observation.idle_ms`, and `gameContext` with these live values before it decides. An agent cannot pass `operatorIdle: true` or an old `idle_ms` to bypass the 3000 ms idle rule. Every decision carries a `liveProbe` block (`enforced`, `idleMs`, `operatorIdle`, `gameWindowFocused`, `operatorInputOnOtherApp`, `leftmostDisplayRequired`, `gameWindowOnLeftmostDisplay`, `activity`, `checkedUtc`) as evidence. `Test-TbgBannerlordForegroundWindow` reports whether the foreground window belongs to Bannerlord: when it does not (`gameWindowFocused=false`, `operatorInputOnOtherApp=true`), operator input in another app or on another screen counts as idle for Bannerlord game-session effects, so the mod works in the background without focused control of the screen; window admission still requires Bannerlord in the foreground for desktop input primitives. The unfocused rule applies to every game-session primitive, including `SAVE_VERIFIED_CLOSE`, `AUTOMATION_SAVE_CLEAN_CLOSE`, `RELOAD_MODS`, `RESTART_GAME` and `FORGE_STOP_FORCE`: while Bannerlord is not the foreground window, operator input on the other screen never interrupts the lifecycle on Bannerlord's screen. Those effects hold with `HOLD_OPERATOR_NOT_IDLE` only when Bannerlord is the foreground window and the operator is active in the game. `liveProbe.operatorRealIdle` records the real idle result. `-UseSuppliedObservation` is reserved for synthetic tests. Agents run the gate and obey its decision; they do not add separate idle checks or restate these rules.

## 8. Hook-up points and proof boundary

The gate is referenced by `AGENTS.md`, the live-game computer-use contract, the execution-entry-points contract, the MoonWake adapter contract, `.githooks/pre-push`, and the `interoperability-enforcement` CI workflow. Validation covers static contracts, a policy truth table (including battle/dialogue/trade/crafting/inventory yields and disabled/grayed/dialogue-option holds), status-to-activity mapping from synthetic `BlacksmithGuild_Status.json` fixtures, synthetic host callbacks, and gate CLI fixtures for every lifecycle.

Proof ceiling: source-level policy, synthetic status fixtures, synthetic callbacks, and central guard scripts. Save-verified close (restart and autonomous play) is implemented in `scripts/forge-reload.ps1` and mod command `PrepareReloadCloseNow` (`src/BlacksmithGuild/DevTools/QuickStart/ReloadSaveService.cs`); live close/restart behavior is recorded in `artifacts/latest/forge-reload/forge-reload.result.json` when the lifecycle runs. NOT proven here: real in-game 3000 ms input measurement, live screen reading, provider readback. Validation does not touch any running Bannerlord PID.
