# Incident 2026-12-29: native crash during live blacksmithing loop (town-to-town resupply churn)

**Status:** fixed in code (resupply travel safety), fix verified by build and unit checks; live reload verification is tracked in the handoff.

## What happened

- 23:23:42 UTC: the game stopped responding while the blacksmithing stamina loop (`RunBlacksmithingLoopNow`, command sequence 39) was running in the campaign. A crash dialog appeared. The operator declined data collection ("Not Proceeding"); the game process exited. No save was possible at that point.
- 23:26:10 UTC: Windows logged the crash (WER report 23:26:24 UTC).
- 23:29-23:31 UTC: the game was relaunched with `ForgeContinue.cmd` and loaded the newest autosave (`saveauto2.sav`, 23:20 UTC). Save-verified close was not involved; the process was already gone.

## Evidence

| Item | Value |
|------|-------|
| Application log event 1000 (Application Error) | `TaleWorlds.MountAndBlade.Launcher.exe` 1.0.0.0, faulting module `VCRUNTIME140.dll` 14.51.36247.0, exception `0xc0000005` (access violation), fault offset `0x1c177`, process id 0x70AC (28844) |
| Application log event 1001 (Windows Error Reporting) | Fault bucket `1889184037856791760`, type 4, APPCRASH |
| Crash dump | `%LOCALAPPDATA%\CrashDumps\TaleWorlds.MountAndBlade.Launcher.exe.28844.dmp` (33,212,733 bytes); dump analysis: crash thread `VCRUNTIME140.dll+0x1c177`, return stack all `TaleWorlds.Native.dll` (+0x7139ab, +0x546928, +0xebbf1, +0xa750c0, +0xb2d0f8, ...); no managed or `BlacksmithGuild.dll` frames |
| `BlacksmithGuild_RuntimeLifecycle.json` | `gracefulShutdownObserved: false`, `lastHeartbeatUtc: 2026-12-29T23:23:42.98Z`, `lastCommandName: RunBlacksmithingLoopNow`, `lastCommandSequence: 39` |
| `BlacksmithGuild_Forge.log` (last lines) | `23:23:42 tbg.teleport_to = PASS - teleported main party to Akkalat (town_K2)` |
| `BlacksmithGuild_Phase1.log` (last loop lines) | `23:23:42 [TBG LOOP] travel teleport to Akkalat`, `23:23:42 [TBG LOOP] resupply travel to Akkalat`, then normal ticks until the heartbeat stopped |
| Teleport cadence before the crash | `tbg.teleport_to` every ~2 s: 23:21:15 Jaculan, :17 Sargot, :19 Charas, :20 Ortysia, ... 23:22:37-50 (8 towns), 23:23:06-18 (7 towns), 23:23:35 Amprela, :37 Tyal, :39 Baltakhand, :40 Ortongard, :42 Akkalat (crash) |
| Last autosave | `saveauto2.sav`, 23:20 UTC (about 3 minutes of loop progress lost) |

Copies of the evidence are in `artifacts/latest/blacksmithing-live/crash-20261229/` (local artifacts, not committed): `wer-crash-signature.txt`, `RuntimeLifecycle.json`, `CrashContext.json`, `teleport-tail.txt`, and the crash dump.

## Cause

The loop entered the resupply branch (`decide resupply first: no smeltable weapons; affordable weapons available`) whenever the party had no smeltable weapons, even when every smith was below the stamina lock. With 7 party smiths and 12 bought weapons per town, the loop ran teleport -> gate entry -> town menu -> buy 12 -> smelt 12 -> teleport to the next town every ~2 seconds, dozens of towns in a row. The game crashed natively in `TaleWorlds.Native.dll` (memory routine in `VCRUNTIME140.dll`, access violation) right after the teleport to Akkalat during this churn. The managed mod code was not on the crash stack.

## Fix

`src/BlacksmithGuild/Smithing/BlacksmithingStaminaLoopService.cs`:

- New constant `ResupplyMinTravelIntervalSeconds = 60`.
- New state `_resupplyLastCompletedUtc` (set when a resupply visit has bought in a town) and helpers `ResupplyCooldownElapsed` / `ResupplyRemainingSeconds`.
- Both resupply entry points in `TickLoopDecide` (the early "resupply first" branch and the late "no executable work at full stamina" branch) now require `canAct` (a smith at or above the stamina lock) **and** the 60 real second cooldown.
- When every smith is below the lock, the loop waits for stamina instead of traveling.
- While the cooldown runs and no work is executable, the loop idles in `Decide` with detail `resting after the last resupply visit: next town in N real second(s) (town-hopping protection)` and writes the loop report at most once per second.
- The rule is recorded in the loop report `policy.restartRule`, `docs/conventions/blacksmithing-algorithm.md`, `.tbg/workflows/blacksmithing-stamina.contract.json` (`smeltRules.resupplyPolicy.travelSafety`) and checked by `scripts/tbg/Test-TbgBlacksmithingStamina.ps1`.

Resulting cadence: at most one resupply town per real minute; between visits the loop spends stamina on smelting and charcoal refinement, rests in the town wait menu (stop at 100% or mission return), and only then travels to the next town.

## Rules that did not change

- Never kill the game. A native crash is the game's own fault; the operator declines or accepts the crash dialog. After a crash, relaunch through `ForgeContinue.cmd` and record the evidence first.
- The loop stops for the operator on any screen change, map menu, or leave-town action.
- A reload still requires a fresh verified save (`ForgeReload.cmd`).

## Relaunch after this crash

`FORGE_NO_PAUSE=1 ./ForgeContinue.cmd` at 23:29 UTC: Release build installed, launcher PLAY, in-game CONTINUE, campaign map reached at 23:31 UTC (game process PID 39704, installed DLL == built DLL `60bc1f34...`).
