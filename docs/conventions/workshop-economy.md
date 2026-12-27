# Workshop economy tracking (rule TBG-WORKSHOP-ECONOMY-001)

Meaning: build a durable town/business economics atlas for this Calradian campaign, record what each town's businesses actually produce and earn over repeated output cycles, and compare profitability, input proximity, flow efficiency, sale frequency, and warfare interruption over time.

- Rule id: `TBG-WORKSHOP-ECONOMY-001`
- Entry point: `WorkshopEconomy.cmd`
- Script: `scripts/tbg/Invoke-TbgWorkshopEconomy.ps1`
- Contract: `.tbg/workflows/workshop-economy.contract.json`
- Validator: `scripts/verify-workshop-economy-contract.ps1`
- Static sources: installed `Modules/SandBox/ModuleData/spworkshops.xml`, `Modules/SandBox/ModuleData/settlements.xml`, and `Modules/SandBoxCore/ModuleData/items/*.xml`
- Output files:
  - `docs/evidence/economy/workshop-economy-atlas.json`
  - `docs/evidence/economy/workshop-economy-atlas.md`
  - `docs/evidence/economy/workshop-profit-ledger.jsonl`
  - `docs/evidence/economy/workshop-profitability-report.md`

The tool is read-only for the game, saves, and console. It sends no input. It reads installed XML and local ledger/report files only.

## What the atlas contains

- All 53 towns from installed `settlements.xml`, with prosperity, culture (XML scenario default), map coordinates, and bound villages.
- All 273 villages mapped to workshop raw inputs:
  - `wheat_farm` -> `grain`
  - `flax_plant` -> `flax`
  - `vineyard` -> `grape`
  - `olive_trees` -> `olives`
  - `clay_mine` -> `clay`
  - `iron_mine` -> `iron`
  - `silver_mine` -> `silver`
  - `lumberjack` -> `hardwood`
  - `sheep_farm` -> `wool`
  - `cattle_farm` / `swine_farm` -> `hides`
  - `silk_plant` -> `cotton` (installed item `cotton` is named Raw Silk)
- All 11 visible workshop types and every production line from `spworkshops.xml`.
- Per-town local supply proxy: nearest matching village distance, nearby village count within 40 map units, weighted hearth (`sum(hearth / (1 + distance/20))`), and bound-village matches for each raw input.
- A static cycle-0 candidate table using `100 * (0.75 * normalized local input supply + 0.25 * normalized prosperity)`, with the bottleneck input (minimum) for multi-input workshops.

Important proof boundary: the XML atlas does not list which workshops currently exist in a live town, current campaign ownership, actual prices, or observed profit. It is a hypothesis/prior for where to inspect first, not a live result. XML culture, owner, and prosperity are scenario defaults, not current campaign state.

## Three-iteration protocol

1. **Discovery row** (once per town visit): record every visible workshop in the town with `-DiscoveryOnly`; add owner, prosperity, and war state if visible. This builds the "businesses in each town" list without pretending it is an output iteration.
2. **Output iterations 1, 2, 3**: at three distinct output cycles, record each business with `-Iteration 1`, `-Iteration 2`, and `-Iteration 3` (not three rows from the same instant). Use the fields the game actually shows:
   - `-ProfitPerDay` (denars/day; negative allowed for a loss)
   - `-ProfitSinceLastObservation` (cycle profit if shown)
   - `-OutputQuantity` (items produced)
   - `-OutputValueSold` (denars of output sold)
   - `-SalesCount` (number of sales / visits / transactions observed)
   - `-InputPrice`, `-OutputPrice`
   - `-CampaignDay` if visible
   - `-WarState` and `-WarNotes` when conflict affects supply or trade
   - `-Source` (`operator_observation`, `screenshot_observation`, `market_observation`, `mod_export`, or `manual_entry`)
3. **Report**: run `WorkshopEconomy.cmd -Mode report`. A business is ranking-ready only after 3 distinct iteration values. Profit is the primary sort; sales count, output quantity, average price, and war-profit delta are shown alongside it.

War states: `unknown`, `none`, `active_war`, `village_raided`, `village_hostile`, `siege`, `town_occupied`, `caravan_disrupted`, `trade_disrupted`, `other`.

## Commands

```powershell
# Build/refresh static atlas only
WorkshopEconomy.cmd -Mode atlas

# Default report (writes the living report)
WorkshopEconomy.cmd

# Discovery: note businesses present in a town (does not count as an output iteration)
WorkshopEconomy.cmd -Mode record -Town Sanala -Business Brewery -Iteration 1 -DiscoveryOnly -WarState none -Source screenshot_observation

# Record one output iteration
WorkshopEconomy.cmd -Mode record -Town Sanala -Business Brewery -Iteration 1 -ProfitPerDay 180 -OutputQuantity 12 -SalesCount 2 -OutputPrice 50 -WarState none -Source operator_observation

# Batch import one or more observations from JSON (object, array, or { "observations": [...] })
WorkshopEconomy.cmd -Mode record -RecordPath observations.json
```

Observation JSON shape (`schema: tbg.workshop-observation/v1`):

```json
{
  "iteration": 1,
  "town": "Sanala",
  "business": "Brewery",
  "profitPerDay": 180,
  "profitSinceLastObservation": 360,
  "outputQuantity": 12,
  "outputValueSold": 600,
  "salesCount": 2,
  "inputItem": "grain",
  "inputPrice": 10,
  "outputItem": "beer",
  "outputPrice": 50,
  "campaignDay": 2.5,
  "warState": "none",
  "owner": "player_or_other",
  "prosperity": 4300,
  "discoveryOnly": false,
  "source": "operator_observation",
  "notes": "optional context"
}
```

Only `iteration` (>=1), `town`, `business`, and `source` are mandatory. Provide at least one economics field unless `discoveryOnly` is true. Unknown towns, unknown businesses, unknown sources/war states, invalid numbers, and rows with no economics and no discovery flag fail closed before writing. The ledger is append-only; reports are derived and may be rewritten.

## Current campaign use

The living report is `docs/evidence/economy/workshop-profitability-report.md`. Start with its static candidate list to decide which towns to inspect, record discovery rows for each town's actual workshops, then record three output cycles. Use the war fields whenever raids, sieges, occupation, or hostile villages interrupt supply; the report compares war vs non-war average profit once both exist.

## Proof ceiling

Static XML atlas generation and offline ledger/report validation. A recorded row is a claim from its declared source; it is not independent live automation proof. Do not present static candidate rankings as observed profit.
