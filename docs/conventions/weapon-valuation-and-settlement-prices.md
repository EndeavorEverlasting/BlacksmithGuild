# Weapon valuation and settlement sale prices

This page records how Bannerlord turns weapon stats into the default value shown in the inventory, and how a settlement turns that value into the gold it pays. The formulas below are checked against the decompiled 1.4.6 game code (`DefaultItemValueModel.cs`, `DefaultTradeItemPriceFactorModel.cs`, `TownMarketData.cs`, `Town.cs`). The mod reads the live game values through `WeaponValuationService`, so a game update that changes the model is reflected automatically.

## 1. Default value (Worth)

The inventory default value is `ItemObject.Value`. The game calculates it with `DefaultItemValueModel.CalculateValue`:

```
value = (int)(100 * 2.75^clamp(tierf, -1, 7.5) * (1 + 0.2 * (appearance - 1))
              + 100 * max(0, appearance - 1))
```

`Worth` in a weapon title is this default value. It is not the gold a town will pay.

For a crafted weapon, `tierf = 0.6 * meleeTier + 0.4 * craftedTier`.

**Melee tier score.** For each usable attack mode:

- `thrustScore = thrustDamage * typeFactor(thrustDamageType) * (thrustSpeed * 0.01)^1.5`
- `swingScore = swingDamage * typeFactor(swingDamageType) * (swingSpeed * 0.01)^1.5`
- `attackScore = max(thrustScore, swingScore * 1.1)`
- Two-handed / not usable with one hand: `attackScore *= 0.8`
- Throwing knife or throwing axe: `attackScore *= 1.2`; javelin: `attackScore *= 0.6`
- `lengthFactor = weaponLength * 0.01`
- `tier = 0.06 * (attackScore * (1 + lengthFactor)) - 3.5`, clamped to -1.5..7.5
- Damage type factor: blunt `1.45`, pierce `1.15`, cut/swing `1.0`.

Damage matters linearly, while speed matters as speed^1.5. Reach adds a smaller multiplier. If a weapon has two usable attack modes, the lower mode adds a small combined bonus.

**Crafted tier.** `craftedTier` blends the average piece tier and the metal grade of all valid pieces:

```
craftedTier = 0.4 * (1.25 * averagePieceTier)
            + 0.6 * (weightedMetalGrade * 1.3 / (metalUnits + 0.6) - 1.3)
```

Metal grade is Iron1=1 through Iron6=6; wood is not counted in the metal average. A high-damage weapon therefore raises `tierf`, and each `+1` in `tierf` multiplies default value by `2.75`.

## 2. Settlement sell price

A town does not pay `Value`. `Town.GetItemPrice(item, party, isSelling: true)` calls `DefaultTradeItemPriceFactorModel.GetPrice`:

```
sellPrice = max(1, floor(Value * BasePriceFactor / (1 + TradePenalty)))
buyPrice  = max(1, ceiling(Value * BasePriceFactor * (1 + TradePenalty)))
```

For a non-trade item such as a weapon, the **base price factor** is:

```
BasePriceFactor = clamp(
    (Demand / (0.1 * Supply + 0.04 * (InStoreValue + Value) + 2))^0.6,
    0.8,
    1.3)
```

`Demand`, `Supply` and `InStoreValue` are the town's category data for the weapon category. When the player sells, the game adds the transferred weapon's `Value` to `InStoreValue` before applying the `0.04` term; the buy side does not add it. This is why the same weapon gets different offers in different towns: the factor moves between 0.8 and 1.3 with local stock and demand.

The **trade penalty** starts at `0.06`. For selling a non-trade, non-animal, non-horse item (for example a weapon) the game adds:

```
1.5 + max(0, tierf - 1) * 0.25
```

So a higher-tier weapon carries a larger sell penalty. Other modifiers then apply:

- War between the party faction and the merchant faction: `+0.5`.
- Village merchant: `+1.0` for selling (`+0.1` for buying); caravan merchant: `+1.0` for selling.
- Player party trade factor: `1 / (1 + TradePenaltyReduction from Trade skill/perks)`.
- Perks: Artisan Smith reduces the crafted-weapon penalty; Rumour Network helps in same-faction towns; Appraiser helps non-trade sales; Arms Dealer helps weapon sales; Aserai Trader cultural feat gives `-0.10`; other Trade/Roguery perks modify the final penalty.

The tree of effects means the final ratio `sellPrice / Value` is usually well below 1. For example, a high-tier weapon with `Worth 93709` can show a town offer near `49525` (about 53%), while another weapon with `Worth 44828` can show about `20284` (45%) because its `tierf` and the town factor differ.

## 3. What the mod does now

- `WeaponValuationService` reads the native base value (`item.Value`) and the native settlement quote (`Town.GetItemPrice(..., isSelling: true)`). Outside a town it uses the game's own price model with zero town stock/supply/demand as a baseline quote; that quote still includes the party Trade skill and weapon sell penalty.
- `ForgeRecipeEconomics` builds a real preview item with `Crafting.GenerateItem` and ranks recipes by native base value and native sell quote. The old material-cost + damage-sum heuristic is only a fallback when the game preview cannot be built.
- `ForgeAdvisor` computes net profit from the estimated settlement sell price, not the base value.
- Named ladder weapons target native base value (the stable design point). The title now shows both: `Guild Edge 50K | Worth 44828 | Sells 20284 at Marunath | Provenance: Mod`. The report also stores `lastCraftedValue`, `lastCraftedSellPrice`, `lastCraftedSettlement` and per-item sell quotes.
- `TownTradeService` gates ladder sales on the real town quote (`sellPrice <= Town.Gold`), not on the nominal base target. A nominal 50K weapon can sell in a town with 25K gold when the native quote is 20K.
- The `Rule` string in `WeaponValuationService` is the source anchor for `tbg/Test-TbgBlacksmithingStamina.ps1` and the lifecycle contract.

## 4. Compare one weapon across towns

Use the read-only native console command `tbg.weapon_sell [item]` or the wrapper `Smithing.cmd weapon-sell [item]`. With no item argument it selects the highest-Worth crafted weapon in the main party inventory. The argument matches an item title, item id or Worth value (for example `tbg.weapon_sell 100K`).

For every town the command records:

- native Worth (`ItemObject.Value`) and `tierf`;
- the native settlement sale quote (`Town.GetItemPrice(item, party, isSelling: true)`);
- the quote-to-Worth ratio;
- town gold and whether the town can pay the quote;
- distance from the main party and hostile state;
- current-town marker when the party is in that town.

It writes `BlacksmithGuild_WeaponSellComparison.json` in the game root, with the weapon block, `bestAffordableTown`, `bestQuoteTown` and the full ranked `towns` list. The console output shows the top 15 towns. The command changes no game state and sends no game input.
