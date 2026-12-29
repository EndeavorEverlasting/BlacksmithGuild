# Village bandit-hideout opportunity discovery (handoff)

Follow-up to `hideout-discovery` (TBG-HIDEOUT-001) and commit `2065de8`.
Tracking issue: https://github.com/EndeavorEverlasting/BlacksmithGuild/issues/180

## Goal

When hideout hunts are codified, rank which revealed bandit hideout is worth clearing by checking the villages near it for hideout-related opportunities. Best bang for buck means the hideout whose nearby villages offer the best quest, reward, relation, or notable opportunity first. The feature is read-only discovery; `tbg.pin_hideout` and `Pin-Hideout.cmd` stay the only pin paths.

## Current repository truth

FACT:

- `src/BlacksmithGuild/DevTools/HideoutPinService.cs` enumerates `Hideout.All`, skips non-hideout or non-visible settlements, and ranks revealed hideouts only by distance to `MobileParty.MainParty`.
- `HideoutPinService` writes `BlacksmithGuild_HideoutPin.json` and only registers a hideout in `Campaign.Current.VisualTrackerManager`. It has no unpin path.
- `src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs` whitelists `tbg.pin_hideout` in the hidden backend.
- Village and settlement scans already exist in `Settlement.All` in `Cohesion/CohesionPartyScanner.cs`, `Cohesion/CohesionRoutePlanner.cs`, and `MapTrade/MapTradeMissionSelector.cs`.
- `docs/conventions/hideout-discovery.md` codifies reveal mechanics, hotspots, pin safety, and the standard hunt loop. It does not yet rank hideouts by nearby village opportunities.
- Open issue #179 records upstream Closers preflight drift; issue #180 tracks this feature.

UNKNOWN:

- Exact live Bannerlord API names for village notable issues and hideout-related quests on the current game build. Probe them read-only before coding against them.
- Whether a village opportunity can target a hidden hideout or only a revealed hideout. Keep the first slice limited to revealed hideouts and visible settlement data.

## Proposed command and receipt

Native console command: `tbg.hideout_opportunities [hideout-id-or-nearest]`

Wrapper (planned): `Hideout-Opportunities.cmd [hideout-id-or-name] [-Radius <map-units>]`

Read-only receipt: `BlacksmithGuild_HideoutOpportunities.json`

Minimum fields per candidate:

- `hideoutId`, `hideoutName`, `hideoutVisible`, `hideoutX`, `hideoutY`
- `distanceFromParty`
- `nearbyVillages`: `settlementId`, `name`, `distance`, `ownerClan`, `notables` count if available
- `opportunitySignals`: typed list (`notableIssue`, `quest`, `reward`, `relation`, `unknown`) with source field names
- `opportunityScore` and `rank`
- `safety`: `pinOnly`, `readOnly`, `neverUnpins`, `doesNotMoveParty`

The command must fail closed when the campaign is not loaded or the active screen is unsafe. It must not move the party, pin or unpin any marker, open a menu, or mutate quest or notable state. It only reads and writes its receipt.

## Acceptance criteria

1. Add a read-only hideout opportunity service and native console command under `src/BlacksmithGuild/DevTools/` (or an existing hideout/intel folder) that enumerates revealed hideouts and nearby villages via `Settlement.All`.
2. Rank candidates by opportunity value, then distance, with deterministic tie-breakers. Nearby villages and any notable/quest signals must appear in the receipt.
3. Add hidden-backend support and a wrapper that enforces the shared interop gate; define whether the wrapper uses a new read-only lifecycle or the existing `hideout-pinning` gate. Never route pin/unpin through this command.
4. Add a skill convention update and contract fields for village opportunity discovery, plus a validator that checks the command, wrapper, receipt fields, read-only safety, and no-unpin guarantee.
5. Add a focused validator or test using a fixture receipt; live runtime proof stays NOT_RUN until the game is reloaded with the new DLL.
6. Link the implementation back to issue #180 and this handoff; remove or update UNKNOWN items after a live API probe.

## Forbidden scope

- Unpinning or untracking any operator-owned hideout marker.
- Mutating quests, notables, villages, or party position during discovery.
- Using global input injection or blocking sleeps.
- Claiming live runtime proof from static validation.

## Proof ceiling

Static contract and validator proof until a live reloaded Bannerlord session writes a real `BlacksmithGuild_HideoutOpportunities.json` receipt and the operator confirms the ranked village opportunities.
