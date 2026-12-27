# Troop leveling convention (TBG-TROOP-LEVEL-001)

**Problem:** vanilla troop promotion depends on battle XP accumulation. One selected troop or stack can fall behind while other troops perform better, so the operator cannot advance the chosen unit on demand.

**Rule:** TBG owns a deterministic, operator-directed troop leveling path. The operator chooses a party troop stack and either grants it XP or promotes it along the game's real upgrade path. The mechanism does not rely on battle RNG or other troops' performance.

## Entry points

- Wrapper: `Level-TbgTroop.cmd` -> `scripts/tbg/Invoke-TbgLevelTroop.ps1`
- Inbox commands: `LevelTroopNow` (mutating) and `ShowTroopLevelingCandidates` (read-only)
- Request: `BlacksmithGuild_TroopLeveling.json`
- Results: `BlacksmithGuild_TroopLevelingResult.json` and `BlacksmithGuild_PartyTroopLevels.json`
- Implementation: `src/BlacksmithGuild/Trainer/TroopLevelingService.cs`

## Use

```powershell
# Read-only: list party troop stacks, XP, and upgrade targets
.\Level-TbgTroop.cmd -List

# Promote one troop along its only upgrade path
.\Level-TbgTroop.cmd -Troop "Imperial Recruit"

# Promote several troops, or choose the branch when a troop has two upgrade targets
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 5
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Target "Imperial Infantryman"

# Grant stack XP only; then use the normal party upgrade screen
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Mode GrantXp -Xp 500

# Optional: pay the vanilla gold cost for the promotion
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 1 -ChargeGold

# Preview the request without sending anything
.\Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 1 -DryRun

# Train Troops quest: convert all borrowed troops to Veteran Borrowed Troops
.\Level-TbgTroop.cmd -Troop "Borrowed Troop" -Count 20
```

`-Troop` accepts an exact troop id or a party display name. Ambiguous names fail and list candidate ids instead of guessing.

## Promote behavior

1. Finds the selected troop stack in `MobileParty.MainParty.MemberRoster`.
2. Resolves its upgrade target. If the troop has one target, it is used automatically. If it has two targets, `-Target` is required.
3. Reads the native XP and gold costs from `CharacterObject.GetUpgradeXpCost` and `GetUpgradeGoldCost`.
4. Adds only the missing XP needed for the requested count. Existing stack XP is preserved.
5. Converts the roster with the same sequence as the native party screen: spends the upgrade XP, moves the troop counts, then raises `CampaignEventDispatcher.OnPlayerUpgradedTroops`. This fires the same event as the party screen Done button, so Leadership XP applies once and quest tracking updates. Example: `Train Troops for <notable>` (`LandlordTrainingForRetainersIssueQuest`) converts `borrowed_troop` to `veteran_borrowed_troop`, updates `Trained Troops x/20`, and opens the "Send the troops back" choice when all borrowed troops are upgraded.
6. Default promotion does not deduct gold. Add `-ChargeGold` to charge the native gold cost; this fails closed if the party lacks gold.
7. Reports before/after roster counts, XP, gold, and native costs in `BlacksmithGuild_TroopLevelingResult.json`.

`-Mode GrantXp -Xp <N>` adds `N` XP to the chosen stack and does not promote it. Wounded or non-existent troops fail closed. Troops with no upgrade path report that reason clearly.

## Safety

- The wrapper checks that Bannerlord is on a campaign with a ready main hero and refuses unsafe screens such as inventory, party, crafting, mission, or battle.
- It waits for 3000 ms of operator idle before sending the gated inbox request.
- `-DryRun` never writes the request or sends input.
- The mechanism uses native roster/upgrade APIs and never edits installed game files or writes saves.
- Live mutation changes party roster composition (and optionally gold), so use a disposable save unless accepted.

## Native console command (Train Troops)

In the Bannerlord command line console (and through the hidden TBG console backend), type:

```text
tbg.train_troops
```

It converts every healthy `Borrowed Troop` in the player party to a `Veteran Borrowed Troop`, raises the native `PlayerUpgradedTroops` event, updates the `Train Troops` quest counter, and opens the "Send the troops back" choice when no borrowed troops remain. It takes no arguments and does not charge gold. The command is registered with `CommandLineArgumentFunction`; the running game needs a mod build that includes it.

## Report fields

`BlacksmithGuild_TroopLevelingResult.json` includes `status`, `detail`, `mode`, `troopId`, `troopName`, `targetId`, `targetName`, `count`, `promoted`, `xpBefore`, `xpGranted`, `xpAfter`, `nativeXpCostPerTroop`, `nativeGoldCostPerTroop`, `goldBefore`, `goldCharged`, `goldAfter`, `partyCountBefore`, `partyCountAfter`, `targetCountBefore`, `targetCountAfter`.

`BlacksmithGuild_PartyTroopLevels.json` lists each party troop stack with `troopId`, `name`, `tier`, `count`, `wounded`, `xp`, and `upgradeTargets[]` with `troopId`, `name`, `xpCost`, and `goldCost`.
