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
