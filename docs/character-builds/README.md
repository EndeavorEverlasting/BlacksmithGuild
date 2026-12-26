# Saved character builds

One JSON file per build, in the shape replay reads (`selectedRoute`). Add a build by copying a file and changing its option IDs.
Option IDs are listed in `docs/evidence/latest/BlacksmithGuild_CharacterChoiceCatalog.json`.
If an option is not offered in the game, replay stops there instead of choosing something else.
Unspent focus and attribute points are not spent by replay; see `pointSpend`.

Replay a build from the repository root on the game computer. This closes any running Bannerlord and starts a new game:

```powershell
.\RunCharacterBuildVisibleCert.cmd -Mode Replay -BestJsonPath .\docs\character-builds\aserai-trade-smith-commander.json
```

`aserai-trade-smith-commander` is **proposed**. The catalog did not capture any option rewards, so confirm each reward in the game before relying on it.
