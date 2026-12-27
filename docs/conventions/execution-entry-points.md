# Execution entry points (all agents)

**Problem:** a live run was driven by hand: the game was started with a raw Steam link, New Campaign was clicked on screen, the game was closed with Alt+F4, and a second launch was attempted while a session was still open. The mod was not even selected in the launcher, so the intro cutscene was not skipped and character creation was not automated.

**Rule:** the registered entry points below are the only way an agent starts or stops a Bannerlord session. An entry point is a repo command script, not a desktop gesture. Computer use inside an existing game is governed separately by [`live-game-computer-use.md`](live-game-computer-use.md) and `.tbg/workflows/live-game-computer-use.contract.json`. The machine-readable entry-point contract is `.tbg/workflows/execution-entry-points.contract.json`, checked by `scripts/tbg/Test-TbgExecutionEntryPoints.ps1`.

Related: [`live-game-computer-use.md`](live-game-computer-use.md) · [`interoperability-enforcement.md`](interoperability-enforcement.md) · [`moonwake-contract-adapters.md`](moonwake-contract-adapters.md) · [`launcher-foreground-doctrine.md`](launcher-foreground-doctrine.md) · [`../forge-zero-click-contract.md`](../forge-zero-click-contract.md) · [`../handoff/agent-launch-and-load-playbook.md`](../handoff/agent-launch-and-load-playbook.md) · [`../harness-doctrine.md`](../harness-doctrine.md) · `.tbg/skills/launcher-lifecycle/SKILL.md`

---

## Registered entry points

| ID | Entry script | What it does | When to use it |
|----|--------------|--------------|----------------|
| `play-new-campaign` | `Forge.cmd` (`forge.ps1 -Launch -LaunchIntent play ...`) | Builds and installs the mod, opens the launcher, freezes the launcher window, clicks PLAY, accepts Caution/Module Mismatch/Safe Mode through `launcher-frozen-context-nav.ps1`/`launcher-auto-nav.ps1`, writes the `play` launch intent. The mod then picks New Campaign → SandBox on the main menu, skips the campaign intro cutscene, and auto-advances character creation to the map. | Fresh new campaign, bootstrap, cert, attach runs that need a fresh creation. |
| `continue-save` | `ForgeContinue.cmd` / `LaunchForgeContinue.cmd` | Launcher PLAY plus the in-game Continue intent that loads the exact approved dev save. | Daily play and any run that continues a saved campaign. |
| `attach-character-creation` | `RunCharacterBuildAttach.cmd` (`scripts/run-character-build-attach.ps1`) | Builds and installs the mod, writes the attach config and save name, starts the game only through a registered launch, reads the rules at a narrative creation screen, writes the remaining route picks, loads the map and saves a new file. | Character build attach/certification on the running game's own rules. |
| `stop-session` | `ForgeStop.cmd` (soft) · `ForgeStop.cmd force` (human-only emergency) | Writes the stop sentinel, pauses governors, cleans owned Forge shells. Soft stop never closes Bannerlord. `force` is an interactive human action: it requires 3000 ms operator input idle and exact typed confirmation, ends the Bannerlord/launcher process, and appends a `ForgeStop:` line to `BlacksmithGuild_Launch.log`. | Soft stop is the only stop an agent may run; force is human-only when the operator has saved or accepts loss. |
| `compat-check` | `ForgeGameUpdate.cmd` | Metadata-only game compatibility gate. | Before a launch or runtime proof. |

`forge.ps1 -Launch -LaunchIntent play -ManualLaunch` is the operator-assisted form of `play-new-campaign`: the build/install and launcher context are still owned by the repo, and the operator only presses Play in the launcher.

`ForgeReload.cmd` (`scripts/forge-reload.ps1`) is a deterministic save-verified close and reload orchestrator wrapper for `continue-save`, not a new launch primitive. It requires a fresh single-use operator restart authorization from the human-only `Authorize-TbgRestart.cmd`; the `-GoalIncludesRestart` switch is only a claim that restart is in the goal set and never authorizes a restart or close. Agents must never run `Authorize-TbgRestart.cmd` and must never create, edit, or delete `%LOCALAPPDATA%\TheBlacksmithGuild\Home\operator-restart-authorization.json`. When a game is running, ForgeReload waits for 3000 ms operator idle, yields with `HOLD_OPERATOR_IN_PROGRESS` on battle, mission, dialogue, trade, crafting, inventory, or unknown status, verifies a fresh operator save (non-AI-authored) stable on disk, then checks the close gate (`SAVE_VERIFIED_CLOSE`, lifecycle `restart-reload`, entry `ForgeReload.cmd`) and closes the window gracefully (`CloseMainWindow`). It never creates or accepts an AI-authored save for the close, never uses Alt+F4 or a process kill, and holds with `HOLD_RELOAD_SAVE_REQUIRED` when no fresh operator save exists or `HOLD_CLOSE_NOT_CONFIRMED` if exit is unconfirmed. After the close it consumes the authorization, checks the restart gate (`RELOAD_MODS`), runs `ForgeContinue.cmd`, verifies that the installed DLL hash equals the built DLL hash and that fresh status is campaign-ready, and writes `artifacts/latest/forge-reload/forge-reload.result.json` plus a lifecycle provenance record. Rule id `TBG-RELOAD-01`.

---

## Hard rules

1. **One Bannerlord at a time.** Before any launch, classify with `Get-BannerlordProcessDetection` (`scripts/bannerlord-paths.ps1`). If a Bannerlord or launcher process exists, stop with `BLOCKED_GAME_RUNNING`. Never start Steam, the launcher exe, `Bannerlord.exe` or `computer_launch_app` while a session is open, and never use computer use to launch or restart a session.
2. **No ad-hoc launch paths.** Do not launch the game with `steam://rungameid/...`, `Start-Process ...TaleWorlds.MountAndBlade.Launcher.exe`, a raw Steam window, or a desktop click. Use a registered entry point. If the registered entry blocks (`BLOCKED_GAME_BUILD_UNVALIDATED` from the compatibility gate), the run blocks; do not improvise a different launch.
3. **No ad-hoc close; only save-verified close through ForgeReload.** Agents must not press Alt+F4, send Escape/quit input, call `CloseMainWindow`, `Stop-Process`, `taskkill`, or click Exit/Quit to leave a session. Preflight, watchdog, F7, and cert paths fail closed with `BLOCKED_GAME_RUNNING`; they never terminate Bannerlord or its launcher. Soft `ForgeStop.cmd` never closes the game. A human operator saves in game before closing; `ForgeStop.cmd force` is human-only with an interactive console, 3000 ms operator idle, and exact typed confirmation. Every stop is logged to `BlacksmithGuild_Launch.log`. Close and destructive primitives (`CLOSE_WINDOW`, `CLOSE_GAME`, `QUIT_GAME`, `KILL_PROCESS`, `ALT_F4`, `CLICK_EXIT`, `DELETE_SAVE`) are hard-denied in every lifecycle by the interoperability gate (`docs/conventions/interoperability-enforcement.md`, `Invoke-InteropGate.cmd`), even when the operator is idle. The single bounded exception is gate primitive `SAVE_VERIFIED_CLOSE` through `ForgeReload.cmd`: it closes the game only after a save is verified on disk (fresh operator save, or the mod creates and verifies a `TBG_AI_AUTHORED_*` save first) and never kills the process. A restart is allowed only when the restart gate in `.tbg/workflows/live-game-computer-use.contract.json` allows it: the operator has saved (or the save is verified as above), the operator is idle, and the goal set includes restart with latest mods; otherwise hold with `HOLD_RESTART_NOT_AUTHORIZED`.

   **Save authorship:** every save created by a mod, script, runner, or AI action must use the semantic prefix `TBG_AI_AUTHORED_` (for example `TBG_AI_AUTHORED_DevStart`). Human saves are never renamed, overwritten, or conflated with AI-authored saves. Scripted game effects wait for at least 3000 ms of operator input idle (`scripts/tbg/TbgSessionGuard.ps1`).
4. **The mod must be loaded.** The launcher checkbox is operator authority: `Documents/Mount and Blade II Bannerlord/Configs/LauncherData.xml` → `BlacksmithGuild` / `IsSelected`. Scripts never force-enable it (`docs/test-plan.md`). Every entry point fails closed with `BLOCKED_MOD_NOT_ENABLED` when the module is not selected, because the cutscene skip, the main-menu auto-start (`BlacksmithGuild_LaunchIntent.json`), the character-creation automation and the attach service all live in the mod.
5. **Entries drive what they own; computer use inside an existing game is governed.** When an entry point or mod automation owns a launcher or creation action, the agent does not race it on the game screen; it waits on `BlacksmithGuild_*` artifacts and logs (`Phase1.log`, `Launch.log`, `BlacksmithGuild_Character*.json`). When the game asks a dialog or choice that no entry owns, or the active goal set grants the action, the agent may use screen observation, mouse, and keyboard inside the existing session across all life cycles under `.tbg/workflows/live-game-computer-use.contract.json` (`docs/conventions/live-game-computer-use.md`), and records each action's surface, choice, timestamp, and goal-set reference.
6. **No manual tedium.** Do not ask the operator to click through launcher dialogs, cutscenes, main-menu entries, or character creation that an entry point automates. Operator-only steps are: selecting the mod once in the launcher Mods tab, and pressing Play when the run uses `-ManualLaunch` because the compatibility gate blocks the automatic launcher.

---

## Computer use inside an existing game and restart gate

Computer use (screen observation plus mouse and keyboard) is allowed inside an existing Bannerlord session across all life cycles — launcher dialogs, the New Campaign start choice, character creation, the campaign map, and game-asked menus/dialogs — when the active goal set or task workflow grants it. It never replaces a registered entry point for starting or stopping a session, never confirms an exit or restart on its own, and never touches `LauncherData.xml`.

The TBG application and mod may restart the game and load the latest mods only when **all three** hold: the operator has saved (or `ForgeReload.cmd` verifies an AI-authored save first), the operator is idle, and the goal set includes restart with latest mods. Otherwise the gate returns `HOLD_RESTART_NOT_AUTHORIZED` and the game is not closed, restarted, or force-reloaded. A permitted restart runs `ForgeReload.cmd` (`SAVE_VERIFIED_CLOSE` after save verification, then `ForgeContinue.cmd` builds and installs the latest mods and relaunches), one game at a time.

---

## What each rule prevents

| Rule | Failure it prevents |
|------|---------------------|
| One Bannerlord at a time | Starting a second game while one is open; running Steam again while the game is still running. |
| No ad-hoc launch paths | Bypassing the launch intent, so the mod never auto-selects New Campaign and never skips the intro cutscene; bypassing the frozen launcher context. |
| No ad-hoc close | Losing an in-progress character creation by closing the window, and leaving no `ForgeStop:` audit line. |
| The mod must be loaded | Driving a session where no `BlacksmithGuild_Phase1.log` exists and no mod feature works. |
| Entries drive, agents watch files | Screen-driven clicking that races the mod or repeats actions. |
| Computer use inside an existing game (governed) | Blocking operator-requested screen work the game itself asks for; or uncontrolled clicking that races an entry point. |
| Restart gate | Restarting or reloading mods before the operator has saved and is idle, or when the goal set does not include restart. |
| No manual tedium | Making the operator sit through the cutscene and creation clicks the mod already automates. |
