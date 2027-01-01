# Companion progression parity (TBG-COMPANION-PARITY-001)

**Problem:** companions lag behind the main hero in skill levels, attribute points, focus points and perk picks. Picking every perk by hand is slow and can pick the wrong alternative.

**Rule:** deterministic code raises every companion's skill levels, attribute values and per-skill focus points to at least the main hero's values, then auto-selects the codified preferred perk for every reached milestone up to the hero's current skill level. It leaves a timed receipt whenever state changes. No agent, model or manual pick step is involved.

## Entry points

- Native console (Alt + `): `tbg.match_companions`
- Hidden TBG backend: the same command through `RunNativeConsoleCommands`
- Inbox command: `ApplyCompanionProgressionParity` (`.\forge.ps1 -Command ApplyCompanionProgressionParity -Wait`)
- Automatic (out of the box): deferred campaign map-ready hook, daily tick, and companion/hero join events (new companion added, hero joined main party, hero changed clan). Idempotent; no receipt when nothing changes.
- Result: `BlacksmithGuild_CompanionProgressionParity.json`; append-only receipt ledger `BlacksmithGuild_CompanionProgressionParity.receipt.jsonl`; `BlacksmithGuild_Phase1.log`; in-game feed receipt; `BlacksmithGuild_Status.json` test `ApplyCompanionProgressionParity`.
- Source: `src/BlacksmithGuild/DevTools/AutoCharacterBuild/CompanionProgressionParityService.cs`.
- Policy: `.tbg/harness/policies/companion-progression-parity.policy.json`.
- Perk choices: `.tbg/harness/policies/character-perk-preferences.policy.json` and `CharacterPerkPreferenceRegistry.cs`.

## What it does

1. Reference = main hero skill levels, attribute values and per-skill focus values.
2. For each companion: raise any skill below the reference with `SetSkillLevel`; raise any attribute below the reference with `EnsureAttribute`; raise any skill focus below the reference with `EnsureFocus`. Values are never lowered.
3. For every party hero: for each skill with codified preferences, select the preferred perk for every milestone at or below the hero's current skill level. Never selects both alternatives; a conflicting existing alternative is reported, not forced.
4. Write the result JSON and append a one-line receipt to the ledger with UTC time, source, and the perks picked. Emit the in-game/console receipt.

## Boundary and safety

- Needs a loaded campaign with a ready main hero and main party.
- Changes hero skill levels, attributes, focus and perks through the game's `HeroDeveloper`; never edits game files or save files.
- Save impact: yes. Use a disposable save unless the operator accepts the change.
- When the game is closed, the new DLL applies the parity on the next campaign load (map-ready hook) and keeps it current on each daily tick.

## Proof

- Build: `dotnet build src/BlacksmithGuild/BlacksmithGuild.csproj -c Release`
- Offline policy/source checks: `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/test-companion-progression-parity.ps1`
- Live receipt after reload: run `tbg.match_companions` in the game console, or check the result after the map-ready hook, and read `BlacksmithGuild_CompanionProgressionParity.json`.
