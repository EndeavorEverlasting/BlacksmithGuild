# Clan Patrol and Friendly Clans (TBG-CLAN-PATROL-001)

**Problem:** the player owns a lot of land but has too few clan members and parties roaming it. The vanilla game also lacks friendly new NPC clans that trade and fight.

**Rule:** the mod can spawn auto-leveled clan heroes with patrol parties, and create new friendly NPC clans with a lord party and a trade caravan. Both commands are opt-in and write a JSON report.

## Clan Patrol

- Native console: `tbg.clan_patrol [count] [troopsPerParty]` (defaults: 3 heroes, 20 troops each).
- Inbox command: `SpawnClanPatrol` (`.\\forge.ps1 -Command SpawnClanPatrol -Wait`). Optional request file `BlacksmithGuild_ClanPatrolRequest.json` with `{"count": 3, "troopsPerParty": 20}`.
- Each hero:
  1. Spawns from a culture-matched wanderer template.
  2. Joins the player clan as a lord.
  3. Gets the main hero armor when available.
  4. Gets a new clan party with the chosen number of culture troops, grain, and wage gold.
  5. Receives a patrol order around an owned town, castle, or village.
- After the spawn, companion progression parity matches the new heroes to the main hero (attributes, focus, preferred perks).
- Patrol orders are re-issued hourly (and on daily tick) when the party is not in an army or battle. Assignments are saved in the campaign behavior.
- Result: `BlacksmithGuild_ClanPatrol.json`; in-game feed receipt; `BlacksmithGuild_Phase1.log`; `BlacksmithGuild_Status.json` test `SpawnClanPatrol`.

## Friendly Clans

- Native console: `tbg.friendly_clan [count] [joinMode]` (defaults: 2 clans, `auto`). `joinMode` is `player`, `auto`, or `none`.
- Inbox command: `CreateFriendlyClan` (`.\\forge.ps1 -Command CreateFriendlyClan -Wait`). Optional request file `BlacksmithGuild_FriendlyClanRequest.json` with `{"count": 2, "join": "auto"}`.
- Each clan:
  1. Gets a new clan record with a unique name, culture, banner, and home town.
  2. Gets a leader hero from a template with the best good traits (Honor, Mercy, Generosity, Valor).
  3. Has high goodwill toward the player (relation 100 on both sides).
  4. Gets a lord party with culture troops and wage gold.
  5. Gets a trade caravan with a second clan hero as caravan leader.
  6. Joins the player's kingdom when one exists; otherwise joins the largest kingdom of the player culture (or the largest kingdom). Use `none` to keep the clan independent.
- Once a clan is in a kingdom, the vanilla war AI makes it join wars and take castles.
- Result: `BlacksmithGuild_FriendlyClan.json`; in-game feed receipt; `BlacksmithGuild_Phase1.log`; `BlacksmithGuild_Status.json` test `CreateFriendlyClan`.

## Boundary and safety

- Needs a loaded campaign with a ready campaign map.
- Changes campaign state (clans, heroes, parties, caravans). Use a disposable save unless the operator accepts the change.
- Never edits game files or save files.

## Proof

- Build: `dotnet build src/BlacksmithGuild/BlacksmithGuild.csproj -c Release`
- Offline checks: `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/test-clan-patrol.ps1`
- Live check after reload: run `tbg.clan_patrol 3 20` and `tbg.friendly_clan 2 auto` in the developer console, then read the two result JSON files.
