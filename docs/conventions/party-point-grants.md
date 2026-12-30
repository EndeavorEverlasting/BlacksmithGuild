# Party point grants (TBG-PARTY-POINTS-001)

**Problem:** giving the main hero and every companion an arbitrary amount of attribute and focus points is deterministic. It must not depend on an agent dispatch, a hand-edited file, or a mod reload.

**Rule:** the native Bannerlord console command `tbg.grant_party_points` grants unspent attribute and focus points to the main hero and every companion or hero in the player's party and clan, including heroes who are away on a mission, in another player-clan party, or held as a prisoner. The mechanism is deterministic code. It uses no model, agent, or decision step.

## Entry points

- Native console (Alt + `): `tbg.grant_party_points`
- Hidden TBG console backend: the same command through `RunNativeConsoleCommands`
- Wrapper: `Grant-TbgHeroPoints.cmd -AttributePoints 30 -FocusPoints 30 -IncludeCompanions` sends `tbg.grant_party_points 30 30` through the hidden backend. `-DryRun` prints the command without sending it.
- Wrapper inbox path: `Grant-TbgHeroPoints.cmd -AttributePoints 30 -FocusPoints 30 -SkillLevels Steward=25 -IncludeCompanions -ViaInbox` also applies skill targets to companions and needs a mod reload.
- Result: `BlacksmithGuild_PartyPointGrant.json`, `BlacksmithGuild_Phase1.log`, the in-game feed receipt, and `BlacksmithGuild_Status.json` test `tbg.grant_party_points`.
- Source: `src/BlacksmithGuild/DevTools/PartyPointGrantService.cs` and `src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs` (`GetPartyProgressionTargets`).
- Hidden backend dispatch: `src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs` (`GrantPartyPointsCommand`).

## Use

```text
tbg.grant_party_points          +30 attribute and +30 focus to the main hero and every companion
tbg.grant_party_points 50       +50 attribute and +50 focus
tbg.grant_party_points 10 20    +10 attribute and +20 focus
```

## Target resolution

The command targets:

1. the main hero;
2. every living hero in the main party member roster;
3. every living hero attached to `MobileParty.MainParty`;
4. every living hero in `Clan.PlayerClan.Companions` or `Hero.MainHero.Clan.Companions`;
5. every living hero in `Hero.AllAliveHeroes` where `Hero.IsPlayerCompanion` is true, the hero is in the player's clan, or the hero is in the main party;
6. every living hero in a player-clan party (`MobileParty.All` where the party is the main party or `party.ActualClan` is the player's clan), including the party leader and every hero in the party roster.

Rules 4 to 6 include companions who are away on a mission, leading a player-clan party or caravan, or held as a prisoner. Duplicate targets are removed. Each target must have a `HeroDeveloper`. The command validates every target before writing any value, then reads every after total and fails if it does not match the expected value. The result JSON records `inMainParty` for each hero so a live run shows which away heroes were included.

## Boundary and safety

- Each pool accepts 0..1,000,000 per call. Both pools cannot be zero. Invalid arguments change nothing.
- Each unspent pool caps at 1,000,000. Values above the cap clamp to 1,000,000.
- The command needs a loaded campaign with a ready main hero and main party.
- It works on the campaign map, in settlements, and on the Character screen. The hidden TBG console backend keeps its own console-surface gate.
- It never edits game files or save files. It adds unspent points through the game's `HeroDeveloper` properties.
- Save impact: yes. Use a disposable save unless the operator accepts the change.

## Proof

- Build: `dotnet build src/BlacksmithGuild/BlacksmithGuild.csproj -c Release`
- Offline wrapper and source checks: `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/test-hero-progression-skill-targets.ps1`
- Command surface checks: `pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/verify-clickable-command-surface.ps1`
- Live receipt after a mod reload: run `tbg.grant_party_points` in the game console and read `BlacksmithGuild_PartyPointGrant.json`.
