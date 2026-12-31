# In-game surfaces — see status and run basic tests

Use these three layers while developing on a **disposable campaign** (mod ON).

## Quick workflow

| Goal | Do this |
|------|---------|
| Zero-click dev launch | **`Forge.cmd`** — PLAY, version confirm, Safe Mode No, auto character build → map. See [forge-zero-click-contract.md](forge-zero-click-contract.md) |
| Mod loaded? | **Enter** on campaign map → look for `The forge is lit` |
| Shortcut fired? | Wait for `Blacksmith Guild — Ready: campaign map ready…` then **Enter** → colored notices in the **lower-left message feed** |
| Cert / session summary? | **F7** → `Blacksmith Guild — Forge Status` report (colored headers/sections) |
| New build while game open? | In-game: `Blacksmith Guild — Reload: …`; **F7** shows `reload=blocked` |
| List dev commands? | **F8** |
| Full test output? | Tail `BlacksmithGuild_Phase1.log` or `.\forge.ps1 -Check -SkipInstall` |
| Engine sanity (gold/XP)? | **Alt+`** dev console on disposable save only |

---

## Message channels

The Blacksmith Guild uses three separate channels. Do not confuse them.

| Channel | Mechanism | Where it appears | Used for |
|---------|-----------|------------------|----------|
| **In-game message feed** | `InformationManager.DisplayMessage(...)` via `GuildLog` / `InGameNotice` | Lower-left log (press **Enter** to scroll). **Colored** report headers (gold), footers (green), section dividers (gold), numbered steps (white). | F7–F8, Ctrl+Alt+M/R reports, ready line, compact status, **`TBG TAVERN:`** tavern intel/recruit notices |
| **Windows toast** | PowerShell after forge install | Windows notification area (usually bottom-right) | Build/install/reload reminders when Bannerlord is running |
| **File logs** | Append to disk | `<Bannerlord>\BlacksmithGuild_Phase1.log`, `BlacksmithGuild_Forge.log` | Full diagnostics, certification evidence |

**Not used for normal shortcut feedback:** Bannerlord cheat/developer console (Alt+` — top overlay). Toast alone is not sufficient; in-game feed always gets the primary signal.

---

## In-game feedback location

Shortcut feedback is displayed through Bannerlord's normal in-game message feed (`InformationManager.DisplayMessage`). In the game UI this is the **lower-left / bottom-left message log area** — press **Enter** on the campaign map to open and scroll.

During intro/cinematic or other non-map states, Bannerlord may render the feed differently or less prominently. **Inside a settlement** (marketplace, tavern, lord's hall), the lower-left feed is often hidden behind menus — press **Enter** to scroll if visible, or exit to the campaign map and use `ShowHorseMarketIntel` / **F7** + `ExportTbgEvidence.cmd` for full output. See [automation-playbook.md](automation-playbook.md) command context matrix.

**Do not certify hotkeys until** you see:

```text
Blacksmith Guild — Ready: campaign map ready. Press F8 for commands.
Blacksmith Guild — Market: Press Ctrl+Alt+M for market intel.
```

Gold test does **not** auto-run on DailyTick by default — use **F11** manually after the ready message.

If shortcut keys do not appear to work, first **close any open campaign panels** (Training Field, settlement, encounter, or menu panels). Hotkeys are certified on the **plain campaign map** after the `TBG READY` line appears.

**F7/F8** are diagnostic/help keys (looser gate). **Ctrl+Alt+M** is the primary market intel hotkey. **F9/F10/F11** are risky dev keys and may be blocked when the map menu is open or the campaign map is not in a safe state.

If there is no visible response, check `BlacksmithGuild_Phase1.log` for `[TBG HOTKEY TRACE]` and `[TBG COMMAND TRACE]` lines.

**Fallback when F-keys are swallowed by Bannerlord menus:** Ctrl+Alt+7 (status), Ctrl+Alt+8 (commands), Ctrl+Alt+9 (daily tick), Ctrl+Alt+0 (fast-forward), Ctrl+Alt+1 (gold test), **Ctrl+Alt+M (market intel — primary)**, **Ctrl+Alt+R (rank forge candidates)**, **Ctrl+Alt+B (abort movement automation)**.

Windows toast notifications are separate (forge install scripts) and may appear in the Windows notification area, usually bottom-right. Toast is **not** used for shortcut feedback.

Full diagnostic detail remains in:

- `BlacksmithGuild_Phase1.log`
- `BlacksmithGuild_Forge.log`

### Shortcut feedback (visible in message feed)

| Key | Expected visible messages |
|-----|---------------------------|
| **F7** | `Blacksmith Guild — Forge Status` report + compact forge/market lines |
| **F8** | `Blacksmith Guild — Commands` + hotkey help lines |
| **Ctrl+Alt+N** | `Blacksmith Guild — Kingdom` feed line: `OperateAsKingdom` founds the player clan's kingdom through vanilla kingdom creation if needed, then opens the Kingdom screen; report `BlacksmithGuild_PlayerKingdom.json` |
| **Ctrl+Alt+A** | `Blacksmith Guild — Auto-Garrison` feed line: `AutoGarrisonOwnedFiefs` fills every owned town and castle garrison to full size with Khan's Guard on the campaign map or in a settlement menu; report `BlacksmithGuild_SettlementDefense.json` |
| **Ctrl+Alt+E** | `Blacksmith Guild — Ctrl+Alt+E` feed line: `StartBattleHotkey` starts the enabled siege assault or encounter attack; on the deployment screen it presses Ready (`ExecuteBeginMission`) |
| **Ctrl+Alt+M** | `Blacksmith Guild — Market Intel` report — **USER PASS** — colored `--- ACTION PLAN ---`, `BUY@NEAREST`, `TOP SPREADS` |
| **Ctrl+Alt+R** | `Blacksmith Guild — Forge Recommendations` — `SOURCE HONESTY`, `MATERIAL GAPS`, `ACTION PLAN`, `CRAFT NEXT`; stub labeled until real source set |
| **Ctrl+Alt+B** | `TBG GUILD LOOP: aborted.` / `TBG AUTOMATION: all movement automation aborted.` — stops active travel FSMs |

If a risky command is blocked, the block reason appears in-game (e.g. `TBG F11 BLOCKED: map menu open — close panel first.`) and in the file log with additional detail.

### Trace-based failure classification

| Log pattern | Classification |
|-------------|----------------|
| No `[TBG HOTKEY TRACE] Campaign tick polling active` | FAIL: hotkey polling not wired |
| Polling active, no `key=F7 detected` after press | FAIL/WARN: input swallowed or wrong key — try Ctrl+Alt+7-1 or close panels |
| Key detected, no `[TBG COMMAND TRACE]` | FAIL: handler → bus wiring |
| Command received, no visible message | FAIL: in-game notice surface |
| F7 shows old `dllUtc` vs Forge build | FAIL: stale DLL loaded — close Bannerlord, run `Forge.cmd`, relaunch |

---

## 1. Bottom-left notice log

| Item | Detail |
|------|--------|
| **Open** | **Enter** on the **campaign map** (not inside a menu) |
| **Scroll** | Mouse wheel while the log is open |
| **Keybind** | Not listed in Bannerlord settings |

### What TBG writes here

Via `GuildLog` / `InGameNotice` → `InformationManager.DisplayMessage`:

- `[The Blacksmith Guild] Mod loaded. The forge is lit.`
- **`TBG READY: campaign map ready. Press F8 for commands.`** (once per session, after stable map)
- Fake forge advisor lines on daily tick
- **`TBG TAVERN:`** / **`TBG TAVERN RECRUIT:`** — tavern intel, navigation dwell, recruit success/blocked (006A)
- **F7–F11** shortcut feedback (`TBG STATUS:`, `TBG COMMANDS`, `TBG F9:`, etc.)
- **`TBG RELOAD: …`** when a newer build exists:
  - `installStatus: installed` — new DLL copied; restart Bannerlord to load it
  - `installStatus: blockedByRunningGame` — build ready but Client DLL locked; close Bannerlord, run `Forge.cmd` again

### What is *not* here

Most `[TBG TEST]` detail is **file-only** (`showInGame: false`). Use `BlacksmithGuild_Phase1.log` or status JSON for certification evidence.

---

## 2. Developer console overlay (Alt + `)

| Item | Detail |
|------|--------|
| **Enable (persistent)** | `Documents\Mount and Blade II Bannerlord\Configs\engine_config.txt` → `cheat_mode = 1`, restart game |
| **Enable (session)** | Open console, type `config.cheat_mode 1` |
| **Open / close** | **Alt + `** (US grave/tilde). UK/German layouts: often **Alt + ^** — same physical key |
| **UI** | Text input bar along the **top** of the screen |

### Use for TBG (cross-check only — not certification)

| Console command | When useful |
|-----------------|-------------|
| `config.cheat_mode 1` | Enable if commands are rejected |
| `campaign.change_main_hero_gold 100000` | Sanity-check gold outside F11 / inbox |
| `campaign.add_skill_xp_to_hero Crafting 10000` | Sanity-check smithing XP (verify syntax on your game version) |
| `campaign.add_attribute_points_to_hero <N>` | Add N unspent attribute points to the main hero |
| `campaign.add_focus_points_to_hero <N>` | Add N unspent focus points to the main hero |
| `tbg.grant_party_points [amount]` / `tbg.grant_party_points <attributePoints> <focusPoints>` | Add unspent attribute/focus points to the main hero and every companion or hero in the player's party and clan, including heroes away on missions (no arguments = +30/+30) |
| `tbg.spawn_troops <troop> <count>` | Spawn troops by friendly name, alias, or exact id into the main party (Soldier/Gangster) or prisoner roster (bandit), for example `tbg.spawn_troops khans guard 500`; writes `BlacksmithGuild_TroopSpawn.json` |
| `tbg.auto_garrison [troop]` / `tbg.replenish_cavalry [troop]` / `tbg.replenish_all [troop]` | Fill every owned town/castle garrison to its full size limit and/or fill remaining main-party capacity with cavalry (default `khuzait_khans_guard`), for example `tbg.replenish_all khans guard`; writes `BlacksmithGuild_SettlementDefense.json`; automatic post-reload and conquest fills run on safe idle |
| `tbg.found_kingdom` / `tbg.operate_as_kingdom` | Found a kingdom for the player clan through vanilla kingdom creation if it has none (`tbg.operate_as_kingdom` also opens the Kingdom screen); works on any loaded campaign save; writes `BlacksmithGuild_PlayerKingdom.json`; optional name in `BlacksmithGuild_Kingdom.json`; console-safe campaign screen only (not in a mission). See [conventions/player-kingdom.md](conventions/player-kingdom.md) |
| `campaign.add_gold_to_hero <N>` | Add gold to the main hero (cap 100,000,000) |
| `campaign.set_skill_player <Skill> \| <Level>` | Set a main-hero skill level (native console range 1..300) |
| `campaign.set_food_of_settlement <SettlementId> \| <Value>` | Set food stocks on a town or castle |
| `campaign.heal_player_party` | Heal the player party outside a map event |
| `campaign.add_crafting_materials` / `campaign.unlock_all_crafting_pieces` | Add 100 of each crafting material / unlock all crafting pieces |
| `campaign.add_influence <N>` / `campaign.add_renown_to_clan <N>` | Add clan influence / renown |

### Choose progression points and skill levels

Use the checked-in wrapper for the native console path (no reload needed; run on the **campaign map** with town/inventory screens closed; game stays open):

```powershell
.\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100
.\Grant-TbgHeroPoints.cmd -AttributePoints 30 -FocusPoints 30 -IncludeCompanions
.\Grant-TbgHeroPoints.cmd -SkillLevels Steward=25,Trade=300
.\Grant-TbgHeroPoints.cmd -AllSkills 250
```

By default it sends `config.cheat_mode 1` (only when a native campaign command is present; `tbg.grant_party_points` runs in-process without it), `campaign.add_attribute_points_to_hero <N>`, `campaign.add_focus_points_to_hero <N>`, and/or `campaign.set_skill_player <Skill> | <Level>` through the hidden TBG mod backend (`RunNativeConsoleCommands`), which calls Bannerlord's command dispatcher directly without opening or focusing the RGL console. The RGL console is an internal transport only and never pops up in front of the screen; receipts stay on the TBG console / local receipt log or in-game feed, never as a pinned RGL overlay. Add `-ShowConsole` to force the visible RGL console for one debug transaction; it closes after the command. Add `-RestoreFocus` with `-ShowConsole` to return focus to your previous window. Each point pool accepts 1..1,000,000 per call and can be raised repeatedly. Skill levels accept `1..300` on the native console path. `-SkillLevels` accepts skill IDs and common aliases (`Smithing` maps to `Crafting`); `-AllSkills` uses the built-in Bannerlord list plus any skill IDs in the current `BlacksmithGuild_CharacterRules.json`. Use `-DryRun` to print the commands without sending them. Set `TBG_NO_PAUSE=1` to skip the wrapper pause. The native path accepts a console-safe campaign screen: `map_surface`, or `MapState` / `CharacterDeveloperState` with `campaignReady` and `mainHeroReady` true. Before any native input, the wrapper waits for 3,000 ms of operator mouse/keyboard idle and yields without sending if you are active (`WAIT_FOR_3000MS_IDLE`). Operators can use the same path from TBG Home (`TbgHome.cmd`).

The repository-native path uses TBG dev command `GrantProgressionPoints` (no hotkey; inbox only) with `<Bannerlord install>\BlacksmithGuild_PointsGrant.json`:

```json
{ "addAttributePoints": 100, "addFocusPoints": 100, "skillTargets": { "Steward": 25, "Trade": 300 }, "includeCompanions": false }
```

**Native console (direct, no wrapper, no reload):** open the Bannerlord console (Alt + `) and type:

```text
tbg.grant_party_points
```

With no arguments it adds +30 attribute points and +30 focus points to the main hero and every companion or hero in the player's party and clan, including heroes who are away on a mission, in another player-clan party, or held as a prisoner. Use `tbg.grant_party_points 50` for +50/+50, or `tbg.grant_party_points 10 20` for +10 attribute and +20 focus. It validates every target before writing, verifies every after total, and writes `BlacksmithGuild_PartyPointGrant.json` with `inMainParty` for each hero. The command is in the mod DLL, so the running game must load a build that includes it.

Add `-IncludeCompanions` to also give the same unspent attribute/focus points to every companion and hero in the player's party and clan, including heroes away on missions or held as prisoners. On the default hidden console path the wrapper sends `tbg.grant_party_points <attributePoints> <focusPoints>` for point grants. Skill targets on companions still require `-ViaInbox` (`GrantProgressionPoints`).

```powershell
.\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -SkillLevels Steward=25,Trade=300 -ViaInbox
```

**In-game hotkey:** put `BlacksmithGuild_PointsGrant.json` in the Bannerlord folder, load the campaign map, and press **Ctrl+Alt+P**. The game runs `GrantProgressionPoints` itself with no external command. Use `"includeCompanions": true` to include every companion. To change the grant, edit the JSON file and press **Ctrl+Alt+P** again.

`-ViaInbox` writes that file and sends `GrantProgressionPoints` through `forge.ps1`. It requires a campaign map and a reload that includes `GrantProgressionPoints`; unspent pools cap at 1,000,000 per call and skill levels accept `1..1000`. The command resolves skills through the game's live `Skills.All` list, sets each level directly, applies the selected archetype's preferred perks, and fails closed on an unknown skill or invalid level. It logs before/after totals and skill levels in `BlacksmithGuild_Phase1.log` and sets test `GrantProgressionPoints` in `BlacksmithGuild_Status.json`.

**Do not use the console for sprint certification.** Use TBG dev commands + `BlacksmithGuild_Status.json`.

### Trainer levers (caps, skills, food, stats, gold)

Use `Grant-TbgTrainer.cmd` for trainer-style leverage. The native console path works on the campaign map now (no reload):

```powershell
.\Grant-TbgTrainer.cmd -AllSkills 250
.\Grant-TbgTrainer.cmd -SkillLevels Trade=300,Crafting=300
.\Grant-TbgTrainer.cmd -Gold 1000000 -AttributePoints 100 -FocusPoints 100
.\Grant-TbgTrainer.cmd -SettlementFood town_A1=5000,town_B1=3000
.\Grant-TbgTrainer.cmd -HealParty -CraftingMaterials -UnlockCraftingPieces
.\Grant-TbgTrainer.cmd -AllSkills 500 -MaxSkillLevel 500 -UnlockAllPerks -FoodConsumptionMultiplier 0 -PartySizeBonus 200 -InventoryCapacityBonus 5000 -ViaInbox
```

Native console skill setting accepts only `1..300`; `campaign.add_skill_xp_to_hero` stops at 300; vanilla `DefaultCharacterDevelopmentModel` has `MaxAttribute=10`, `MaxFocusPerSkill=5`, and a learning ceiling near 330. The mod path (`-ViaInbox`) writes `<Bannerlord install>\BlacksmithGuild_Trainer.json` and sends `ApplyTrainerLevers`; it installs custom campaign models for raised attribute/focus/skill caps (up to 1000), learning rate, food consumption (0 = game minimum daily use), main-party size bonus, and inventory capacity bonus, and can set attribute targets, direct skill targets, and unlock all perks. It requires a reload with the trainer build. `-Status` sends read-only `ShowTrainerLevers`; `-DisableTrainer -ViaInbox` disables the wrappers so they return vanilla behavior. Full field reference and existing trade/economy surfaces: [trainer-levers.md](trainer-levers.md).

**Do not use the console for sprint certification.** Use TBG dev commands + `BlacksmithGuild_Status.json`.

Achievements are disabled with unofficial modules. Console commands can corrupt saves — disposable campaign only.

---

## 3. TBG dev commands (primary harness)

### Hotkeys (game focused, campaign map)

| Key | Command |
|-----|---------|
| **F7** | `ShowForgeStatus` — read-only verdict card (cached state only) |
| **F8** | `ListScenarios` |
| **F9** | `AdvanceOneDay` |
| **F10** | `ToggleFastForward` |
| **F11** | `RichPlayerEconomyTest` |
| **Ctrl+Alt+S** | `RichSmithingProgressionTest` |
| **Ctrl+Alt+X** | `AddSmithingXp` |
| **Ctrl+Alt+C** | `AddSmithingFocus` |
| **Ctrl+Alt+N** | `OperateAsKingdom` — found a kingdom for the player clan if needed, then open the Kingdom screen |
| **Ctrl+Alt+A** | `AutoGarrisonOwnedFiefs` — fill all owned town and castle garrisons to full size with Khan's Guard (campaign map or settlement menu)
| **Ctrl+Alt+E** | `StartBattleHotkey` — start the enabled siege assault or encounter attack; press Ready on the deployment screen | |
| **Ctrl+Alt+L/D/F** | Legacy list / day / fast-forward |
| **Ctrl+Alt+B** | `AbortAutonomousGuildLoopNow` — stop all movement automation |
| **Alt+LeftClick** / **Ctrl+LeftClick** | Teleport the main party anywhere on the campaign map: any party under the cursor wins, then the nearest town/castle/village within range, then the terrain point under the cursor only when the native campaign navigation check accepts it (plain campaign map only) |

### File inbox (alt-tab OK)

```powershell
.\forge.ps1 -Certify -Wait              # Sprint 001 (6 checks)
.\forge.ps1 -CertifyProgression -Wait   # Sprint 002 (4 checks)
.\forge.ps1 -Command ShowForgeStatus -Wait
.\forge.ps1 -Command GrantProgressionPoints -Wait   # reads BlacksmithGuild_PointsGrant.json (after reload)
.\forge.ps1 -Check -SkipInstall
```

Inbox path: `<Bannerlord install>\BlacksmithGuild_CommandInbox.json`

### Status and logs on disk

| Artifact | Path |
|----------|------|
| Status JSON | `<Bannerlord install>\BlacksmithGuild_Status.json` |
| Pending reload marker | `<Bannerlord install>\BlacksmithGuild_PendingReload.json` (`installStatus`: `installed` or `blockedByRunningGame`) |
| Mod log | `<Bannerlord install>\BlacksmithGuild_Phase1.log` |
| Command ack | `<Bannerlord install>\BlacksmithGuild_CommandAck.json` |
| Forge tooling status | `%USERPROFILE%\Documents\Mount and Blade II Bannerlord\BlacksmithGuild_Status.json` |

---

## 4. TBG Home — external local app

`TbgHome.cmd` opens the external TBG home at `http://127.0.0.1:8738/` (local only). It keeps your **local profile and settings outside the native game** under `%LOCALAPPDATA%\TheBlacksmithGuild\Home` (`profile.json`, `settings.json`, `receipts.jsonl`; override with `TBG_HOME_DIR`). The page shows the live status/snapshot, edits profile/settings, and sends the same hero-progression and trainer live actions through the wrappers above.

The app is the TBG console start surface for live mutations and never leaves an RGL overlay over the game. Default live actions use the hidden TBG mod backend and open no RGL console; only explicit `-ShowConsole` forces the visible RGL console, which closes after every command. Inbox actions (`-ViaInbox`) emit a colored in-game receipt using the report artwork in `ReportColors` / `ReportFormatter` / `ModDisplay` (gold cert header, colored lines, green footer). Local receipts are appended as `AGENT_ATTESTED` history; a dry run never touches the game. Stop the local server with `TbgHome.cmd stop`.

### 4.1 Choose the Bannerlord screen in TBG Home

The Settings card has a **Screen for Bannerlord** list. It shows active screens by position and monitor name (Left, Middle, Right, model, resolution). Windows screen numbers can differ from Bannerlord's own adapter and monitor numbers. Pick the screen by position and name.

The list reads display adapters and outputs in the same order that Bannerlord uses for `graphics_adapter` and `selected_monitor`. **Set Bannerlord screen** updates `Documents\Mount and Blade II Bannerlord\Configs\engine_config.txt`: `graphics_adapter`, `selected_monitor`, `display_width`, and `display_height`. It keeps all other lines and makes one backup at `engine_config.txt.tbg-backup`. It refuses to write while Bannerlord is running. **Preview only** shows the planned change without a write. The chosen screen is stored as `preferredGameScreen` in the TBG Home `settings.json`. Restart Bannerlord after the change. This is a local config write only; it does not prove the live screen until you launch the game.

Bannerlord's monitor numbers can change when Windows changes the display order. TBG Home therefore compares the screen stored in `preferredGameScreen` with `graphics_adapter` and `selected_monitor` in `engine_config.txt` and shows the result under the list. If they disagree, the page shows a red **SCREEN CHECK** warning and enables **Fix engine_config.txt now**. The same comparison runs before every launcher start (`scripts/open-bannerlord-launcher.ps1` calls `Invoke-TbgDisplayScreenCheck` in `scripts/tbg/TbgDisplaySettings.ps1`). When the game is closed and the values disagree, it prints `SCREEN CHECK` warnings and writes the correct adapter, monitor, width, and height to `engine_config.txt` before the launcher starts. When the game is running, the check only warns and does not write. A mismatch that cannot be fixed stops the launch with `BLOCKED_SCREEN_CONFIG_MISMATCH`.

Screen changes go through the interoperability gate: `Set-TbgEngineDisplayTarget` checks lifecycle `game-screen-config`, primitive `SET_GAME_SCREEN`, and returns `HOLD_GAME_RUNNING` while Bannerlord or its launcher is running. The launcher wrapper also checks lifecycle `launcher-start`, primitive `LAUNCH_GAME`, before the screen preflight and before launcher context creation. Fixing or changing the screen setting never closes the game.

Details and proof boundary: [handoff/tbg-home-native-console-bridge.md](handoff/tbg-home-native-console-bridge.md).

---

## F7 verdict card (architecture)

**F7 reads summarized state only.** It does not scan, classify, or mutate campaign data.

Future **Treasury Delta Watch** (Sprint 003) will append summary lines from `status.treasuryWatch` once that service exists — see [treasury-delta-watch-plan.md](treasury-delta-watch-plan.md) and [treasury-delta-watch-surfaces.md](treasury-delta-watch-surfaces.md).

Example F7 output today:

```text
TBG STATUS: v0.0.5 session=MapPaused devTools=on reload=clear
TBG STATUS: preflight=Pass last=AdvanceOneDay Success
TBG STATUS: cert=PASS (6/6)
TBG STATUS: reload=blocked — close Bannerlord, run Forge.cmd
```
