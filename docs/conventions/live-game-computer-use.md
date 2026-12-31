# Computer use in a live game and the restart gate

**Problem:** the entry-point doctrine banned computer use on the game screen outright, yet operators need screen observation, mouse and keyboard inside an existing Bannerlord session across all life cycles (game-asked dialogs, the New Campaign start choice, character creation, campaign menus). At the same time, the TBG application and mod must never restart the game or reload mods behind the operator's back.

**Rule:** computer use inside an existing Bannerlord session is governed, not banned. It is allowed across all life cycles when the active goal set or task workflow grants the action, current game status is on a safe activity, the target is one visible enabled control read from the current screen, and the operator is idle. Automation yields without input while the operator is in a battle/mission, conversation/dialogue, town dialogue, trade, crafting, inventory, or any operator-owned in-progress state. It never clicks a disabled or grayed-out control and never selects an NPC dialogue option. The TBG application and mod may restart the game, reload the latest mods, and autonomously play the game with the same idle rule: when the operator input is idle for 3000 ms, the game is on a safe screen, and a save is verified on disk. There is no human authorization file and no goal-set gate. The save is the operator's own fresh save on disk (never an AI-authored save); the mod never auto-saves or quits for the close, and ForgeReload records that save in `BlacksmithGuild_ResumeSave.json` so the relaunched game resumes it instead of the disposable dev save. A stale status file is unknown, never a safe screen. That single bounded exception is gate primitive `SAVE_VERIFIED_CLOSE`, available in every lifecycle; all other close and exit primitives stay hard-denied.

Machine-readable contract: `.tbg/workflows/live-game-computer-use.contract.json`, checked by `scripts/tbg/Test-TbgLiveGameComputerUse.ps1`.

Related: [`party-disposal-governance.md`](party-disposal-governance.md) · [`hideout-discovery.md`](hideout-discovery.md) · [`tbg-computer-use-adapters.md`](tbg-computer-use-adapters.md) · [`interoperability-enforcement.md`](interoperability-enforcement.md) · [`execution-entry-points.md`](execution-entry-points.md) · [`launcher-foreground-doctrine.md`](launcher-foreground-doctrine.md) · [`moonwake-contract-adapters.md`](moonwake-contract-adapters.md) · `.tbg/skills/launcher-lifecycle/SKILL.md` · `.tbg/skills/moonwake-contract-adapters/SKILL.md`

---

## 1. Computer use inside an existing game

- **Smithy forge (sliders, part choice, naming):** follow [`blacksmithing-design-doctrine.md`](blacksmithing-design-doctrine.md) (`Smithing.cmd doctrine`). On the Forge tab, move the Size slider in small steps and re-read the live stat preview and Order Difficulty; swap one piece at a time and never assume the newest unlocked piece is better (an older guard can have higher Swing Cut Damage). When the "Weapon Crafted!" dialog opens, the name text box at bottom-left is the naming opportunity: type the semantic title before pressing Done. When a registered entry point or mod automation owns the craft, wait on `BlacksmithGuild_*` artifacts instead of racing it on screen.
- **Hideouts:** follow [`hideout-discovery.md`](hideout-discovery.md). Reveal hideouts by moving the main party near them; teleport arrival counts while the game is paused and no Play press is needed. Pin only a newly revealed hideout: use the native console command `tbg.pin_hideout [nearest|string-id|name]`, `Pin-Hideout.cmd`, or hover the red banner until the pin circle appears at the right end and click that circle. Never click an operator-pinned marker: its circle unpins it.
- **Repo-local adapter:** use [`tbg-computer-use-adapters.md`](tbg-computer-use-adapters.md) (`ComputerUse-Tbg.cmd window-state` and `ComputerUse-Tbg.cmd run-steps`). `window-state` captures the Bannerlord window and prints compact live game status. `run-steps` gates every effect step through the shared interop gate (lifecycle `tbg-computer-use`, live idle probe, goal authorization, UI affordance, window admission) by default before one bounded input effect.
- **Existing session:** one Bannerlord process (or its launcher) is already open. Computer use means screen observation plus mouse and keyboard input (move, click, key, type, scroll).
- **Grant:** the active goal set (build goal JSON + operator instruction + task workflow) names the game work. Inside that session the agent may use computer use across **all life cycles** listed below. When a registered entry point or mod automation owns an action, the entry still owns it and the agent waits on `BlacksmithGuild_*` artifacts instead of racing it on screen.
- **Record:** every computer-use action records the surface, the choice or result, the timestamp and the goal-set reference in the task run log or handoff.
- **Still forbidden:** starting or restarting a game with computer use outside the registered entry points; starting a second game; pressing Alt+F4, killing the process, or clicking Exit/Quit to leave a session; force-enabling the mod in `LauncherData.xml`; sending input during a battle, mission, tournament, conversation, town dialogue, trade, crafting, or inventory screen; selecting an NPC dialogue option on the operator's behalf; clicking a disabled/grayed-out control or retrying it with Escape or another key; activating any control without current-screen observation of its name and enabled state. Close and destructive primitives (`CLOSE_WINDOW`, `CLOSE_GAME`, `QUIT_GAME`, `KILL_PROCESS`, `ALT_F4`, `CLICK_EXIT`, `DELETE_SAVE`) are hard-denied in every lifecycle with `HOLD_DESTRUCTIVE_PRIMITIVE_DENIED`, even when the operator is idle and the goal set authorizes computer use. The only close path is `SAVE_VERIFIED_CLOSE`, used by `ForgeReload.cmd` in every lifecycle (restart and autonomous play), and it closes only after a save is verified on disk; Alt+F4, process kill, and every listed hard-denied primitive stay refused.

| Life cycle | Surfaces | What computer use may do inside the existing session |
|---|---|---|
| `launcher-dialogs` | Caution, Module Mismatch, Mod change detected, Safe Mode | Accept or decline game-asked launcher dialogs that no entry automation owns, as the goal set or workflow directs. Starting a new session still uses a registered entry point. |
| `main-menu-new-campaign` | Main menu, New Campaign start dialog | Pick the start the goal set names (for example Default Start) when the entry path or workflow leaves the choice to the session; record the choice. |
| `character-creation` | Culture, narrative, face, banner, clan naming, review, options, final skills Done | Read the offered options from the screen and pick the route the goal set names; fill only what the workflow authorizes. |
| `campaign-map` | Campaign map, pause menu, party and settlement menus | Observe state and act on the goal set's game work (trade including town-trade-first disposal, smithing, party, inventory), within the task workflow's authority and only on a safe surface. In battle, mission, dialogue, trade, crafting, or inventory, yield and let the operator finish. |
| `menus-dialogs` | Save dialog, exit confirmation, in-game prompts and notices | Answer only current-screen game-asked non-dialogue prompts with an enabled named control. Never select NPC dialogue options. Never click a disabled/grayed control such as Save And Exit during an ongoing conversation; let the operator save or exit when the operator is acting; agent input never confirms a stop or restart on its own. |

### 1.1 Operator in progress: yield during battle, dialogue, trade, crafting, inventory

**Incident (2026-12-27):** an agent sent blind Escape/Space/click input while the operator was in a battle and town dialogue. It selected the NPC dialogue option "Sorry, I can't do that right now", then tried to click the grayed-out "Save And Exit" item while the pause menu said the option was disabled due to an ongoing conversation. The operator had to correct it: let the operator finish a battle, use the visible bottom-left ellipsis menu or the town menu's `Leave` item, and do not treat grayed-out items or dialogue choices as available controls.

Read fresh `BlacksmithGuild_Status.json` with `Get-TbgLiveGameActivityFromStatus` (`scripts/tbg/TbgSessionGuard.ps1`) before any game action and pass it as `gameContext` to `Invoke-InteropGate.cmd`. The gate policy `Get-TbgLiveGameContextDecision` returns:

| Game state | Gate decision | Exit | Automation action |
|---|---|---|---|
| `isMissionActive`, `isBattle`, `isTournament`, `MISSION`, `BATTLE` | `YIELD_OPERATOR_IN_PROGRESS` | 0 | Let the operator finish the battle. No input, no menu, no Escape/Space. Re-observe after the battle ends. |
| `isConversation`, `DIALOGUE`, `CONVERSATION`, `conversationActive` | `YIELD_OPERATOR_DIALOGUE_ACTIVE` | 0 | Wait until the conversation ends. Never select an NPC dialogue option. |
| `isTrading`, `TRADE`, `isSmithing`/`CRAFTING`, `InventoryState`/`INVENTORY`, `operatorInProgress=true` | `YIELD_OPERATOR_IN_PROGRESS` | 0 | Let the operator finish. No input. |
| Missing or unknown `gameContext` | `HOLD_GAME_CONTEXT_REQUIRED` / `HOLD_GAME_CONTEXT_UNKNOWN` | 2 | Re-read status and the screen; send no input. |
| Safe activity (`CHARACTER_CREATION`, `CAMPAIGN_MAP`, `SETTLEMENT_MENU`, `PAUSE_MENU`, `LAUNCHER_DIALOG`, `MAIN_MENU`, `SAVE_DIALOG`, `EXIT_CONFIRMATION`) | `GAME_CONTEXT_SAFE`; continue to UI and idle checks | 0 | Still needs enabled current-screen control, target admission, 3000 ms idle, and goal authority. |

After the battle or dialogue ends, re-read status, the screen, and input idle. Only then may a fresh gate request proceed on the safe surface.

### 1.2 Current-screen controls: enabled only, named visible affordances, never dialogue options

Before every activation, read the current screen and pass `ui` with `controlName`, `controlState`, `actionKind`, and `observedFromCurrentScreen: true`. `Get-TbgUiAffordanceDecision` returns:

| UI evidence | Gate decision | Exit |
|---|---|---|
| Missing control name/action kind, or not observed on the current screen | `HOLD_UI_AFFORDANCE_REQUIRED` | 2 |
| `actionKind` is a dialogue option (`DIALOGUE_OPTION`, `NPC_DIALOGUE_OPTION`, `DIALOGUE_CHOICE`, `CONVERSATION_OPTION`) | `HOLD_OPERATOR_DIALOGUE_ACTION_DENIED` | 2 |
| `controlState` is `disabled`, `grayed`, `grayed_out`, `inactive`, `blocked`, or `not_available` | `HOLD_UI_CONTROL_DISABLED` | 2 |
| `controlState` is missing or not explicitly `enabled` | `HOLD_UI_CONTROL_STATE_UNKNOWN` | 2 |
| Named visible control observed `enabled` | `UI_AFFORDANCE_BOUND`; continue to target and idle checks | 0 |

- A disabled or grayed-out item is not an option. Never click it, never click near it, and never retry it with Escape, Space, Enter, or another key. Re-read the screen instead.
- Dialogue choices belong to the operator. If a conversation is active, yield. Do not click "Sorry, I can't do that right now" or any other NPC dialogue item.
- Prefer named visible affordances over blind keys: the town menu's `Leave` item to leave the town menu; the visible bottom-left ellipsis menu button to reach the game menu. Do not fumble Escape/Space sequences.
- An enabled control does not override the close/exit hard-deny or the restart gate.

## 2. Save-verified close and restart (all lifecycles: restart and autonomous play)

The TBG application and mod may restart the game, reload the latest mods, and autonomously play the game **when the operator is idle, the game is on a safe screen, and a save is verified**. There is no human authorization file and no goal-set gate. No explicit chat request is needed: the close and reload happen by default under the interoperability contract.

| operator idle >= 3000 ms | safe game screen | save verified | Decision |
|---|---|---|---|
| yes | yes | yes | `ALLOW_SAVE_VERIFIED_CLOSE` / `ALLOW_RESTART_LOAD_LATEST_MODS` |
| no | any | any | `HOLD_OPERATOR_NOT_IDLE` |
| any | no | any | `HOLD_OPERATOR_IN_PROGRESS` or `HOLD_GAME_CONTEXT_REQUIRED` |
| any | any | no | `HOLD_RELOAD_SAVE_REQUIRED` |

- **operator idle** — 3000 ms of continuous operator input idle (`Get-TbgOperatorIdleMs`; the same signal as `operator-idle-interop`).
- **safe screen** — not in battle, mission, dialogue, trade, crafting, or inventory. Status unknown waits and re-checks; it never guesses.
- **save verified** — the operator has saved: a fresh operator save (never `TBG_AI_AUTHORED_*`) is stable on disk before the close. ForgeReload never asks the mod to auto-save and never uses a stale or AI-authored save; with no fresh operator save it holds with `HOLD_RELOAD_SAVE_REQUIRED`. The verified save is written to `BlacksmithGuild_ResumeSave.json` and the relaunched game resumes that save instead of the disposable dev save.
- `HOLD_RESTART_NOT_AUTHORIZED` is retired. `-GoalIncludesRestart` and `-OperatorSaved` are no longer gates; old callers may still pass them, but they change nothing.

### Permitted close and reload sequence

1. Confirm the operator is idle for 3000 ms and the game status is safe: if battle, mission, dialogue, trade, crafting, inventory, or unknown, yield (`HOLD_OPERATOR_IN_PROGRESS` / `HOLD_GAME_CONTEXT_REQUIRED`) and let the operator finish.
2. Wait for the operator's own fresh save and verify it is stable on disk (never `TBG_AI_AUTHORED_*`); with no fresh operator save, hold (`HOLD_RELOAD_SAVE_REQUIRED`).
3. Write `BlacksmithGuild_ResumeSave.json` for that save, then close the window gracefully (`CloseMainWindow`) only after the save, the 3000 ms idle and the fresh safe status still hold; never Alt+F4, never `Stop-Process`, `taskkill`, or `FORCE_KILL`; if exit is unconfirmed, remove the pointer and hold (`HOLD_CLOSE_NOT_CONFIRMED`).
4. Build and install the latest mods through `ForgeContinue.cmd` (which runs the build/install and CONTINUE launch); one game at a time.
5. Record the save verification, close gate decision, close method, unmet-precondition result if held, and the new launch intent.
6. Soft `ForgeStop.cmd` still never closes the game; `ForgeStop.cmd force` remains human-only with interactive typed confirmation and 3000 ms idle.

## 3. Interoperability enforcement (all lifecycles)

Every computer-use action in every life cycle above first passes the interoperability gate: `Invoke-InteropGate.cmd` (`scripts/tbg/Invoke-TbgInteropGate.ps1`) under [`interoperability-enforcement.md`](interoperability-enforcement.md) and `.tbg/workflows/interoperability-enforcement.contract.json`. The gate applies operator-first 3000 ms idle arbitration (500 ms freshness, 200 ms double check, input-epoch yield), per-primitive window admission (foreground PID/HWND, allowlist, target binding), and the host-effect boundary.

- A **yield** (`WAIT_FOR_3000MS_IDLE`, `YIELD_OPERATOR_INPUT`, `YIELD_OR_RECHECK`, `PAUSED_WAITING_IDLE`, `YIELD_OPERATOR_IN_PROGRESS`, `YIELD_OPERATOR_DIALOGUE_ACTIVE`) is a checkpoint, not a failure: no effect runs and the host re-polls.
- A **hold** (`HOLD_*`, including `HOLD_GAME_CONTEXT_REQUIRED`, `HOLD_GAME_CONTEXT_UNKNOWN`, `HOLD_UI_AFFORDANCE_REQUIRED`, `HOLD_UI_CONTROL_STATE_UNKNOWN`, `HOLD_UI_CONTROL_DISABLED`, `HOLD_OPERATOR_DIALOGUE_ACTION_DENIED`) is a host, session, or authority gate: never sidestep it by choosing another interface.
- `RESUME_CANDIDATE` carries `can_execute_effect=false`; a trusted host adapter still owns one bounded effect.
- An unknown effect (`UNKNOWN_EFFECT_NO_RETRY`) requires readback before another input; never replay.
- Closing the game is never completion; a `PAUSE`/`DONE` closeout with an eligible lane returns `REJECTED_PREMATURE_TERMINATION` (exit 3).

## 4. Proof boundary

This convention governs authority for computer use and restart; it grants no gameplay, save, or certification authority by itself. Preflight, watchdog, F7, and cert paths fail closed with `BLOCKED_GAME_RUNNING`; they never close the game. The only automated close is the registered `ForgeReload.cmd` save-verified close (`SAVE_VERIFIED_CLOSE`) in any lifecycle: it requires 3000 ms operator idle and a safe screen, verifies the operator's own fresh save (never `TBG_AI_AUTHORED_*`) and a fresh status file (a stale status file is unknown), records the save in `BlacksmithGuild_ResumeSave.json` so the relaunched game resumes it instead of the dev save, and closes cleanly only then; Alt+F4, process kill, and all other close/exit primitives remain hard-denied. Every save created by AI, scripts, or automation must use the prefix `TBG_AI_AUTHORED_`; human saves stay untouched. Validation is static plus truth tables over save verification, operator idle, safe activity, in-progress game activity, and current-screen UI affordance state. The validator reads synthetic fixtures only; it does not read live status, start, stop, or restart any game.
