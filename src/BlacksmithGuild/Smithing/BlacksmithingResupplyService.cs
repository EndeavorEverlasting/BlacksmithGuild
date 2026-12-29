using System;
using System.Collections.Generic;
using System.Linq;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.Forge;
using BlacksmithGuild.MapTrade;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;

namespace BlacksmithGuild.Smithing
{
    /// <summary>
    /// Buys weapons in a town so the blacksmithing loop can keep smelting when the party
    /// runs out of smeltable loot weapons. The most expensive affordable weapons are bought
    /// first because higher-value weapons unlock the most parts and give the most materials.
    /// </summary>
    public static class BlacksmithingResupplyService
    {
        public sealed class SmithingResupplyOffer
        {
            public string ItemId { get; set; }
            public string ItemName { get; set; }
            public int Tier { get; set; }
            public int Value { get; set; }
            public int Price { get; set; }
            public int Stock { get; set; }
            public ItemObject Item { get; set; }
        }

        public static List<SmithingResupplyOffer> EnumerateOffers(Settlement settlement, BlacksmithingPolicy policy)
        {
            var offers = new List<SmithingResupplyOffer>();
            var roster = settlement?.ItemRoster;
            var party = MobileParty.MainParty;
            if (roster == null || party == null || settlement.Town == null)
            {
                return offers;
            }

            policy = policy ?? new BlacksmithingPolicy();
            for (var i = 0; i < roster.Count; i++)
            {
                try
                {
                    var element = roster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item == null || element.Amount <= 0)
                    {
                        continue;
                    }

                    if (!SmithingLootWeaponScanner.IsWeaponItem(item))
                    {
                        continue;
                    }

                    // Never buy an item the smithing model refuses to smelt (for example shields).
                    if (Hero.MainHero == null || !SmithingSmeltApi.CanInvokeSmeltWeapon(Hero.MainHero, item, out _))
                    {
                        continue;
                    }

                    var tier = ReadTier(item);
                    if (tier > DevToolsConfig.SmithingSmeltMaxWeaponTier)
                    {
                        continue;
                    }

                    var price = ReadBuyPrice(settlement, item, party);
                    if (price <= 0)
                    {
                        continue;
                    }

                    offers.Add(new SmithingResupplyOffer
                    {
                        ItemId = item.StringId,
                        ItemName = item.Name?.ToString() ?? item.StringId,
                        Tier = tier,
                        Value = ReadValue(item),
                        Price = price,
                        Stock = element.Amount,
                        Item = item
                    });
                }
                catch
                {
                }
            }

            return offers
                .OrderByDescending(offer => offer.Price)
                .ThenByDescending(offer => offer.Tier)
                .ThenByDescending(offer => offer.Value)
                .ThenBy(offer => offer.ItemName, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        public static bool TryHasAffordableWeapon(Settlement settlement, BlacksmithingPolicy policy, out int affordableCount)
        {
            affordableCount = 0;
            var offers = EnumerateOffers(settlement, policy);
            var spendable = GetSpendableGold(policy);
            var count = 0;
            foreach (var offer in offers)
            {
                if (offer.Price <= spendable && offer.Stock > 0)
                {
                    count += Math.Min(offer.Stock, Math.Max(1, policy.ResupplyMaxWeaponsPerTown - count));
                }

                if (count >= Math.Max(1, policy.ResupplyMaxWeaponsPerTown))
                {
                    break;
                }
            }

            affordableCount = count;
            return count > 0;
        }

        public static bool TryBuyBestWeapons(
            Settlement settlement,
            BlacksmithingPolicy policy,
            int maxWeapons,
            out List<SmithingResupplyOffer> bought,
            out string detail)
        {
            bought = new List<SmithingResupplyOffer>();
            detail = null;
            policy = policy ?? new BlacksmithingPolicy();
            if (settlement == null || settlement.Town == null)
            {
                detail = "settlement unavailable";
                return false;
            }

            var party = MobileParty.MainParty;
            var hero = Hero.MainHero;
            if (party == null || hero == null)
            {
                detail = "main party or main hero unavailable";
                return false;
            }

            maxWeapons = Math.Max(1, maxWeapons);
            var offers = EnumerateOffers(settlement, policy);
            if (offers.Count == 0)
            {
                detail = "no weapons for sale in " + (settlement.Name?.ToString() ?? settlement.StringId);
                return false;
            }

            var spendable = GetSpendableGold(policy);
            string lastFailure = null;
            foreach (var offer in offers)
            {
                if (bought.Count >= maxWeapons)
                {
                    break;
                }

                if (offer.Price > spendable)
                {
                    continue;
                }

                var remainingStock = offer.Stock;
                while (remainingStock > 0 && bought.Count < maxWeapons && offer.Price <= spendable)
                {
                    if (!MapTradeTradeActionReflection.TryExecuteBuy(
                            settlement,
                            offer.Item,
                            1,
                            out var result,
                            out var buyDetail,
                            itemClassification: "SmithingResupply"))
                    {
                        lastFailure = buyDetail ?? "buy failed";
                        break;
                    }

                    var goldDelta = result != null ? Math.Abs(result.GoldDelta) : offer.Price;
                    spendable -= Math.Max(0, goldDelta);
                    remainingStock--;
                    offer.Stock = remainingStock;
                    bought.Add(offer);
                }
            }

            if (bought.Count == 0)
            {
                detail = lastFailure ?? ("no affordable weapon in " + (settlement.Name?.ToString() ?? settlement.StringId) + " (spendable gold " + spendable + ")");
                return false;
            }

            detail = "bought " + bought.Count + " weapon(s) in " + (settlement.Name?.ToString() ?? settlement.StringId) +
                " for " + string.Join(", ", bought.Select(offer => offer.ItemName + "@" + offer.Price));
            return true;
        }

        private static int GetSpendableGold(BlacksmithingPolicy policy)
        {
            var hero = Hero.MainHero;
            if (hero == null)
            {
                return 0;
            }

            return Math.Max(0, hero.Gold - Math.Max(0, policy.ResupplyGoldFloor));
        }

        private static int ReadBuyPrice(Settlement settlement, ItemObject item, MobileParty party)
        {
            try
            {
                var price = settlement.Town.GetItemPrice(item, party, isSelling: false);
                if (price > 0)
                {
                    return price;
                }
            }
            catch
            {
            }

            return ReadValue(item);
        }

        private static int ReadTier(ItemObject item)
        {
            try
            {
                return (int)item.Tier;
            }
            catch
            {
                return 99;
            }
        }

        private static int ReadValue(ItemObject item)
        {
            try
            {
                return item.Value;
            }
            catch
            {
                return 0;
            }
        }
    }
}
