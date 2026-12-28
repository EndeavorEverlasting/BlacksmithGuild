using System;
using System.Collections;
using System.Collections.Generic;
using System.Reflection;
using BlacksmithGuild.Smithing;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.Core;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Read-only reflection adapter for the Forge tab: crafting orders (quests from gang leaders,
    /// artisans and merchants), crafting templates, smelt yields and smithing stamina perks.
    /// It never invokes an unproven crafting mutation.
    /// </summary>
    internal static class SmithingForgeApi
    {
        public static List<SmithingForgeOption> EnumerateOrders(
            Hero referenceHero,
            BlacksmithingPolicy policy,
            out string detail)
        {
            var results = new List<SmithingForgeOption>();
            detail = null;

            if (Campaign.Current == null)
            {
                detail = "campaign unavailable";
                return results;
            }

            var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
            if (behavior == null)
            {
                detail = "CraftingCampaignBehavior not found";
                return results;
            }

            var orders = GetMember(behavior, "CraftingOrders") as IEnumerable;
            if (orders == null)
            {
                detail = "CraftingOrders not available";
                return results;
            }

            var index = 0;
            foreach (var order in orders)
            {
                index++;
                if (order == null)
                {
                    continue;
                }

                try
                {
                    var available = GetMember(order, "IsOrderAvailable");
                    if (available is bool availableBool && !availableBool)
                    {
                        continue;
                    }

                    var owner = GetMember(order, "OrderOwner") as Hero;
                    var ownerName = SafeHeroName(owner);
                    var occupationRaw = GetMember(order, "OrderOwnerOccupation") ?? GetMember(owner, "Occupation");
                    var occupation = occupationRaw == null ? "Unknown" : occupationRaw.ToString();

                    var template = GetMember(order, "RequestedCraftingTemplate") as CraftingTemplate;
                    var itemName = template != null ? SafeTemplateName(template) : null;
                    if (string.IsNullOrWhiteSpace(itemName))
                    {
                        var requestedItem = GetMember(order, "RequestedItem") as ItemObject;
                        itemName = requestedItem?.Name?.ToString();
                    }

                    if (string.IsNullOrWhiteSpace(itemName))
                    {
                        itemName = GetMember(order, "RequestedItemName")?.ToString() ?? "UnknownWeapon";
                    }

                    var difficulty = ReadInt(GetMember(order, "Difficulty"));
                    var reward = ReadInt(GetMember(order, "BaseGoldAmount"));
                    if (reward <= 0)
                    {
                        reward = ReadInt(GetMember(order, "RewardGold"));
                    }

                    var templateId = template?.StringId ?? itemName;
                    results.Add(new SmithingForgeOption
                    {
                        TemplateId = templateId,
                        ItemName = itemName,
                        Difficulty = difficulty,
                        RequiredSkill = Math.Max(0, difficulty - 25),
                        StaminaCost = policy.ForgeStaminaCost,
                        IsQuestOrder = true,
                        OrderId = $"{ownerName}:{templateId}:{index}",
                        ClientName = ownerName,
                        Occupation = occupation,
                        RewardGold = Math.Max(0, reward),
                        ExecutionSupported = false
                    });
                }
                catch
                {
                }
            }

            detail = $"orders={results.Count}";
            return results;
        }

        public static List<SmithingForgeOption> EnumerateRecipes(
            Hero referenceHero,
            BlacksmithingPolicy policy,
            int maxTemplates,
            out string detail)
        {
            var results = new List<SmithingForgeOption>();
            detail = null;

            if (referenceHero == null)
            {
                detail = "reference hero unavailable";
                return results;
            }

            try
            {
                var allProperty = typeof(CraftingTemplate).GetProperty(
                    "All",
                    BindingFlags.Public | BindingFlags.Static);
                var all = allProperty?.GetValue(null) as IEnumerable;
                if (all == null)
                {
                    detail = "CraftingTemplate.All not available";
                    return results;
                }

                foreach (var entry in all)
                {
                    if (results.Count >= maxTemplates)
                    {
                        break;
                    }

                    var template = entry as CraftingTemplate;
                    if (template == null)
                    {
                        continue;
                    }

                    var itemName = SafeTemplateName(template);
                    if (string.IsNullOrWhiteSpace(itemName))
                    {
                        continue;
                    }

                    var difficulty = 0;
                    try
                    {
                        if (ForgeRecipeEconomics.TryEvaluateSkillGate(template, referenceHero, out var gateDifficulty, out _))
                        {
                            difficulty = gateDifficulty;
                        }
                    }
                    catch
                    {
                    }

                    var option = new SmithingForgeOption
                    {
                        TemplateId = template.StringId ?? itemName,
                        ItemName = itemName,
                        Difficulty = difficulty,
                        RequiredSkill = Math.Max(0, difficulty - 25),
                        StaminaCost = policy.ForgeStaminaCost,
                        IsQuestOrder = false,
                        ExecutionSupported = false
                    };

                    try
                    {
                        var estimate = ForgeRecipeEconomics.Estimate(template, referenceHero);
                        if (estimate?.MaterialNeeds != null)
                        {
                            foreach (var need in estimate.MaterialNeeds)
                            {
                                if (need == null || string.IsNullOrWhiteSpace(need.ItemName) || need.Quantity <= 0)
                                {
                                    continue;
                                }

                                option.Materials[need.ItemName] =
                                    (option.Materials.ContainsKey(need.ItemName) ? option.Materials[need.ItemName] : 0)
                                    + need.Quantity;
                            }
                        }
                    }
                    catch
                    {
                    }

                    results.Add(option);
                }

                detail = $"recipes={results.Count}";
                return results;
            }
            catch (Exception ex)
            {
                detail = ex.InnerException?.Message ?? ex.Message;
                return results;
            }
        }

        public static bool TryReadSmeltYields(Hero hero, ItemObject item, out Dictionary<string, int> yields)
        {
            yields = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            if (hero == null || item == null || Campaign.Current?.Models == null)
            {
                return false;
            }

            try
            {
                var smithingModel = Campaign.Current.Models.SmithingModel;
                if (smithingModel == null)
                {
                    return false;
                }

                foreach (var method in smithingModel.GetType().GetMethods(
                             BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic))
                {
                    var name = method.Name ?? string.Empty;
                    if (name.IndexOf("Smelt", StringComparison.OrdinalIgnoreCase) < 0
                        || name.IndexOf("Is", StringComparison.OrdinalIgnoreCase) >= 0
                        || name.IndexOf("Can", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        continue;
                    }

                    var parameters = method.GetParameters();
                    if (parameters.Length == 0 || parameters.Length > 3)
                    {
                        continue;
                    }

                    var args = BuildSmeltArgs(parameters, hero, item);
                    if (args == null)
                    {
                        continue;
                    }

                    try
                    {
                        var result = method.Invoke(smithingModel, args);
                        if (ReadYieldResult(result, yields) && yields.Count > 0)
                        {
                            return true;
                        }
                    }
                    catch
                    {
                    }
                }
            }
            catch
            {
            }

            return false;
        }

        public static bool HasFastRefreshPerk(Hero hero, List<string> perkNames)
        {
            if (hero == null)
            {
                return false;
            }

            var fast = false;
            try
            {
                foreach (var perk in PerkObject.All)
                {
                    if (perk == null || perk.IsTrash || !hero.GetPerkValue(perk))
                    {
                        continue;
                    }

                    var name = perk.Name?.ToString() ?? perk.StringId ?? string.Empty;
                    if (!string.IsNullOrEmpty(name))
                    {
                        perkNames.Add(name);
                    }

                    if (name.IndexOf("Stamina", StringComparison.OrdinalIgnoreCase) >= 0
                        || name.IndexOf("Refresh", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        fast = true;
                    }
                }
            }
            catch
            {
            }

            return fast;
        }

        private static object[] BuildSmeltArgs(ParameterInfo[] parameters, Hero hero, ItemObject item)
        {
            var args = new object[parameters.Length];
            var equipment = new EquipmentElement(item);
            for (var i = 0; i < parameters.Length; i++)
            {
                var type = parameters[i].ParameterType;
                if (type == typeof(Hero))
                {
                    args[i] = hero;
                }
                else if (type == typeof(ItemObject))
                {
                    args[i] = item;
                }
                else if (type == typeof(EquipmentElement))
                {
                    args[i] = equipment;
                }
                else
                {
                    return null;
                }
            }

            return args;
        }

        private static bool ReadYieldResult(object result, Dictionary<string, int> yields)
        {
            if (result == null || result is string)
            {
                return false;
            }

            if (result is IDictionary dictionary)
            {
                foreach (DictionaryEntry pair in dictionary)
                {
                    AddYield(yields, pair.Key, ReadInt(pair.Value));
                }

                return yields.Count > 0;
            }

            if (result is IEnumerable entries)
            {
                foreach (var entry in entries)
                {
                    if (entry == null)
                    {
                        continue;
                    }

                    var itemObject = GetMember(entry, "Item") ?? GetMember(entry, "ItemObject") ?? GetMember(entry, "Key");
                    var amount = ReadInt(GetMember(entry, "Amount") ?? GetMember(entry, "Count") ?? GetMember(entry, "Value"));
                    AddYield(yields, itemObject, amount);
                }
            }

            return yields.Count > 0;
        }

        private static void AddYield(Dictionary<string, int> yields, object itemObject, int amount)
        {
            if (amount <= 0)
            {
                return;
            }

            string name = null;
            var item = itemObject as ItemObject;
            if (item != null)
            {
                name = item.Name?.ToString() ?? item.StringId;
            }
            else if (itemObject != null)
            {
                name = itemObject.ToString();
            }

            if (string.IsNullOrWhiteSpace(name))
            {
                return;
            }

            yields[name] = (yields.ContainsKey(name) ? yields[name] : 0) + amount;
        }

        private static string SafeHeroName(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? "Unknown" : name;
            }
            catch
            {
                return "Unknown";
            }
        }

        private static string SafeTemplateName(CraftingTemplate template)
        {
            try
            {
                var name = template.GetName()?.ToString();
                if (!string.IsNullOrWhiteSpace(name))
                {
                    return name;
                }
            }
            catch
            {
            }

            return template.StringId;
        }

        private static object GetMember(object target, string name)
        {
            if (target == null || string.IsNullOrEmpty(name))
            {
                return null;
            }

            try
            {
                var type = target.GetType();
                var property = type.GetProperty(name, BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                if (property != null && property.GetIndexParameters().Length == 0)
                {
                    return property.GetValue(target);
                }

                var field = type.GetField(name, BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                return field?.GetValue(target);
            }
            catch
            {
                return null;
            }
        }

        private static int ReadInt(object value)
        {
            if (value == null)
            {
                return 0;
            }

            try
            {
                return Convert.ToInt32(value);
            }
            catch
            {
                try
                {
                    return (int)Math.Round(Convert.ToDouble(value));
                }
                catch
                {
                    return 0;
                }
            }
        }
    }
}
