# Clan protection, party rescue, family spawn and targeted octuplets

These deterministic services protect the player's people and recover from losses without agents or save editing.

## 1. Execution protection

`ClanProtectionService` (`src/BlacksmithGuild/DevTools/ClanProtectionService.cs`) installs a Harmony prefix on `KillCharacterAction.ApplyByExecution` and `KillCharacterAction.ApplyByExecutionAfterMapEvent`.

Blocked victims: main hero, player clan members, player companions, spouse, direct children, and leaders or owners of player-owned parties and caravans. The prefix is on by default and returns `false` before the native action runs, so no execution or death is applied.

- Toggle: `tbg.protect_clan on | off | toggle | status`
- Report: `BlacksmithGuild_ClanProtection.json` (`enabled`, `patchApplied`, `blocked`, `events`)

## 2. Auto-travel to attacked parties and caravans

`PartyRescueService` (`src/BlacksmithGuild/DevTools/PartyRescueService.cs`) scans player-owned parties and caravans every real-time tick. A party is a threat when its live `MapEvent` has a hostile opposing side (different map faction). Family, companions and trade caravans are prioritized first.

The service sends the main party directly to the fight with `TeleportService.TryTeleportToParty` when the target is more than 3 map units away. `AutoTravelService.TryStartTravelToParty` then keeps a live auto-travel route on the moving target (`SetMoveGoToPoint`, with `SetMoveEscortParty` fallback) and tracks arrival or joining the same `MapEvent`. War response pauses while a rescue is active.

- Toggle: `tbg.party_rescue on | off | toggle | status`
- Report: `BlacksmithGuild_PartyRescue.json` (`enabled`, `phase`, `targetType`, `targetName`, `threats`, `events`)

## 3. Batch dynasty family spawn

`DynastySpawnService` adds `tbg.spawn_dynasty_family <count> [templateId|wandererName] [age]` and inbox command `SpawnDynastyFamily` (`BlacksmithGuild_DynastyFamilySpawnRequest.json` with `count`, `templateId`, `age`). Each spawned hero joins the player clan and main party (age 16+), receives main-hero armor, and receives parity attributes, skill levels, focus and preferred perks. Count range is 1..40.

- Native console: `tbg.spawn_dynasty_family 8 spc_wanderer_empire_10 20`
- Inbox: `.\forge.ps1 -Command SpawnDynastyFamily -Wait`
- Report: `BlacksmithGuild_DynastyFamilySpawn.json` plus the normal `BlacksmithGuild_DynastySpawn.json`

## 4. Targeted octuplets on the first daily tick

`TrainerConfig` accepts `pregnancyTargetName` and the trainer script accepts `-PregnancyTargetName Corein`. With `-AutoBirth -BirthCount 8 -PregnancyTargetName Corein -ViaInbox`, the next daily tick conceives and delivers exactly 8 living children for the named hero, then disarms `autoBirth`. Named targets do not need to be the main hero's spouse; the main hero is used as father when the target has no living spouse. Other mothers keep vanilla birth counts.

Example: `.\Grant-TbgTrainer.cmd -AutoBirth -BirthCount 8 -PregnancyTargetName Corein -ViaInbox`.
