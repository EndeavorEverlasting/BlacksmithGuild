# Saved character builds

Each JSON file is one build: a goal (`targets`, `require`) and the route the analysis chose for it (`selectedRoute`).

- `targets`: the skill levels the character must be able to reach. `Crafting` is the game's ID for Smithing. `weight` only breaks ties.
- `require`: picks you insist on. The report also says what the best route would be without them.
- `status`: `proposed` (a guess), `analyzed` (computed from the game's own rules), `certified` (a replayed character matched), or `failed`.

To add a build, copy a file, change `selectedCandidateId`, `targets` and `require`, and run the flow with `-BuildPath`.

## Certify a build (local agent runbook)

Run this on the PC that has Bannerlord. Contract: `.tbg/workflows/character-build-certification.contract.json`.

1. Ask the player to save and close Bannerlord. The flow never closes it. An agent should also set `TBG_NO_PAUSE=1` so the command returns by itself.
2. Run the whole flow:

   ```powershell
   .\RunCharacterBuildCert.cmd -Stage All -Publish
   ```

3. When asked, close the throwaway campaign without saving. The flow then replays the chosen route in a second campaign.
4. Report `status` from `docs/evidence/character-rules/<build>/certification.json` and the picks from `analysis.md`.

What it does: syncs the branch, builds and installs the mod, captures the rules, analyzes them, replays the route, compares the finished character, then pushes the evidence so a cloud session can read it.

| Message | What to do |
|---|---|
| `BLOCKED_GAME_RUNNING` | Close Bannerlord and the launcher, then run again. |
| `BLOCKED_GAME_BUILD_UNVALIDATED` | The installed game differs from the version this repo supports. The automatic launcher stays blocked. Add `-ManualLaunch` so the player starts the game. |
| `BLOCKED_GIT_SYNC` | Local changes block the update. Commit them, or use `-SkipSync` if the checkout is already right. |
| `BLOCKED_NO_CHARACTER` | Creation did not finish in time. Read `BlacksmithGuild_Phase1.log`. |
| `BLOCKED_PROBE_MISMATCH` or `incomplete` | The capture code needs a fix for this game version. Do not edit the evidence. |

Other stages: `Capture`, `Analyze` (offline; works anywhere once rules are captured) and `Replay`.

Answer questions about rewards, unlocks, perks or skill ceilings from `rules.json`. If it is missing or from another game version, say so and run `Capture`; do not answer from memory.

## Archetype perk preferences

Perk choices are codified per archetype in `.tbg/harness/policies/character-perk-preferences.policy.json`. Every archetype shares the default preference list for a skill and can override selected milestones. The first complete list is Steward from level 25 through 275, using exact perk IDs and alternatives from `rules.json`. WarCaptain overrides Steward 50 and 250 as an example of an archetype-specific preference.

The runtime mirror is `CharacterPerkPreferenceRegistry.cs`. Applying an archetype or setting a trainer skill target selects the preferred perks for reached milestones and never selects both alternatives. Validate offline with `scripts/test-character-perk-preferences.ps1`.

Live check after the operator reaches Steward 25 with the active Aserai Trade-Smith Commander hero:

```powershell
.\scripts\verify-character-perk-certification.ps1 -ObservedPath <path-to-observed-json> -Archetype AseraiTradeSmithCommander -Skill Steward -TargetLevel 25
```

The expected pick at Steward 25 is `StewardFrugal` (Frugal); `StewardWarriorsDiet` (Warrior's Diet) is the forbidden alternative. The live run has not been performed by the repo checks; the running game is never touched.

## Attach to a character creation in progress

Use this when the player has already started character creation. It never starts a throwaway campaign. Contract: `.tbg/workflows/character-build-attach.contract.json`. Entry points: [execution-entry-points.md](../conventions/execution-entry-points.md) (`.tbg/workflows/execution-entry-points.contract.json`).

1. Bannerlord must be closed and The Blacksmith Guild must be selected in the launcher Mods tab (`LauncherData.xml` is the operator's authority; scripts never force-enable it). The script refuses with `BLOCKED_GAME_RUNNING` or `BLOCKED_MOD_NOT_ENABLED` otherwise. It never closes or stops a session.
2. Run:

   ```powershell
   .\RunCharacterBuildAttach.cmd -Publish
   ```

   With `-ManualLaunch`, start Bannerlord through Steam Play, press Play in the launcher, and do not click anything in the game.
3. The mod owns the main menu and character creation (cutscene skip, launch intent, attach). Stop on any pick screen only if you started creation yourself.
4. The mod reads the rules at that screen, keeps the picks already made, and writes `BlacksmithGuild_CharacterLive.json`. The script computes the best remaining picks for the goal and writes them to the launch config. The mod picks each remaining option, checks it against the options the game really offers, and moves on. Add `-NoAssist` to only print the picks and make them by hand.
5. Report `certification.json` (status `analyzed`, never `certified`) and the picks from `analysis.md`.

| Message | What to do |
|---|---|
| `BLOCKED_GAME_RUNNING` | Bannerlord or its launcher is open. An agent never starts or stops a session; the operator closes it. |
| `BLOCKED_MOD_NOT_ENABLED` | Select The Blacksmith Guild once in the launcher Mods tab, then run again. |
| `BLOCKED_NO_ATTACH` | The game did not reach a narrative pick screen in time. Check `BlacksmithGuild_Phase1.log`. |
| `BLOCKED_NO_LIVE_MENU` | The mod wrote the rules but not the live menu. Check `BlacksmithGuild_Phase1.log`. |
| `BLOCKED_NO_CHARACTER` | Creation did not finish in time. |
