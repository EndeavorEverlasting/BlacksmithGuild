using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// One codified catalog entry for a weapon specification. A specification is the
    /// template, the piece in each slot, and the slider (scale percentage) for each piece.
    /// NativeValue is the game's ItemObject.Value (Worth). The other fields are the
    /// reconciled formulas: baseline/town sell quotes, material cost, difficulty and
    /// value-per-material / value-per-difficulty ratios.
    /// </summary>
    public sealed class HighValueSpecificationEntry
    {
        public int Rank { get; set; }
        public string TemplateId { get; set; }
        public string TemplateName { get; set; }
        public string[] PieceNames { get; set; } = new string[0];
        public string[] PieceIds { get; set; } = new string[0];
        public int[] Scales { get; set; } = new int[0];
        public int NativeValue { get; set; }
        public int ObservedValue { get; set; }
        public float Tierf { get; set; }
        public int BaselineSellPrice { get; set; }
        public int SettlementSellPrice { get; set; }
        public string SellSource { get; set; }
        public string SettlementName { get; set; }
        public float SellRatio { get; set; }
        public int MaterialCost { get; set; }
        public int Difficulty { get; set; }
        public float ValuePerMaterial { get; set; }
        public float ValuePerDifficulty { get; set; }
        public bool Unlocked { get; set; }
        public string Source { get; set; }
        public int Evaluations { get; set; }
    }

    /// <summary>
    /// A reusable specification resolved against the live game's CraftingTemplate pieces.
    /// Order crafting and the named ladder consume these candidates before their own search.
    /// </summary>
    public sealed class HighValueDesignCandidate
    {
        public CraftingTemplate Template { get; set; }
        public HighValueSpecificationEntry Entry { get; set; }
        public WeaponDesignElement[] Elements { get; set; }
        public CraftingPiece[] Pieces { get; set; }
        public int[] Scales { get; set; }
    }

    public sealed class HighValueSpecificationRunResult
    {
        public bool Ok { get; set; }
        public string Detail { get; set; }
        public int Evaluations { get; set; }
        public int TemplatesSampled { get; set; }
        public int CatalogEntries { get; set; }
        public string ReportPath { get; set; }
        public string ConsoleText { get; set; }
    }

    /// <summary>
    /// Repository-wide high-value weapon specification reconciliation. It samples every
    /// crafting template, piece combination and Size slider scale with native preview items
    /// (Crafting.GenerateItem) and ranks specifications by native ItemObject.Value while
    /// recording settlement quotes, material cost and design difficulty for reconciliation.
    ///
    /// The command is read-only: it creates transient preview items only, does not craft,
    /// smelt, buy, move the party, change campaign time or send input. It writes the merged
    /// catalog to BlacksmithGuild_HighValueSpecifications.json. Repeated runs load the prior
    /// catalog as seeds, so every iteration keeps and improves the most expensive specs.
    ///
    /// Single entry point: Smithing.cmd specs [maxEvaluations] [topCount] (native console
    /// tbg.high_value_specs [maxEvaluations] [topCount]). BuildSeedCandidates is also reused
    /// by CraftingOrderService and LadderWeaponForgeService.
    /// </summary>
    public static class HighValueSpecificationService
    {
        public const string ConsoleCommand = "tbg.high_value_specs";
        public const string ReportFileName = "BlacksmithGuild_HighValueSpecifications.json";
        public const string Schema = "tbg.high-value-specifications/v1";
        public const string FormulaRule =
            "Native Worth = ItemObject.Value from DefaultItemValueModel; settlement quote = Town.GetItemPrice(isSelling: true) or the native baseline quote; " +
            "material cost = SmithingModel.GetSmithingCostsForWeaponDesign priced at crafting-material ItemObject.Value; difficulty = SmithingModel.CalculateWeaponDesignDifficulty. " +
            "The sampler ranks by native Worth and records all formulas for reconciliation.";
        public const int DefaultMaxEvaluations = 30000;
        public const int MaxEvaluationsLimit = 500000;
        public const int DefaultTopCount = 20;
        public const int MaxTopCount = 100;
        public const int MinScalePercent = 60;
        public const int MaxScalePercent = 140;
        public const int ScaleStep = 5;
        public const int ScalePasses = 2;
        private const int SlotCount = 4;
        private const int MaxComboKeep = 12;
        private const int MaxCatalogEntries = 120;

        private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
        private static readonly object Sync = new object();
        private static readonly string ReportPath = Path.Combine(BasePath.Name, ReportFileName);

        public static string LastFailReason { get; private set; }
        public static string ReportPathValue => ReportPath;

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("high_value_specs", "tbg")]
        public static string HighValueSpecsNativeConsoleCommand(List<string> arguments)
        {
            int maxEvaluations;
            int topCount;
            ParseArguments(arguments, out maxEvaluations, out topCount);
            var result = Reconcile("console." + ConsoleCommand, maxEvaluations, topCount);
            return result.ConsoleText ?? result.Detail ?? "[TBG] High-value specification reconciliation failed.";
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = null;
                return false;
            }

            int maxEvaluations;
            int topCount;
            ParseArguments(arguments, out maxEvaluations, out topCount);
            var result = Reconcile(source, maxEvaluations, topCount);
            detail = result.ConsoleText ?? result.Detail;
            return true;
        }

        public static HighValueSpecificationRunResult Reconcile(string source, int maxEvaluations, int topCount)
        {
            var result = new HighValueSpecificationRunResult
            {
                ReportPath = ReportPath
            };
            LastFailReason = null;
            try
            {
                maxEvaluations = ClampEvaluations(maxEvaluations);
                topCount = ClampTopCount(topCount);
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    result.Detail = "campaign is not ready; load a save first";
                    LastFailReason = result.Detail;
                    result.ConsoleText = "[TBG] High-value specification reconciliation: " + result.Detail + ".";
                    return result;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                var templates = ReadTemplates();
                if (templates.Count == 0)
                {
                    result.Detail = "no crafting templates available";
                    LastFailReason = result.Detail;
                    result.ConsoleText = "[TBG] High-value specification reconciliation: " + result.Detail + ".";
                    return result;
                }

                var startedUtc = DateTime.UtcNow;
                var stopwatch = Stopwatch.StartNew();
                var culture = ResolveCulture(null);
                var priorEntries = LoadCatalogEntries();
                var seedEntries = MergeEntries(priorEntries, HighValueSpecificationSeedCatalog.All.ToList());
                var observedByTemplate = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                foreach (var seed in HighValueSpecificationSeedCatalog.All)
                {
                    if (seed == null || string.IsNullOrWhiteSpace(seed.TemplateId))
                    {
                        continue;
                    }

                    var observed = seed.ObservedValue > 0 ? seed.ObservedValue : seed.NativeValue;
                    if (!observedByTemplate.ContainsKey(seed.TemplateId) || observed > observedByTemplate[seed.TemplateId])
                    {
                        observedByTemplate[seed.TemplateId] = observed;
                    }
                }

                var templateResults = new List<TemplateResult>();
                var allSampledEntries = new List<HighValueSpecificationEntry>();
                var totalEvaluations = 0;
                var perTemplateBudget = Math.Max(600, maxEvaluations / Math.Max(1, templates.Count));
                var remainingGlobalBudget = maxEvaluations;

                foreach (var template in templates)
                {
                    if (remainingGlobalBudget <= 0)
                    {
                        break;
                    }

                    var info = BuildTemplateInfo(template, behavior);
                    if (info == null || info.SlotTypes.Count == 0 || !info.AllPieces.All(slot => slot.Count > 0))
                    {
                        continue;
                    }

                    var budget = Math.Min(perTemplateBudget, remainingGlobalBudget);
                    var templateSeedCandidates = BuildSeedCandidatesForInfo(info, seedEntries, behavior, requireOpened: false, maxCandidates: 4);
                    var unlockedExists = info.UnlockedPieces.All(slot => slot.Count > 0);
                    var unlockedDiffers = unlockedExists && !SamePools(info.AllPieces, info.UnlockedPieces);
                    var allBudget = unlockedDiffers ? Math.Max(300, budget * 2 / 3) : budget;
                    var unlockedBudget = unlockedDiffers ? Math.Max(200, budget - allBudget) : 0;

                    var allPool = SearchPool(info, info.AllPieces, culture, allBudget, templateSeedCandidates);
                    var unlockedPool = unlockedDiffers
                        ? SearchPool(info, info.UnlockedPieces, culture, unlockedBudget, templateSeedCandidates)
                        : (allPool.Best != null && info.AllPieces.All(slot => slot.All(p => info.OpenedPieces.Contains(p))) ? allPool : new PoolResult());

                    var templateEvals = allPool.Evaluations + unlockedPool.Evaluations;
                    totalEvaluations += templateEvals;
                    remainingGlobalBudget = Math.Max(0, remainingGlobalBudget - templateEvals);

                    var observedValue = 0;
                    if (!string.IsNullOrWhiteSpace(info.TemplateId) && observedByTemplate.TryGetValue(info.TemplateId, out var observed))
                    {
                        observedValue = observed;
                    }

                    var sourceTag = HighValueSpecificationSeedCatalog.Source;
                    var enriched = new List<HighValueSpecificationEntry>();
                    if (allPool.Best != null)
                    {
                        enriched.Add(EnrichCandidate(info, allPool.Best, observedValue, string.Equals(allPool.Best.Source, HighValueSpecificationSeedCatalog.Source, StringComparison.Ordinal) ? sourceTag : "sampled"));
                    }

                    if (unlockedPool.Best != null)
                    {
                        var entry = EnrichCandidate(info, unlockedPool.Best, observedValue, string.Equals(unlockedPool.Best.Source, HighValueSpecificationSeedCatalog.Source, StringComparison.Ordinal) ? sourceTag : "sampled");
                        entry.Unlocked = true;
                        enriched.Add(entry);
                    }

                    foreach (var candidate in allPool.TopCandidates.Concat(unlockedPool.TopCandidates))
                    {
                        if (candidate == null || candidate.NativeValue <= 0)
                        {
                            continue;
                        }

                        enriched.Add(EnrichCandidate(info, candidate, observedValue, "sampled"));
                    }

                    foreach (var entry in enriched)
                    {
                        if (entry != null && !string.IsNullOrWhiteSpace(entry.TemplateId))
                        {
                            allSampledEntries.Add(entry);
                        }
                    }

                    templateResults.Add(new TemplateResult
                    {
                        Info = info,
                        AllPool = allPool,
                        UnlockedPool = unlockedPool,
                        ObservedValue = observedValue,
                        Evaluations = templateEvals,
                        BestAll = allPool.Best != null ? EnrichCandidate(info, allPool.Best, observedValue, "sampled") : null,
                        BestUnlocked = unlockedPool.Best != null ? EnrichCandidate(info, unlockedPool.Best, observedValue, "sampled") : null
                    });
                }

                // Preserve the prior catalog and embedded observed seeds, merge new results,
                // and always keep the highest native Worth entry for each specification key.
                var priorCatalogEntries = new List<HighValueSpecificationEntry>();
                foreach (var entry in seedEntries)
                {
                    if (entry != null)
                    {
                        priorCatalogEntries.Add(entry);
                    }
                }

                foreach (var entry in allSampledEntries)
                {
                    if (entry != null)
                    {
                        priorCatalogEntries.Add(entry);
                    }
                }

                var merged = MergeEntries(priorCatalogEntries, new List<HighValueSpecificationEntry>());
                merged = merged
                    .OrderByDescending(entry => entry.NativeValue)
                    .ThenByDescending(entry => entry.ObservedValue)
                    .ThenBy(entry => entry.TemplateId, StringComparer.OrdinalIgnoreCase)
                    .ToList();
                if (merged.Count > MaxCatalogEntries)
                {
                    merged = merged.Take(MaxCatalogEntries).ToList();
                }

                for (var i = 0; i < merged.Count; i++)
                {
                    merged[i].Rank = i + 1;
                }

                var topSpecs = merged.Take(topCount).ToList();
                var bestByTemplate = merged
                    .GroupBy(entry => entry.TemplateId ?? string.Empty, StringComparer.OrdinalIgnoreCase)
                    .Select(group => group.OrderByDescending(entry => entry.NativeValue).First())
                    .OrderByDescending(entry => entry.NativeValue)
                    .ToList();
                var bestUnlockedByTemplate = merged
                    .Where(entry => entry.Unlocked)
                    .GroupBy(entry => entry.TemplateId ?? string.Empty, StringComparer.OrdinalIgnoreCase)
                    .Select(group => group.OrderByDescending(entry => entry.NativeValue).First())
                    .OrderByDescending(entry => entry.NativeValue)
                    .ToList();

                var bestValueByTemplate = bestByTemplate
                    .Where(entry => !string.IsNullOrWhiteSpace(entry.TemplateId))
                    .ToDictionary(entry => entry.TemplateId, entry => entry.NativeValue, StringComparer.OrdinalIgnoreCase);
                var observedBestValue = observedByTemplate.Count > 0 ? observedByTemplate.Values.Max() : 0;
                var sampledBestValue = merged.Count > 0 ? merged.Max(entry => entry.NativeValue) : 0;
                var improved = merged.Any(entry => entry.Source != null && entry.Source.IndexOf("sampled", StringComparison.OrdinalIgnoreCase) >= 0
                    && entry.ObservedValue > 0 && entry.NativeValue > entry.ObservedValue);

                stopwatch.Stop();
                WriteReport(
                    source,
                    maxEvaluations,
                    topCount,
                    startedUtc,
                    stopwatch.Elapsed,
                    totalEvaluations,
                    observedByTemplate,
                    templateResults,
                    merged,
                    topSpecs,
                    bestByTemplate,
                    bestUnlockedByTemplate,
                    bestValueByTemplate,
                    observedBestValue,
                    sampledBestValue,
                    improved);

                result.Ok = true;
                result.Evaluations = totalEvaluations;
                result.TemplatesSampled = templateResults.Count;
                result.CatalogEntries = merged.Count;
                result.Detail = "sampled=" + totalEvaluations + "; templates=" + templateResults.Count +
                    "; bestWorth=" + sampledBestValue + "; catalogEntries=" + merged.Count;
                result.ConsoleText = BuildConsoleText(
                    topSpecs,
                    templateResults.Count,
                    totalEvaluations,
                    stopwatch.Elapsed,
                    observedBestValue,
                    sampledBestValue,
                    improved,
                    merged.Count);
                ForgeStatus.SetTest(ConsoleCommand, "PASS", result.Detail);
                DebugLogger.Test("[TBG HIGHVALUE] " + result.Detail, showInGame: false);
                return result;
            }
            catch (Exception ex)
            {
                var message = "high-value reconciliation failed: " + (ex.InnerException?.Message ?? ex.Message);
                LastFailReason = message;
                DebugLogger.Test("[TBG HIGHVALUE] " + message, showInGame: false);
                result.Detail = message;
                result.ConsoleText = "[TBG] High-value specification reconciliation: " + message + ".";
                return result;
            }
        }

        /// <summary>
        /// Returns the best codified specification for a template: runtime catalog first,
        /// then the embedded observed seed catalog. Read-only; never mutates game state.
        /// </summary>
        public static bool TryGetCodifiedBest(string templateId, out HighValueSpecificationEntry entry)
        {
            entry = null;
            if (string.IsNullOrWhiteSpace(templateId))
            {
                return false;
            }

            var entries = LoadCatalogEntries();
            entries.AddRange(HighValueSpecificationSeedCatalog.All);
            entry = entries
                .Where(candidate => MatchesTemplate(candidate, templateId))
                .OrderByDescending(candidate => Math.Max(candidate.NativeValue, candidate.ObservedValue))
                .FirstOrDefault();
            return entry != null;
        }

        /// <summary>
        /// Resolves codified high-value specifications into WeaponDesignElement arrays for
        /// reuse by CraftingOrderService and LadderWeaponForgeService. When requireOpened is
        /// true, only specifications whose pieces are currently unlocked are returned.
        /// </summary>
        public static List<HighValueDesignCandidate> BuildSeedCandidates(
            CraftingTemplate template,
            CraftingCampaignBehavior behavior,
            bool requireOpened,
            int maxCandidates)
        {
            var result = new List<HighValueDesignCandidate>();
            if (template == null)
            {
                return result;
            }

            var info = BuildTemplateInfo(template, behavior);
            if (info == null || info.SlotTypes.Count == 0)
            {
                return result;
            }

            var entries = LoadCatalogEntries();
            entries.AddRange(HighValueSpecificationSeedCatalog.All);
            var seeds = BuildSeedCandidatesForInfo(info, entries, behavior, requireOpened, maxCandidates);
            return seeds;
        }

        public static WeaponDesignElement[] CloneElements(WeaponDesignElement[] source)
        {
            var count = SlotCount;
            var result = new WeaponDesignElement[count];
            for (var i = 0; i < count; i++)
            {
                var element = source != null && i < source.Length ? source[i] : null;
                result[i] = element != null && element.IsValid
                    ? element.GetCopy()
                    : WeaponDesignElement.GetInvalidPieceForType((CraftingPiece.PieceTypes)i);
            }

            return result;
        }

        private static List<HighValueDesignCandidate> BuildSeedCandidatesForInfo(
            TemplateInfo info,
            List<HighValueSpecificationEntry> entries,
            CraftingCampaignBehavior behavior,
            bool requireOpened,
            int maxCandidates)
        {
            var result = new List<HighValueDesignCandidate>();
            var keys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var sorted = entries
                .Where(entry => entry != null && (MatchesTemplate(entry, info.TemplateId) || MatchesTemplate(entry, info.TemplateName)))
                .OrderByDescending(entry => Math.Max(entry.NativeValue, entry.ObservedValue))
                .ThenBy(entry => entry.TemplateId, StringComparer.OrdinalIgnoreCase)
                .Take(Math.Max(4, maxCandidates * 4))
                .ToList();

            foreach (var entry in sorted)
            {
                var pieces = new CraftingPiece[info.SlotTypes.Count];
                var scales = new int[info.SlotTypes.Count];
                var ok = ResolveEntryToSlots(info, entry, behavior, pieces, scales);
                if (!ok)
                {
                    continue;
                }

                if (requireOpened && !pieces.All(piece => piece == null || IsPieceOpened(info.Template, behavior, piece)))
                {
                    continue;
                }

                var key = BuildSpecKey(
                    info.TemplateId,
                    pieces.Select(piece => piece?.StringId ?? "None").ToArray(),
                    scales);
                if (!keys.Add(key))
                {
                    continue;
                }

                result.Add(new HighValueDesignCandidate
                {
                    Template = info.Template,
                    Entry = entry,
                    Pieces = pieces,
                    Scales = scales,
                    Elements = CreateElements(info, pieces, scales)
                });
                if (result.Count >= maxCandidates)
                {
                    break;
                }
            }

            return result;
        }

        private static bool ResolveEntryToSlots(
            TemplateInfo info,
            HighValueSpecificationEntry entry,
            CraftingCampaignBehavior behavior,
            CraftingPiece[] pieces,
            int[] scales)
        {
            var names = entry.PieceNames ?? new string[0];
            var ids = entry.PieceIds ?? new string[0];
            var entryScales = entry.Scales ?? new int[0];
            var assigned = 0;
            for (var i = 0; i < names.Length; i++)
            {
                var name = (names[i] ?? string.Empty).Trim();
                if (name.Length == 0 || string.Equals(name, "None", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                var id = i < ids.Length ? ids[i] : null;
                var piece = FindPiece(info.Template, id, name);
                if (piece == null)
                {
                    return false;
                }

                var slotIndex = info.SlotTypes.IndexOf(piece.PieceType);
                if (slotIndex < 0)
                {
                    return false;
                }

                pieces[slotIndex] = piece;
                scales[slotIndex] = i < entryScales.Length && entryScales[i] > 0 ? entryScales[i] : 100;
                assigned++;
            }

            return assigned > 0;
        }

        private static CraftingPiece FindPiece(CraftingTemplate template, string id, string name)
        {
            if (template?.Pieces == null)
            {
                return null;
            }

            foreach (var piece in template.Pieces)
            {
                if (piece == null || !piece.IsValid)
                {
                    continue;
                }

                if (!string.IsNullOrWhiteSpace(id)
                    && string.Equals(piece.StringId, id.Trim(), StringComparison.OrdinalIgnoreCase))
                {
                    return piece;
                }

                var pieceName = piece.Name?.ToString() ?? string.Empty;
                if (string.Equals(pieceName, name, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(piece.StringId, name, StringComparison.OrdinalIgnoreCase))
                {
                    return piece;
                }
            }

            return null;
        }

        private static bool MatchesTemplate(HighValueSpecificationEntry entry, string templateIdOrName)
        {
            if (entry == null || string.IsNullOrWhiteSpace(templateIdOrName))
            {
                return false;
            }

            if (string.Equals(entry.TemplateId, templateIdOrName, StringComparison.OrdinalIgnoreCase)
                || string.Equals(entry.TemplateName, templateIdOrName, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            return string.Equals(NormalizeKey(entry.TemplateId), NormalizeKey(templateIdOrName), StringComparison.OrdinalIgnoreCase)
                || string.Equals(NormalizeKey(entry.TemplateName), NormalizeKey(templateIdOrName), StringComparison.OrdinalIgnoreCase);
        }

        private static string NormalizeKey(string value)
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                return string.Empty;
            }

            return new string(value.Where(char.IsLetterOrDigit).ToArray());
        }

        private static List<CraftingTemplate> ReadTemplates()
        {
            var templates = new List<CraftingTemplate>();
            try
            {
                foreach (var template in CraftingTemplate.All)
                {
                    if (template != null && template.BuildOrders != null && template.BuildOrders.Length > 0)
                    {
                        templates.Add(template);
                    }
                }
            }
            catch
            {
            }

            return templates
                .OrderBy(template => template.StringId ?? template.Id.ToString(), StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        private static TemplateInfo BuildTemplateInfo(CraftingTemplate template, CraftingCampaignBehavior behavior)
        {
            var info = new TemplateInfo
            {
                Template = template,
                TemplateId = template.StringId ?? template.Id.ToString(),
                TemplateName = template.TemplateName?.ToString() ?? template.StringId ?? "Weapon"
            };

            if (template.BuildOrders != null)
            {
                foreach (var buildOrder in template.BuildOrders)
                {
                    if (!info.SlotTypes.Contains(buildOrder.PieceType))
                    {
                        info.SlotTypes.Add(buildOrder.PieceType);
                    }
                }
            }

            if (info.SlotTypes.Count == 0)
            {
                return null;
            }

            foreach (var pieceType in info.SlotTypes)
            {
                var all = new List<CraftingPiece>();
                foreach (var piece in template.Pieces ?? Enumerable.Empty<CraftingPiece>())
                {
                    if (piece == null || !piece.IsValid || piece.PieceType != pieceType || piece.IsHiddenOnDesigner)
                    {
                        continue;
                    }

                    all.Add(piece);
                    if (IsPieceOpened(template, behavior, piece))
                    {
                        info.OpenedPieces.Add(piece);
                    }
                }

                all = all
                    .OrderByDescending(PieceHeuristic)
                    .ThenByDescending(piece => piece.PieceTier)
                    .ThenBy(piece => piece.StringId, StringComparer.OrdinalIgnoreCase)
                    .ToList();
                info.AllPieces.Add(all);
                info.UnlockedPieces.Add(all.Where(piece => info.OpenedPieces.Contains(piece)).ToList());
            }

            return info;
        }

        private static bool IsPieceOpened(CraftingTemplate template, CraftingCampaignBehavior behavior, CraftingPiece piece)
        {
            if (piece == null)
            {
                return true;
            }

            try
            {
                return behavior != null ? behavior.IsOpened(piece, template) : piece.IsGivenByDefault;
            }
            catch
            {
                return piece.IsGivenByDefault;
            }
        }

        private static long PieceHeuristic(CraftingPiece piece)
        {
            if (piece == null)
            {
                return 0;
            }

            return ((long)piece.PieceTier * 1000000L)
                + ((long)piece.SwingDamageBonus * 1000L)
                + ((long)piece.ThrustDamageBonus * 1000L)
                + ((long)piece.SwingSpeedBonus * 1000L)
                + ((long)piece.ThrustSpeedBonus * 1000L)
                + ((long)piece.HandlingBonus * 1000L)
                + ((long)piece.AccuracyBonus * 1000L);
        }

        private static bool SamePools(List<List<CraftingPiece>> left, List<List<CraftingPiece>> right)
        {
            if (left == null || right == null || left.Count != right.Count)
            {
                return false;
            }

            for (var i = 0; i < left.Count; i++)
            {
                if (left[i].Count != right[i].Count)
                {
                    return false;
                }

                for (var j = 0; j < left[i].Count; j++)
                {
                    if (!ReferenceEquals(left[i][j], right[i][j]))
                    {
                        return false;
                    }
                }
            }

            return true;
        }

        private static PoolResult SearchPool(
            TemplateInfo info,
            List<List<CraftingPiece>> pools,
            BasicCultureObject culture,
            int budget,
            List<HighValueDesignCandidate> seedCandidates)
        {
            var result = new PoolResult();
            if (pools == null || pools.Count == 0 || pools.Any(pool => pool.Count == 0) || budget <= 0)
            {
                return result;
            }

            var evals = 0;
            var topCandidates = new List<Candidate>();

            Candidate Evaluate(CraftingPiece[] pieces, int[] scales, bool keepTop)
            {
                if (evals >= budget)
                {
                    return null;
                }

                evals++;
                var value = EvaluateCandidate(info, culture, pieces, scales, out var preview, out var tierf);
                if (value <= 0)
                {
                    return null;
                }

                var candidate = new Candidate
                {
                    Info = info,
                    Pieces = (CraftingPiece[])pieces.Clone(),
                    Scales = (int[])scales.Clone(),
                    NativeValue = value,
                    Tierf = tierf,
                    Preview = preview,
                    Unlocked = pieces.All(piece => piece == null || info.OpenedPieces.Contains(piece))
                };
                if (result.Best == null || candidate.NativeValue > result.Best.NativeValue)
                {
                    result.Best = candidate;
                }

                if (keepTop)
                {
                    AddTopCandidate(topCandidates, candidate, MaxComboKeep);
                }

                return candidate;
            }

            bool InPool(CraftingPiece[] pieces)
            {
                for (var i = 0; i < pieces.Length; i++)
                {
                    if (pieces[i] != null && !pools[i].Contains(pieces[i]))
                    {
                        return false;
                    }
                }

                return true;
            }

            // 1) Reuse prior catalog / observed seeds before any broad sampling.
            foreach (var seed in seedCandidates ?? new List<HighValueDesignCandidate>())
            {
                if (evals >= budget)
                {
                    break;
                }

                if (seed.Pieces == null || seed.Pieces.Length != pools.Count || !InPool(seed.Pieces))
                {
                    continue;
                }

                var scales = seed.Scales != null && seed.Scales.Length == pools.Count
                    ? (int[])seed.Scales.Clone()
                    : Enumerable.Repeat(100, pools.Count).ToArray();
                Evaluate(seed.Pieces, scales, true);
                if (evals < budget)
                {
                    Evaluate(seed.Pieces, Enumerable.Repeat(100, pools.Count).ToArray(), true);
                }
            }

            // 2) Coordinate ascent over pieces at the neutral scale, from the heuristic top
            //    and from every reusable seed. This finds strong combinations cheaply.
            var starts = new List<CraftingPiece[]>();
            starts.Add(pools.Select(pool => pool[0]).ToArray());
            foreach (var seed in seedCandidates ?? new List<HighValueDesignCandidate>())
            {
                if (seed.Pieces != null && seed.Pieces.Length == pools.Count && InPool(seed.Pieces))
                {
                    starts.Add((CraftingPiece[])seed.Pieces.Clone());
                }
            }

            foreach (var start in starts.Distinct(new PieceVectorComparer()).Take(4))
            {
                if (evals >= budget)
                {
                    break;
                }

                var current = (CraftingPiece[])start.Clone();
                var neutral = Enumerable.Repeat(100, pools.Count).ToArray();
                var currentCandidate = Evaluate(current, neutral, true);
                if (currentCandidate == null)
                {
                    continue;
                }

                for (var pass = 0; pass < 2 && evals < budget; pass++)
                {
                    var improved = false;
                    for (var slot = 0; slot < pools.Count && evals < budget; slot++)
                    {
                        var bestPiece = current[slot];
                        var bestCandidate = currentCandidate;
                        foreach (var piece in pools[slot])
                        {
                            if (ReferenceEquals(piece, current[slot]) || evals >= budget)
                            {
                                continue;
                            }

                            var trial = (CraftingPiece[])current.Clone();
                            trial[slot] = piece;
                            var candidate = Evaluate(trial, neutral, true);
                            if (candidate != null && candidate.NativeValue > bestCandidate.NativeValue)
                            {
                                bestCandidate = candidate;
                                bestPiece = piece;
                            }
                        }

                        if (!ReferenceEquals(bestPiece, current[slot]))
                        {
                            current[slot] = bestPiece;
                            currentCandidate = bestCandidate;
                            improved = true;
                        }
                    }

                    if (!improved)
                    {
                        break;
                    }
                }
            }

            // 3) High-volume piece combination sampling: first the top-4 pieces per slot,
            //    then deterministic coverage of the full piece pools up to the combo budget.
            var comboBudget = Math.Max(evals, Math.Min(budget, evals + Math.Max(0, budget - evals) * 2 / 3));
            var topCounts = pools.Select(pool => Math.Min(4, pool.Count)).ToArray();
            var indices = new int[pools.Count];
            var topProduct = 1L;
            foreach (var count in topCounts)
            {
                topProduct *= Math.Max(1, count);
                if (topProduct > 100000)
                {
                    break;
                }
            }

            while (evals < comboBudget && topProduct <= 100000)
            {
                var pieces = new CraftingPiece[pools.Count];
                for (var slot = 0; slot < pools.Count; slot++)
                {
                    pieces[slot] = pools[slot][indices[slot]];
                }

                Evaluate(pieces, Enumerable.Repeat(100, pools.Count).ToArray(), true);

                var inc = pools.Count - 1;
                while (inc >= 0)
                {
                    indices[inc]++;
                    if (indices[inc] < topCounts[inc])
                    {
                        break;
                    }

                    indices[inc] = 0;
                    inc--;
                }

                if (inc < 0)
                {
                    break;
                }
            }

            var randomIndex = 0;
            while (evals < comboBudget)
            {
                var pieces = new CraftingPiece[pools.Count];
                for (var slot = 0; slot < pools.Count; slot++)
                {
                    pieces[slot] = pools[slot][DeterministicIndex(info.TemplateId + ":piece", randomIndex, slot, pools[slot].Count)];
                }

                Evaluate(pieces, Enumerable.Repeat(100, pools.Count).ToArray(), true);
                randomIndex++;
            }

            // 4) Slider sweep: coordinate ascent on every slot in 60..140 step 5 for the top
            //    combinations, followed by deterministic random slider samples with any
            //    remaining budget.
            if (result.Best != null)
            {
                AddTopCandidate(topCandidates, result.Best, MaxComboKeep);
            }

            var sliderSeeds = topCandidates.Take(8).ToList();
            foreach (var combo in sliderSeeds)
            {
                if (evals >= budget)
                {
                    break;
                }

                var pieces = (CraftingPiece[])combo.Pieces.Clone();
                var scales = (int[])combo.Scales.Clone();
                var currentCandidate = combo;
                var uniform = new[] { 60, 80, 120, 140 };
                foreach (var scale in uniform)
                {
                    if (evals >= budget)
                    {
                        break;
                    }

                    Evaluate(pieces, Enumerable.Repeat(scale, pieces.Length).ToArray(), true);
                }

                for (var pass = 0; pass < ScalePasses && evals < budget; pass++)
                {
                    var improved = false;
                    for (var slot = 0; slot < pieces.Length && evals < budget; slot++)
                    {
                        var bestScale = scales[slot];
                        var bestCandidate = currentCandidate;
                        for (var scale = MinScalePercent; scale <= MaxScalePercent && evals < budget; scale += ScaleStep)
                        {
                            if (scale == scales[slot])
                            {
                                continue;
                            }

                            var trialScales = (int[])scales.Clone();
                            trialScales[slot] = scale;
                            var candidate = Evaluate(pieces, trialScales, true);
                            if (candidate != null && candidate.NativeValue > bestCandidate.NativeValue)
                            {
                                bestCandidate = candidate;
                                bestScale = scale;
                            }
                        }

                        if (bestScale != scales[slot])
                        {
                            scales[slot] = bestScale;
                            currentCandidate = bestCandidate;
                            improved = true;
                        }
                    }

                    if (!improved)
                    {
                        break;
                    }
                }
            }

            var sliderIndex = 0;
            while (evals < budget && topCandidates.Count > 0 && sliderIndex < 5000)
            {
                var combo = topCandidates[sliderIndex % topCandidates.Count];
                var slots = combo.Pieces.Length;
                var scales = new int[slots];
                var options = ((MaxScalePercent - MinScalePercent) / ScaleStep) + 1;
                for (var slot = 0; slot < slots; slot++)
                {
                    scales[slot] = MinScalePercent + ScaleStep * DeterministicIndex(info.TemplateId + ":slider", sliderIndex, slot, options);
                }

                Evaluate(combo.Pieces, scales, true);
                sliderIndex++;
            }

            result.Evaluations = evals;
            result.TopCandidates = topCandidates;
            return result;
        }

        private static int EvaluateCandidate(
            TemplateInfo info,
            BasicCultureObject culture,
            CraftingPiece[] pieces,
            int[] scales,
            out ItemObject preview,
            out float tierf)
        {
            preview = null;
            tierf = 0f;
            try
            {
                var name = new TextObject("{=uZhHh7pm}Crafted {CURR_TEMPLATE_NAME}");
                name.SetTextVariable("CURR_TEMPLATE_NAME", info.Template.TemplateName);
                var elements = CreateElements(info, pieces, scales);
                var design = new WeaponDesign(info.Template, name, elements, info.TemplateId + "_highval_eval");
                Crafting.GenerateItem(design, name, culture, info.Template.ItemModifierGroup, ref preview, null);
                if (preview == null)
                {
                    return 0;
                }

                tierf = preview.Tierf;
                return preview.Value;
            }
            catch
            {
                return 0;
            }
        }

        private static WeaponDesignElement[] CreateElements(TemplateInfo info, CraftingPiece[] pieces, int[] scales)
        {
            var elements = new WeaponDesignElement[SlotCount];
            for (var i = 0; i < SlotCount; i++)
            {
                elements[i] = WeaponDesignElement.GetInvalidPieceForType((CraftingPiece.PieceTypes)i);
            }

            for (var slot = 0; slot < info.SlotTypes.Count; slot++)
            {
                var piece = pieces != null && slot < pieces.Length ? pieces[slot] : null;
                if (piece == null)
                {
                    continue;
                }

                var scale = scales != null && slot < scales.Length && scales[slot] > 0 ? scales[slot] : 100;
                elements[(int)info.SlotTypes[slot]] = WeaponDesignElement.CreateUsablePiece(piece, scale);
            }

            return elements;
        }

        private static void AddTopCandidate(List<Candidate> top, Candidate candidate, int max)
        {
            if (top == null || candidate == null || candidate.NativeValue <= 0)
            {
                return;
            }

            if (top.Any(existing => SameSpecification(existing.Pieces, existing.Scales, candidate.Pieces, candidate.Scales)))
            {
                return;
            }

            top.Add(candidate);
            top.Sort((left, right) => right.NativeValue.CompareTo(left.NativeValue));
            if (top.Count > max)
            {
                top.RemoveRange(max, top.Count - max);
            }
        }

        private static bool SameSpecification(CraftingPiece[] leftPieces, int[] leftScales, CraftingPiece[] rightPieces, int[] rightScales)
        {
            if (leftPieces == null || rightPieces == null || leftPieces.Length != rightPieces.Length)
            {
                return false;
            }

            for (var i = 0; i < leftPieces.Length; i++)
            {
                if (!ReferenceEquals(leftPieces[i], rightPieces[i]))
                {
                    return false;
                }
            }

            if (leftScales == null || rightScales == null || leftScales.Length != rightScales.Length)
            {
                return false;
            }

            for (var i = 0; i < leftScales.Length; i++)
            {
                if (leftScales[i] != rightScales[i])
                {
                    return false;
                }
            }

            return true;
        }

        private static int DeterministicIndex(string seed, int index, int slot, int count)
        {
            if (count <= 1)
            {
                return 0;
            }

            unchecked
            {
                var hash = 17;
                if (!string.IsNullOrEmpty(seed))
                {
                    foreach (var ch in seed)
                    {
                        hash = hash * 31 + ch;
                    }
                }

                hash = hash * 31 + index;
                hash = hash * 31 + slot;
                var value = hash & 0x7fffffff;
                return value % count;
            }
        }

        private static HighValueSpecificationEntry EnrichCandidate(TemplateInfo info, Candidate candidate, int observedValue, string source)
        {
            if (info == null || candidate == null)
            {
                return null;
            }

            var entry = new HighValueSpecificationEntry
            {
                TemplateId = info.TemplateId,
                TemplateName = info.TemplateName,
                PieceNames = candidate.Pieces.Select(piece => piece?.Name?.ToString() ?? piece?.StringId ?? "None").ToArray(),
                PieceIds = candidate.Pieces.Select(piece => piece?.StringId ?? string.Empty).ToArray(),
                Scales = candidate.Scales != null ? (int[])candidate.Scales.Clone() : new int[0],
                NativeValue = candidate.NativeValue,
                ObservedValue = observedValue,
                Tierf = candidate.Tierf,
                Unlocked = candidate.Unlocked,
                Source = source ?? "sampled",
                Evaluations = 1
            };

            try
            {
                var town = WeaponValuationService.CurrentTown() ?? Settlement.CurrentSettlement;
                var valuation = WeaponValuationService.Describe(candidate.Preview, town, MobileParty.MainParty);
                entry.BaselineSellPrice = WeaponValuationService.ReadBaselineSellPrice(candidate.Preview, MobileParty.MainParty);
                entry.SettlementSellPrice = valuation.SellPrice;
                entry.SellSource = valuation.SellSource;
                entry.SettlementName = valuation.SettlementName;
                entry.SellRatio = valuation.SellRatio;
            }
            catch
            {
            }

            try
            {
                var smithingModel = Campaign.Current?.Models?.SmithingModel;
                if (smithingModel != null)
                {
                    var name = new TextObject("{=uZhHh7pm}Crafted {CURR_TEMPLATE_NAME}");
                    name.SetTextVariable("CURR_TEMPLATE_NAME", info.Template.TemplateName);
                    var elements = CreateElements(info, candidate.Pieces, candidate.Scales);
                    var design = new WeaponDesign(info.Template, name, elements, info.TemplateId + "_highval_enrich");
                    entry.Difficulty = smithingModel.CalculateWeaponDesignDifficulty(design);
                    var costs = smithingModel.GetSmithingCostsForWeaponDesign(design);
                    entry.MaterialCost = SumMaterialCost(costs, smithingModel);
                }
            }
            catch
            {
            }

            entry.ValuePerMaterial = entry.MaterialCost > 0 ? (float)entry.NativeValue / entry.MaterialCost : 0f;
            entry.ValuePerDifficulty = entry.Difficulty > 0 ? (float)entry.NativeValue / entry.Difficulty : 0f;
            return entry;
        }

        private static int SumMaterialCost(int[] costs, TaleWorlds.CampaignSystem.ComponentInterfaces.SmithingModel model)
        {
            if (costs == null || model == null)
            {
                return 0;
            }

            var total = 0;
            var limit = Math.Min(costs.Length, (int)CraftingMaterials.NumCraftingMats);
            for (var i = 0; i < limit; i++)
            {
                var amount = Math.Abs(costs[i]);
                if (amount <= 0)
                {
                    continue;
                }

                var material = (CraftingMaterials)i;
                var item = model.GetCraftingMaterialItem(material);
                var unitValue = item != null && item.Value > 0 ? item.Value : HeuristicMaterialUnitValue(material);
                total += amount * unitValue;
            }

            return total;
        }

        private static int HeuristicMaterialUnitValue(CraftingMaterials material)
        {
            switch (material)
            {
                case CraftingMaterials.IronOre: return 25;
                case CraftingMaterials.Iron1: return 40;
                case CraftingMaterials.Iron2: return 75;
                case CraftingMaterials.Iron3: return 120;
                case CraftingMaterials.Iron4: return 220;
                case CraftingMaterials.Iron5: return 350;
                case CraftingMaterials.Iron6: return 500;
                case CraftingMaterials.Wood: return 15;
                case CraftingMaterials.Charcoal: return 20;
                default: return 50;
            }
        }

        private static BasicCultureObject ResolveCulture(Hero hero)
        {
            try
            {
                return Settlement.CurrentSettlement?.Culture ?? hero?.Culture ?? Hero.MainHero?.Culture;
            }
            catch
            {
                return null;
            }
        }

        private static void ParseArguments(List<string> arguments, out int maxEvaluations, out int topCount)
        {
            maxEvaluations = DefaultMaxEvaluations;
            topCount = DefaultTopCount;
            if (arguments == null)
            {
                return;
            }

            if (arguments.Count > 0 && int.TryParse(arguments[0], NumberStyles.Integer, Invariant, out var parsedEvaluations))
            {
                maxEvaluations = ClampEvaluations(parsedEvaluations);
            }

            if (arguments.Count > 1 && int.TryParse(arguments[1], NumberStyles.Integer, Invariant, out var parsedTop))
            {
                topCount = ClampTopCount(parsedTop);
            }
        }

        private static int ClampEvaluations(int value)
        {
            if (value <= 0)
            {
                return DefaultMaxEvaluations;
            }

            return Math.Min(MaxEvaluationsLimit, Math.Max(100, value));
        }

        private static int ClampTopCount(int value)
        {
            if (value <= 0)
            {
                return DefaultTopCount;
            }

            return Math.Min(MaxTopCount, Math.Max(1, value));
        }

        private static List<HighValueSpecificationEntry> LoadCatalogEntries()
        {
            var entries = new List<HighValueSpecificationEntry>();
            try
            {
                if (!File.Exists(ReportPath))
                {
                    return entries;
                }

                var text = File.ReadAllText(ReportPath);
                var start = text.IndexOf("\"catalogEntries\": [", StringComparison.Ordinal);
                if (start < 0)
                {
                    return entries;
                }

                var lines = text.Substring(start).Split('\n');
                for (var i = 1; i < lines.Length; i++)
                {
                    var trimmed = lines[i].Trim();
                    if (trimmed.StartsWith("]", StringComparison.Ordinal))
                    {
                        break;
                    }

                    if (!trimmed.StartsWith("{", StringComparison.Ordinal))
                    {
                        continue;
                    }

                    var entry = ParseEntryLine(trimmed);
                    if (entry != null && !string.IsNullOrWhiteSpace(entry.TemplateId))
                    {
                        entries.Add(entry);
                    }
                }
            }
            catch
            {
            }

            return entries;
        }

        private static HighValueSpecificationEntry ParseEntryLine(string json)
        {
            try
            {
                return new HighValueSpecificationEntry
                {
                    Rank = ReadInt(json, "rank"),
                    TemplateId = ReadString(json, "templateId"),
                    TemplateName = ReadString(json, "templateName"),
                    PieceNames = ReadStringArray(json, "pieceNames"),
                    PieceIds = ReadStringArray(json, "pieceIds"),
                    Scales = ReadIntArray(json, "scales"),
                    NativeValue = ReadInt(json, "nativeValue"),
                    ObservedValue = ReadInt(json, "observedValue"),
                    Tierf = ReadFloat(json, "tierf"),
                    BaselineSellPrice = ReadInt(json, "baselineSellPrice"),
                    SettlementSellPrice = ReadInt(json, "settlementSellPrice"),
                    SellSource = ReadString(json, "sellSource"),
                    SettlementName = ReadString(json, "settlementName"),
                    SellRatio = ReadFloat(json, "sellRatio"),
                    MaterialCost = ReadInt(json, "materialCost"),
                    Difficulty = ReadInt(json, "difficulty"),
                    ValuePerMaterial = ReadFloat(json, "valuePerMaterial"),
                    ValuePerDifficulty = ReadFloat(json, "valuePerDifficulty"),
                    Unlocked = ReadBool(json, "unlocked"),
                    Source = ReadString(json, "source"),
                    Evaluations = ReadInt(json, "evaluations")
                };
            }
            catch
            {
                return null;
            }
        }

        private static List<HighValueSpecificationEntry> MergeEntries(
            List<HighValueSpecificationEntry> first,
            List<HighValueSpecificationEntry> second)
        {
            var byKey = new Dictionary<string, HighValueSpecificationEntry>(StringComparer.OrdinalIgnoreCase);
            void AddEntry(HighValueSpecificationEntry entry)
            {
                if (entry == null || string.IsNullOrWhiteSpace(entry.TemplateId))
                {
                    return;
                }

                var key = BuildEntryKey(entry);
                if (!byKey.TryGetValue(key, out var existing))
                {
                    byKey[key] = entry;
                    return;
                }

                var existingScore = existing.NativeValue > 0 ? existing.NativeValue : existing.ObservedValue;
                var newScore = entry.NativeValue > 0 ? entry.NativeValue : entry.ObservedValue;
                if (newScore > existingScore
                    || (newScore == existingScore && entry.MaterialCost > 0 && existing.MaterialCost <= 0))
                {
                    byKey[key] = entry;
                }
            }

            foreach (var entry in first ?? new List<HighValueSpecificationEntry>())
            {
                AddEntry(entry);
            }

            foreach (var entry in second ?? new List<HighValueSpecificationEntry>())
            {
                AddEntry(entry);
            }

            return byKey.Values.ToList();
        }

        private static string BuildEntryKey(HighValueSpecificationEntry entry)
        {
            var ids = entry.PieceIds != null && entry.PieceIds.Length > 0 && entry.PieceIds.Any(id => !string.IsNullOrWhiteSpace(id))
                ? entry.PieceIds
                : entry.PieceNames;
            return BuildSpecKey(entry.TemplateId, ids ?? new string[0], entry.Scales ?? new int[0]);
        }

        private static string BuildSpecKey(string templateId, string[] pieceIds, int[] scales)
        {
            return (templateId ?? string.Empty) + "|" +
                string.Join(",", pieceIds ?? new string[0]) + "|" +
                string.Join(",", (scales ?? new int[0]).Select(value => value.ToString(Invariant)));
        }

        private static void WriteReport(
            string source,
            int maxEvaluations,
            int topCount,
            DateTime startedUtc,
            TimeSpan elapsed,
            int evaluations,
            Dictionary<string, int> observedByTemplate,
            List<TemplateResult> templateResults,
            List<HighValueSpecificationEntry> catalogEntries,
            List<HighValueSpecificationEntry> topSpecs,
            List<HighValueSpecificationEntry> bestByTemplate,
            List<HighValueSpecificationEntry> bestUnlockedByTemplate,
            Dictionary<string, int> bestValueByTemplate,
            int observedBestValue,
            int sampledBestValue,
            bool improved)
        {
            lock (Sync)
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": " + Quote(Schema) + ",");
                sb.AppendLine("  \"generatedUtc\": " + Quote(DateTime.UtcNow.ToString("o", Invariant)) + ",");
                sb.AppendLine("  \"startedUtc\": " + Quote(startedUtc.ToString("o", Invariant)) + ",");
                sb.AppendLine("  \"source\": " + Quote(source ?? ConsoleCommand) + ",");
                sb.AppendLine("  \"consoleCommand\": " + Quote(ConsoleCommand) + ",");
                sb.AppendLine("  \"reportFile\": " + Quote(ReportFileName) + ",");
                sb.AppendLine("  \"readOnly\": true,");
                sb.AppendLine("  \"maxEvaluations\": " + maxEvaluations + ",");
                sb.AppendLine("  \"evaluations\": " + evaluations + ",");
                sb.AppendLine("  \"topCount\": " + topCount + ",");
                sb.AppendLine("  \"templatesSampled\": " + templateResults.Count + ",");
                sb.AppendLine("  \"elapsedMs\": " + (long)elapsed.TotalMilliseconds + ",");
                sb.AppendLine("  \"scaleRule\": { \"min\": " + MinScalePercent + ", \"max\": " + MaxScalePercent + ", \"step\": " + ScaleStep + ", \"passes\": " + ScalePasses + " },");
                sb.AppendLine("  \"formulaRule\": " + Quote(FormulaRule) + ",");
                sb.AppendLine("  \"valuationRule\": " + Quote(WeaponValuationService.Rule) + ",");
                sb.AppendLine("  \"reconciliation\": {");
                sb.AppendLine("    \"observedSeedCount\": " + HighValueSpecificationSeedCatalog.All.Count + ",");
                sb.AppendLine("    \"observedBestValue\": " + observedBestValue + ",");
                sb.AppendLine("    \"sampledBestValue\": " + sampledBestValue + ",");
                sb.AppendLine("    \"catalogEntries\": " + catalogEntries.Count + ",");
                sb.AppendLine("    \"improvedOverObserved\": " + (improved ? "true" : "false") + ",");
                sb.AppendLine("    \"formulaMetrics\": [\"nativeValue\", \"baselineSellPrice\", \"settlementSellPrice\", \"materialCost\", \"difficulty\", \"valuePerMaterial\", \"valuePerDifficulty\"],");
                sb.AppendLine("    \"observedBestByTemplate\": [" + string.Join(", ", observedByTemplate.Select(pair => "{ \"templateId\": " + Quote(pair.Key) + ", \"value\": " + pair.Value + " }")) + "],");
                sb.AppendLine("    \"bestValueByTemplate\": {" + string.Join(", ", bestValueByTemplate.Select(pair => Quote(pair.Key) + ": " + pair.Value)) + "}");
                sb.AppendLine("  },");
                sb.AppendLine("  \"templates\": [");
                for (var i = 0; i < templateResults.Count; i++)
                {
                    var t = templateResults[i];
                    sb.Append("    { \"templateId\": ").Append(Quote(t.Info.TemplateId));
                    sb.Append(", \"templateName\": ").Append(Quote(t.Info.TemplateName));
                    sb.Append(", \"slots\": ").Append(t.Info.SlotTypes.Count);
                    sb.Append(", \"evaluations\": ").Append(t.Evaluations);
                    sb.Append(", \"observedValue\": ").Append(t.ObservedValue);
                    sb.Append(", \"bestAll\": ").Append(t.BestAll != null ? EntryJson(t.BestAll) : "null");
                    sb.Append(", \"bestUnlocked\": ").Append(t.BestUnlocked != null ? EntryJson(t.BestUnlocked) : "null");
                    sb.AppendLine(i + 1 < templateResults.Count ? " }," : " }");
                }

                sb.AppendLine("  ],");
                WriteEntryArray(sb, "bestByTemplate", bestByTemplate);
                WriteEntryArray(sb, "bestUnlockedByTemplate", bestUnlockedByTemplate);
                WriteEntryArray(sb, "topSpecs", topSpecs);
                WriteEntryArray(sb, "catalogEntries", catalogEntries, last: true);
                sb.AppendLine("}");

                var dir = Path.GetDirectoryName(ReportPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                File.WriteAllText(ReportPath, sb.ToString(), new UTF8Encoding(false));
            }
        }

        private static void WriteEntryArray(StringBuilder sb, string name, List<HighValueSpecificationEntry> entries, bool last = false)
        {
            sb.AppendLine("  " + Quote(name) + ": [");
            var list = entries ?? new List<HighValueSpecificationEntry>();
            for (var i = 0; i < list.Count; i++)
            {
                sb.Append("    ").Append(EntryJson(list[i]));
                sb.AppendLine(i + 1 < list.Count ? "," : string.Empty);
            }

            sb.AppendLine(last ? "  ]" : "  ],");
        }

        private static string EntryJson(HighValueSpecificationEntry entry)
        {
            if (entry == null)
            {
                return "null";
            }

            return "{"
                + "\"rank\": " + entry.Rank
                + ", \"templateId\": " + Quote(entry.TemplateId)
                + ", \"templateName\": " + Quote(entry.TemplateName)
                + ", \"pieceNames\": " + StringArrayJson(entry.PieceNames)
                + ", \"pieceIds\": " + StringArrayJson(entry.PieceIds)
                + ", \"scales\": " + IntArrayJson(entry.Scales)
                + ", \"nativeValue\": " + entry.NativeValue
                + ", \"observedValue\": " + entry.ObservedValue
                + ", \"tierf\": " + entry.Tierf.ToString("0.###", Invariant)
                + ", \"baselineSellPrice\": " + entry.BaselineSellPrice
                + ", \"settlementSellPrice\": " + entry.SettlementSellPrice
                + ", \"sellSource\": " + Quote(entry.SellSource)
                + ", \"settlementName\": " + Quote(entry.SettlementName)
                + ", \"sellRatio\": " + entry.SellRatio.ToString("0.####", Invariant)
                + ", \"materialCost\": " + entry.MaterialCost
                + ", \"difficulty\": " + entry.Difficulty
                + ", \"valuePerMaterial\": " + entry.ValuePerMaterial.ToString("0.####", Invariant)
                + ", \"valuePerDifficulty\": " + entry.ValuePerDifficulty.ToString("0.####", Invariant)
                + ", \"unlocked\": " + (entry.Unlocked ? "true" : "false")
                + ", \"source\": " + Quote(entry.Source)
                + ", \"evaluations\": " + entry.Evaluations
                + "}";
        }

        private static string StringArrayJson(string[] values)
        {
            if (values == null || values.Length == 0)
            {
                return "[]";
            }

            return "[" + string.Join(", ", values.Select(Quote)) + "]";
        }

        private static string IntArrayJson(int[] values)
        {
            if (values == null || values.Length == 0)
            {
                return "[]";
            }

            return "[" + string.Join(", ", values.Select(value => value.ToString(Invariant))) + "]";
        }

        private static string BuildConsoleText(
            List<HighValueSpecificationEntry> topSpecs,
            int templates,
            int evaluations,
            TimeSpan elapsed,
            int observedBestValue,
            int sampledBestValue,
            bool improved,
            int catalogEntries)
        {
            var sb = new StringBuilder();
            sb.AppendLine("[TBG] High-value weapon specification reconciliation (read-only)");
            sb.AppendLine("Evaluated " + evaluations + " design/slider sample(s) across " + templates + " template(s) in " +
                elapsed.TotalSeconds.ToString("0.0", Invariant) + "s; catalog entries " + catalogEntries + ".");
            sb.AppendLine("Observed seed best Worth " + observedBestValue + " | reconciled best Worth " + sampledBestValue +
                " | improved over observed: " + (improved ? "yes" : "no"));
            sb.AppendLine("Top specifications:");
            var rank = 1;
            foreach (var entry in (topSpecs ?? new List<HighValueSpecificationEntry>()).Take(10))
            {
                sb.AppendLine("  " + rank + ". " + (entry.TemplateName ?? entry.TemplateId) +
                    " | Worth " + entry.NativeValue +
                    " | tierf " + entry.Tierf.ToString("0.###", Invariant) +
                    " | sell " + (entry.SettlementSellPrice > 0 ? entry.SettlementSellPrice : entry.BaselineSellPrice) +
                    " | material " + entry.MaterialCost +
                    " | difficulty " + entry.Difficulty +
                    " | pieces " + string.Join("+", entry.PieceNames ?? new string[0]) +
                    " | size " + string.Join("/", entry.Scales ?? new int[0]));
                rank++;
            }

            sb.AppendLine("Report/catalog: " + ReportFileName);
            return sb.ToString();
        }

        private static string Quote(string value)
        {
            if (value == null)
            {
                return "null";
            }

            return "\"" + value
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n")
                .Replace("\t", "\\t") + "\"";
        }

        private static string ReadString(string json, string key)
        {
            var match = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"");
            if (!match.Success)
            {
                return null;
            }

            return Regex.Unescape(match.Groups[1].Value);
        }

        private static bool ReadBool(string json, string key)
        {
            var match = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*(true|false)", RegexOptions.IgnoreCase);
            return match.Success && string.Equals(match.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
        }

        private static int ReadInt(string json, string key)
        {
            var match = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*(-?\\d+)");
            return match.Success && int.TryParse(match.Groups[1].Value, NumberStyles.Integer, Invariant, out var value) ? value : 0;
        }

        private static float ReadFloat(string json, string key)
        {
            var match = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*(-?\\d+(?:\\.\\d+)?)");
            return match.Success && float.TryParse(match.Groups[1].Value, NumberStyles.Float, Invariant, out var value) ? value : 0f;
        }

        private static string[] ReadStringArray(string json, string key)
        {
            var match = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\\[([^\\]]*)\\]");
            if (!match.Success)
            {
                return new string[0];
            }

            var values = new List<string>();
            foreach (Match item in Regex.Matches(match.Groups[1].Value, "\"((?:\\\\.|[^\"\\\\])*)\""))
            {
                values.Add(Regex.Unescape(item.Groups[1].Value));
            }

            return values.ToArray();
        }

        private static int[] ReadIntArray(string json, string key)
        {
            var match = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\\[([^\\]]*)\\]");
            if (!match.Success)
            {
                return new int[0];
            }

            var values = new List<int>();
            foreach (Match item in Regex.Matches(match.Groups[1].Value, "-?\\d+"))
            {
                if (int.TryParse(item.Value, NumberStyles.Integer, Invariant, out var value))
                {
                    values.Add(value);
                }
            }

            return values.ToArray();
        }

        private sealed class TemplateInfo
        {
            public CraftingTemplate Template { get; set; }
            public string TemplateId { get; set; }
            public string TemplateName { get; set; }
            public List<CraftingPiece.PieceTypes> SlotTypes { get; } = new List<CraftingPiece.PieceTypes>();
            public List<List<CraftingPiece>> AllPieces { get; } = new List<List<CraftingPiece>>();
            public List<List<CraftingPiece>> UnlockedPieces { get; } = new List<List<CraftingPiece>>();
            public HashSet<CraftingPiece> OpenedPieces { get; } = new HashSet<CraftingPiece>();
        }

        private sealed class Candidate
        {
            public TemplateInfo Info { get; set; }
            public CraftingPiece[] Pieces { get; set; }
            public int[] Scales { get; set; }
            public int NativeValue { get; set; }
            public float Tierf { get; set; }
            public bool Unlocked { get; set; }
            public ItemObject Preview { get; set; }
            public string Source { get; set; }
        }

        private sealed class PoolResult
        {
            public int Evaluations { get; set; }
            public Candidate Best { get; set; }
            public List<Candidate> TopCandidates { get; set; } = new List<Candidate>();
        }

        private sealed class TemplateResult
        {
            public TemplateInfo Info { get; set; }
            public PoolResult AllPool { get; set; }
            public PoolResult UnlockedPool { get; set; }
            public int Evaluations { get; set; }
            public int ObservedValue { get; set; }
            public HighValueSpecificationEntry BestAll { get; set; }
            public HighValueSpecificationEntry BestUnlocked { get; set; }
        }

        private sealed class PieceVectorComparer : IEqualityComparer<CraftingPiece[]>
        {
            public bool Equals(CraftingPiece[] x, CraftingPiece[] y)
            {
                if (x == null || y == null || x.Length != y.Length)
                {
                    return false;
                }

                for (var i = 0; i < x.Length; i++)
                {
                    if (!ReferenceEquals(x[i], y[i]))
                    {
                        return false;
                    }
                }

                return true;
            }

            public int GetHashCode(CraftingPiece[] obj)
            {
                if (obj == null)
                {
                    return 0;
                }

                unchecked
                {
                    var hash = 17;
                    foreach (var piece in obj)
                    {
                        hash = hash * 31 + (piece == null ? 0 : piece.GetHashCode());
                    }

                    return hash;
                }
            }
        }
    }
}
