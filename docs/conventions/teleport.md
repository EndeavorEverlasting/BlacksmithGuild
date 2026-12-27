# Teleport convention (TBG-TELEPORT-001)

**Problem:** quests and late-game tasks can send the player party across the map. The operator wants the old Bannerlord teleport convenience back without waiting for a long ride.

**Rule:** TBG owns a deterministic, operator-directed teleport path. The operator names a known settlement (town, castle, or village) or a living hero. TBG moves the main party to that settlement's gate or the hero's live location (their settlement gate or their party's map position) through the native `MobileParty.Position` API and reports the before/after position and remaining distance.

## Entry points

- Hotkey: on the plain campaign map, **Alt+LeftClick** or **Ctrl+LeftClick** a town, castle, or village icon; the nearest settlement to the cursor is the target
- Wrapper: `Teleport-Tbg.cmd` -> `scripts/tbg/Invoke-TbgTeleport.ps1`
- Native Bannerlord console commands: `tbg.teleport_to <name-or-id>`, `tbg.teleport_list`, and `tbg.teleport_back`
- Hidden TBG backend commands: `tbg.teleport_to <name-or-id>`, `tbg.teleport_list`, and `tbg.teleport_back`
- Implementation: `src/BlacksmithGuild/DevTools/TeleportService.cs`
- Hidden backend wiring: `src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs`
- Receipt: `BlacksmithGuild_TeleportResult.json`
- Target list: `BlacksmithGuild_Settlements.json`
- Undo snapshot: `BlacksmithGuild_TeleportReturn.json` (written on teleport, consumed by `-Back`)

## Use

Hotkey (in game, plain campaign map):

1. Hover the mouse over a town, castle, or village icon.
2. Hold **Alt** or **Ctrl** and **left-click**.
3. The main party teleports to that settlement gate; the in-game notice and `BlacksmithGuild_TeleportResult.json` show the target and distance.

Alt+LeftClick and Ctrl+LeftClick work only on the plain campaign map (`MapState`). Close any open campaign menu or settlement panel first. A click with no settlement under the cursor does nothing and shows a short notice.

```powershell
# Read-only: list every town, castle, and village with its id
.\Teleport-Tbg.cmd -List

# Teleport the main party to a settlement or living hero by name or id
.\Teleport-Tbg.cmd -To "Sargot"
.\Teleport-Tbg.cmd -To "Varagos Castle"
.\Teleport-Tbg.cmd -To town_A1
.\Teleport-Tbg.cmd -To "Manteos"
.\Teleport-Tbg.cmd -To lord_1_3

# Undo the last teleport before saving (restores the party to its old position)
.\Teleport-Tbg.cmd -Back

# Preview the command without sending anything
.\Teleport-Tbg.cmd -To "Sargot" -DryRun
```

In the Bannerlord command line console:

```text
tbg.teleport_list
tbg.teleport_to Sargot
tbg.teleport_to Manteos
tbg.teleport_back
```

## Behavior

1. Resolves the target against live settlements that are towns, castles, or villages. If no settlement matches, it resolves the target against living heroes by display name or string id. Matching ignores case, spaces, and hyphens.
2. For a hero, targets the gate of their current/staying settlement when they are in a settlement; otherwise targets their mobile party's live map position. Fails closed if the hero is the main hero, is already in the main party, is dead, ambiguous, or has no live map location (for example, a prisoner).
3. Fails closed when the target is missing, ambiguous, or not a valid settlement or hero. It lists matching candidates instead of guessing.
4. Clears the party's current move order with `SetMoveModeHold`, sets `MobileParty.Position` to the settlement gate or hero location, and clears the move order again. It does not force-close settlements or encounters.
5. Reads back the party position. A remaining distance above 5 map units fails the command and reports the mismatch.
6. Saves the pre-teleport position and campaign id to `BlacksmithGuild_TeleportReturn.json` so `tbg.teleport_back` can undo the move. `tbg.teleport_back` refuses a snapshot from another campaign and consumes the snapshot after a successful return.
7. Writes `BlacksmithGuild_TeleportResult.json` with the target, before/after coordinates, distance moved, and remaining distance. For a hero target, the detail names the settlement or party location.

## Safety

- The command works from the campaign map, town/encounter game menus and dialogs, and these paused campaign menus: Character, Inventory, Party, Quests, Clan, and Kingdom. Missions, conversations, battles, trade, and crafting screens stay blocked.
- Campaign menus normally defer inbox polling. On a safe teleport screen, the mod consumes only a pending teleport-only hidden backend request (`tbg.teleport_to`, `tbg.teleport_list`, or `tbg.teleport_back`) while inbox polling is deferred. Other inbox commands stay blocked until the campaign map is ready.
- The wrapper checks that Bannerlord has a ready main hero on a safe campaign screen.
- Teleport is blocked while the game is saving (`SaveHandler.IsSaving`) to avoid racing a quick-save or autosave.
- Before every teleport or `-Back`, the wrapper runs the existing incremental save backup (`scripts/backup-saves.ps1`). Changed `.sav` files are copied to `Documents\Mount and Blade II Bannerlord\BlacksmithGuild_SaveBackups`. The backup fails closed: a missing Game Saves folder, no `.sav` files, a missing or unreadable manifest, a missing backup file, or a hash mismatch blocks the move unless the operator passes `-SkipSaveBackup`.
- Quick-save and autosave after a teleport store the new position. Use `-Back` before saving to undo the teleport.
- It waits for 3000 ms of operator idle before sending the hidden backend request.
- `-DryRun` never sends a command and never runs the backup.
- The command only moves the player party. It does not touch other parties, start encounters, enter menus, change gold or items, or write saves.
- Live teleport changes the player party position. Save in game if you want to keep it, and use a disposable save unless accepted.
