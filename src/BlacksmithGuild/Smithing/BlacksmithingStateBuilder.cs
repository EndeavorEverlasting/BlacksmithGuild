using System;
using System.Collections.Generic;
using System.Linq;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.Forge;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;

namespace BlacksmithGuild.Smithing
{
    /// <summary>Reads the live campaign into a game-free <see cref="BlacksmithingState"/> snapshot.</summary>
    internal static class BlacksmithingStateBuilder
    {
        public static BlacksmithingState Build(BlacksmithingConfig config, out string detail)
        {
            detail = null;
            config = config ?? new BlacksmithingConfig();
            var state = new BlacksmithingState
            {
                Policy = config.Policy,
                Inventory = ReadCurrencies()
            };

            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                detail = "campaign is not ready; load a save first";
                return state;
            }

            if (!GameSessionState.IsCampaignMapReady)
            {
                detail = GameSessionState.GetCampaignMapBlockDetail();
                return state;
            }

            var heroes = CompanionSmithingQueueService.GetPartyHeroesForCrafting();
            foreach (var hero in heroes)
            {
                if (hero == null)
                {
                    continue;
                }

                var entry = new SmithingHeroState
                {
                    Name = SafeName(hero),
                    IsMainHero = hero == Hero.MainHero,
                    CraftingSkill = SafeSkill(hero)
                };

                if (SmithingStaminaReader.TryPeekStamina(hero, out var stamina, out var maxStamina, out _)
                    || SmithingStaminaReader.TryReadStamina(hero, out stamina, out maxStamina))
                {
                    entry.Stamina = stamina;
                    entry.MaxStamina = maxStamina;
                    entry.StaminaKnown = true;
                }

                entry.DoubleRefresh = SmithingForgeApi.HasFastRefreshPerk(hero, entry.Perks);
                state.Heroes.Add(entry);
            }

            BuildTargets(config, state);

            var formulaKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var hero in heroes)
            {
                var formulas = SmithingRefineApi.EnumerateFormulas(hero, out _);
                foreach (var formula in formulas)
                {
                    var key = $"{formula.Input1}|{formula.Input2}|{formula.Output}";
                    if (formulaKeys.Add(key))
                    {
                        state.RefineFormulas.Add(formula);
                    }
                }
            }

            foreach (var candidate in SmithingLootWeaponScanner.EnumerateCandidates())
            {
                var option = new SmithingSmeltOption
                {
                    WeaponItemId = candidate.ItemId,
                    WeaponName = candidate.ItemName,
                    Tier = candidate.Tier,
                    Value = candidate.Value,
                    Amount = candidate.Amount,
                    StaminaCost = state.Policy.SmeltStaminaCost
                };

                var item = Game.Current?.ObjectManager?.GetObject<ItemObject>(candidate.ItemId);
                if (item != null && SmithingForgeApi.TryReadSmeltYields(Hero.MainHero, item, out var yields))
                {
                    option.Yields = yields;
                }

                state.SmeltOptions.Add(option);
            }

            var recipes = SmithingForgeApi.EnumerateRecipes(Hero.MainHero, state.Policy, 80, out var recipeDetail);
            state.ForgeOptions.AddRange(recipes);

            var orders = SmithingForgeApi.EnumerateOrders(Hero.MainHero, state.Policy, out var orderDetail);
            foreach (var order in orders)
            {
                if (order.Materials.Count == 0)
                {
                    var recipe = recipes.FirstOrDefault(recipeOption =>
                        string.Equals(recipeOption.TemplateId, order.TemplateId, StringComparison.OrdinalIgnoreCase)
                        || string.Equals(recipeOption.ItemName, order.ItemName, StringComparison.OrdinalIgnoreCase));
                    if (recipe != null)
                    {
                        foreach (var material in recipe.Materials)
                        {
                            order.Materials[material.Key] = material.Value;
                        }
                    }
                }

                state.ForgeOptions.Add(order);
            }

            detail = $"heroes={state.Heroes.Count} formulas={state.RefineFormulas.Count} " +
                $"smeltables={state.SmeltOptions.Count} recipes={state.ForgeOptions.Count - orders.Count} " +
                $"orders={orders.Count} ({orderDetail ?? "orders=0"}; {recipeDetail ?? "recipes=0"})";
            return state;
        }

        public static Dictionary<string, int> ReadCurrencies()
        {
            var inventory = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var party = MobileParty.MainParty;
            if (party?.ItemRoster != null)
            {
                for (var i = 0; i < party.ItemRoster.Count; i++)
                {
                    var element = party.ItemRoster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item == null || element.Amount <= 0)
                    {
                        continue;
                    }

                    var name = item.Name?.ToString() ?? item.StringId;
                    if (!IsSmithingCurrency(name, item.StringId))
                    {
                        continue;
                    }

                    inventory[name] = (inventory.ContainsKey(name) ? inventory[name] : 0) + element.Amount;
                }
            }

            inventory["Charcoal"] = SmithingPartyInventory.CountCharcoal();
            inventory["Hardwood"] = SmithingPartyInventory.CountHardwood();
            inventory["SmeltOutputs"] = SmithingPartyInventory.CountSmeltOutputs();
            if (Hero.MainHero != null)
            {
                inventory["Gold"] = Hero.MainHero.Gold;
            }

            return inventory;
        }

        private static bool IsSmithingCurrency(string name, string stringId)
        {
            if (string.IsNullOrEmpty(name) && string.IsNullOrEmpty(stringId))
            {
                return false;
            }

            var combined = $"{stringId} {name}".ToLowerInvariant();
            return combined.Contains("iron")
                || combined.Contains("steel")
                || combined.Contains("charcoal")
                || combined.Contains("wood")
                || combined.Contains("ore");
        }

        private static void BuildTargets(BlacksmithingConfig config, BlacksmithingState state)
        {
            var priority = 10;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var pair in config.TargetedCurrencies)
            {
                if (string.IsNullOrWhiteSpace(pair.Key))
                {
                    continue;
                }

                var floor = config.CurrencyFloors.ContainsKey(pair.Key) ? config.CurrencyFloors[pair.Key] : 0;
                state.CurrencyTargets.Add(new SmithingCurrencyTarget
                {
                    Name = pair.Key,
                    Match = pair.Key,
                    TargetAmount = pair.Value,
                    KeepFloor = floor,
                    Priority = priority
                });
                seen.Add(pair.Key);
                priority += 10;
            }

            foreach (var pair in config.CurrencyFloors)
            {
                if (string.IsNullOrWhiteSpace(pair.Key) || !seen.Add(pair.Key))
                {
                    continue;
                }

                state.CurrencyTargets.Add(new SmithingCurrencyTarget
                {
                    Name = pair.Key,
                    Match = pair.Key,
                    TargetAmount = 0,
                    KeepFloor = pair.Value,
                    Priority = priority
                });
                priority += 10;
            }

            if (state.CurrencyTargets.Count == 0)
            {
                state.CurrencyTargets.Add(new SmithingCurrencyTarget
                {
                    Name = "Charcoal",
                    Match = "charcoal",
                    TargetAmount = Math.Max(10, state.Policy.CharcoalFloor),
                    KeepFloor = state.Policy.CharcoalFloor,
                    Priority = 10
                });
            }
            else if (!state.CurrencyTargets.Any(t => string.Equals(t.Name, "Charcoal", StringComparison.OrdinalIgnoreCase)
                || string.Equals(t.Match, "charcoal", StringComparison.OrdinalIgnoreCase)))
            {
                state.CurrencyTargets.Add(new SmithingCurrencyTarget
                {
                    Name = "Charcoal",
                    Match = "charcoal",
                    TargetAmount = 0,
                    KeepFloor = state.Policy.CharcoalFloor,
                    Priority = priority
                });
                priority += 10;
            }

            if (!state.CurrencyTargets.Any(t => string.Equals(t.Name, "Hardwood", StringComparison.OrdinalIgnoreCase)
                || string.Equals(t.Match, "hardwood", StringComparison.OrdinalIgnoreCase)
                || string.Equals(t.Match, "wood", StringComparison.OrdinalIgnoreCase)))
            {
                state.CurrencyTargets.Add(new SmithingCurrencyTarget
                {
                    Name = "Hardwood",
                    Match = "hardwood",
                    TargetAmount = 0,
                    KeepFloor = state.Policy.HardwoodFloor,
                    Priority = priority
                });
            }

            foreach (var item in config.TargetedItems)
            {
                if (string.IsNullOrWhiteSpace(item))
                {
                    continue;
                }

                state.ItemTargets.Add(new SmithingItemTarget
                {
                    Name = item,
                    Match = item,
                    Quantity = 1,
                    Priority = 10
                });
            }
        }

        private static int SafeSkill(Hero hero)
        {
            try
            {
                return hero.GetSkillValue(DefaultSkills.Crafting);
            }
            catch
            {
                return 0;
            }
        }

        private static string SafeName(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? "(unnamed)" : name;
            }
            catch
            {
                return "(unnamed)";
            }
        }
    }
}
