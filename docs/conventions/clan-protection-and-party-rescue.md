# Clan protection, party rescue, family spawn and targeted octuplets

These deterministic services protect the player's people and recover from losses without agents or save editing.

## 1. Execution protection

`ClanProtectionService` (`src/BlacksmithGuild/DevTools/ClanProtectionService.cs`) installs a Harmony prefix on `KillCharacterAction.ApplyByExecution` and `KillCharacterAction.ApplyByExecutionAfterMapEvent`.

Blocked victims: main hero, player clan members, player companions, spouse, direct children, and leaders or owners of player-owned parties and caravans. The prefix is on by default and returns `false` before the native action runs, so no execution or death is applied.

- Toggle: `tbg.protect_clan on | off | toggle | status`
- Report: `BlacksmithGuild_ClanProtection.json` (`enabled`, `patchApplied`, `blocked`, `events`)

## 2. Rescue by idle clan parties

`PartyRescueService` (`src/BlacksmithGuild/DevTools/PartyRescueService.cs`) scans player-owned parties and caravans every real-time tick. A party is a threat when its live `MapEvent` has a hostile opposing side (different map faction). Family, companions and trade caravans are prioritized first.

The rescue does **not** teleport or pull the main party. It picks an idle player-clan party led by a companion, family member or clan member (an army is represented by its leader party) that is not in a battle, not in a settlement, and not a caravan/villager. It teleports that helper (and all parties in its army) to the target position, then attaches the helper side to the live target `MapEvent`. If direct positioning fails, the helper gets a move-to-point order instead.

Before dispatch, the service computes and reports two 90% confidence intervals from current live party strengths: severity of the attack (0-100%) and win chance of the dispatched helper plus the target's defenders (0-100%). The same numbers are written to the report and the activity trace. Routine and high-risk warnings do not pile into the right-side map notifications.

### High-risk fray choice (center-screen inquiry and hotkeys)

When the target's loss risk reaches **60%** (`HighRiskLossChanceThreshold`, target loss chance = attacker strength / (attacker + target strength)), the service does **not** auto-dispatch. It shows a native center-screen character-choice style prompt (the same medium used for trait choices), titled `A Cry for Help`. The prompt states the attacked party or caravan, attacker, loss risk, attack severity with 90% CI, ready helper and win chance with the helper. The operator chooses:

- **Send `<helper>` into the fray [Y]** — dispatches the idle clan party or army through the existing teleport/join path. The main party is not moved.
- **Leave them to their fate [N]** — declines; the target is suppressed for the 60-second retry cooldown.

If no idle clan party or army is available, the center prompt has one acknowledgement choice `[Y]`. Answer by clicking or with hotkeys **Y** (send/acknowledge) or **N** (decline). The inquiry result, prompt type, loss chance and decision source are recorded in `BlacksmithGuild_PartyRescue.json` (`targetLossChance`, `highRisk`, `promptType`, `promptHotkeys`, `awaitingOperator`, `pendingChoice`, `decisionSource`). Contract: `.tbg/workflows/blacksmithing-stamina.contract.json` (`highRiskRescueChoiceRule`).

- Toggle: `tbg.party_rescue on | off | toggle | status`
- Report: `BlacksmithGuild_PartyRescue.json` (`schema` v2: `dispatchMode=idle_clan_party`, `mainPartyMoved=false`, `helperName`, `severity`/`severityCiLow`/`severityCiHigh`, `winProbability`/`winCiLow`/`winCiHigh`, `threats`, `events`)
- Notifications: high-risk warning uses the center-screen choice with trait-change sound, not a right-side icon; only rare outcomes (rescue resolution/lost/timeout, named ladder forged, trade route done, critical/fail) use right-side notices under the cap and clear-all (`tbg.notifications clear` / Ctrl+Alt+U)

## 2a. Granular activity log and right-side notifications

`GranularActivityService` (`src/BlacksmithGuild/DevTools/Reporting/GranularActivityService.cs`) records each trade, forge, rest and route step to the debug log, `BlacksmithGuild_ActivityTrace.jsonl` (append-only JSON lines) and `BlacksmithGuild_ActivityTrace.json` (recent events snapshot). Each event has a domain, step, severity, detail and named fields.

Trade hooks at `MapTradeTradeActionReflection` and `TownTradeService` record item name, quantity, unit price, native average price, price color, profitability margin percent, settlement and gold before/after. Route hooks record the next town, next village or smithy destination and the reason. Forge hooks record every action with hero, tab, target, result, stamina before/after and currency deltas. Rest hooks record predicted hours, elapsed hours and stop reason.

`TbgMapNotificationService` registers a custom `TbgMapNotification` with the native `MapNotificationVM` and sends it directly to `MBInformationManager.AddNotice` (so it is never saved into the campaign). It uses neutral game styles (`armycreation` default, `battle` for rescue) and the neutral `army_created` sound; the newborn icon and child_born sound are never used. The same style and sound are used only for rare outcomes under `GranularActivityService.ShouldShowInGameNotice`; routine forge, rest, trade and route steps stay in the activity trace, receipt files and native console. Clicking the icon moves the camera to the event position.

- Native console: `tbg.activity_log [tail [count] | status | help]`
- Files: `BlacksmithGuild_ActivityTrace.jsonl`, `BlacksmithGuild_ActivityTrace.json`

## 3. Batch dynasty family spawn

`DynastySpawnService` adds `tbg.spawn_dynasty_family <count> [templateId|wandererName] [age]` and inbox command `SpawnDynastyFamily` (`BlacksmithGuild_DynastyFamilySpawnRequest.json` with `count`, `templateId`, `age`). Each spawned hero joins the player clan and main party (age 16+), receives main-hero armor, and receives parity attributes, skill levels, focus and preferred perks. Count range is 1..40.

- Native console: `tbg.spawn_dynasty_family 8 spc_wanderer_empire_10 20`
- Inbox: `.\forge.ps1 -Command SpawnDynastyFamily -Wait`
- Report: `BlacksmithGuild_DynastyFamilySpawn.json` plus the normal `BlacksmithGuild_DynastySpawn.json`

## 4. Targeted octuplets on the first daily tick

`TrainerConfig` accepts `pregnancyTargetName` and the trainer script accepts `-PregnancyTargetName Corein`. With `-AutoBirth -BirthCount 8 -PregnancyTargetName Corein -ViaInbox`, the next daily tick conceives and delivers exactly 8 living children for the named hero, then disarms `autoBirth`. Named targets do not need to be the main hero's spouse; the main hero is used as father when the target has no living spouse. Other mothers keep vanilla birth counts.

Example: `.\Grant-TbgTrainer.cmd -AutoBirth -BirthCount 8 -PregnancyTargetName Corein -ViaInbox`.
