# High-value weapon specifications and reconciliation

**Problem:** blacksmithing designs were searched with small local samples and per-order heuristics. That did not tell us which weapon specifications are the most expensive across every template, piece and Size slider, and each iteration started from scratch.

**Rule:** the high-value reconciliation lifecycle samples every crafting template, piece pool and Size slider scale with native preview items, ranks specifications by native Worth (`ItemObject.Value`), reconciles the other valuation formulas, and codifies the winners for reuse. It is read-only and uses the single smithing entry point.

Contract: `.tbg/workflows/blacksmithing-high-value-specifications.contract.json`  
Validator: `scripts/tbg/Test-TbgHighValueSpecifications.ps1`  
Baseline catalog: `.tbg/workflows/blacksmithing-high-value-specifications.catalog.json`  
Related: [`weapon-valuation-and-settlement-prices.md`](weapon-valuation-and-settlement-prices.md) · [`blacksmithing-design-doctrine.md`](blacksmithing-design-doctrine.md) · [`blacksmithing-algorithm.md`](blacksmithing-algorithm.md)

---

## 1. Single entry point

| Action | Command | Effect |
|--------|---------|--------|
| `Smithing.cmd specs [maxEvaluations] [topCount]` | `scripts/tbg/Invoke-TbgSmithing.ps1` -> native console `tbg.high_value_specs [maxEvaluations] [topCount]` | Read-only scan; writes `BlacksmithGuild_HighValueSpecifications.json` and copies the merged catalog to the repository catalog file |
| Direct console | `tbg.high_value_specs [maxEvaluations] [topCount]` | Same scan without the repository copy |

Defaults: `maxEvaluations = 30000`, `topCount = 20`; limits: `100..500000` evaluations and `1..100` top entries. The scan uses `Crafting.GenerateItem` on transient preview items only. It does not craft, smelt, buy, travel, change campaign time or send input.

## 2. Sampling method

- **Templates:** every `CraftingTemplate.All` entry with build orders.
- **Piece pools:** all valid non-hidden pieces per slot for the full ceiling, plus the currently unlocked piece pool for the craftable best.
- **Piece search:** previous catalog winners and embedded observed seeds first; coordinate ascent over pieces; top-4 piece Cartesian enumeration; deterministic coverage of the full piece pools.
- **Sliders:** the Size slider is sampled from scale `60` to `140` in steps of `5` for two passes of coordinate ascent on the top combinations, then deterministic random slider samples with the remaining budget.
- **Determinism:** the scan uses fixed hash-based indices, so repeated runs with the same budget and data produce the same result.

## 3. Formula reconciliation

Every top specification records these formulas side by side:

- native Worth: `ItemObject.Value` (`DefaultItemValueModel.CalculateValue`);
- tier factor: `ItemObject.Tierf`;
- settlement quote: `Town.GetItemPrice(item, party, isSelling: true)` when in a town, otherwise `WeaponValuationService.ReadBaselineSellPrice`;
- material cost: `SmithingModel.GetSmithingCostsForWeaponDesign` priced at the crafting-material item values;
- design difficulty: `SmithingModel.CalculateWeaponDesignDifficulty`;
- ratios: `valuePerMaterial`, `valuePerDifficulty` and `sellRatio`.

The report compares each template's best against the observed seed value (`observedValue`) and states whether the sampler found a more valuable specification.

## 4. Codified baseline from live observations

The live authorship ledger produced these most expensive observed specifications. They are embedded in `HighValueSpecificationSeedCatalog.cs` and copied into the repository catalog as the starting seed set:

| Rank | Template | Observed Worth | Pieces | Size |
|------|----------|----------------|--------|------|
| 1 | Two Handed Sword | 86059 | Green Leather Grip + Cusped Southern Guard + Thamaskene Steel Kaskara Blade + Fian's Pommel | 100/100/100/100 |
| 2 | Pike | 68202 | Extra Long Mahogany Shaft + Long Glaive Head | 100/100 |
| 3 | Two Handed Axe | 43358 | Hardened Oaken Two Handed Axe Handle + Large Northern Broad Head With Decorated Neck + Southern Ornamental Pommel | 100/100/100 |
| 4 | Two Handed Mace | 26080 | Hardened Oaken Two Handed Axe Handle + Heavy Morning Star Head + Southern Ornamental Pommel | 100/100/100 |
| 5 | One Handed Sword | 23939 | Bottleneck Desert Grip + Knobbed Bronze Guard + Thamaskene Steel Kaskara Blade + Southern Faceted Pommel | 100/100/100/100 |
| 6 | Mace | 12059 | Angular Fine Steel Mace Handle + Eastern Flanged Steel Mace Head + Southern Ornamental Pommel | 100/100/100 |
| 7 | One Handed Axe | 9830 | Oaken Handle With Pointy End + Round Bitted Fine Steel Hatchet Head + Rounded Ornamental Pommel | 100/100/100 |
| 8 | Dagger | 9184 | Bottleneck Desert Grip + Etched Highland Dagger Guard + Broad Skaen Blade + Faceted Chalice Pommel | 130/100/140/60 |
| 9 | Javelin | 3967 | Oaken Javelin Shaft + Riveted Spear Head Reinforcement + Narrow Menavlon Head + Riveted Spear Pommel | 100/100/100/100 |
| 10 | Throwing Knife | 2693 | Bottleneck Desert Grip + Knobbed Diamond Dagger Guard + Throwing Knife Blade + Three Branched Pommel | 100/100/100/100 |
| 11 | Throwing Axe | 2509 | Hardened Short Hardwood Throwing Axe Handle + Franziska Head | 100/100 |

## 5. Reuse across future iterations

- The scan loads the prior `BlacksmithGuild_HighValueSpecifications.json` catalog and embedded seeds before searching, so each run preserves and improves the best-known specifications.
- `CraftingOrderService.FindBestDesign` evaluates codified high-value specifications for the order template before its normal stat search; the normal search still runs and can beat them.
- `LadderWeaponForgeService.FindClosestDesign` evaluates codified high-value specifications before its bounded local combination search.
- `Smithing.cmd specs` copies the merged runtime report to `.tbg/workflows/blacksmithing-high-value-specifications.catalog.json` so other operators on `main` receive the updated catalog.

## 6. Files and proof boundary

- `src/BlacksmithGuild/Forge/HighValueSpecificationService.cs` — sampler, formulas, catalog I/O and reuse API.
- `src/BlacksmithGuild/Forge/HighValueSpecificationSeedCatalog.cs` — embedded observed baseline.
- `src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs` — `tbg.high_value_specs` route.
- `scripts/tbg/Invoke-TbgSmithing.ps1` — `Smithing.cmd specs` action and repository catalog sync.
- `.tbg/workflows/blacksmithing-high-value-specifications.contract.json` — machine-readable contract.
- `.tbg/workflows/blacksmithing-high-value-specifications.catalog.json` — repository catalog.

The validator proves the contract, catalog schema, baseline values, read-only boundaries and wiring. A live high-volume scan must run in the game through `Smithing.cmd specs`.
