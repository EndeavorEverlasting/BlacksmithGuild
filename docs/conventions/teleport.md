# Teleport convention (TBG-TELEPORT-001)

**Problem:** quests and late-game tasks can send the player party across the map. The operator wants the old Bannerlord teleport convenience back without waiting for a long ride.

**Rule:** TBG owns a deterministic, operator-directed teleport path. The operator names a known settlement (town, castle, or village), or a living hero, or a target under the live cursor (any party, any town/castle/village, or any traversable terrain point). TBG moves the main party to that settlement's gate, the hero's or party's live location, or the traversable map point through the native `MobileParty.Position` API and reports the before/after position and remaining distance.

**Traversable targets (native rule):** do not invent a terrain rule. The game's own campaign cursor is the authority: `MapScreen.CheckCursorState` sets the cursor to `Default` only when `NavigationHelper.CanPlayerNavigateToPosition(new CampaignVec2(rayHit, isOnLand), out navigationType)` accepts the cursor's intersection point; otherwise the cursor is `Disabled`. The teleport hotkey, `tbg.teleport_cursor`, and `tbg.cursor_target` use the same ray cast and the same `NavigationHelper.CanPlayerNavigateToPosition` check. A point is refused when the native check rejects it (for example mountains, rocks, or water). Never click or teleport to non-traversable terrain.

**Hideouts:** teleport arrival moves the main party, so a hideout within detection range reveals at the landing point immediately, even while the game is paused. Do not press Play just to reveal a hideout. See [`hideout-discovery.md`](hideout-discovery.md) for hotspots and pin safety.

## Entry points

- Hotkey: on the plain campaign map, **Alt+LeftClick** or **Ctrl+LeftClick** anywhere. Any party under the cursor wins over its settlement; otherwise the nearest town, castle, or village within range is used; otherwise the main party goes to the traversable map point under the cursor, accepted by the native `NavigationHelper.CanPlayerNavigateToPosition` check (the same check the map cursor uses); with this hotkey you can travel anywhere on the map that the native navigation check accepts. Any party under the cursor wins over its settlement, so a hero or other party standing at a settlement is targeted before the settlement; when no party or settlement is in range, the terrain point is used.
- Wrapper: `Teleport-Tbg.cmd` -> `scripts/tbg/Invoke-TbgTeleport.ps1` (`-To`, `-List`, `-Back`, `-Cursor`, `-ProbeCursor`)
- Native Bannerlord console commands: `tbg.teleport_to <name-or-id>`, `tbg.teleport_cursor`, `tbg.cursor_target`, `tbg.teleport_list`, and `tbg.teleport_back`
- Hidden TBG backend commands: `tbg.teleport_to <name-or-id>`, `tbg.teleport_cursor`, `tbg.cursor_target`, `tbg.teleport_list`, and `tbg.teleport_back`
- Implementation: `src/BlacksmithGuild/DevTools/TeleportService.cs`
- Hidden backend wiring: `src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs`
- Receipt: `BlacksmithGuild_TeleportResult.json`
- Cursor target report (read-only probe): `BlacksmithGuild_CursorTarget.json`
- Target list: `BlacksmithGuild_Settlements.json`
- Undo snapshot: `BlacksmithGuild_TeleportReturn.json` (written on teleport, consumed by `-Back`)

## Use

Hotkey (in game, plain campaign map):

1. Point the mouse at any party icon, a town/castle/village icon, or a ground spot where the campaign cursor shows a valid target. Any party under the cursor wins over its settlement, so a hero or party standing at a settlement is targeted before the settlement. When no party or settlement is within range, the main party travels to the terrain point under the cursor only if the native campaign navigation check accepts it (the same check that decides whether the map cursor is `Default` or `Disabled`).
2. Hold **Alt** or **Ctrl** and **left-click**.
3. The main party teleports to that party, settlement gate, or traversable map point; the in-game notice and `BlacksmithGuild_TeleportResult.json` show the target and distance, with `source` = `hotkey.teleport_click` and `targetType` = `hero`, `party`, the settlement type, or `map`.
4. The teleport click is consumed: it does not reach the native map click (`MapScreen.HandleLeftMouseButtonClick`), so the party does not start walking and campaign time does not pass. After every Alt+Click or Ctrl+Click the party stays paused (`CampaignTimeControlMode.Stop`) and on hold (`SetMoveModeHold`), including on open ground.

Alt+LeftClick and Ctrl+LeftClick work only on the plain campaign map (`MapState`). Close any open campaign menu or settlement panel first. Party and settlement icons use a 72-pixel click range at 1080p (scaled up for larger screens). If the cursor is over water, a mountain, or another terrain the native check rejects, the click shows a short notice, writes a Blocked receipt with the reason, and sends nothing. If the cursor ray does not hit the campaign map, the click sends nothing. The native click guard (`TeleportClickGuard`) blocks the native map click while Alt or Ctrl is held and during the click release.

Read-only cursor probe (plain campaign map): `Teleport-Tbg.cmd -ProbeCursor` (or `tbg.cursor_target`) reports what is under the live cursor: kind = `hero`, `party`, `settlement`, `terrain`, or `none`; target id/name; `traversable`; and the native check detail. It writes `BlacksmithGuild_CursorTarget.json` and moves nothing. Use it before a hotkey click or `-Cursor` to check terrain without guessing.

Cursor teleport (plain campaign map): `Teleport-Tbg.cmd -Cursor` (or `tbg.teleport_cursor`) teleports to whatever the live cursor resolves to (party, settlement, or native-traversable terrain). It needs no click and is the automation-friendly path.

```powershell
# Read-only: list every town, castle, and village with its id
.\Teleport-Tbg.cmd -List

# Read-only: report the party, settlement, or terrain point under the live cursor
.\Teleport-Tbg.cmd -ProbeCursor

# Teleport to the party, settlement, or traversable terrain under the live cursor
.\Teleport-Tbg.cmd -Cursor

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
tbg.teleport_cursor
tbg.cursor_target
tbg.teleport_back
```

## Behavior

1. Resolves the target against live settlements that are towns, castles, or villages. If no settlement matches, it resolves the target against living heroes by display name or string id. Matching ignores case, spaces, and hyphens.
2. For a hero, targets the gate of their current/staying settlement when they are in a settlement; otherwise targets their mobile party's live map position. Fails closed if the hero is the main hero, is already in the main party, is dead, ambiguous, or has no live map location (for example, a prisoner).
3. Fails closed when the target is missing, ambiguous, or not a valid settlement or hero. It lists matching candidates instead of guessing.
4. For a cursor target (`-Cursor`, `tbg.teleport_cursor`, or the hotkey fallback), resolution order is: nearest party within range (hero or non-hero), nearest town/castle/village within range, then the terrain point from a ray cast using `MapScreen.GetCursorIntersectionPoint`. The terrain point must be on land (`isOnLand`) and pass `NavigationHelper.CanPlayerNavigateToPosition`, the same native check the campaign cursor uses; otherwise the move is refused with `Blocked` and the reason. The terrain move is not rejected by the stricter `CampaignVec2.IsValid()` terrain-type check, so valid open ground is not blocked.
5. Clears the party's current move order with `SetMoveModeHold`, sets `MobileParty.Position` to the settlement gate, party location, or traversable map point, and clears the move order again. It then sets campaign time to `CampaignTimeControlMode.Stop` and keeps the party paused and on hold for a short window after the move. It does not force-close settlements or encounters.
6. Reads back the party position. A remaining distance above 5 map units fails the command and reports the mismatch.
7. Saves the pre-teleport position and campaign id to `BlacksmithGuild_TeleportReturn.json` so `tbg.teleport_back` can undo the move. `tbg.teleport_back` refuses a snapshot from another campaign and consumes the snapshot after a successful return.
8. Writes `BlacksmithGuild_TeleportResult.json` with the target, before/after coordinates, distance moved, and remaining distance. For a hero or party target, the detail names the settlement or party location. For a terrain target, the detail names the coordinates and the native navigation type.

## Safety

- The command works from the campaign map, town/encounter game menus and dialogs, and these paused campaign menus: Character, Inventory, Party, Quests, Clan, and Kingdom. Missions, conversations, battles, trade, and crafting screens stay blocked. The cursor commands (`-Cursor`, `-ProbeCursor`, `tbg.teleport_cursor`, `tbg.cursor_target`) work only on the plain campaign map (`MapState` with the map surface open).
- Campaign menus normally defer inbox polling. On a safe teleport screen, the mod consumes only a pending teleport-only hidden backend request (`tbg.teleport_to`, `tbg.teleport_list`, or `tbg.teleport_back`) while inbox polling is deferred. Other inbox commands stay blocked until the campaign map is ready.
- The wrapper checks that Bannerlord has a ready main hero on a safe campaign screen.
- Teleport is blocked while the game is saving (`SaveHandler.IsSaving`) to avoid racing a quick-save or autosave.
- Before every teleport or `-Back`, the wrapper runs the existing incremental save backup (`scripts/backup-saves.ps1`). Changed `.sav` files are copied to `Documents\Mount and Blade II Bannerlord\BlacksmithGuild_SaveBackups`. The backup fails closed: a missing Game Saves folder, no `.sav` files, a missing or unreadable manifest, a missing backup file, or a hash mismatch blocks the move unless the operator passes `-SkipSaveBackup`.
- Quick-save and autosave after a teleport store the new position. Use `-Back` before saving to undo the teleport.
- It waits for 3000 ms of operator idle before sending the hidden backend request.
- `-DryRun` never sends a command and never runs the backup.
- The hotkey never starts normal travel and never lets campaign time pass. The native map click is suppressed, and the party stays paused and on hold after every Alt+Click or Ctrl+Click, including on open ground.
- The command only moves the player party. It does not touch other parties, start encounters, enter menus, change gold or items, or write saves.
- Live teleport changes the player party position. Save in game if you want to keep it, and use a disposable save unless accepted.
