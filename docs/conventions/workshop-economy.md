# Workshop economy tracking (rule TBG-WORKSHOP-ECONOMY-001)

Meaning: build a durable town/business economics atlas for this Calradian campaign, capture automatic mod-observed workshop profit deltas over time, record what each town's businesses actually produce and earn over repeated output cycles, and compare profitability, input proximity, flow efficiency, sale frequency, and warfare interruption over time.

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
  - `docs/evidence/economy/goods-price-ledger.jsonl`
  - `docs/evidence/economy/goods-price-trends.json`
  - `docs/evidence/economy/goods-price-report.md`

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
- All 12 workshop types and every production line from `spworkshops.xml`, including the hidden `artisans` (Artisans) type. The installed XML marks `artisans` as hidden, but the live game places an Artisans workshop in every town and the mod watch logs it. The atlas and ingest include it so those rows count in the report.
- Per-town local supply proxy: nearest matching village distance, nearby village count within 40 map units, weighted hearth (`sum(hearth / (1 + distance/20))`), and bound-village matches for each raw input.
- A static cycle-0 candidate table using `100 * (0.75 * normalized local input supply + 0.25 * normalized prosperity)`, with the bottleneck input (minimum) for multi-input workshops.

Important proof boundary: the XML atlas does not list which workshops currently exist in a live town, current campaign ownership, actual prices, or observed profit. It is a hypothesis/prior for where to inspect first, not a live result. XML culture, owner, and prosperity are scenario defaults, not current campaign state.

## Automatic mod delta watch (WorkshopProfitWatch)

The latest mod build runs `WorkshopProfitWatchService` (read-only, no game input, no save mutation). It writes two files in the game root:

- `BlacksmithGuild_WorkshopProfitLog.jsonl` — append-only observation log, one JSON row per observed workshop.
- `BlacksmithGuild_WorkshopProfitWatch.json` — latest snapshot, recent observations, summary, and warnings.

It also registers the read-only command `WorkshopProfitSnapshotNow` (force a snapshot of every town's workshops).

### Sampling policy

- **All towns**: when the map becomes ready, on each daily tick, and on a manual snapshot, every town's workshops are read directly from `Town.AllTowns` (`trigger=map_ready_all_towns`, `daily_all_towns`, `manual_all_towns`). No travel is needed to read the workshop list, owner, relation, or current income fields.
- **Town entry**: when the player party enters a town, every workshop in that town is also sampled (`trigger=town_visit`).
- **Owned workshops**: daily all-town sampling covers player-owned workshops as well.

### What is recorded and how profit/day is computed

Each row records game values from `Workshop`: `capital`, `initialCapital`, `profitMade` (game value `max(capital - initialCapital, 0)`), `expensePerDay`, `lastRunCampaignDay`, `owner`, `ownerClan`, `ownerRelation` (owner hero relation to the player), owned-by-player flag, town owner clan/kingdom, derived `warState`, `playerAtWar`, `warKingdomCount`, and town `prosperity`. `warState` is `active_war` when the town's kingdom is at war with any other kingdom, or when the player faction is at war with the town. It is `none` when neither is true, and `unknown` when the mod cannot evaluate it. The player-war case is also stored as `playerAtWar` (extra signal), and `warKingdomCount` counts the other kingdoms at war with the town's kingdom. This works when the player is an independent clan with no kingdom. The installed game API has no workshop level property; the report shows town prosperity as the available settlement-level indicator and does not invent a level.

For the same town + workshop type, the service compares the new sample with the previous sample (in memory or reloaded from the JSONL log):

- `elapsedDays = campaignDay - previousCampaignDay`
- `profitDelta = profitMade - previousProfitMade`
- `capitalDelta = capital - previousCapital` (signed; shows losses too)
- `profitPerDay = profitDelta / elapsedDays`
- `capitalPerDay = capitalDelta / elapsedDays`

The first observation of a workshop is a **baseline** row (`hasBaseline=false`) with no delta. A baseline is also taken when the owner changes, the workshop basis changes, or campaign time moves backwards (for example loading an older save). Baseline rows become discovery rows in the ledger; delta rows become numeric iterations. `WorkshopEconomy.cmd -Mode ingest` uses signed `capitalPerDay` as the row's `profitPerDay` because `profitMade` is clamped at zero and cannot show losses.

### Ingest rules

- Reads the watch log first, or the watch JSON if no log exists. Missing input fails with a clear error.
- Each row must carry schema `tbg.workshop-profit-observation/v1` and an `observationId`. An already-ingested `observationId` is skipped, so re-running ingest is safe.
- Delta rows must have `elapsedDays > 0` and at least one of `profitDelta` or `capitalDelta`; otherwise ingest fails closed.
- Rows for towns or workshop types unknown to the atlas are skipped and counted (never fabricated).
- Ledger rows are appended with `source=mod_export`, iteration numbers assigned per town + business, `ownedByPlayer`, `elapsedDays`, and the delta values in `notes`.

### Limits

- The game API used here exposes workshop capital and profit, not sold output quantities or sale counts. Mod rows measure profit over time only; output/sales still need manual observation or another data source.
- Profit per day is a measured interval rate between two samples, not a guaranteed future rate. A town at war or with cut supply can differ from the average.
- A workshop's first sample has no rate. Treat 1-2 delta observations as provisional and 3+ as confirmed.
- The game exposes no workshop level field. Owners, owner relation, capital, profit, expense, and town prosperity are tracked so the player can choose who to build relation with.

## Goods price trend (rule TBG-GOODS-PRICE-TREND-001)

`GoodsPriceWatchService` (read-only, no game input, no save mutation) samples the price and stock of every trade good in every town on the same cadence as the workshop watch: map ready, each daily tick, manual snapshot, `GoodsPriceSnapshotNow`, and the console commands; town entry samples that town as well. It writes two files in the game root:

- `BlacksmithGuild_GoodsPriceLog.jsonl` — append-only rows (schema `tbg.goods-price-observation/v1`): `campaignDay`, `town`, `settlementId`, `itemId`, `itemName`, `baseValue`, `buyPrice` (price the player pays), `sellPrice` (price the player gets), `stock` (town roster count), `prosperity`, `warState`, `playerAtWar`, `warKingdomCount`, and delta fields vs the previous sample of the same town + item (`elapsedDays`, `buyPriceDelta`, `sellPriceDelta`, `stockDelta`).
- `BlacksmithGuild_GoodsPriceWatch.json` — live trend view (schema `tbg.goods-price-watch/v1`): economy phase, item trend list, and semantics.

`WorkshopEconomy.cmd -Mode ingest` (or `scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1 -Mode ingest|report`) appends new rows to `docs/evidence/economy/goods-price-ledger.jsonl` and rebuilds `docs/evidence/economy/goods-price-trends.json` (schema `tbg.goods-price-trends/v1`, schema file `.tbg/workflows/goods-price-trends.schema.json`) and `docs/evidence/economy/goods-price-report.md`. The workshop report also links the current phase and top movers.

Trend data structure (`goods-price-trends.json`):

- `observationStatus`: ledger rows, delta rows, baseline rows, goods count, town count, first/latest campaign day, window days.
- `phase`: `tightening` (average price up more than 3% and total stock down more than 3% — the scarcity phase), `inflation` (price up), `glut` (price down, stock up), `deflation` (price down), `stable` (within 3%), or `insufficient_history`. Includes `priceChangePct`, `stockChangePct`, `windowDays`, `evaluatedItems`, and a summary sentence.
- `phaseSeries`: campaign-wide trajectory per campaign day (`avgBuyVsBasePct` = average buy price vs item base value, `totalStock`, `townsSampled`, `sampleCount`).
- `items`: one entry per trade good sorted by id, with `latestAvgBuyPrice`, `latestAvgSellPrice`, `latestTotalStock`, `townsStocked`/`townsObserved`, `priceChangePct` (mean per-town buy price change from first to latest sample over towns at least 0.5 days apart), `stockChangePct` (matched-town stock change), `priceVsBasePct`, `trend` (`rising`, `falling`, `stable`, `insufficient_history`), `stockTrend` (`shrinking`, `growing`, `stable`), `scarcity` (`scarce` below 50% stocked towns, `normal` below 85%, `abundant` otherwise), a per-day `series`, and latest per-town `towns` rows.
- The state is deterministic: the same ledger produces the same bytes; no wall-clock timestamp is included.

### Native Bannerlord console commands (no agent needed)

- `tbg.prices` — takes a fresh read-only sample, then prints the economy phase, rising goods, falling goods, and the scarcest goods.
- `tbg.prices <item>` — one good (name or id, e.g. `tbg.prices grain`): trend, average prices, change percentages, cheapest buy towns, and best sell towns.
- `tbg.economy` — takes a fresh read-only sample, then prints the phase, top price movers, scarce goods, and the top workshop purchase candidates ranked by measured net capital change per day.

Hidden inbox command `GoodsPriceSnapshotNow` takes the same read-only price snapshot for automation.

## Three-iteration protocol

1. **Discovery row** (automatic or manual): the mod records every town's workshops on map ready, each daily tick, and snapshot; manual rows can use `-DiscoveryOnly`; owner, owner relation, prosperity, and war state are included. This builds the "businesses in each town" list without pretending it is an output iteration.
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

## Stable machine-readable state (for other mechanisms)

Every `report`, `ingest`, or `rebuild` run also writes `docs/evidence/economy/workshop-economy-state.json`. Schema: `tbg.workshop-economy-state/v1`. Contract: `.tbg/workflows/workshop-economy.contract.json` (`stateStructure`). JSON Schema: `.tbg/workflows/workshop-economy-state.schema.json`.

Use this file or its schema when another lifecycle mechanism needs workshop profitability. Do not parse the Markdown report for data.

- **Deterministic**: the state is derived only from the atlas and ledger. It has no wall-clock timestamp. The same ledger produces the same bytes. `volatileFields` is empty.
- **`businesses`**: one entry per town + workshop type, sorted by `id` (`<Town>|<workshopTypeId>`). Each entry has `netPerDayWeighted` (total measured capital change divided by elapsed campaign days), `totalCapitalDelta`, `daysObserved`, `avgSampleProfitPerDay`, `latestSampleProfitPerDay`, capital, cumulative profit, `expensePerDay`, owner, owner relation, prosperity, war state, and `confidence` (`none`, `provisional`, or `confirmed`).
- **`towns`**: one entry per town, sorted by name. Each entry sums purchase candidates and owned businesses and names `bestPurchaseCandidateId`.
- **`warfare`**: ledger war-state counts, `warAffectedBusinessIds` for any non-`none`, non-`unknown` war state, and `playerWarAffectedBusinessIds` for businesses where the player is at war with the town.
- **`semantics`**: stable field meanings. `netPerDayWeighted` is the profit-over-time metric. Expenses accrue daily and income arrives in lump sums, so compare `totalCapitalDelta` across a full campaign month before calling a business profitable.

## Commands

```powershell
# Build/refresh static atlas only
WorkshopEconomy.cmd -Mode atlas

# Default report (writes the living report)
WorkshopEconomy.cmd

# Import new mod watch rows into the ledger and refresh the report
WorkshopEconomy.cmd -Mode ingest

# Ingest from explicit watch files instead of the game root
WorkshopEconomy.cmd -Mode ingest -WatchLogPath C:\path\BlacksmithGuild_WorkshopProfitLog.jsonl -WatchJsonPath C:\path\BlacksmithGuild_WorkshopProfitWatch.json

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

## Live certification

`scripts/verify-workshop-economy-live.ps1` is a read-only live cert check. It sends no game input and changes no game or save data. It compares the live game artifacts in the game root with the repo ledger, state, and report, prints PASS/WARN/FAIL for each check, writes `docs/evidence/economy/workshop-economy-live-cert.json` (schema `tbg.workshop-economy-live-cert/v1`), and exits 1 on any FAIL. Use `-NoWrite` to skip the evidence file, `-GameRoot` or `-OutputPath` to override paths.

Checks:

- `installed-dll-matches-repo-build`: installed Client DLL SHA256 equals the repo Release build DLL.
- `pending-reload-marker`: `BlacksmithGuild_PendingReload.json` has `installStatus=installed` and matching `dllBytes`.
- `loaded-dll-identity`: `RuntimeLifecycle.moduleLoadedAtUtc` is at or after the installed DLL write time; if `CrashContext.dllUtc` is present it must match the installed DLL.
- `live-session`: `RuntimeLifecycle.lastKnownGameLifecycle` is `campaign_loaded` and the heartbeat is fresh (15 minutes or less).
- `snapshot-command-ack`: latest command ACK is a successful `WorkshopProfitSnapshotNow` from this session (WARN if the ACK is from an earlier session and only automatic samples exist).
- `watch-rows-this-session` and `delta-rows-this-session`: watch log rows at or after `moduleLoadedAtUtc`, and delta rows with `hasBaseline=true` and `elapsedDays>0`.
- `war-state-recorded`: session rows carry evaluated `warState` (`active_war` or `none`) with `warKingdomCount`.
- `basis-reset-churn`: count of `workshop_basis_changed` rows in this session (WARN when above zero).
- `same-type-workshops-separate`: in town + type groups with two or more owners, no `workshop_basis_changed` rows (separate baselines hold).
- `ledger-has-session-rows`: every watch row from this session is in the ledger by `observationId`.
- `state-consistent`: state `observationStatus.ledgerRows` equals the ledger row count, the state is newer than the ledger, and businesses carry known war states.
- `report-refreshed`: the report is newer than the ledger and has warfare comparison rows.
- `price-watch-rows-this-session`: goods price watch rows exist at or after `moduleLoadedAtUtc`, with delta rows.
- `price-war-state-recorded`: session price rows carry evaluated `warState` (`active_war` or `none`) with `warKingdomCount`.
- `price-ledger-has-session-rows`: every session price row is in the price ledger by `observationId`.
- `price-state-consistent`: trend state `observationStatus.ledgerRows` equals the price ledger row count, the state is newer than the price ledger, and the phase label is valid with at least one good.
- `price-report-refreshed`: the price report has phase and item trend sections, the workshop report links the goods price trend, and both are newer than the price ledger.

```powershell
.\scripts\verify-workshop-economy-live.ps1
```

A PASS covers the artifacts observed on this machine at run time. It is not independent live host proof and not a profit guarantee.

## Proof ceiling

Static XML atlas generation and offline ledger/report validation. A recorded row is a claim from its declared source; mod-export rows are raw game value deltas from the stated build and are not independent live automation proof. Do not present static candidate rankings as observed profit. The report never claims sold output quantities or sale counts from mod deltas.
