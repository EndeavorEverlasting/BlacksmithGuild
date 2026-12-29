---
name: hideout-discovery
description: Find, reveal, and pin Bannerlord hideouts during map traversal. Covers the proximity reveal rule (teleport arrival counts, no Play needed), hideout hotspots (west coast Drapand to Galend, Ostican coast, top-right map, coast/mountain general rule, Argoron exception), and pin safety so operator-pinned hideouts are never unpinned.
---

# Skill: hideout-discovery

## Use when

- Hunting for hideouts on the campaign map while traversing with teleport hops or auto-travel.
- Choosing the next travel target to reveal hideouts (hideout hotspots and terrain rules).
- Pinning a newly revealed hideout: native console `tbg.pin_hideout [nearest|string-id|name]`, wrapper `Pin-Hideout.cmd`, or hover the red banner until the pin circle appears at the right end, then click that circle.
- Editing hideout discovery conventions, the hideout workflow contract, or this skill.

## Do not use when

- You intend to click, toggle, or remove a hideout marker the operator pinned: those markers are operator-owned and clicking the circle unpins them.
- The goal is unrelated trade, smithing, launcher, or repo-floor work: use the matching skill from `.tbg/skills/manifest.json`.
- The game is in a battle, mission, dialogue, trade, crafting, or inventory screen: yield first under `docs/conventions/live-game-computer-use.md`.

## Read first

1. `AGENTS.md`
2. `.tbg/skills/manifest.json`
3. `docs/conventions/hideout-discovery.md` (quick card, hotspots, pin safety, hunt loop)
4. `.tbg/workflows/hideout-discovery.contract.json`
5. `docs/conventions/teleport.md` and `docs/conventions/live-game-computer-use.md`

Quick card:

- Hideouts reveal only when the main party comes near. Panning the map never reveals one.
- Teleport arrival reveals at the landing point even while paused. Do not press Play just to reveal a hideout.
- Auto-travel reveals hideouts along the road; it takes game time.
- Hotspots: west coast from Drapand/Drapand Castle down to Galend; Ostican ("Ostakam") coastline; top-right of the map. Hideouts favour coastlines away from cities and sometimes mountains; the center is an exception, and Argoron can have hideouts near it.
- Terrain targets use the native campaign cursor rule (`NavigationHelper.CanPlayerNavigateToPosition`): any party, any town/castle/village, or traversable ground is accepted; mountains, rocks, and water are refused. Check first with `Teleport-Tbg.cmd -ProbeCursor`, then move with `-Cursor` or Alt+Click; do not keep clicking non-traversable terrain.
- Pin only newly revealed hideouts. `tbg.pin_hideout` and `Pin-Hideout.cmd` are pin-only and never unpin; the wrapper enforces the `hideout-pinning` interop gate (live 3000 ms idle probe) by default. For screen clicks, hover the red banner where "Hideout" is written until the circle appears at the right end, then click the circle. Never click an operator-pinned marker. The mod fixes the camera-jump glitch: clicking an unpinned hideout nameplate pins it instead.

## Owned scope

- `docs/conventions/hideout-discovery.md`
- `.tbg/workflows/hideout-discovery.contract.json`
- `.tbg/skills/hideout-discovery/**`
- The hotspot rules, reveal mechanic notes, pin safety rule, and hunt loop recorded in those files.

## Forbidden scope

- Clicking, unpinning, or toggling any hideout marker in the operator's pinned set.
- Editing `src/**`, `Module/**`, `docs/evidence/**`, or runtime state through this lane.
- Claiming live certification or game state changes from static docs or routing validation alone.
- Pressing Play only to reveal a hideout: teleport arrival already reveals it while paused.

## Done gate

- Hideout location knowledge (reveal mechanic, hotspots, pin safety, hunt loop) is recorded in `docs/conventions/hideout-discovery.md` and registered in the skill manifest under `hideout-discovery`.
- `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgSkillRouting.ps1` reports `PASS_skill_router_valid`.
- `git diff --check` passes.
- Any hideout marked pinned during a hunt was newly revealed and verified to stay on screen at a screen edge after moving away; no operator-pinned marker was clicked. `Pin-Hideout.cmd` reports `status=Ok` or `AlreadyPinned` in `BlacksmithGuild_HideoutPin.json`.
