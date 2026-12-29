using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.Forge
{
    public sealed class CompanionSmithingQueueEntry
    {
        public string HeroName { get; set; }
        public bool IsMainHero { get; set; }
        public bool InParty { get; set; }
        public bool EligibleForSmithing { get; set; }
        public bool VisibleInSmithy { get; set; }
        public int CraftingSkill { get; set; }
        public int Stamina { get; set; }
        public int MaxStamina { get; set; }
        public int StaminaPercent { get; set; }
        public bool CraftingRecordInitialized { get; set; }
        public string BlockedReason { get; set; }
    }

    public sealed class CompanionSmithingQueueReport
    {
        public string GeneratedUtc { get; set; }
        public string Source { get; set; }
        public string Status { get; set; }
        public string Detail { get; set; }
        public bool PatchApplied { get; set; }
        public string SmithyContext { get; set; }
        public CompanionSmithingQueueEntry MainHero { get; set; }
        public List<CompanionSmithingQueueEntry> Companions { get; set; } = new List<CompanionSmithingQueueEntry>();
        public List<string> MissingFromNative { get; set; } = new List<string>();
        public int NativeAvailableCount { get; set; }
        public int QueueAvailableCount { get; set; }
        public int RecordsInitializedThisRun { get; set; }
        public string ActiveCraftingHero { get; set; }
    }

    /// <summary>
    /// Guarantees that the smithy hero queue exposes every living hero in the player's party,
    /// including companions whose roster entry is not flagged as a hero or who have never had
    /// a CraftingCampaignBehavior.HeroCraftingRecord created. It never grants stamina, items,
    /// materials or gold; records are initialized through the game's normal crafting API.
    /// </summary>
    public static class CompanionSmithingQueueService
    {
        public const string SyncQueueCommand = "SyncCompanionSmithingQueue";
        public const string ShowQueueCommand = "ShowCompanionSmithingQueue";
        public const string ReportFileName = "BlacksmithGuild_CompanionSmithingQueue.json";

        private static string _lastFailReason;

        public static string LastFailReason => _lastFailReason;

        public static string ReportPath => Path.Combine(BasePath.Name, ReportFileName);

        public static List<Hero> GetPartyHeroesForCrafting()
        {
            var heroes = new List<Hero>();
            var seen = new HashSet<Hero>();

            AddRosterHeroes(heroes, seen);
            AddLivingPartyHeroes(heroes, seen);

            var mainHero = Hero.MainHero;
            if (IsEligibleHero(mainHero))
            {
                AddUnique(heroes, seen, mainHero);
            }

            return heroes;
        }

        /// <summary>
        /// The smiths the algorithm may use: the same list the smithy screen offers (the native
        /// Helpers.CraftingHelper.GetAvailableHeroesForCrafting list, which our postfix reconciles)
        /// merged with every living, non-prisoner hero in the main party. The loop and the planner
        /// never invent a narrower availability contract: if a hero is selectable at the smithy,
        /// the loop sees that hero's stamina and spends it before any wait begins.
        /// </summary>
        public static List<Hero> GetSmithyAvailableHeroes()
        {
            var heroes = new List<Hero>();
            var seen = new HashSet<Hero>();
            try
            {
                var helperType = HarmonyLib.AccessTools.TypeByName("Helpers.CraftingHelper");
                var method = helperType?.GetMethod(
                    "GetAvailableHeroesForCrafting",
                    BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static);
                if (method != null)
                {
                    var result = method.Invoke(null, null) as System.Collections.IEnumerable;
                    if (result != null)
                    {
                        foreach (var item in result)
                        {
                            var hero = item as Hero;
                            if (IsEligibleHero(hero))
                            {
                                AddUnique(heroes, seen, hero);
                            }
                        }
                    }
                }
            }
            catch
            {
            }

            foreach (var hero in GetPartyHeroesForCrafting())
            {
                AddUnique(heroes, seen, hero);
            }

            return heroes;
        }

        public static IEnumerable<Hero> ReconcileAvailableHeroes(IEnumerable<Hero> original)
        {
            if (original == null)
            {
                return GetPartyHeroesForCrafting();
            }

            try
            {
                var merged = new List<Hero>();
                var seen = new HashSet<Hero>();

                foreach (var hero in original)
                {
                    if (hero != null && seen.Add(hero))
                    {
                        merged.Add(hero);
                    }
                }

                foreach (var hero in GetPartyHeroesForCrafting())
                {
                    if (seen.Add(hero))
                    {
                        merged.Add(hero);
                    }
                }

                EnsureCraftingRecords(merged);
                return merged;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG SMITHING] Companion queue reconcile failed: {ex.Message}", showInGame: false);
                return original;
            }
        }

        public static void EnsureCraftingRecords(IEnumerable<Hero> heroes)
        {
            if (heroes == null)
            {
                return;
            }

            foreach (var hero in heroes)
            {
                if (hero == null)
                {
                    continue;
                }

                try
                {
                    SmithingStaminaReader.TryReadStamina(hero, out _, out _);
                }
                catch (Exception ex)
                {
                    DebugLogger.Test(
                        $"[TBG SMITHING] Could not initialize crafting record for {SafeHeroName(hero)}: {ex.Message}",
                        showInGame: false);
                }
            }
        }

        public static bool SyncQueueNow(string source = SyncQueueCommand)
        {
            _lastFailReason = null;

            try
            {
                if (!CanUseQueue(out var detail))
                {
                    _lastFailReason = detail;
                    DebugLogger.Test($"[TBG SMITHING] {SyncQueueCommand} blocked: {detail}", showInGame: false);
                    ForgeStatus.SetTest(SyncQueueCommand, "BLOCKED", detail);
                    return false;
                }

                var report = BuildReport(source);
                var partyHeroes = GetPartyHeroesForCrafting();
                var before = new Dictionary<Hero, bool>();
                foreach (var hero in partyHeroes)
                {
                    if (hero != null && SmithingStaminaReader.TryPeekStamina(hero, out _, out _, out var initialized))
                    {
                        before[hero] = initialized;
                    }
                }

                EnsureCraftingRecords(partyHeroes);

                var initializedThisRun = 0;
                foreach (var hero in partyHeroes)
                {
                    if (hero == null)
                    {
                        continue;
                    }

                    if (!before.ContainsKey(hero) || !before[hero])
                    {
                        initializedThisRun++;
                    }
                }

                report.RecordsInitializedThisRun = initializedThisRun;
                var activeChanged = EnsureActiveCraftingHero(partyHeroes);

                // Rebuild from live state after initialization so the report shows the real queue.
                var after = BuildReport(source);
                after.RecordsInitializedThisRun = initializedThisRun;
                WriteJsonReport(after);

                _lastFailReason = null;
                DebugLogger.Test(
                    $"[TBG SMITHING] {SyncQueueCommand} status={after.Status} queue={after.QueueAvailableCount} " +
                    $"companions={after.Companions.Count} recordsInitialized={initializedThisRun} activeChanged={activeChanged}",
                    showInGame: false);

                InGameNotice.Info(
                    ModDisplay.CompactLine(
                        "Smithing Queue",
                        $"heroes={after.QueueAvailableCount} companions={after.Companions.Count} records+={initializedThisRun}"));

                InGameNotice.Info(ModDisplay.CompactLine("Smithing Queue", $"json={ReportFileName}"));
                ForgeStatus.SetTest(SyncQueueCommand, "PASS");
                return true;
            }
            catch (Exception ex)
            {
                _lastFailReason = ex.Message;
                DebugLogger.Test($"[TBG SMITHING] {SyncQueueCommand} failed: {ex.Message}", showInGame: false);
                ForgeStatus.SetTest(SyncQueueCommand, "FAIL", ex.Message);
                return false;
            }
        }

        public static bool ShowQueueNow(string source = ShowQueueCommand)
        {
            _lastFailReason = null;

            try
            {
                if (!CanUseQueue(out var detail))
                {
                    _lastFailReason = detail;
                    DebugLogger.Test($"[TBG SMITHING] {ShowQueueCommand} blocked: {detail}", showInGame: false);
                    ForgeStatus.SetTest(ShowQueueCommand, "BLOCKED", detail);
                    return false;
                }

                var report = BuildReport(source);
                WriteJsonReport(report);

                DebugLogger.Test(
                    $"[TBG SMITHING] {ShowQueueCommand} status={report.Status} queue={report.QueueAvailableCount} " +
                    $"companions={report.Companions.Count} native={report.NativeAvailableCount}",
                    showInGame: false);

                InGameNotice.Info(
                    ModDisplay.CompactLine(
                        "Smithing Queue",
                        $"queue={report.QueueAvailableCount} companions={report.Companions.Count} patch={report.PatchApplied}"));
                InGameNotice.Info(ModDisplay.CompactLine("Smithing Queue", $"json={ReportFileName}"));
                ForgeStatus.SetTest(ShowQueueCommand, "PASS");
                return true;
            }
            catch (Exception ex)
            {
                _lastFailReason = ex.Message;
                DebugLogger.Test($"[TBG SMITHING] {ShowQueueCommand} failed: {ex.Message}", showInGame: false);
                ForgeStatus.SetTest(ShowQueueCommand, "FAIL", ex.Message);
                return false;
            }
        }

        private static bool CanUseQueue(out string detail)
        {
            detail = null;
            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                detail = "campaign is not ready; load a save first";
                return false;
            }

            try
            {
                if (!GameSessionState.IsCampaignMapReady)
                {
                    detail = "campaign map is not ready; return to the campaign map and retry";
                    return false;
                }
            }
            catch
            {
            }

            return true;
        }

        private static bool EnsureActiveCraftingHero(List<Hero> partyHeroes)
        {
            if (partyHeroes == null || partyHeroes.Count == 0)
            {
                return false;
            }

            if (!SmithingStaminaReader.TryGetActiveCraftingHero(out var active) || active == null || !partyHeroes.Contains(active))
            {
                var replacement = partyHeroes.FirstOrDefault(hero => hero == Hero.MainHero) ?? partyHeroes[0];
                if (replacement != null && SmithingStaminaReader.TrySetActiveCraftingHero(replacement, out _))
                {
                    return true;
                }
            }

            return false;
        }

        private static CompanionSmithingQueueReport BuildReport(string source)
        {
            var report = new CompanionSmithingQueueReport
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = source ?? string.Empty,
                Status = "Ok",
                PatchApplied = CompanionSmithingQueuePatches.IsApplied,
                SmithyContext = DescribeSmithyContext()
            };

            var mainHero = Hero.MainHero;
            var partyHeroes = GetPartyHeroesForCrafting();
            var vanillaHeroes = GetVanillaPartyHeroes();
            report.NativeAvailableCount = vanillaHeroes.Count;
            report.QueueAvailableCount = partyHeroes.Count;

            foreach (var hero in partyHeroes)
            {
                if (hero != null && !vanillaHeroes.Contains(hero))
                {
                    report.MissingFromNative.Add(SafeHeroName(hero));
                }
            }

            report.MainHero = BuildEntry(mainHero, isMainHero: true, inParty: mainHero != null);
            if (mainHero != null)
            {
                report.MainHero.EligibleForSmithing = IsEligibleHero(mainHero);
                report.MainHero.VisibleInSmithy = report.MainHero.EligibleForSmithing;
                report.MainHero.BlockedReason = mainHero.IsAlive
                    ? (mainHero.IsPrisoner ? "main hero is a prisoner" : null)
                    : "main hero is not alive";
            }

            var companionHeroes = new List<Hero>();
            var seen = new HashSet<Hero>();
            if (mainHero != null)
            {
                try
                {
                    foreach (var hero in Hero.AllAliveHeroes)
                    {
                        if (hero == null || hero == mainHero)
                        {
                            continue;
                        }

                        if ((hero.Clan == mainHero.Clan || partyHeroes.Contains(hero)) && seen.Add(hero))
                        {
                            companionHeroes.Add(hero);
                        }
                    }
                }
                catch
                {
                }
            }

            foreach (var hero in partyHeroes)
            {
                if (hero != null && hero != mainHero && seen.Add(hero))
                {
                    companionHeroes.Add(hero);
                }
            }

            foreach (var hero in companionHeroes)
            {
                var inParty = partyHeroes.Contains(hero);
                var eligible = inParty && IsEligibleHero(hero);
                var entry = BuildEntry(hero, isMainHero: false, inParty: inParty);
                entry.EligibleForSmithing = eligible;
                entry.VisibleInSmithy = eligible;
                if (!inParty)
                {
                    entry.BlockedReason = "not in player party; assign this companion to the party to use their forging stamina";
                }
                else if (!hero.IsAlive)
                {
                    entry.BlockedReason = "hero is not alive";
                }
                else if (hero.IsPrisoner)
                {
                    entry.BlockedReason = "hero is a prisoner";
                }

                report.Companions.Add(entry);
            }

            report.Companions = report.Companions
                .OrderByDescending(entry => entry.InParty)
                .ThenByDescending(entry => entry.CraftingSkill)
                .ThenBy(entry => entry.HeroName, StringComparer.OrdinalIgnoreCase)
                .ToList();

            if (SmithingStaminaReader.TryGetActiveCraftingHero(out var activeHero) && activeHero != null)
            {
                report.ActiveCraftingHero = SafeHeroName(activeHero);
            }

            var visibleCompanions = report.Companions.Count(entry => entry.VisibleInSmithy);
            report.Detail =
                $"queue={report.QueueAvailableCount} native={report.NativeAvailableCount} " +
                $"companions={report.Companions.Count} visibleCompanions={visibleCompanions} " +
                $"missingFromNative={report.MissingFromNative.Count}";
            return report;
        }

        private static CompanionSmithingQueueEntry BuildEntry(Hero hero, bool isMainHero, bool inParty)
        {
            var entry = new CompanionSmithingQueueEntry
            {
                HeroName = SafeHeroName(hero),
                IsMainHero = isMainHero,
                InParty = inParty,
                CraftingSkill = SafeSkill(hero)
            };

            if (hero != null && SmithingStaminaReader.TryPeekStamina(hero, out var stamina, out var maxStamina, out var initialized))
            {
                entry.Stamina = stamina;
                entry.MaxStamina = maxStamina;
                entry.StaminaPercent = maxStamina > 0 ? (int)Math.Round(100.0 * stamina / maxStamina) : 0;
                entry.CraftingRecordInitialized = initialized;
            }
            else if (hero != null && SmithingStaminaReader.TryReadStamina(hero, out stamina, out maxStamina))
            {
                entry.Stamina = stamina;
                entry.MaxStamina = maxStamina;
                entry.StaminaPercent = maxStamina > 0 ? (int)Math.Round(100.0 * stamina / maxStamina) : 0;
                entry.CraftingRecordInitialized = true;
            }

            return entry;
        }

        private static List<Hero> GetVanillaPartyHeroes()
        {
            var heroes = new List<Hero>();
            var seen = new HashSet<Hero>();
            var party = MobileParty.MainParty;
            if (party?.MemberRoster == null)
            {
                return heroes;
            }

            foreach (var element in party.MemberRoster.GetTroopRoster())
            {
                if (element.Character != null && element.Character.IsHero && element.Character.HeroObject != null)
                {
                    var hero = element.Character.HeroObject;
                    if (IsEligibleHero(hero) && seen.Add(hero))
                    {
                        heroes.Add(hero);
                    }
                }
            }

            return heroes;
        }

        private static void AddRosterHeroes(List<Hero> heroes, HashSet<Hero> seen)
        {
            var party = MobileParty.MainParty;
            if (party?.MemberRoster == null)
            {
                return;
            }

            foreach (var element in party.MemberRoster.GetTroopRoster())
            {
                var hero = element.Character?.HeroObject;
                if (IsEligibleHero(hero))
                {
                    AddUnique(heroes, seen, hero);
                }
            }
        }

        private static void AddLivingPartyHeroes(List<Hero> heroes, HashSet<Hero> seen)
        {
            try
            {
                var party = MobileParty.MainParty;
                if (party == null)
                {
                    return;
                }

                foreach (var hero in Hero.AllAliveHeroes)
                {
                    if (hero != null && hero.PartyBelongedTo == party && IsEligibleHero(hero))
                    {
                        AddUnique(heroes, seen, hero);
                    }
                }
            }
            catch
            {
            }
        }

        private static bool IsEligibleHero(Hero hero)
        {
            return hero != null && hero.IsAlive && !hero.IsPrisoner;
        }

        private static void AddUnique(List<Hero> heroes, HashSet<Hero> seen, Hero hero)
        {
            if (hero != null && seen.Add(hero))
            {
                heroes.Add(hero);
            }
        }

        private static int SafeSkill(Hero hero)
        {
            if (hero == null)
            {
                return 0;
            }

            try
            {
                return hero.GetSkillValue(DefaultSkills.Crafting);
            }
            catch
            {
                return 0;
            }
        }

        private static string SafeHeroName(Hero hero)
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

        private static string DescribeSmithyContext()
        {
            try
            {
                var settlement = MobileParty.MainParty?.CurrentSettlement ?? MobileParty.MainParty?.LastVisitedSettlement;
                if (settlement != null)
                {
                    return $"party_at={settlement.StringId}";
                }

                return "campaign_map";
            }
            catch
            {
                return "campaign_map";
            }
        }

        private static void WriteJsonReport(CompanionSmithingQueueReport report)
        {
            var sb = new StringBuilder();
            sb.AppendLine("{");
            sb.AppendLine("  \"schemaVersion\": 1,");
            sb.AppendLine($"  \"generatedUtc\": \"{Escape(report.GeneratedUtc)}\",");
            sb.AppendLine($"  \"source\": \"{Escape(report.Source)}\",");
            sb.AppendLine($"  \"status\": \"{Escape(report.Status)}\",");
            sb.AppendLine($"  \"detail\": \"{Escape(report.Detail)}\",");
            sb.AppendLine($"  \"patchApplied\": {report.PatchApplied.ToString().ToLowerInvariant()},");
            sb.AppendLine($"  \"smithyContext\": \"{Escape(report.SmithyContext)}\",");
            sb.AppendLine($"  \"nativeAvailableCount\": {report.NativeAvailableCount},");
            sb.AppendLine($"  \"queueAvailableCount\": {report.QueueAvailableCount},");
            sb.AppendLine($"  \"recordsInitializedThisRun\": {report.RecordsInitializedThisRun},");
            sb.AppendLine($"  \"activeCraftingHero\": {FormatNullableString(report.ActiveCraftingHero)},");
            sb.AppendLine("  \"missingFromNative\": [");
            for (var i = 0; i < report.MissingFromNative.Count; i++)
            {
                sb.Append($"    \"{Escape(report.MissingFromNative[i])}\"");
                sb.AppendLine(i < report.MissingFromNative.Count - 1 ? "," : string.Empty);
            }

            sb.AppendLine("  ],");
            WriteEntryJson(sb, "mainHero", report.MainHero, isLast: false);
            sb.AppendLine("  \"companions\": [");
            for (var i = 0; i < report.Companions.Count; i++)
            {
                WriteEntryJson(sb, null, report.Companions[i], isLast: i == report.Companions.Count - 1, indent: "    ");
            }

            sb.AppendLine("  ]");
            sb.AppendLine("}");
            File.WriteAllText(ReportPath, sb.ToString(), new UTF8Encoding(false));
        }

        private static void WriteEntryJson(
            StringBuilder sb,
            string propertyName,
            CompanionSmithingQueueEntry entry,
            bool isLast,
            string indent = "  ")
        {
            if (entry == null)
            {
                if (!string.IsNullOrEmpty(propertyName))
                {
                    sb.AppendLine($"{indent}\"{propertyName}\": null{(isLast ? string.Empty : ",")}");
                }

                return;
            }

            if (!string.IsNullOrEmpty(propertyName))
            {
                sb.AppendLine($"{indent}\"{propertyName}\": {{");
            }
            else
            {
                sb.AppendLine($"{indent}{{");
            }

            var inner = indent + "  ";
            sb.AppendLine($"{inner}\"heroName\": \"{Escape(entry.HeroName)}\",");
            sb.AppendLine($"{inner}\"isMainHero\": {entry.IsMainHero.ToString().ToLowerInvariant()},");
            sb.AppendLine($"{inner}\"inParty\": {entry.InParty.ToString().ToLowerInvariant()},");
            sb.AppendLine($"{inner}\"eligibleForSmithing\": {entry.EligibleForSmithing.ToString().ToLowerInvariant()},");
            sb.AppendLine($"{inner}\"visibleInSmithy\": {entry.VisibleInSmithy.ToString().ToLowerInvariant()},");
            sb.AppendLine($"{inner}\"craftingSkill\": {entry.CraftingSkill},");
            sb.AppendLine($"{inner}\"stamina\": {entry.Stamina},");
            sb.AppendLine($"{inner}\"maxStamina\": {entry.MaxStamina},");
            sb.AppendLine($"{inner}\"staminaPercent\": {entry.StaminaPercent},");
            sb.AppendLine($"{inner}\"craftingRecordInitialized\": {entry.CraftingRecordInitialized.ToString().ToLowerInvariant()},");
            sb.AppendLine($"{inner}\"blockedReason\": {FormatNullableString(entry.BlockedReason)}");
            sb.AppendLine($"{indent}}}{(isLast ? string.Empty : ",")}");
        }

        private static string FormatNullableString(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }
    }
}
