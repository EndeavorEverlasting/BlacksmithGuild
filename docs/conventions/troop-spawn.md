# Troop spawn capability (Strangler rule TBG-TROOP-SPAWN-001)

Meaning: choose any Bannerlord troop type by friendly name, alias, or exact troop id and spawn it into the player party through the gated hidden native console backend (explicit `-ShowConsole` can force the visible RGL console). This replaces the manual judgement of remembering internal troop ids, command syntax, and catalog lookup.

- Rule id: `TBG-TROOP-SPAWN-001`
- Mechanism class: `DETERMINISTIC_CODE`
- Entry point: `Spawn-TbgTroops.cmd`
- Script: `scripts/tbg/Invoke-TbgSpawnTroops.ps1`
- Contract: `.tbg/workflows/troop-spawn.contract.json`
- Validator: `scripts/verify-troop-spawn-contract.ps1`
- Native transport: reuses `scripts/tbg/Invoke-TbgTrainer.ps1` -> `campaign.add_troops <TroopId> | <Count>` for Soldier/Gangster troops, and `campaign.add_prisoner <TroopId> | <Count>` for bandit-occupation troops.
- Why two commands: the installed game rejects Bandit occupation in `campaign.add_troops` with `Troup occupation should be Soldier or Gangster to add party`. `campaign.give_troops` is not a separate working path in this build. Looters and other bandit troops are therefore spawned into the **prisoner roster**; recruit them in the Party screen to turn them into troops before handover.

## Use

```powershell
# Discover any troop in the installed game
.\Spawn-TbgTroops.cmd -List
.\Spawn-TbgTroops.cmd -List -Culture battania
.\Spawn-TbgTroops.cmd -List -Culture khuzait
.\Spawn-TbgTroops.cmd -List -Culture bandit

# Spawn by friendly name or alias
.\Spawn-TbgTroops.cmd -Troop "looters" -Count 20
.\Spawn-TbgTroops.cmd -Troops "britannian archers | 10"
.\Spawn-TbgTroops.cmd -Troops "khuzait best troops | 10"
.\Spawn-TbgTroops.cmd -Troops "looters | 20; battanian archers | 10"

# Preview resolved ids and commands without touching the game
.\Spawn-TbgTroops.cmd -Troops "battanian archers | 10" -DryRun
```

Entries use `TroopNameOrId | Count` (or `=`). Multiple entries can be passed as a semicolon-separated string or separate `-Troops` values. `-Troop <name> -Count <N>` is shorthand for one entry.

## Catalog and aliases

The resolver reads the installed game files every run:

- `Modules/SandBoxCore/ModuleData/spnpccharacters.xml` (occupation `Soldier`)
- `Modules/SandBox/ModuleData/bandits.xml` (bandit troops such as `looter`)

It accepts exact troop ids, exact/unambiguous display names, and these friendly aliases:

| Friendly input | Resolved troop id |
|---|---|
| `looters`, `bandit looters` | `looter` |
| `battanian archers`, `britannian archers`, `british archers`, `battanian best archers`, `fian champion` | `battanian_fian_champion` |
| `khuzait best troops`, `khuzait best`, `khuzait elite troops`, `khans guard` | `khuzait_khans_guard` |

Any other installed troop type works by its exact id (for example `aserai_faris`, `vlandian_banner_knight`, `sturgian_druzhinnik_champion`) or by an unambiguous display name. Ambiguous names fail and list candidate ids instead of guessing.

## Safety and constraints

- Unknown or ambiguous troop names fail closed before any game input.
- Counts must be `1..10000` per entry and `10000` total per call.
- `-DryRun` reads the catalog and prints the resolution plus native commands; it never opens the console or sends input.
- Live sends reuse `Invoke-TbgTrainer.ps1`: campaign-safe surface check, 3000 ms operator-idle wait, hidden TBG backend by default with no RGL popup; explicit `-ShowConsole` forces the visible RGL console and closes it after every command. The game stays open.
- The running game's status file must describe a console-safe campaign surface; do not send input during a battle or mission.
- Game XML is read-only. No installed game file is edited.

## Mission note: Gang Needs Recruits

The vanilla **Gang Needs Recruits** quest from a town gang leader requires bandit **troops** in the player party, not prisoners. Looters count. Recruit bandit prisoners into troops first if needed. In the live campaign, the quest from **Mangy Wisan in Askar** asked for **7** recruits; hand over only the requested amount. The player already held 17 Looter prisoners during this observation; `campaign.add_troops looter | ...` was rejected by the game, confirming the prisoner-then-recruit route is required.

## Proof ceiling

`-DryRun` and validator checks prove deterministic resolution and source wiring. Live effects are visible only after the operator runs the command on the campaign map and checks the party / quest transfer UI; an agent's transcript is not independent live proof.
