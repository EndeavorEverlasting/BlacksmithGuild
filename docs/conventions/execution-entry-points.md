# Execution entry points (all agents)

**Problem:** a live run was driven by hand: the game was started with a raw Steam link, New Campaign was clicked on screen, the game was closed with Alt+F4, and a second launch was attempted while a session was still open. The mod was not even selected in the launcher, so the intro cutscene was not skipped and character creation was not automated.

**Rule:** the registered entry points below are the only way an agent starts, drives, or stops a Bannerlord session. An entry point is a repo command script, not a desktop gesture. The machine-readable contract is `.tbg/workflows/execution-entry-points.contract.json`, checked by `scripts/tbg/Test-TbgExecutionEntryPoints.ps1`.

Related: [`launcher-foreground-doctrine.md`](launcher-foreground-doctrine.md) · [`../forge-zero-click-contract.md`](../forge-zero-click-contract.md) · [`../handoff/agent-launch-and-load-playbook.md`](../handoff/agent-launch-and-load-playbook.md) · [`../harness-doctrine.md`](../harness-doctrine.md) · `.tbg/skills/launcher-lifecycle/SKILL.md`

---

## Registered entry points

| ID | Entry script | What it does | When to use it |
|----|--------------|--------------|----------------|
| `play-new-campaign` | `Forge.cmd` (`forge.ps1 -Launch -LaunchIntent play ...`) | Builds and installs the mod, opens the launcher, freezes the launcher window, clicks PLAY, accepts Caution/Module Mismatch/Safe Mode through `launcher-frozen-context-nav.ps1`/`launcher-auto-nav.ps1`, writes the `play` launch intent. The mod then picks New Campaign → SandBox on the main menu, skips the campaign intro cutscene, and auto-advances character creation to the map. | Fresh new campaign, bootstrap, cert, attach runs that need a fresh creation. |
| `continue-save` | `ForgeContinue.cmd` / `LaunchForgeContinue.cmd` | Launcher PLAY plus the in-game Continue intent that loads the exact approved dev save. | Daily play and any run that continues a saved campaign. |
| `attach-character-creation` | `RunCharacterBuildAttach.cmd` (`scripts/run-character-build-attach.ps1`) | Builds and installs the mod, writes the attach config and save name, starts the game only through a registered launch, reads the rules at a narrative creation screen, writes the remaining route picks, loads the map and saves a new file. | Character build attach/certification on the running game's own rules. |
| `stop-session` | `ForgeStop.cmd` (soft) · `ForgeStop.cmd force` (emergency only) | Writes the stop sentinel, pauses governors, cleans owned Forge shells. `force` also ends the Bannerlord/launcher process and appends a `ForgeStop:` line to `BlacksmithGuild_Launch.log`. | The only stop an agent may run. |
| `compat-check` | `ForgeGameUpdate.cmd` | Metadata-only game compatibility gate. | Before a launch or runtime proof. |

`forge.ps1 -Launch -LaunchIntent play -ManualLaunch` is the operator-assisted form of `play-new-campaign`: the build/install and launcher context are still owned by the repo, and the operator only presses Play in the launcher.

---

## Hard rules

1. **One Bannerlord at a time.** Before any launch, classify with `Get-BannerlordProcessDetection` (`scripts/bannerlord-paths.ps1`). If a Bannerlord or launcher process exists, stop with `BLOCKED_GAME_RUNNING`. Never start Steam, the launcher exe, `Bannerlord.exe` or `computer_launch_app` while a session is open, and never click New Campaign or Continue on the screen.
2. **No ad-hoc launch paths.** Do not launch the game with `steam://rungameid/...`, `Start-Process ...TaleWorlds.MountAndBlade.Launcher.exe`, a raw Steam window, or a desktop click. Use a registered entry point. If the registered entry blocks (`BLOCKED_GAME_BUILD_UNVALIDATED` from the compatibility gate), the run blocks; do not improvise a different launch.
3. **No ad-hoc close.** Agents must not press Alt+F4, send Escape/quit input, call `CloseMainWindow`, `Stop-Process`, `taskkill`, or click Exit/Quit to leave a session. Only `ForgeStop.cmd` (with its authority rules) or the operator stops a session. Every stop is logged to `BlacksmithGuild_Launch.log`.
4. **The mod must be loaded.** The launcher checkbox is operator authority: `Documents/Mount and Blade II Bannerlord/Configs/LauncherData.xml` → `BlacksmithGuild` / `IsSelected`. Scripts never force-enable it (`docs/test-plan.md`). Every entry point fails closed with `BLOCKED_MOD_NOT_ENABLED` when the module is not selected, because the cutscene skip, the main-menu auto-start (`BlacksmithGuild_LaunchIntent.json`), the character-creation automation and the attach service all live in the mod.
5. **Entries drive, agents watch files.** When an entry point automates launcher or creation clicks, the agent does not act on the game screen. It waits on `BlacksmithGuild_*` artifacts and logs (`Phase1.log`, `Launch.log`, `BlacksmithGuild_Character*.json`). Computer use is for operator-visible confirmation only.
6. **No manual tedium.** Do not ask the operator to click through launcher dialogs, cutscenes, main-menu entries, or character creation that an entry point automates. Operator-only steps are: selecting the mod once in the launcher Mods tab, and pressing Play when the run uses `-ManualLaunch` because the compatibility gate blocks the automatic launcher.

---

## What each rule prevents

| Rule | Failure it prevents |
|------|---------------------|
| One Bannerlord at a time | Starting a second game while one is open; running Steam again while the game is still running. |
| No ad-hoc launch paths | Bypassing the launch intent, so the mod never auto-selects New Campaign and never skips the intro cutscene; bypassing the frozen launcher context. |
| No ad-hoc close | Losing an in-progress character creation by closing the window, and leaving no `ForgeStop:` audit line. |
| The mod must be loaded | Driving a session where no `BlacksmithGuild_Phase1.log` exists and no mod feature works. |
| Entries drive, agents watch files | Screen-driven clicking that races the mod or repeats actions. |
| No manual tedium | Making the operator sit through the cutscene and creation clicks the mod already automates. |
