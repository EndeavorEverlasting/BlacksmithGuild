# Hideout discovery and pinning (TBG-HIDEOUT-001)

**Problem:** hideouts are hidden until the main party passes near them. Agents that only pan or zoom the map, or that land at a town and wait, find nothing. Agents that click visible hideout markers unpin the operator's saved hideouts.

**Rule:** reveal hideouts by moving the main party near them. Pin only newly revealed hideouts. Never click a hideout the operator has already pinned.

Machine-readable contract: `.tbg/workflows/hideout-discovery.contract.json`.
Skill card: `.tbg/skills/hideout-discovery/SKILL.md`.

---

## 1. Quick card (read this first)

| Question | Answer |
|---|---|
| How does a hideout appear? | The main party must come within the hideout's detection radius/vicinity. Moving the camera or panning the map never reveals it. |
| Does the game need to run? | No. A teleport moves the party and the hideout reveals at the arrival point while the game is still paused. Do not press Play or Space just to reveal a hideout. |
| What moves the party? | Teleport (`Teleport-Tbg.cmd -To "<settlement>"`, `Teleport-Tbg.cmd -Cursor`, or the mod's Alt+LeftClick/Ctrl+LeftClick hotkey) and auto-travel (`ShowAutoTravelChoices` then `AutoTravelChoice1..5`). Auto-travel follows the roads and reveals hideouts along the route. |
| Where can I land on terrain? | Only on terrain the native campaign cursor accepts: any party, any town/castle/village, or traversable ground. The teleport code uses the game's own check (`NavigationHelper.CanPlayerNavigateToPosition`), the same rule that makes the map cursor `Default` or `Disabled`. Mountains, rocks, and water are refused; do not click them. |
| How do I check terrain without clicking? | Run `Teleport-Tbg.cmd -ProbeCursor` (or `tbg.cursor_target`). It reports the party, settlement, or terrain under the live cursor and whether it is traversable, writes `BlacksmithGuild_CursorTarget.json`, and moves nothing. Then `Teleport-Tbg.cmd -Cursor` or the hotkey teleports to that target. |
| Where should I travel? | Hideout hotspots, in this order: (1) far west coast from Drapand and Drapand Castle down to Galend; (2) the coastline near Ostican (operator: "Ostakam"); (3) the top-right corner of the map. See section 3. |
| How do I pin a new hideout? | Three safe ways, pin-only: (1) native Bannerlord console: `tbg.pin_hideout` (nearest revealed hideout) or `tbg.pin_hideout <string-id-or-name>`; (2) wrapper `Pin-Hideout.cmd` (same command through the hidden backend, interop gate enforced by default); (3) on screen: hover over the red banner (where "Hideout" is written) until the circle appears at the right end, then click that circle. Never click the banner icon or the rock on the map. |
| Why did clicking the circle move the camera before? | Nameplate click glitch: the hover-only circle sits inside the nameplate capsule, so a click near the right end could fall through to the capsule and run the native camera move. The mod now pins an unpinned hideout when its nameplate capsule is clicked instead of moving the camera; a pinned hideout keeps the native camera move and is never unpinned by this fix. The console command and `Pin-Hideout.cmd` skip the UI click path completely. |
| What must I never click? | Any hideout marker that is already pinned, or that the operator says is pinned. Clicking its circle toggles it off and removes it from the operator's screen. `Pin-Hideout.cmd` and `tbg.pin_hideout` never unpin. |

---

## 2. Reveal mechanic

- Hideouts exist on the campaign map from the start but stay hidden.
- The reveal check uses party proximity. When the main party position comes inside a hideout's detection radius, the hideout nameplate (red banner, word "Hideout", pin circle at the right) appears and stays discovered.
- Panning, zooming, or rotating the camera does not trigger a reveal. Neither does teleporting to a town gate that is outside every hideout's radius.
- Teleport arrival counts: teleport moves the main party, and the hideout reveals immediately at the landing point even while the game is paused. There is no need to unpause or press Play to see a reveal.
- Auto-travel moves the party along the road and reveals every hideout within range on the way. It resumes the campaign clock on its own. Travel takes game time, so use teleport hops for most coverage and auto-travel to sweep a road.
- Scouting perks can increase hideout detection range (for example the operator selected +30% hideout detection range). A wider radius means fewer hops are needed.

### Pin marker facts

- The pin circle is hidden until hover. Move the real pointer over the red banner where "Hideout" is written and wait about 0.5-0.6 s. The circle then appears at the right end of the banner. Click the circle center.
- The pin button is the round circle at the right end of the red hideout nameplate, beside the word "Hideout". The banner icon on the left and the rock on the map are not the pin button.
- A pinned hideout stays on screen at the screen edge (clamped) when its map position is off-screen.
- A hideout the operator already pinned is rendered at its true map position when it is inside the current view, and at a screen edge when it is outside the view.
- Do not infer "new" from the marker looking different alone. Prefer the edge test: pinned markers from the operator's set show at screen edges on every screen; a hideout whose marker sits at its true map position in the middle of the map, far from every screen edge, is a candidate new one only when the operator's pinned set is fully accounted for at the edges or in view.

---

## 3. Hideout hotspots (operator field knowledge)

These are heuristics from the operator, not an exhaustive list. Use them to choose the next teleport or auto-travel target.

1. **Far west coast is the top hotspot.** From Drapand and Drapand Castle ("D-R-A-P-A and D Castle") all the way down to Galend there are many hideouts. Sweep this coast first.
2. **Ostican coastline ("Ostakam").** Search along the coastline by the settlement named Ostican in the live settlement list; the operator knows this area as Ostakam.
3. **Top-right corner of the map.** Many hideouts sit there.
4. **General terrain rule.** Hideouts tend to sit on coastlines away from cities, and sometimes in mountains. They are not usually close to towns, so landing at a town gate often reveals nothing; land on the coast, forest, or mountain terrain near the settlement instead.
5. **Center exception.** The center of the map has many settlements, cities, and castles and fewer hideouts. Argoron is an exception: hideouts can appear close to it.

Use `BlacksmithGuild_Settlements.json` (written by `Teleport-Tbg.cmd -List`) for exact spellings and ids of towns, castles, and villages.

---

## 4. Pin safety rule (operator-owned markers)

- Hideout markers the operator has pinned are operator property. **Never click their pin circle.**
- The operator's pinned set is the set of hideout markers already visible when the hunt starts. Ask the operator which ones are pinned when unsure.
- A click on the circle toggles: pinned becomes unpinned. There is no undo prompt.
- If a pinned hideout's true location is in view, it looks like a normal marker. Do not click it just because it is in the middle of the screen. Check it against the operator's pinned set and the edge-clamped markers first.
- Click the pin circle only for a hideout that is newly revealed since the hunt started.
- Prefer `tbg.pin_hideout` / `Pin-Hideout.cmd` for pinning. The command is idempotent and pin-only: an already-pinned hideout returns `AlreadyPinned` and is left unchanged; no unpin path exists.
- After pinning a new hideout, verify it: move the party or camera so its true position leaves the view. A pinned hideout stays visible clamped at the screen edge. If it disappears, stop and tell the operator.

### 4.1 Pin command, wrapper, and nameplate UI fix

- Native Bannerlord console (open with `~` or `` ` ``): `tbg.pin_hideout` pins the revealed hideout closest to the main party. `tbg.pin_hideout <string-id>` or `tbg.pin_hideout <name>` pins a specific revealed hideout; an ambiguous name is refused and the receipt lists ids.
- Wrapper: `Pin-Hideout.cmd` (optionally `Pin-Hideout.cmd <name-or-id>`, or `-DryRun`). It passes `Invoke-InteropGate.cmd` with lifecycle `hideout-pinning`, primitive `HIDEOUT_PIN`, entry point `Pin-Hideout.cmd`, and the live 3000 ms operator-idle probe, then sends `tbg.pin_hideout` through the hidden backend. It never unpins.
- Mod side: `HideoutPinService` uses `Campaign.Current.VisualTrackerManager.RegisterObject(settlement)` — the same native call as the nameplate track button. It checks `CheckTracked` first. It requires a revealed hideout (`IsVisible`) on a safe campaign screen, writes `BlacksmithGuild_HideoutPin.json` (`status` Ok/AlreadyPinned/Blocked/Failed, target id/name, `wasTracked`, `nowTracked`, distance), and logs `ForgeStatus`.
- Nameplate UI fix: `HideoutPinUiPatch` prefixes `SettlementNameplateVM.ExecuteSetCameraPosition`. For an untracked hideout nameplate, it pins the hideout and skips the native camera move (the click glitch is gone). For a tracked hideout, it keeps the native camera move and never unpins.
- Time safety: clicking a hideout nameplate or the pin command never changes campaign time control. `HideoutPinService` snapshots and restores the time control mode while it pins, and `HideoutPinUiPatch` suppresses the native map-click time change for 300 ms after a hideout nameplate click; the map time-control buttons still work. Pinning while automation holds the party must never leave campaign time advancing at triple speed.
- Repo-local computer use: `ComputerUse-Tbg.cmd window-state` and `ComputerUse-Tbg.cmd run-steps` handle screen observation and gated hover/click steps. See `docs/conventions/tbg-computer-use-adapters.md`.

---

## 5. Standard hunt loop

1. Confirm the game is on the plain campaign map (paused is fine) and read `BlacksmithGuild_Status.json`.
2. Capture the screen and list every hideout nameplate: its label box and the pin circle to the right of the word "Hideout".
3. Separate markers into operator-pinned (known set, screen-edge clamped or accounted for) and candidate new ones.
4. Teleport or auto-travel the party to a hotspot candidate. For a terrain hop, point the cursor at clearly traversable ground (flat/plains/snow/steppe, away from mountain rock and water), check it with `-ProbeCursor` when unsure, then use `-Cursor` or Alt+Click. A refused `Blocked` point means non-traversable terrain: pick another spot; do not repeat clicks on mountains. After each hop, capture the screen and check for newly revealed markers. A short teleport hop is instant; auto-travel covers a road.
5. For each new hideout, pin it with `Pin-Hideout.cmd` (or `tbg.pin_hideout`), or hover the banner and click the circle that appears at the right end. Confirm with the edge test after moving away. Never click a pinned hideout.
6. Never click an operator-pinned marker. When in doubt, do not click; ask the operator.
7. Report each new hideout found and pinned, and any candidate that could not be pinned.

---

## 5.1 Village bandit-hideout opportunity discovery (follow-up)

Hideout hunts and pinning are codified first. The next expansion is read-only discovery of village opportunities near revealed bandit hideouts, so a hunt takes out the hideout with the best nearby village value first. Proposed command `tbg.hideout_opportunities [hideout-id-or-nearest]` and wrapper `Hideout-Opportunities.cmd`; see `docs/handoff/village-hideout-opportunity-discovery.md` and issue #180. This follow-up never pins, unpins, moves the party, or mutates quest/notable state.

---

## 6. Progressive disclosure

- Level 0: this file's title and quick card.
- Level 1: `.tbg/skills/hideout-discovery/SKILL.md`.
- Level 2: this convention (mechanic, hotspots, pin safety, loop).
- Level 3: `.tbg/workflows/hideout-discovery.contract.json`, `docs/conventions/teleport.md`, `docs/conventions/live-game-computer-use.md`, `docs/conventions/tbg-computer-use-adapters.md`, `docs/player-command-guide.md`.

Traversal lanes point here: `route-visible-trade` (campaign/route/travel), teleport, and live game computer use. The skill router sends hideout intents to `hideout-discovery`.

---

## 7. Proof boundary

This convention strengthens discovery knowledge and behavior. It grants no authority to unpin, delete, or overwrite the operator's markers, and it claims no live certification by itself. Validation: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgSkillRouting.ps1` plus `git diff --check`.
