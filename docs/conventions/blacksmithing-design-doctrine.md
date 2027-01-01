# Blacksmithing design and naming doctrine (sliders, parts, titles)

**Problem:** the operator had to repeat the same forging lessons to every agent: which parts to use to unlock new parts, how to read the Size slider, that the newest part is not always the best part, and where the game lets you name the weapon before pressing Done. The bot must know these nuances and the provenance, so no harness ever re-explains them.

**Rule:** the design and naming doctrine is codified in `.tbg/workflows/blacksmithing-design-doctrine.contract.json` and implemented by `src/BlacksmithGuild/Forge/ForgeDesignDoctrine.cs` + `src/BlacksmithGuild/Forge/CraftingOrderService.cs`. Every agent, harness and lifecycle reads it through **`Smithing.cmd doctrine`** (read-only). All smithing effects still go through `Smithing.cmd` and `Invoke-InteropGate.cmd` first.

Contract: `.tbg/workflows/blacksmithing-design-doctrine.contract.json`  
Validator: `scripts/tbg/Test-TbgBlacksmithingStamina.ps1`  
Related: [`blacksmithing-algorithm.md`](blacksmithing-algorithm.md) · [`live-game-computer-use.md`](live-game-computer-use.md) · [`tbg-computer-use-adapters.md`](tbg-computer-use-adapters.md)

---

## 1. Provenance (recorded video evidence)

Both recordings are in `C:\Users\CheeksMcClappeth\Videos\Screen Recordings\`.

| Recording | What it proves |
|-----------|----------------|
| `Screen Recording 2026-12-29 211413.mp4` | In Forge > Orders (7) for a Dagger order, the operator swapped pieces and moved the Size slider while reading the live stat preview and Order Difficulty. "The client is satisfied" showed at Order Difficulty 98 with design Difficulty 125. The client preview shows required values in parentheses; crafted values are green when at/above and red when below. The operator also forged research daggers in Free Build from the newest unlocked parts (for example Kama Blade tier II, Swing Damage Factor 2.4 C, Thrust Damage Factor 3.5 P; Broad-Armed Dagger Guard, Difficulty 100, Iron 1) to unlock new parts. |
| `Screen Recording 2026-12-29 213448.mp4` | The "Weapon Crafted!" dialog has an editable name text box at bottom-left (default "Crafted Dagger"). Typing `Semantic Naming Goes Here` before pressing Done produced an item with that title in the inventory. The older Faceted Oval Dagger Guard gave Swing Cut Damage 34 while the newer Broad-Armed Dagger Guard gave 32 at the same Size slider position. |

Operator rules, recorded and enforced:

1. Use the newest unlocked parts **to research and unlock new parts**.
2. Do **not** assume the newest part is the best part for an order. Choose by the client's stats.
3. Tune the Size slider against the live stat preview and Order Difficulty.
4. Name the weapon with semantic metadata **before pressing Done**.

## 2. Unlock parts with the newest parts (research)

`Smithing.cmd research` / `ResearchDaggerPartsNow` and the loop hook `TryRunLoopDaggerResearch` craft weapons in Free Build from the highest-tier unlocked piece per slot, then smelt them. Both native calls grant research points, so locked parts unlock lowest tier first until the unlocked parts satisfy the order. Research selection stays tier-first on purpose. Dagger parts are researched first. When every dagger part is unlocked, research moves on to the next weapon type in `ResearchTemplateOrder` (`OneHandedSword`, `TwoHandedSword`, `OneHandedAxe`, `TwoHandedAxe`, `Mace`, `TwoHandedMace`, `TwoHandedPolearm`, `Pike`, `ThrowingAxe`, `Javelin`, `ThrowingKnife`) that still has locked parts. The research report field `research.template` names the current research template.

Research daggers also get a semantic title before the craft finishes:

```text
Dagger [Research] | Pieces: Kama Blade+Faceted Oval Dagger Guard+Grip+Pommel | Size: 100/100/100/100
```

## 3. Pick order parts by stats, not by newest

`FindBestDesign` in `CraftingOrderService.cs` used to rank parts by tier first and keep only 6 per slot. Now:

- Every unlocked piece per slot is a candidate (up to `MaxPiecesPerSlot = 10`).
- Candidates are ranked by `OrderPieceContribution`: swing cut and thrust pierce damage weigh **3x**, swing speed, thrust speed, handling and accuracy weigh **1x**. Tier only breaks ties.
- The bounded combination search tries up to `MaxCombos = 6000` combinations at scale 100.
- The score is still `(satisfied ? 100000 : 0) + margin`, so a design that satisfies the client always beats one that does not.

This is why the older guard with Swing Cut Damage 34 stays in the search and can beat the newer guard with 32.

## 4. Sliders

The game UI exposes one **Size** slider for the current weapon. The headless planner reproduces the sweep by tuning per-piece scales with coordinate ascent:

- Range: `MinScalePercent = 60` to `MaxScalePercent = 140`, step `ScaleStep = 5` (was 10), two passes.
- The objective is still order satisfaction margin, so the slider only moves to the value that improves the client's verdict.
- A satisfied design can carry a lower single stat (for example Swing Cut Damage 16 against required 28) when the summed differing stats still clear the required sum. Do not chase one red number when the client dialog already says "The client is satisfied".

## 5. Semantic naming before Done

The title is set on the weapon design and crafting logic **before** the craft finishes:

- Order path: `choice.SemanticTitle` → `WeaponDesign.WeaponName` and `TextObject` passed to `CreateCraftingLogic` before `CreateCraftedWeaponInCraftingOrderMode`.
- Research path: `ForgeDesignDoctrine.BuildSemanticResearchTitle` → design name and crafting logic.
- Native item-authoring hook `BlacksmithItemAuthorshipService` then appends ` forged by <Hero Name> (Smithing <level>)` and records quality of work.

Title format:

```text
<Template> [Order] | Client: <order owner> | <StatLabel crafted/required; ...> | Pieces: <p1>+<p2>+<p3>+<p4> | Size: <s1/s2/s3/s4>
```

Example:

```text
Dagger [Order] | Client: X | SwingCut 34/28; ThrustPierce 35/35 | Pieces: Kama Blade+Faceted Oval Dagger Guard+Grip+Pommel | Size: 100/100/100/100 forged by Cheeks McClappeth (Smithing 227)
```

`BlacksmithGuild_CraftingOrders.json` deliveries now carry both `title` (final item title with authorship) and `semanticTitle` (base metadata title without authorship).

### Naming in the live game UI (computer use)

When the operator or an agent drives the smithy screen directly:

1. Forge the weapon. The **"Weapon Crafted!"** dialog appears.
2. In **Free Build** that dialog has an editable name text box at bottom-left showing `Crafted Dagger`. Click it, clear it, and type the semantic title **before** pressing **Done**.
3. In **Orders** mode the title comes from the design name. The mod sets it before crafting; a manual UI craft keeps the order's `Crafted Dagger` title unless the item is renamed after crafting.
4. Never press Done with the default name when a semantic title is available. Record the title, pieces, Size slider position and Order Difficulty in the task run log.

### Slider and part procedure in the live game UI (computer use)

1. Observe the current screen and the right-hand stat panel first.
2. Move the Size slider in small steps and re-read the stat preview and Order Difficulty after each step.
3. Swap one piece at a time and compare the stat preview. Do not assume the newest unlocked piece is better.
4. Read the client requirement dialog: green meets or beats the required value, red is below it. A design can still satisfy when the summed margin is positive.
5. When "The client is satisfied" shows, press Forge, then type the semantic title before Done.

Every live UI action still passes `Invoke-InteropGate.cmd` and the rules in [`live-game-computer-use.md`](live-game-computer-use.md).

## 5.1 High-value reconciliation and codified specifications

Every template, piece combination and Size slider is also sampled by the read-only high-value reconciliation lifecycle: `Smithing.cmd specs [maxEvaluations] [topCount]` (native console `tbg.high_value_specs`). It ranks specifications by native Worth (`ItemObject.Value`) and reconciles settlement quotes, material cost, design difficulty and value ratios. The most expensive observed and sampled specifications are codified in `.tbg/workflows/blacksmithing-high-value-specifications.catalog.json` (`HighValueSpecificationSeedCatalog.cs`) and reused by `CraftingOrderService.FindBestDesign` and `LadderWeaponForgeService.FindClosestDesign`. Full rules: [`blacksmithing-high-value-specifications.md`](blacksmithing-high-value-specifications.md); contract: `.tbg/workflows/blacksmithing-high-value-specifications.contract.json`.

## 6. Single entry point

| Action | Command | Result |
|--------|---------|--------|
| `Smithing.cmd doctrine` (alias `design-doctrine`) | reads `.tbg/workflows/blacksmithing-design-doctrine.contract.json` | Prints design rules, naming rules, UI computer-use rules and video provenance. Read-only, no game effect |
| `Smithing.cmd research` | `ResearchDaggerPartsNow` | Craft-and-smelt research with the newest parts; research titles are semantic |
| `Smithing.cmd complete-order` | `CompleteDaggerOrderNow` | Finds the stat-best design, tunes scales, applies the semantic title before crafting and delivers |
| `Smithing.cmd orders` / `order-inspect` | read report / `InspectCraftingOrdersNow` | Order list, required stats and delivery titles |

## 7. Files and proof boundary

- `src/BlacksmithGuild/Forge/ForgeDesignDoctrine.cs` — game-free semantic title builder and stat labels.
- `src/BlacksmithGuild/Forge/CraftingOrderService.cs` — stat-ranked part selection, scale sweep, semantic title before craft, report fields.
- `src/BlacksmithGuild/Forge/BlacksmithItemAuthorshipService.cs` — appends ` forged by <Hero Name> (Smithing <level>)`.
- `.tbg/workflows/blacksmithing-design-doctrine.contract.json` — machine-readable doctrine and provenance.
- `scripts/tbg/Invoke-TbgSmithing.ps1` — `doctrine` action.
- `scripts/tbg/Test-TbgBlacksmithingStamina.ps1` — static validator for the doctrine and entry point.

This doc and validator prove source doctrine, wiring and provenance only. Live forging, real slider response and in-game naming still need a live game run. The validator does not touch any running Bannerlord process.
