using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Embeds the maker of every smithed weapon into the weapon title itself
    /// ("&lt;base title&gt; forged by &lt;Hero Name&gt;") and keeps a durable log of each
    /// hero's quality of work over time. Every crafted item is appended to
    /// BlacksmithGuild_BlacksmithItemAuthorshipLog.jsonl and summarized in
    /// BlacksmithGuild_BlacksmithItemAuthorship.json.
    /// </summary>
    public static class BlacksmithItemAuthorshipService
    {
        public const string ReportFileName = "BlacksmithGuild_BlacksmithItemAuthorship.json";
        public const string LedgerFileName = "BlacksmithGuild_BlacksmithItemAuthorshipLog.jsonl";
        public const string TitleAuthorshipPhrase = " forged by ";
        public const string TitleLevelPrefix = " (Smithing ";
        public const string TitleRule =
            "Every smithed weapon title ends with ' forged by <Hero Name> (Smithing <level>)' so the maker and their smithing level at the time of the craft are written into the title itself.";

        public static string ReportPath => Path.Combine(BasePath.Name, ReportFileName);
        public static string LedgerPath => Path.Combine(BasePath.Name, LedgerFileName);

        public static int LastReportedItemCount { get; private set; }
        public static int LastReportedHeroCount { get; private set; }

        public static string BuildAuthoredTitle(string baseTitle, string heroName, int skillLevel)
        {
            var baseName = (baseTitle ?? string.Empty).Trim();
            var markerIndex = baseName.LastIndexOf(TitleAuthorshipPhrase, StringComparison.OrdinalIgnoreCase);
            if (markerIndex >= 0)
            {
                baseName = baseName.Substring(0, markerIndex).Trim();
            }

            var maker = (heroName ?? string.Empty).Trim();
            if (maker.Length == 0)
            {
                return baseName;
            }

            var makerWithLevel = maker + TitleLevelPrefix + Math.Max(0, skillLevel).ToString(CultureInfo.InvariantCulture) + ")";
            return baseName.Length == 0
                ? makerWithLevel
                : baseName + TitleAuthorshipPhrase + makerWithLevel;
        }

        public static string StripAuthorship(string title)
        {
            var baseName = (title ?? string.Empty).Trim();
            var markerIndex = baseName.LastIndexOf(TitleAuthorshipPhrase, StringComparison.OrdinalIgnoreCase);
            return markerIndex >= 0 ? baseName.Substring(0, markerIndex).Trim() : baseName;
        }

        public static bool HasAuthoredTitle(string title)
        {
            return !string.IsNullOrEmpty(title)
                && title.IndexOf(TitleAuthorshipPhrase, StringComparison.OrdinalIgnoreCase) >= 0;
        }

        /// <summary>
        /// Called from the CraftingCampaignBehavior.CreateCraftedWeaponInternal postfix.
        /// Writes the maker into the item title and records quality of work for the hero.
        /// </summary>
        public static void ApplyAuthorship(
            ItemObject item,
            Hero hero,
            WeaponDesign design,
            ItemModifier modifier,
            string source)
        {
            try
            {
                if (item == null || hero == null)
                {
                    return;
                }

                var heroName = hero.Name?.ToString();
                heroName = string.IsNullOrWhiteSpace(heroName) ? hero.StringId : heroName.Trim();
                if (string.IsNullOrWhiteSpace(heroName))
                {
                    return;
                }

                var originalTitle = item.Name?.ToString();
                if (string.IsNullOrWhiteSpace(originalTitle) && design != null)
                {
                    try
                    {
                        originalTitle = design.WeaponName?.ToString();
                    }
                    catch
                    {
                    }
                }

                if (string.IsNullOrWhiteSpace(originalTitle))
                {
                    originalTitle = item.StringId;
                }

                var baseTitle = StripAuthorship(originalTitle);

                var skill = 0;
                try
                {
                    skill = hero.GetSkillValue(DefaultSkills.Crafting);
                }
                catch
                {
                }

                var authoredTitle = BuildAuthoredTitle(baseTitle, heroName, skill);
                var titleObject = new TextObject(authoredTitle);
                var renamed = false;
                try
                {
                    var behavior = Campaign.Current?.GetCampaignBehavior<CraftingCampaignBehavior>();
                    if (behavior != null)
                    {
                        behavior.SetCraftedWeaponName(item, titleObject);
                        renamed = true;
                    }
                }
                catch
                {
                }

                try
                {
                    var setter = typeof(ItemObject).GetMethod(
                        "SetCraftedWeaponName",
                        BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic,
                        null,
                        new[] { typeof(TextObject) },
                        null);
                    if (setter != null)
                    {
                        setter.Invoke(item, new object[] { titleObject });
                        renamed = true;
                    }
                }
                catch
                {
                }

                try
                {
                    var nameProperty = typeof(ItemObject).GetProperty("Name");
                    if (nameProperty != null && nameProperty.CanWrite)
                    {
                        nameProperty.SetValue(item, titleObject, null);
                        renamed = true;
                    }
                }
                catch
                {
                }

                var quality = modifier != null ? modifier.ItemQuality : ItemQuality.Common;
                var qualityRank = (int)quality;
                var modifierName = modifier?.Name?.ToString();
                if (string.IsNullOrWhiteSpace(modifierName))
                {
                    modifierName = quality.ToString();
                }

                var difficulty = 0;
                try
                {
                    if (design != null)
                    {
                        var behavior = Campaign.Current?.GetCampaignBehavior<CraftingCampaignBehavior>();
                        if (behavior != null)
                        {
                            difficulty = behavior.GetCraftingDifficulty(design);
                        }
                    }
                }
                catch
                {
                }

                var value = 0;
                try
                {
                    value = item.Value;
                }
                catch
                {
                }

                var tier = 0;
                try
                {
                    tier = (int)item.Tier;
                }
                catch
                {
                }

                var campaignDay = 0.0;
                try
                {
                    campaignDay = CampaignTime.Now.ToDays;
                }
                catch
                {
                }

                var record = new AuthorshipRecord
                {
                    GeneratedUtc = DateTime.UtcNow.ToString("o"),
                    CampaignDay = campaignDay,
                    Hero = heroName,
                    HeroId = hero.StringId ?? string.Empty,
                    ItemId = item.StringId ?? string.Empty,
                    ItemTier = tier,
                    Value = value,
                    CraftingSkill = skill,
                    Difficulty = difficulty,
                    Quality = quality.ToString(),
                    QualityRank = qualityRank,
                    Modifier = modifierName,
                    BaseTitle = baseTitle,
                    Title = authoredTitle,
                    Source = source ?? "craft"
                };

                AppendLedger(record);
                WriteReport(source ?? "craft");

                DebugLogger.Test(
                    $"[TBG AUTH] item={record.ItemId} hero={heroName} level={skill} title={authoredTitle} quality={record.Quality} rank={qualityRank} value={value} difficulty={difficulty} renamed={renamed}",
                    showInGame: false);
                InGameNotice.Info(
                    ModDisplay.CompactLine(
                        "Item Authorship",
                        $"{authoredTitle} ({quality}, by {heroName})"));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG AUTH] apply failed: {ex.Message}", showInGame: false);
            }
        }

        /// <summary>Writes (or refreshes) the authorship report and returns the total authored item count.</summary>
        public static int WriteReport(string source)
        {
            try
            {
                var records = ReadLedger();
                LastReportedItemCount = records.Count;

                var heroes = records
                    .GroupBy(r => r.Hero, StringComparer.OrdinalIgnoreCase)
                    .OrderByDescending(g => g.Count())
                    .ThenBy(g => g.Key, StringComparer.OrdinalIgnoreCase)
                    .ToList();
                LastReportedHeroCount = heroes.Count;

                var ledgerLookup = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                foreach (var record in records)
                {
                    if (!string.IsNullOrEmpty(record.ItemId))
                    {
                        ledgerLookup[record.ItemId] = record.Hero;
                    }
                }

                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": \"tbg.blacksmith-item-authorship/v1\",");
                sb.AppendLine("  \"generatedUtc\": " + J(DateTime.UtcNow.ToString("o")) + ",");
                sb.AppendLine("  \"source\": " + J(source ?? "report") + ",");
                sb.AppendLine("  \"patchApplied\": " + B(BlacksmithItemAuthorshipPatches.IsApplied) + ",");
                sb.AppendLine("  \"titleRule\": " + J(TitleRule) + ",");
                sb.AppendLine("  \"reportFile\": " + J(ReportFileName) + ",");
                sb.AppendLine("  \"ledgerFile\": " + J(LedgerFileName) + ",");
                sb.AppendLine("  \"totalAuthoredItems\": " + records.Count + ",");
                sb.AppendLine("  \"heroCount\": " + heroes.Count + ",");
                sb.AppendLine("  \"heroes\": [");
                for (var h = 0; h < heroes.Count; h++)
                {
                    var group = heroes[h];
                    var ordered = group
                        .OrderBy(r => r.CampaignDay)
                        .ThenBy(r => r.GeneratedUtc, StringComparer.Ordinal)
                        .ToList();
                    var qualityCounts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                    foreach (var record in ordered)
                    {
                        var key = string.IsNullOrWhiteSpace(record.Quality) ? "Common" : record.Quality;
                        qualityCounts[key] = (qualityCounts.ContainsKey(key) ? qualityCounts[key] : 0) + 1;
                    }

                    var averageRank = ordered.Average(r => r.QualityRank);
                    var best = ordered.OrderByDescending(r => r.QualityRank).First();
                    var first = ordered[0];
                    var latest = ordered[ordered.Count - 1];
                    var trend = "first_record";
                    var delta = 0;
                    if (ordered.Count > 1)
                    {
                        delta = latest.QualityRank - first.QualityRank;
                        trend = delta > 0 ? "improving" : delta < 0 ? "declining" : "steady";
                    }

                    sb.AppendLine("    {");
                    sb.AppendLine("      \"hero\": " + J(group.Key) + ",");
                    sb.AppendLine("      \"heroId\": " + J(latest.HeroId) + ",");
                    sb.AppendLine("      \"itemsCrafted\": " + ordered.Count + ",");
                    sb.AppendLine("      \"craftingSkillLatest\": " + latest.CraftingSkill + ",");
                    sb.AppendLine("      \"averageQualityRank\": " + F(averageRank) + ",");
                    sb.AppendLine("      \"bestQuality\": " + J(string.IsNullOrWhiteSpace(best.Quality) ? "Common" : best.Quality) + ",");
                    sb.AppendLine("      \"latestQuality\": " + J(string.IsNullOrWhiteSpace(latest.Quality) ? "Common" : latest.Quality) + ",");
                    sb.AppendLine("      \"qualityTrend\": " + J(trend) + ",");
                    sb.AppendLine("      \"qualityRankDelta\": " + delta + ",");
                    sb.AppendLine("      \"firstCraftedUtc\": " + J(first.GeneratedUtc) + ",");
                    sb.AppendLine("      \"latestCraftedUtc\": " + J(latest.GeneratedUtc) + ",");
                    sb.AppendLine("      \"qualityCounts\": {" + MapJson(qualityCounts) + "},");
                    sb.AppendLine("      \"qualityOverTime\": [");
                    for (var i = 0; i < ordered.Count; i++)
                    {
                        var record = ordered[i];
                        sb.AppendLine(
                            "        { \"atUtc\": " + J(record.GeneratedUtc) +
                            ", \"campaignDay\": " + F(record.CampaignDay) +
                            ", \"itemTitle\": " + J(record.Title) +
                            ", \"quality\": " + J(string.IsNullOrWhiteSpace(record.Quality) ? "Common" : record.Quality) +
                            ", \"qualityRank\": " + record.QualityRank +
                            ", \"value\": " + record.Value +
                            ", \"craftingSkill\": " + record.CraftingSkill + " }" +
                            (i < ordered.Count - 1 ? "," : string.Empty));
                    }

                    sb.AppendLine("      ]");
                    sb.AppendLine(h < heroes.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"items\": [");
                var recent = records
                    .OrderByDescending(r => r.GeneratedUtc, StringComparer.Ordinal)
                    .Take(100)
                    .ToList();
                for (var i = 0; i < recent.Count; i++)
                {
                    var record = recent[i];
                    sb.AppendLine(
                        "    { \"atUtc\": " + J(record.GeneratedUtc) +
                        ", \"campaignDay\": " + F(record.CampaignDay) +
                        ", \"hero\": " + J(record.Hero) +
                        ", \"heroId\": " + J(record.HeroId) +
                        ", \"itemId\": " + J(record.ItemId) +
                        ", \"itemTitle\": " + J(record.Title) +
                        ", \"baseTitle\": " + J(record.BaseTitle) +
                        ", \"quality\": " + J(record.Quality) +
                        ", \"qualityRank\": " + record.QualityRank +
                        ", \"modifier\": " + J(record.Modifier) +
                        ", \"value\": " + record.Value +
                        ", \"itemTier\": " + record.ItemTier +
                        ", \"craftingSkill\": " + record.CraftingSkill +
                        ", \"difficulty\": " + record.Difficulty +
                        ", \"source\": " + J(record.Source) + " }" +
                        (i < recent.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"craftedInInventory\": [");
                var inventory = ScanCraftedInventory(ledgerLookup);
                for (var i = 0; i < inventory.Count; i++)
                {
                    var entry = inventory[i];
                    sb.AppendLine(
                        "    { \"itemId\": " + J(entry.ItemId) +
                        ", \"itemTitle\": " + J(entry.ItemTitle) +
                        ", \"hasAuthorshipTitle\": " + B(entry.HasAuthorshipTitle) +
                        ", \"makerFromLedger\": " + (entry.MakerFromLedger == null ? "null" : J(entry.MakerFromLedger)) + " }" +
                        (i < inventory.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ]");
                sb.AppendLine("}");

                File.WriteAllText(ReportPath, sb.ToString(), new UTF8Encoding(false));
                return records.Count;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG AUTH] report write failed: {ex.Message}", showInGame: false);
                return LastReportedItemCount;
            }
        }

        public static int GetAuthoredItemCount()
        {
            return ReadLedger().Count;
        }

        private static void AppendLedger(AuthorshipRecord record)
        {
            var line = "{" +
                "\"schema\":\"tbg.blacksmith-item-authorship.record/v1\"," +
                "\"generatedUtc\":" + J(record.GeneratedUtc) + "," +
                "\"campaignDay\":" + F(record.CampaignDay) + "," +
                "\"hero\":" + J(record.Hero) + "," +
                "\"heroId\":" + J(record.HeroId) + "," +
                "\"itemId\":" + J(record.ItemId) + "," +
                "\"itemTier\":" + record.ItemTier + "," +
                "\"value\":" + record.Value + "," +
                "\"craftingSkill\":" + record.CraftingSkill + "," +
                "\"difficulty\":" + record.Difficulty + "," +
                "\"quality\":" + J(record.Quality) + "," +
                "\"qualityRank\":" + record.QualityRank + "," +
                "\"modifier\":" + J(record.Modifier) + "," +
                "\"baseTitle\":" + J(record.BaseTitle) + "," +
                "\"title\":" + J(record.Title) + "," +
                "\"source\":" + J(record.Source) +
                "}";
            File.AppendAllText(LedgerPath, line + "\n", new UTF8Encoding(false));
        }

        private static List<AuthorshipRecord> ReadLedger()
        {
            var list = new List<AuthorshipRecord>();
            try
            {
                if (!File.Exists(LedgerPath))
                {
                    return list;
                }

                foreach (var line in File.ReadAllLines(LedgerPath))
                {
                    if (string.IsNullOrWhiteSpace(line) || line.IndexOf("tbg.blacksmith-item-authorship.record/v1", StringComparison.Ordinal) < 0)
                    {
                        continue;
                    }

                    list.Add(new AuthorshipRecord
                    {
                        GeneratedUtc = ReadString(line, "generatedUtc") ?? string.Empty,
                        CampaignDay = ReadDouble(line, "campaignDay"),
                        Hero = ReadString(line, "hero") ?? "(unknown)",
                        HeroId = ReadString(line, "heroId") ?? string.Empty,
                        ItemId = ReadString(line, "itemId") ?? string.Empty,
                        ItemTier = ReadInt(line, "itemTier"),
                        Value = ReadInt(line, "value"),
                        CraftingSkill = ReadInt(line, "craftingSkill"),
                        Difficulty = ReadInt(line, "difficulty"),
                        Quality = ReadString(line, "quality") ?? "Common",
                        QualityRank = ReadInt(line, "qualityRank"),
                        Modifier = ReadString(line, "modifier") ?? string.Empty,
                        BaseTitle = ReadString(line, "baseTitle") ?? string.Empty,
                        Title = ReadString(line, "title") ?? string.Empty,
                        Source = ReadString(line, "source") ?? string.Empty
                    });
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG AUTH] ledger read failed: {ex.Message}", showInGame: false);
            }

            return list;
        }

        private static List<InventoryCraftedItem> ScanCraftedInventory(Dictionary<string, string> ledgerLookup)
        {
            var list = new List<InventoryCraftedItem>();
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return list;
                }

                var roster = MobileParty.MainParty.ItemRoster;
                if (roster == null)
                {
                    return list;
                }

                var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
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

                        var crafted = false;
                        try
                        {
                            crafted = item.IsCraftedByPlayer;
                        }
                        catch
                        {
                        }

                        if (!crafted)
                        {
                            continue;
                        }

                        var id = item.StringId ?? string.Empty;
                        if (!seen.Add(id))
                        {
                            continue;
                        }

                        var title = item.Name?.ToString() ?? id;
                        string maker = null;
                        if (!string.IsNullOrEmpty(id) && ledgerLookup.TryGetValue(id, out var known))
                        {
                            maker = known;
                        }

                        list.Add(new InventoryCraftedItem
                        {
                            ItemId = id,
                            ItemTitle = title,
                            HasAuthorshipTitle = HasAuthoredTitle(title),
                            MakerFromLedger = maker
                        });
                    }
                    catch
                    {
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG AUTH] inventory scan failed: {ex.Message}", showInGame: false);
            }

            return list;
        }

        private static string ReadString(string line, string name)
        {
            var match = Regex.Match(
                line ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
            if (!match.Success)
            {
                return null;
            }

            return match.Groups[1].Value
                .Replace("\\\"", "\"")
                .Replace("\\n", "\n")
                .Replace("\\r", "\r")
                .Replace("\\\\", "\\");
        }

        private static int ReadInt(string line, string name)
        {
            var match = Regex.Match(
                line ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*(-?\\d+)");
            return match.Success && int.TryParse(match.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var value)
                ? value
                : 0;
        }

        private static double ReadDouble(string line, string name)
        {
            var match = Regex.Match(
                line ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*(-?\\d+(?:\\.\\d+)?)");
            return match.Success && double.TryParse(match.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var value)
                ? value
                : 0.0;
        }

        private static string MapJson(Dictionary<string, int> map)
        {
            if (map == null || map.Count == 0)
            {
                return string.Empty;
            }

            return string.Join(", ", map.Select(pair => J(pair.Key) + ": " + pair.Value.ToString(CultureInfo.InvariantCulture)));
        }

        private static string J(string value)
        {
            if (value == null)
            {
                return "null";
            }

            return "\"" + value
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n") + "\"";
        }

        private static string F(double value)
        {
            return value.ToString("0.###", CultureInfo.InvariantCulture);
        }

        private static string B(bool value)
        {
            return value ? "true" : "false";
        }

        private sealed class AuthorshipRecord
        {
            public string GeneratedUtc { get; set; }
            public double CampaignDay { get; set; }
            public string Hero { get; set; }
            public string HeroId { get; set; }
            public string ItemId { get; set; }
            public int ItemTier { get; set; }
            public int Value { get; set; }
            public int CraftingSkill { get; set; }
            public int Difficulty { get; set; }
            public string Quality { get; set; }
            public int QualityRank { get; set; }
            public string Modifier { get; set; }
            public string BaseTitle { get; set; }
            public string Title { get; set; }
            public string Source { get; set; }
        }

        private sealed class InventoryCraftedItem
        {
            public string ItemId { get; set; }
            public string ItemTitle { get; set; }
            public bool HasAuthorshipTitle { get; set; }
            public string MakerFromLedger { get; set; }
        }
    }
}
