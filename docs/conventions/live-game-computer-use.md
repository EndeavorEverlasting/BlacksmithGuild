# Computer use in a live game and the restart gate

**Problem:** the entry-point doctrine banned computer use on the game screen outright, yet operators need screen observation, mouse and keyboard inside an existing Bannerlord session across all life cycles (game-asked dialogs, the New Campaign start choice, character creation, campaign menus). At the same time, the TBG application and mod must never restart the game or reload mods behind the operator's back.

**Rule:** computer use inside an existing Bannerlord session is governed, not banned. It is allowed across all life cycles when the active goal set or task workflow grants the action, current game status is on a safe activity, the target is one visible enabled control read from the current screen, and the operator is idle. Automation yields without input while the operator is in a battle/mission, conversation/dialogue, town dialogue, trade, crafting, inventory, or any operator-owned in-progress state. It never clicks a disabled or grayed-out control and never selects an NPC dialogue option. The TBG application and mod may restart the game and load the latest mods only when **the operator has saved and is idle, the goal set includes restart, and a fresh single-use operator restart authorization exists** from the human-only `Authorize-TbgRestart.cmd`; otherwise the gate holds with `HOLD_RESTART_NOT_AUTHORIZED`. The agent flag `-GoalIncludesRestart` is only a claim that restart is in the goal set; it never authorizes a restart or close by itself. Agents must never run `Authorize-TbgRestart.cmd` and must never create, edit, or delete `%LOCALAPPDATA%\TheBlacksmithGuild\Home\operator-restart-authorization.json`. For the reload lifecycle, `ForgeReload.cmd` may close the game only after the operator's fresh, non-AI-authored save is verified on disk; it never creates or accepts an AI-authored save for the close. That single bounded exception is gate primitive `SAVE_VERIFIED_CLOSE`; all other close and exit primitives stay hard-denied.

Machine-readable contract: `.tbg/workflows/live-game-computer-use.contract.json`, checked by `scripts/tbg/Test-TbgLiveGameComputerUse.ps1`.

Related: [`party-disposal-governance.md`](party-disposal-governance.md) · [`interoperability-enforcement.md`](interoperability-enforcement.md) · [`execution-entry-points.md`](execution-entry-points.md) · [`launcher-foreground-doctrine.md`](launcher-foreground-doctrine.md) · [`moonwake-contract-adapters.md`](moonwake-contract-adapters.md) · `.tbg/skills/launcher-lifecycle/SKILL.md` · `.tbg/skills/moonwake-contract-adapters/SKILL.md`

---

## 1. Computer use inside an existing game

- **Existing session:** one Bannerlord process (or its launcher) is already open. Computer use means screen observation plus mouse and keyboard input (move, click, key, type, scroll).
- **Grant:** the active goal set (build goal JSON + operator instruction + task workflow) names the game work. Inside that session the agent may use computer use across **all life cycles** listed below. When a registered entry point or mod automation owns an action, the entry still owns it and the agent waits on `BlacksmithGuild_*` artifacts instead of racing it on screen.
- **Record:** every computer-use action records the surface, the choice or result, the timestamp and the goal-set reference in the task run log or handoff.
- **Still forbidden:** starting or restarting a game with computer use outside the registered entry points; starting a second game; pressing Alt+F4, killing the process, or clicking Exit/Quit to leave a session; force-enabling the mod in `LauncherData.xml`; sending input during a battle, mission, tournament, conversation, town dialogue, trade, crafting, or inventory screen; selecting an NPC dialogue option on the operator's behalf; clicking a disabled/grayed-out control or retrying it with Escape or another key; activating any control without current-screen observation of its name and enabled state. Close and destructive primitives (`CLOSE_WINDOW`, `CLOSE_GAME`, `QUIT_GAME`, `KILL_PROCESS`, `ALT_F4`, `CLICK_EXIT`, `DELETE_SAVE`) are hard-denied in every lifecycle with `HOLD_DESTRUCTIVE_PRIMITIVE_DENIED`, even when the operator is idle and the goal set authorizes computer use. The only close path is `SAVE_VERIFIED_CLOSE`, used by `ForgeReload.cmd` in the `restart-reload` lifecycle, and it closes only after a save is verified on disk; Alt+F4, process kill, and every listed hard-denied primitive stay refused.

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

## 2. Restart gate (application and mod)

The TBG application and mod may restart the game and load the latest mods **only when all three preconditions are true**:

1. **operator-saved** — the operator has saved; the save is finished and flushed, with no save in progress.
2. **operator-idle** — the operator is idle; no active human input or session is under way and an idle signal is confirmed.
3. **goal-set-includes-restart** — restart with latest mods is in the active goal set (for example a build goal or workflow field `restartWithLatestMods: true`, or an explicit operator goal statement). Absent means false: the gate fails closed.

| operator has saved | operator is idle | goal set includes restart | Decision |
|---|---|---|---|
| yes | yes | yes | yes | `ALLOW_RESTART_LOAD_LATEST_MODS` |
| no | any | any | any | `HOLD_RESTART_NOT_AUTHORIZED` |
| any | no | any | any | `HOLD_RELOAD_SAVE_REQUIRED` |
| any | any | no | any | `HOLD_OPERATOR_NOT_IDLE` |
| any | any | any | no | `HOLD_RESTART_NOT_AUTHORIZED` |

Columns: operator has saved, operator is idle, goal set includes restart, operator restart authorization is fresh. For `ForgeReload.cmd`, the `operator-saved` precondition is satisfied only by a fresh, non-AI-authored operator save verified on disk; an AI-authored `TBG_AI_AUTHORED_` save is never accepted for the close, and ForgeReload never creates one for that purpose. The operator restart authorization comes only from the human-only `Authorize-TbgRestart.cmd` and is single-use and short-lived. When the gate holds: do not close the game, do not restart it, do not reload mods by force; return `HOLD_RESTART_NOT_AUTHORIZED` with the unmet preconditions.

### Permitted restart sequence

1. Confirm a fresh operator restart authorization exists (created by the operator with `Authorize-TbgRestart.cmd`), the operator is idle (3000 ms), and the goal set includes restart with latest mods; the close gate (`SAVE_VERIFIED_CLOSE`, entry `ForgeReload.cmd`) reads the authorization file itself and ignores any claim in the request payload.
2. Confirm game status is a safe activity: if battle, mission, dialogue, trade, crafting, inventory, or unknown, yield (`HOLD_OPERATOR_IN_PROGRESS` / `HOLD_GAME_CONTEXT_REQUIRED`) and let the operator finish.
3. Verify a fresh operator save (non-AI-authored) is stable on disk; if none exists, hold with `HOLD_RELOAD_SAVE_REQUIRED` and ask the operator to save in game. Never ask the mod to create an AI-authored save for the close.
4. Close the window gracefully (`CloseMainWindow`) only after the save is verified stable; never Alt+F4, never `Stop-Process`, `taskkill`, or `FORCE_KILL`; if exit is unconfirmed, hold (`HOLD_CLOSE_NOT_CONFIRMED`).
5. Consume the single-use operator restart authorization, then build and install the latest mods through `ForgeContinue.cmd` (which runs the build/install and CONTINUE launch); one game at a time.
6. Relaunch through the registered entry point that matches the goal set (`ForgeContinue.cmd`; `Forge.cmd` or `RunCharacterBuildAttach.cmd` for other goals).
7. Record the authorization, save verification, close gate decision, close method, unmet-precondition result if held, and the new launch intent.
8. Soft `ForgeStop.cmd` still never closes the game; `ForgeStop.cmd force` remains human-only with interactive typed confirmation and 3000 ms idle.

## 3. Interoperability enforcement (all lifecycles)

Every computer-use action in every life cycle above first passes the interoperability gate: `Invoke-InteropGate.cmd` (`scripts/tbg/Invoke-TbgInteropGate.ps1`) under [`interoperability-enforcement.md`](interoperability-enforcement.md) and `.tbg/workflows/interoperability-enforcement.contract.json`. The gate applies operator-first 3000 ms idle arbitration (500 ms freshness, 200 ms double check, input-epoch yield), per-primitive window admission (foreground PID/HWND, allowlist, target binding), and the host-effect boundary.

- A **yield** (`WAIT_FOR_3000MS_IDLE`, `YIELD_OPERATOR_INPUT`, `YIELD_OR_RECHECK`, `PAUSED_WAITING_IDLE`, `YIELD_OPERATOR_IN_PROGRESS`, `YIELD_OPERATOR_DIALOGUE_ACTIVE`) is a checkpoint, not a failure: no effect runs and the host re-polls.
- A **hold** (`HOLD_*`, including `HOLD_GAME_CONTEXT_REQUIRED`, `HOLD_GAME_CONTEXT_UNKNOWN`, `HOLD_UI_AFFORDANCE_REQUIRED`, `HOLD_UI_CONTROL_STATE_UNKNOWN`, `HOLD_UI_CONTROL_DISABLED`, `HOLD_OPERATOR_DIALOGUE_ACTION_DENIED`) is a host, session, or authority gate: never sidestep it by choosing another interface.
- `RESUME_CANDIDATE` carries `can_execute_effect=false`; a trusted host adapter still owns one bounded effect.
- An unknown effect (`UNKNOWN_EFFECT_NO_RETRY`) requires readback before another input; never replay.
- Closing the game is never completion; a `PAUSE`/`DONE` closeout with an eligible lane returns `REJECTED_PREMATURE_TERMINATION` (exit 3).

## 4. Proof boundary

This convention governs authority for computer use and restart; it grants no gameplay, save, or certification authority by itself. Preflight, watchdog, F7, and cert paths fail closed with `BLOCKED_GAME_RUNNING`; they never close the game. The only automated close is the registered `ForgeReload.cmd` save-verified close (`SAVE_VERIFIED_CLOSE`): it verifies a fresh operator save, or the mod saves as `TBG_AI_AUTHORED_*` and verifies it first, and closes cleanly only then; Alt+F4, process kill, and all other close/exit primitives remain hard-denied. Every save created by AI, scripts, or automation must use the prefix `TBG_AI_AUTHORED_`; human saves stay untouched. Validation is static plus truth tables over the three restart preconditions, in-progress game activity, and current-screen UI affordance state. The validator reads synthetic fixtures only; it does not read live status, start, stop, or restart any game.
