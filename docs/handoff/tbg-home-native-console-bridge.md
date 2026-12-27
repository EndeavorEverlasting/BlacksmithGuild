# TBG Home and native-console receipt bridge

```text
[TBG | TBG Home + native receipts | operator-control-surface | local app]
```

## Purpose

The TBG app needs a home outside the native game for local profile, settings, defaults, and local history. Live certifications must not disappear into an external terminal: they start from the **TBG console** (TBG Home or the Grant wrappers) and render their receipts on the TBG console receipt log or the in-game report feed. The **RGL Command line console is an internal transport only**; it is never a pinned user-facing overlay, and it closes after every command (see `docs/conventions/interoperability-enforcement.md` §3.2).

This handoff marries those two goal sets without adding a second mutation engine.

## External home (outside the game)

- Entry: `TbgHome.cmd` opens `http://127.0.0.1:8738/` (loopback only).
- Server: `scripts/tbg/Start-TbgHome.ps1` (`-Serve` runs hidden; `-OpenBrowser` starts/reuses the local server; `-Stop` stops the recorded PowerShell server PID).
- Store: `scripts/tbg/TbgHomeStore.ps1` keeps `profile.json`, `settings.json`, and `receipts.jsonl` under `%LOCALAPPDATA%\TheBlacksmithGuild\Home` by default. Set `TBG_HOME_DIR` to relocate the home or isolate tests.
- Profile: display name, archetype (`AseraiTradeSmithCommander` default), culture, stable profile id, timestamps, preferred-perks policy reference.
- Settings: keep-game-focused, write-in-game-receipt, default skill targets, default gold target, preferred settlement. The former pin-native-console-receipt option is removed; the RGL console always closes after transport.
- Live status: read-only projection of `BlacksmithGuild_Status.json` and `BlacksmithGuild_CharacterBuildSnapshot.json`; no save is loaded or mutated.
- Local receipts: append-only JSONL written for each non-dry-run app action. They are **AGENT_ATTESTED** local records, not provider-certified proof.

## Live actions keep the game in front

1. **Hidden backend path** (default): `Invoke-TbgHeroPoints.ps1` and `Invoke-TbgTrainer.ps1` write `BlacksmithGuild_NativeConsole.json` and send `RunNativeConsoleCommands` through `forge.ps1`; the running mod executes whitelisted native commands via `CommandLineFunctionality.CallFunction` with no RGL overlay and no focus steal. The legacy visible path is explicit opt-in with `-ShowConsole`: it calls `scripts/tbg/TbgNativeConsole.cs`, focuses Bannerlord, uses the RGL console only as an internal transport, and **always closes RGL in its `finally` path**. There is no `keepConsoleOpen` option. User-facing receipts stay on the TBG console / local receipt log or the in-game feed, never on an RGL overlay.
2. **Inbox path** (`-ViaInbox`): the wrapper sends the existing TBG inbox command (`GrantProgressionPoints` or `ApplyTrainerLevers`) and then focuses Bannerlord so the in-game receipt is visible. The mod emits a cert-style receipt through `NativeConsoleReceipt.EmitCert` using the existing native report artwork: `ReportFormatter` gold header, `ReportLineClassifier` / `ReportColors` line colors, and green footer in the lower-left in-game message feed.
3. **Gold target in TBG Home**: reads current gold from the character build snapshot, computes a positive delta to the target, and sends that delta through `Grant-TbgTrainer.cmd`'s native gold lever. If current gold is already at or above the target, it fails closed because the native lever only adds gold.

## Operator hero-progression path (Strangler replacement)

The live console work in this thread moved to a deterministic operator path in `TBG Home` / `Grant-TbgHeroPoints.cmd` / `Grant-TbgTrainer.cmd`:

- The native console surface check now accepts `map_surface`, or `MapState` / `CharacterDeveloperState` with `campaignReady` and `mainHeroReady` true. This removes the agent-only manual console bypass needed while the Character screen was open.
- Before any native console input or receipt focus, wrappers wait for 3,000 ms of operator input idle through `Wait-TbgOperatorIdleForGameEffect`; active operator input yields with `WAIT_FOR_3000MS_IDLE` and sends nothing.
- RGL console is hidden by default. Only explicit `-ShowConsole` forces the visible RGL console for one transaction, and it still closes after that transaction.
- The legacy wrappers and command paths stay runnable. The deterministic path has local dry-run shadow parity and tests; full live host certification remains separate until it is exercised through the wrapper with readback.
- Strangler observations and lifecycle provenance for this thread are recorded in the private ledgers `artifacts/strangler/events.jsonl` and `artifacts/provenance/lifecycle-provenance.jsonl`.

## Game focus contract

A focus-loss `Return to Game` pause menu is a failure, not an accepted state. The mod's `FocusContinuityService` holds `BannerlordConfig.StopGameOnFocusLost` false, suppresses the focus-loss handlers on `MapScreen` and `MissionGauntletSingleplayerEscapeMenu`, keeps `MissionScreen.IsFocusLost` false, and makes `ScreenManager.IsWindowFocused` report true while focus continuity is active. `TBG Home` reads `live.focusContinuity.gameWindowFocused` and shows `unknown`/warning when the running DLL does not expose that field; it does not call the app healthy just because `active` is true. The live running game still uses the previous DLL until the pending reload is loaded.

## Artwork reuse

The app palette and in-game receipt both reuse the repository's native report artwork rather than inventing a parallel style:

| Native report element | Source | App use |
|---|---|---|
| Cert header `========== Blacksmith Guild — Cert: … ==========` (gold `#ffd959`) | `ModDisplay`, `ReportColors.Header` | `--header` title and panel headings |
| Section header / divider (amber `#ffbf00`) | `ReportColors.Section` | `.rule` dividers |
| Body / action step (near-white) | `ReportColors.Info`, `ReportColors.ActionStep` | status values and skill chips |
| Footer / pass (green `#8cf28c`, `#33ff33`) | `ReportColors.Footer`, `ReportColors.Success` | passing receipts and health |
| Fail (red `#ff3333`) | `ReportColors.Fail` | failed receipts |

Inbox receipts are emitted by `src/BlacksmithGuild/DevTools/Reporting/NativeConsoleReceipt.cs` and contain before/after values for points, gold, attributes, skills, and perks.

## Validation

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgHome.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/test-hero-progression-skill-targets.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/verify-clickable-command-surface.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/test-powershell-utf8-bom-contract.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tools/Add-Utf8Bom.ps1 -Fix
git diff --check
```

`Test-TbgHome.ps1` exercises the real local server on a temporary home and verifies profile/settings storage, receipt ordering, the HTML palette, source contracts, and server endpoints with **dry-run** hero/trainer actions only. It writes `artifacts/latest/tbg-home/tbg-home-native-console.result.json`.

## Proof boundary

Verified locally: store/server contracts, API routing, dry-run command composition, and static source proof for wrapper focus/receipt behavior.

The Release DLL now builds cleanly with the local .NET 8 SDK (`dotnet-sdk-8`, 0 warnings, 0 errors), including `NativeConsoleReceipt.cs`, modified progression/trainer code, and the expanded focus-continuity guards. Install is `blockedByRunningGame` because Bannerlord PID 87892 is still running, so `BlacksmithGuild_PendingReload.json` is written and the new DLL is pending reload.

Live observed this thread: the pending `campaign.add_focus_points_to_hero 18` was submitted after 25313 ms of operator idle, the console log showed `18 focus points added to the .`, and the RGL overlay was closed via ToggleConsole and confirmed absent by desktop screenshot. The RGL overlay therefore no longer pins open; updated wrappers always close it in `finally` and TBG Home no longer offers a pin-open option.

Not verified live: the new focus guards (`MapScreen`, mission escape menu, `MissionScreen`, `ScreenManager.IsWindowFocused`), `focusContinuity.gameWindowFocused: true`, the updated wrappers' automatic close-on-success/error path with a fresh live command, or in-game feed rendering after a real inbox mutation. Those require a safe reload and a live disposable-save check. No running game process was closed, restarted, or killed by the validation.
