# Companion smithing queue convention

**Problem:** the vanilla smithy hero selector only builds its list from `MobileParty.MainParty.MemberRoster.GetTroopRoster()` entries where `Character.IsHero` is true. Companions who are in the party but not flagged through that roster path, who are not in the roster snapshot when the smithy opens, or who have never had a `CraftingCampaignBehavior.HeroCraftingRecord` created can be missing from the queue or have no usable stamina shown. The result is that the player cannot rotate companions through the forge to use their separate Blacksmith stamina.

**Rule:** the smithy queue must expose every living hero in the player's party — main hero plus companions — and every one of those heroes must have a normal crafting stamina record. The mod owns this contract through a Harmony postfix on `Helpers.CraftingHelper.GetAvailableHeroesForCrafting` and a diagnostic/sync service.

## Where it applies

- **Automatic smithy opening:** `CompanionSmithingQueuePatches.TryApply()` is called at module load. Its postfix preserves the vanilla hero order, then appends any living party hero missing from the vanilla result (roster hero, living hero whose `PartyBelongedTo` is `MobileParty.MainParty`, and the main hero). It then calls `CraftingCampaignBehavior.GetHeroCraftingStamina` through `SmithingStaminaReader` so each hero gets the game's normal record at the game's normal maximum stamina.
- **Explicit live command:** `SmithingQueue.cmd` sends `SyncCompanionSmithingQueue` through the gated inbox. That command initializes missing party-hero crafting records, repairs an invalid active crafting hero, and writes `BlacksmithGuild_CompanionSmithingQueue.json`. `SmithingQueue.cmd -Show` or `ShowCompanionSmithingQueue` writes the same report without creating records.
- **No free resources:** the feature does not add stamina, materials, items or gold. It only uses the game's own crafting API so companions can be selected, spend their existing stamina, and regenerate normally.

## Report

`BlacksmithGuild_CompanionSmithingQueue.json` uses the companion-stamina audit shape (`schemaVersion`, `mainHero`, `companions`, `smithyContext`, `generatedUtc`) plus queue details:

- `patchApplied` — whether the Harmony postfix loaded.
- `nativeAvailableCount` / `queueAvailableCount` / `missingFromNative` — vanilla list versus reconciled queue.
- `recordsInitializedThisRun` — how many party heroes had a missing crafting record initialized by the sync.
- `activeCraftingHero` — current active smith after sync.
- `mainHero` and `companions[]` — `heroName`, `inParty`, `eligibleForSmithing`, `visibleInSmithy`, `craftingSkill`, `stamina`, `maxStamina`, `staminaPercent`, `craftingRecordInitialized`, `blockedReason`.

Every companion that is not visible in the smithy has a plain `blockedReason` (for example, not in the player party or captured). Companions who are in the party appear with `visibleInSmithy: true` and their own stamina values.

## Files

- `src/BlacksmithGuild/Forge/CompanionSmithingQueuePatches.cs` — Harmony postfix on `Helpers.CraftingHelper.GetAvailableHeroesForCrafting`.
- `src/BlacksmithGuild/Forge/CompanionSmithingQueueService.cs` — queue reconciliation, record initialization, report and commands.
- `src/BlacksmithGuild/Forge/SmithingStaminaReader.cs` — reflection helpers for active hero and read-only stamina peek.
- `src/BlacksmithGuild/DevTools/DevCommandRegistry.cs`, `DevCommandBus.cs` — command registration and dispatch.
- `scripts/tbg/Invoke-TbgSmithingQueue.ps1`, `SmithingQueue.cmd` — operator wrapper with operator-idle wait and report summary.
- `scripts/dev-command-names.ps1`, `scripts/forge-status.ps1`, `scripts/verify-clickable-command-surface.ps1` — command list/status/verifier updates.

## Operator flow

1. Save and return to the campaign map or town menu (not inventory, party, crafting or battle).
2. Run `SmithingQueue.cmd` (or `SmithingQueue.cmd -Show` for read-only).
3. Confirm the report shows every in-party companion with `visibleInSmithy: true` and stamina.
4. Enter a town smithy and click the hero portrait; all party companions are in the selector and can use their own stamina.

The postfix and sync never close, restart or kill the game and never replace a human save.
