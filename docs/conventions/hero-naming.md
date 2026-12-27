# Hero naming convention

**Problem:** automated character creation advances or skips the review stage, so the main hero can reach the map with a blank name and a blank party label (`'s Party`).

**Rule:** bootstrap gives the main hero a deterministic name. The default convention is `Cheeks McClappeth`, defined in `HeroNamingService.DefaultHeroName`. A host can override it without rebuilding through `<Bannerlord install>\BlacksmithGuild_HeroNaming.json`:

```json
{ "heroName": "Cheeks McClappeth" }
```

## Where it applies

- **Character creation (auto-skip and attach):** before `CharacterCreationReviewStage` advances, `HeroNamingService.ApplyDuringCharacterCreation` sets `CharacterCreationContent.MainCharacterName` and the main hero name, so the review field and party label are populated.
- **Blank-hero repair on load:** while a campaign is active, `HeroNamingService.EnsureMainHeroNamedIfBlank` names a blank main hero once. Non-blank hero names are never overwritten automatically.
- **Explicit live command:** `Name-TbgHero.cmd [-Name "Cheeks McClappeth"]` writes the naming config and sends the gated inbox command `ApplyHeroNaming`; `-Show` sends the read-only `ShowHeroNaming`. The result is written to `BlacksmithGuild_HeroNamingResult.json` and `BlacksmithGuild_Status.json` test `ApplyHeroNaming`.

The C# implementation is `src/BlacksmithGuild/DevTools/AutoCharacterBuild/HeroNamingService.cs`. It uses the game's own `Hero.SetName(TextObject, TextObject)` API, which updates the hero name and clears the cached party name.

Naming is a mutation command in `DevCommandBus`; it uses the normal operator-idle and console-safe campaign surface checks and never closes or restarts the game.
