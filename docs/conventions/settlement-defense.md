# Settlement defense and cavalry replenishment (rule TBG-SETTLEMENT-DEFENSE-001)

Use the mod to give every owned town and castle a full garrison of the chosen troops and to refill the main party with the chosen cavalry. The default troop is Khuzait Khan's Guard.

## Native console commands (easiest)

After the mod build that includes `SettlementDefenseService.cs` is loaded, type one of these in the Bannerlord developer console (Alt + `):

```text
tbg.auto_garrison
tbg.auto_garrison khans guard
tbg.replenish_cavalry
tbg.replenish_cavalry khans guard
tbg.replenish_all
tbg.replenish_all khans guard
```

- `tbg.auto_garrison` visits every player-owned town and castle. It adds only the deficit needed to reach the real garrison cap (`Party.PartySizeLimit`, with `Floor(CalculateGarrisonPartySizeLimit)` as fallback). It never rounds up above the cap. If a garrison is already one troop over the cap, it trims that extra troop so vanilla desertion stops. If a newly captured town or castle has no garrison party yet, it calls `Settlement.AddGarrisonParty()` before filling the keep garrison. If that helper still leaves the party null, it reuses an existing settlement garrison component or calls `GarrisonPartyComponent.CreateGarrisonParty(...)` directly and attaches the returned party.
- `tbg.replenish_cavalry` fills only the remaining main-party capacity (`PartySizeLimit - MemberRoster.TotalManCount`) with the chosen troop. If the party is full, it changes nothing.
- `tbg.replenish_all` runs both actions in one call.
- The default troop is Khuzait Khan's Guard (`khuzait_khans_guard`). You can pass any Soldier/Gangster troop by exact id, display name, or alias. Bandit troops are rejected for defense. This fills every owned settlement with Khan's Guard by default.
- Each run verifies the roster totals after writing and fails if the result does not match.
- Receipts appear in the in-game message feed and the TBG console report. Results are written to `BlacksmithGuild_SettlementDefense.json` and `BlacksmithGuild_Status.json` tests `tbg.auto_garrison`, `tbg.replenish_cavalry`, or `tbg.replenish_all`.

## In-game hotkey

Press **Ctrl+Alt+A** on the campaign map or in a settlement menu to fill every owned town and castle garrison with Khan's Guard. It runs the same `tbg.auto_garrison` logic as the console command and writes the same receipt and result file. The key works on the campaign map and in settlement menus; it is a help hotkey, not a risky-only hotkey.

Press **Ctrl+Alt+E** in the siege menu (`Lead an assault`) or an encounter menu (`Attack`) to start the battle from the keyboard. On the deployment screen, **Ctrl+Alt+E** presses the native Ready button (`ExecuteBeginMission`) when Ready is enabled. `Ctrl+Alt+E` is also a help hotkey.

## Wrapper path

```powershell
.\Grant-TbgTrainer.cmd -AutoGarrison
.\Grant-TbgTrainer.cmd -ReplenishCavalry
.\Grant-TbgTrainer.cmd -ReplenishAll
```

The wrapper uses the hidden TBG backend by default and waits for 3 seconds of operator idle on a console-safe campaign screen. It never opens the RGL console unless `-ShowConsole` is explicit.

## Automatic behavior

Automatic post-reload and conquest fills are enabled. After a reload, the mod queues a full garrison and cavalry fill. When the player takes a town or castle, the ownership hook queues another fill. Both wait for a safe console surface and at least 3000 ms of operator idle, then run `tbg.auto_garrison` and `tbg.replenish_cavalry` without closing the game.

The hooks are `SettlementDefenseService.OnPostReloadReady`, `SettlementDefenseService.OnSettlementOwnerChanged`, and `SettlementDefenseService.OnCampaignTick` in `SettlementDefenseService.cs` and `BlacksmithGuildCampaignBehavior.cs`. Switches live in `DevToolsConfig.cs`: `AutoGarrisonOwnedFiefs = true`, `AutoReplenishCavalryOnConquest = true`, and `AutoReplenishCavalryOnDailyTick = false`.

`ForgeReload.cmd` starts `scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1` after a PASS reload. The watcher also runs live and sends `tbg.replenish_all` when the status is fresh and safe, the operator is idle, and a capture or return from battle/siege is detected. After a failed attempt, it remembers the failed safe state and retries once the keep menu or interior mission is left and a safe idle surface returns. The retry state machine is covered by `scripts/tbg/Test-TbgSettlementDefenseAutoFillRetry.ps1`. The status heartbeat stays fresh in settlement menus and missions through the lightweight writer.

The hidden console transport waits up to 60 seconds for the result file, plus a 15-second result grace period, so a map or menu transition does not cause a false timeout.

## Safety and constraints

- Unknown or ambiguous troop names fail closed before any roster write.
- Bandit troops are rejected for garrison and main-party cavalry.
- Garrison additions never reduce a garrison. Main-party additions never exceed party capacity.
- `-DryRun` prints the native commands without sending anything.
- Live sends reuse `Invoke-TbgTrainer.ps1`: campaign-safe surface check, 3000 ms operator-idle wait, hidden TBG backend, and no RGL popup by default.
- The game stays open and the operator's battle or screen is not interrupted.

## Proof ceiling

Source, build, validator, and dry-run checks prove wiring and command generation. Live effects need the loaded mod build and in-game verification on a safe campaign screen; the result file records each settlement's target, militia, and garrison before/after, plus main-party before/after/capacity.

## When a reload is required

A reload is required only to activate a new compiled mod build, such as the hardened missing-garrison-party fallback. It is not required for the watcher script change: restart the watcher process from the updated `scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1`. While the old mod build is loaded, an existing garrison party can still be filled on a safe screen. If the town has no usable garrison party, the old build cannot create it and needs the new DLL loaded by the approved save-verified reload.
