# TBG repo-local computer-use adapters (Bannerlord / BlacksmithGuild)

**Problem:** generic desktop computer use is not accurate enough for Bannerlord's hover-only controls (for example the hideout pin circle, which is hidden until the pointer hovers the red "Hideout" banner), and generic tools do not read the TBG live game status or enforce TBG's interoperability contracts.

**Rule:** the repository ships its own adapters. `ComputerUse-Tbg.cmd` exposes `window-state` and `run-steps`. `window-state` is read-only. Every effect step in `run-steps` passes the shared interoperability gate with the live 3000 ms operator-idle probe, goal authorization, current-screen UI affordance, and window admission before one bounded native input effect.

Machine-readable contract: `.tbg/workflows/tbg-computer-use-adapters.contract.json`.
Related: [`live-game-computer-use.md`](live-game-computer-use.md), [`hideout-discovery.md`](hideout-discovery.md), [`interoperability-enforcement.md`](interoperability-enforcement.md), [`moonwake-contract-adapters.md`](moonwake-contract-adapters.md).

---

## 1. Commands

```bat
ComputerUse-Tbg.cmd window-state
ComputerUse-Tbg.cmd window-state -OutFile artifacts/latest/computer-use/map.png -MaxWidth 1400
ComputerUse-Tbg.cmd run-steps -StepsFile steps.json -GoalAuthorizesComputerUse -ObservedCaptureFile artifacts/latest/computer-use/map.png -ControlName "Hideout nameplate banner" -ActionKind UI_BANNER
```

Script: `scripts/tbg/TbgComputerUse.ps1`. Lifecycle: `tbg-computer-use` (desktop). The adapter always calls `Get-TbgInteropGateDecision -LiveProbe`; there is no bypass switch.

## 2. `window-state`

- Resolves the Bannerlord game or launcher window (visible top-level window of an allowlisted process; `-ProcessId` or `-WindowHandle` optional).
- Prints one compact JSON state (`schema: tbg.computer-use.window-state/v1`): process name/id, window handle, title, `foreground`, bounds, full screenshot path, scaled preview path, SHA-256, live game summary (`activity`, `idleMs`, `operatorIdle`, `mainHeroReady`, `phase`, `state`, `surface`), and the read-only interop decision (`SCREENSHOT_OBSERVE`).
- Saves a full PNG screenshot and a JPEG preview (default `artifacts/latest/computer-use/window-state.png` and `.preview.jpg`) so previews stay small.
- Read-only: it captures pixels and reads status; it sends no input.

## 3. `run-steps`

Steps are a JSON array. Each object has `tool` plus fields:

| `tool` | Fields | Gate primitive |
|---|---|---|
| `move_cursor` | `x`, `y` | `MOVE` |
| `click` | `x`, `y`, optional `button` (`left`/`right`) | `CLICK` |
| `key` | `key` (name, letter, digit, F1..F12) | `KEY` |
| `hotkey` | `keys` (array, for example `["alt","l"]`) | `HOTKEY` |
| `sleep` | `ms` (0..60000) | none (no effect) |
| `capture` | optional `path` | none (read-only screenshot) |

Effect steps must name the current-screen control: `controlName`, `controlState` (`enabled`), `actionKind` (not a dialogue option). Defaults come from `-ControlName`, `-ControlState`, `-ActionKind`. `-GoalAuthorizesComputerUse` sets `goalSet.authorizesComputerUse`.

Effect steps also need a fresh observation artifact. Pass `-ObservedCaptureFile <screenshot>` (made within the last 300 seconds), or run a `capture` step earlier in the same batch. Without one, the adapter sends `observedFromCurrentScreen=false` and the gate holds with `HOLD_UI_AFFORDANCE_REQUIRED`.

Hard-denied hotkey chords are refused before the gate. `alt+f4` returns `HOLD_DESTRUCTIVE_PRIMITIVE_DENIED` and sends no input.

For each effect step the adapter:

1. Reads the live probe (operator idle, game activity) and foreground window.
2. Calls the shared gate (`lifecycle=tbg-computer-use`, primitive from the table, UI affordance, window admission).
3. If the gate yields (for example `WAIT_FOR_3000MS_IDLE` or `YIELD_OPERATOR_IN_PROGRESS`), it stops with `state=Yielded` and sends no input. A missing or stale observation artifact holds with `HOLD_UI_AFFORDANCE_REQUIRED`.
4. If the gate holds, it stops with `state=Held` and exit code 2.
5. If the gate returns `RESUME_CANDIDATE`, the adapter owns the single bounded effect: it sleeps 200 ms, re-probes operator idle and re-checks that the target window is still foreground, then sends the native effect (or yields/holds if anything changed).
6. Writes `artifacts/latest/computer-use/run-steps.result.json` with per-step status, gate state, and detail.

`-CaptureBefore` saves a `before-first-effect.png` (and preview) before the first effect step. Use a `capture` step after a hover `move_cursor` step to confirm the hover-only control appeared.

## 4. Hideout pin flow (Bannerlord)

1. `ComputerUse-Tbg.cmd window-state` and confirm `game.activity=CAMPAIGN_MAP` and `operatorIdle=true`.
2. `run-steps` with `move_cursor` to the middle of the red banner where "Hideout" is written (not the left banner icon and not the map rock), then `sleep` 600 ms, then `capture` to a full PNG. The capture step counts as the current-screen observation for the following effect steps.
3. Read the capture to find the hover ring at the right end of the banner, then run a `click` step at the ring center with `controlName` naming the pin circle.
4. Prefer `Pin-Hideout.cmd` or the native console `tbg.pin_hideout` for pinning: the command is idempotent, pin-only, and bypasses the nameplate click path. Never click a circle on an already-pinned hideout (it toggles off).

## 5. Proof boundary

Static and live checks for this adapter: `Test-TbgInteropEnforcement.ps1`, `Test-TbgSkillRouting.ps1`, and `Test-TbgLiveGameComputerUse.ps1`. Live input and captures are recorded in the run result JSON. This document claims no live certification by itself. MoonWake upstream computer-use skills stay read-only and are adapted later, after TBG's mod and UX work finishes.
