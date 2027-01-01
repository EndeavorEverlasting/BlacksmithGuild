using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.MapTrade;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Read-only comparison of one crafted weapon across every town: native Worth
    /// (ItemObject.Value), native settlement sale quote (Town.GetItemPrice isSelling=true),
    /// quote-to-Worth ratio, town gold, affordability, distance and war state. It writes
    /// BlacksmithGuild_WeaponSellComparison.json in the game root and returns a short
    /// console report. It sends no game input and changes no game state.
    /// </summary>
    public static class WeaponSellComparisonService
    {
        public const string ConsoleCommand = "tbg.weapon_sell";
        public const string ReportFileName = "BlacksmithGuild_WeaponSellComparison.json";
        public const string Schema = "tbg.weapon-sell-comparison/v1";

        private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
        private static readonly object Sync = new object();
        private static readonly string ReportPath = Path.Combine(BasePath.Name, ReportFileName);

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("weapon_sell", "tbg")]
        public static string WeaponSellNativeConsoleCommand(List<string> arguments)
        {
            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                return "[TBG] Weapon sell comparison: campaign not ready.";
            }

            try
            {
                return Compare(arguments);
            }
            catch (Exception ex)
            {
                return "[TBG] Weapon sell comparison failed: " + ex.Message;
            }
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = null;
                return false;
            }

            detail = WeaponSellNativeConsoleCommand(arguments);
            return true;
        }

        private static string Compare(List<string> arguments)
        {
            var query = JoinArguments(arguments);
            var inventory = EnumerateInventoryWeapons();
            List<InventoryWeapon> matches;
            if (string.IsNullOrWhiteSpace(query))
            {
                matches = inventory
                    .Where(entry => entry.IsCrafted)
                    .OrderByDescending(entry => entry.Value)
                    .ThenByDescending(entry => entry.Owned)
                    .ToList();
                if (matches.Count == 0)
                {
                    return "[TBG] Weapon sell comparison: no crafted weapon found in main party inventory.";
                }
            }
            else
            {
                matches = inventory
                    .Where(entry => Matches(entry, query))
                    .OrderByDescending(entry => entry.IsCrafted)
                    .ThenByDescending(entry => entry.Value)
                    .ToList();
                if (matches.Count == 0)
                {
                    return "[TBG] Weapon sell comparison: no weapon matched '" + query + "'.";
                }
            }

            var selected = matches[0];
            var item = selected.Item;
            var party = MobileParty.MainParty;
            var worth = WeaponValuationService.ReadNativeValue(item);
            var tierf = WeaponValuationService.ReadTierf(item);
            var currentTown = WeaponValuationService.CurrentTown();
            var currentTownName = WeaponValuationService.SafeSettlementName(currentTown);

            var rows = new List<TownQuoteRow>();
            foreach (var town in Town.AllTowns)
            {
                if (town == null)
                {
                    continue;
                }

                var settlement = town.Settlement;
                if (settlement == null || !settlement.IsTown)
                {
                    continue;
                }

                var sellPrice = WeaponValuationService.ReadSettlementSellPrice(settlement, item, party);
                if (sellPrice <= 0)
                {
                    continue;
                }

                var townGold = ReadTownGold(settlement);
                var hostile = HostileSettlementGuard.IsHostileToPlayer(settlement);
                var distance = SafeDistance(party, settlement);
                rows.Add(new TownQuoteRow
                {
                    TownName = WeaponValuationService.SafeSettlementName(settlement) ?? settlement.StringId ?? "unknown",
                    SettlementId = settlement.StringId,
                    SellPrice = sellPrice,
                    Ratio = worth > 0 ? sellPrice / (float)worth : 0f,
                    TownGold = townGold,
                    CanAfford = sellPrice <= townGold,
                    Hostile = hostile,
                    IsCurrent = ReferenceEquals(settlement, currentTown),
                    Distance = distance
                });
            }

            var ranked = rows
                .OrderByDescending(row => !row.Hostile)
                .ThenByDescending(row => row.CanAfford)
                .ThenByDescending(row => row.SellPrice)
                .ThenBy(row => row.Distance)
                .ThenBy(row => row.TownName, StringComparer.OrdinalIgnoreCase)
                .ToList();
            for (var i = 0; i < ranked.Count; i++)
            {
                ranked[i].Rank = i + 1;
            }

            var bestAffordable = ranked.FirstOrDefault(row => !row.Hostile && row.CanAfford);
            var bestQuote = ranked.FirstOrDefault(row => !row.Hostile) ?? ranked.FirstOrDefault();
            var result = new ComparisonResult
            {
                Query = query,
                WeaponTitle = selected.Title,
                WeaponItemId = item.StringId ?? string.Empty,
                Worth = worth,
                Tierf = tierf,
                Owned = selected.Owned,
                IsCrafted = selected.IsCrafted,
                CurrentTown = currentTownName,
                PartyGold = ReadHeroGold(),
                BestAffordableTown = bestAffordable,
                BestQuoteTown = bestQuote,
                Towns = ranked
            };

            WriteReport(result);
            return BuildConsoleText(result);
        }

        private static List<InventoryWeapon> EnumerateInventoryWeapons()
        {
            var results = new List<InventoryWeapon>();
            var party = MobileParty.MainParty;
            if (party?.ItemRoster == null)
            {
                return results;
            }

            for (var i = 0; i < party.ItemRoster.Count; i++)
            {
                var element = party.ItemRoster.GetElementCopyAtIndex(i);
                var item = element.EquipmentElement.Item;
                if (item == null || element.Amount <= 0 || !IsWeaponItem(item))
                {
                    continue;
                }

                var existing = results.FirstOrDefault(entry => ReferenceEquals(entry.Item, item));
                if (existing != null)
                {
                    existing.Owned += element.Amount;
                    continue;
                }

                var title = item.Name?.ToString() ?? item.StringId ?? "unknown weapon";
                results.Add(new InventoryWeapon
                {
                    Item = item,
                    Title = title,
                    Owned = element.Amount,
                    Value = WeaponValuationService.ReadNativeValue(item),
                    IsCrafted = IsCraftedWeapon(item, title)
                });
            }

            return results;
        }

        private static bool IsWeaponItem(ItemObject item)
        {
            try
            {
                var type = item.ItemType;
                return type == ItemObject.ItemTypeEnum.OneHandedWeapon
                    || type == ItemObject.ItemTypeEnum.TwoHandedWeapon
                    || type == ItemObject.ItemTypeEnum.Polearm
                    || type == ItemObject.ItemTypeEnum.Thrown
                    || type == ItemObject.ItemTypeEnum.Bow
                    || type == ItemObject.ItemTypeEnum.Crossbow;
            }
            catch
            {
                return false;
            }
        }

        private static bool IsCraftedWeapon(ItemObject item, string title)
        {
            if (NamedWeaponPriceLadder.IsLadderWeaponTitle(title))
            {
                return true;
            }

            if (!string.IsNullOrEmpty(title)
                && (title.IndexOf("forged by", StringComparison.OrdinalIgnoreCase) >= 0
                    || title.IndexOf("Provenance:", StringComparison.OrdinalIgnoreCase) >= 0))
            {
                return true;
            }

            try
            {
                var property = item.GetType().GetProperty("IsCraftedByPlayer");
                if (property != null && property.GetValue(item) is bool crafted && crafted)
                {
                    return true;
                }
            }
            catch
            {
            }

            return false;
        }

        private static bool Matches(InventoryWeapon entry, string query)
        {
            if (entry == null || string.IsNullOrWhiteSpace(query))
            {
                return false;
            }

            var needle = query.Trim();
            if (!string.IsNullOrEmpty(entry.Title)
                && entry.Title.IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0)
            {
                return true;
            }

            if (!string.IsNullOrEmpty(entry.Item.StringId)
                && entry.Item.StringId.IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0)
            {
                return true;
            }

            return string.Equals(entry.Value.ToString(Invariant), needle, StringComparison.OrdinalIgnoreCase);
        }

        private static int ReadTownGold(Settlement settlement)
        {
            try
            {
                return settlement?.Town?.Gold ?? 0;
            }
            catch
            {
                return 0;
            }
        }

        private static int ReadHeroGold()
        {
            try
            {
                return Hero.MainHero?.Gold ?? 0;
            }
            catch
            {
                return 0;
            }
        }

        private static float SafeDistance(MobileParty party, Settlement settlement)
        {
            try
            {
                if (party == null || settlement == null)
                {
                    return 0f;
                }

                return party.GetPosition2D.Distance(settlement.GetPosition2D);
            }
            catch
            {
                return 0f;
            }
        }

        private static string JoinArguments(List<string> arguments)
        {
            if (arguments == null)
            {
                return string.Empty;
            }

            return string.Join(" ", arguments
                .Where(argument => !string.IsNullOrWhiteSpace(argument))
                .Select(argument => argument.Trim())
                .ToArray());
        }

        private static void WriteReport(ComparisonResult result)
        {
            lock (Sync)
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": " + Quote(Schema) + ",");
                builder.AppendLine("  \"generatedUtc\": " + Quote(DateTime.UtcNow.ToString("o", Invariant)) + ",");
                builder.AppendLine("  \"consoleCommand\": " + Quote(ConsoleCommand) + ",");
                builder.AppendLine("  \"reportFile\": " + Quote(ReportFileName) + ",");
                builder.AppendLine("  \"readOnly\": true,");
                builder.AppendLine("  \"rule\": " + Quote(WeaponValuationService.Rule) + ",");
                builder.AppendLine("  \"query\": " + Quote(result.Query) + ",");
                builder.AppendLine("  \"currentTown\": " + Quote(result.CurrentTown) + ",");
                builder.AppendLine("  \"partyGold\": " + result.PartyGold + ",");
                builder.AppendLine("  \"weapon\": {");
                builder.AppendLine("    \"itemId\": " + Quote(result.WeaponItemId) + ",");
                builder.AppendLine("    \"title\": " + Quote(result.WeaponTitle) + ",");
                builder.AppendLine("    \"worth\": " + result.Worth + ",");
                builder.AppendLine("    \"tierf\": " + result.Tierf.ToString("0.###", Invariant) + ",");
                builder.AppendLine("    \"owned\": " + result.Owned + ",");
                builder.AppendLine("    \"crafted\": " + (result.IsCrafted ? "true" : "false"));
                builder.AppendLine("  },");
                builder.AppendLine("  \"bestAffordableTown\": " + TownJson(result.BestAffordableTown) + ",");
                builder.AppendLine("  \"bestQuoteTown\": " + TownJson(result.BestQuoteTown) + ",");
                builder.AppendLine("  \"towns\": [");
                for (var i = 0; i < result.Towns.Count; i++)
                {
                    var row = result.Towns[i];
                    builder.Append("    {");
                    builder.Append("\"rank\":").Append(row.Rank).Append(",");
                    builder.Append("\"town\":").Append(Quote(row.TownName)).Append(",");
                    builder.Append("\"settlementId\":").Append(Quote(row.SettlementId)).Append(",");
                    builder.Append("\"sellQuote\":").Append(row.SellPrice).Append(",");
                    builder.Append("\"ratio\":").Append(row.Ratio.ToString("0.####", Invariant)).Append(",");
                    builder.Append("\"townGold\":").Append(row.TownGold).Append(",");
                    builder.Append("\"canAfford\":").Append(row.CanAfford ? "true" : "false").Append(",");
                    builder.Append("\"hostile\":").Append(row.Hostile ? "true" : "false").Append(",");
                    builder.Append("\"currentTown\":").Append(row.IsCurrent ? "true" : "false").Append(",");
                    builder.Append("\"distance\":").Append(row.Distance.ToString("0.##", Invariant));
                    builder.Append(i + 1 < result.Towns.Count ? "}," : "}");
                    builder.AppendLine();
                }
                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(ReportPath, builder.ToString(), new UTF8Encoding(false));
            }
        }

        private static string TownJson(TownQuoteRow row)
        {
            if (row == null)
            {
                return "null";
            }

            return "{"
                + "\"rank\":" + row.Rank + ","
                + "\"town\":" + Quote(row.TownName) + ","
                + "\"settlementId\":" + Quote(row.SettlementId) + ","
                + "\"sellQuote\":" + row.SellPrice + ","
                + "\"ratio\":" + row.Ratio.ToString("0.####", Invariant) + ","
                + "\"townGold\":" + row.TownGold + ","
                + "\"canAfford\":" + (row.CanAfford ? "true" : "false") + ","
                + "\"hostile\":" + (row.Hostile ? "true" : "false") + ","
                + "\"currentTown\":" + (row.IsCurrent ? "true" : "false") + ","
                + "\"distance\":" + row.Distance.ToString("0.##", Invariant)
                + "}";
        }

        private static string BuildConsoleText(ComparisonResult result)
        {
            var builder = new StringBuilder();
            builder.AppendLine("[TBG] Weapon sell comparison (read-only; " + result.Towns.Count + " town(s))");
            builder.AppendLine("Weapon: " + result.WeaponTitle);
            builder.AppendLine(
                "Worth " + result.Worth
                + " | tierf " + result.Tierf.ToString("0.###", Invariant)
                + " | owned " + result.Owned
                + " | crafted " + (result.IsCrafted ? "yes" : "no"));
            if (result.BestAffordableTown != null)
            {
                builder.AppendLine(
                    "Best affordable: " + result.BestAffordableTown.TownName
                    + " pays " + result.BestAffordableTown.SellPrice
                    + " (" + result.BestAffordableTown.Ratio.ToString("0.000", Invariant) + " of Worth)"
                    + " | town gold " + result.BestAffordableTown.TownGold
                    + " | distance " + result.BestAffordableTown.Distance.ToString("0.#", Invariant));
            }
            else
            {
                builder.AppendLine("Best affordable: none (no non-hostile town can pay the quote).");
            }

            if (result.BestQuoteTown != null)
            {
                builder.AppendLine(
                    "Best quote: " + result.BestQuoteTown.TownName
                    + " pays " + result.BestQuoteTown.SellPrice
                    + " (" + result.BestQuoteTown.Ratio.ToString("0.000", Invariant) + " of Worth)"
                    + " | town gold " + result.BestQuoteTown.TownGold
                    + (result.BestQuoteTown.CanAfford ? " | affordable" : " | over gold"));
            }

            builder.AppendLine("Rank  Town                 Pays    Ratio   Town gold  Status        Dist  Note");
            foreach (var row in result.Towns.Take(15))
            {
                var status = row.Hostile ? "hostile" : (row.CanAfford ? "affordable" : "over gold");
                var note = row.IsCurrent ? "current" : string.Empty;
                builder.AppendLine(
                    string.Format(
                        Invariant,
                        "{0,4}  {1,-20} {2,7} {3,7} {4,10}  {5,-12} {6,5}  {7}",
                        row.Rank,
                        Truncate(row.TownName, 20),
                        row.SellPrice,
                        row.Ratio.ToString("0.000", Invariant),
                        row.TownGold,
                        status,
                        row.Distance.ToString("0.#", Invariant),
                        note));
            }

            if (result.Towns.Count > 15)
            {
                builder.AppendLine("... " + (result.Towns.Count - 15) + " more town(s) in " + ReportFileName);
            }

            builder.AppendLine("Report: " + ReportFileName);
            builder.Append("Tip: " + ConsoleCommand + " <item name or worth> compares another weapon.");
            return builder.ToString();
        }

        private static string Truncate(string value, int maxLength)
        {
            if (string.IsNullOrEmpty(value) || value.Length <= maxLength)
            {
                return value ?? string.Empty;
            }

            return value.Substring(0, Math.Max(0, maxLength - 3)) + "...";
        }

        private static string Quote(string value)
        {
            return "\"" + Escape(value) + "\"";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n")
                .Replace("\t", "\\t");
        }

        private sealed class InventoryWeapon
        {
            public ItemObject Item { get; set; }
            public string Title { get; set; }
            public int Owned { get; set; }
            public int Value { get; set; }
            public bool IsCrafted { get; set; }
        }

        private sealed class TownQuoteRow
        {
            public int Rank { get; set; }
            public string TownName { get; set; }
            public string SettlementId { get; set; }
            public int SellPrice { get; set; }
            public float Ratio { get; set; }
            public int TownGold { get; set; }
            public bool CanAfford { get; set; }
            public bool Hostile { get; set; }
            public bool IsCurrent { get; set; }
            public float Distance { get; set; }
        }

        private sealed class ComparisonResult
        {
            public string Query { get; set; }
            public string WeaponTitle { get; set; }
            public string WeaponItemId { get; set; }
            public int Worth { get; set; }
            public float Tierf { get; set; }
            public int Owned { get; set; }
            public bool IsCrafted { get; set; }
            public string CurrentTown { get; set; }
            public int PartyGold { get; set; }
            public TownQuoteRow BestAffordableTown { get; set; }
            public TownQuoteRow BestQuoteTown { get; set; }
            public List<TownQuoteRow> Towns { get; set; }
        }
    }
}
