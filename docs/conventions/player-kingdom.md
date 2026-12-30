# Player kingdom

**Rule:** the native Bannerlord console command `tbg.found_kingdom` founds a kingdom for the player clan through vanilla `KingdomManager.CreateKingdom` when the clan has none. `tbg.operate_as_kingdom` does the same, then opens the Kingdom screen. Both are deterministic code, opt-in, and write `BlacksmithGuild_PlayerKingdom.json`.

## Entry points

- **Native console** (Alt + `` ` ``): type `tbg.found_kingdom` or `tbg.operate_as_kingdom` (no arguments). Works on any loaded campaign save where the player clan has no kingdom, without a wrapper, hotkey, or agent. Optional name override is read from `BlacksmithGuild_Kingdom.json`.
- **Hotkey:** **Ctrl+Alt+N** on the open campaign map (no menu) runs `OperateAsKingdom`.
- **Inbox:** `.\\forge.ps1 -Command FoundPlayerKingdom -Wait` or `.\\forge.ps1 -Command OperateAsKingdom -Wait` on the open campaign map (no menu). These pass the shared risky gate ("map menu open — close panel first." when a panel is open).
- **Hidden backend:** `tbg.found_kingdom` and `tbg.operate_as_kingdom` are also accepted by `RunNativeConsoleCommands` (the TBG console hidden backend).

## Behavior

- If the player clan already has a kingdom, no second kingdom is created. The command reports `alreadyKingdom: true`; `tbg.operate_as_kingdom` and Ctrl+Alt+N open the Kingdom screen for the existing kingdom.
- A new kingdom uses the player clan's culture, the player clan's banner, the main hero as leader, and string id `tbg_player_kingdom`.
- Default name is `Kingdom of <player clan>`. To choose a name, put `{ "kingdomName": "..." }` (max 60 characters) in `<Bannerlord root>\\BlacksmithGuild_Kingdom.json`.
- Native console and hidden backend calls require a console-safe campaign screen: `MapState` with the campaign loaded, or `CharacterDeveloperState`; they are blocked during a mission or battle. The hotkey needs the open campaign map with no menu.
- No reload is needed per use once the build with the commands is loaded. A build that has the commands must be installed and loaded once.

## Result and evidence

- `BlacksmithGuild_PlayerKingdom.json` near the game executable: `schema: tbg.player-kingdom-result.v1`, `action` (`found` or `operate`), `command`, `source`, `moduleVersionId`, `clanName`, `kingdomName`, `kingdomStringId`, `kingdomCultureId`, `rulingClan`, `leader`, `alreadyKingdom`, `screenOpened`, `passed`, `detail`, `error`.
- Phase1 log: `Command: <name>` and `PASS - ` or `FAIL - ` / `BLOCKED - ` lines.
- Status JSON: test named after the command (`FoundPlayerKingdom`, `OperateAsKingdom`, `tbg.found_kingdom`, or `tbg.operate_as_kingdom`).
- In-game receipt: `PLAYER KINGDOM` header in the message feed.

## When a reload is required

A reload is required only to activate a new compiled mod build, such as the build that first adds `tbg.found_kingdom` and `tbg.operate_as_kingdom`. Use the save-verified reload path (`ForgeReload.cmd`).

## Validation

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/verify-player-kingdom-contract.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/verify-clickable-command-surface.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgInteropEnforcement.ps1
```
