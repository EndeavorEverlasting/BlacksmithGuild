using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.CampaignSystem.Settlements.Buildings;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Autonomous settlement build management (deterministic, code only), run when the avatar
    /// visits an owned town or castle:
    /// - Build queue: when the queue is empty and the town has no project in construction,
    ///   queue the best available projects (not at max level) scored by the town's real needs
    ///   (food, loyalty, security, siege defence, militia, then construction, prosperity, tax).
    /// - Daily default: Train Militia (the operator's usual pick) while the garrison is not
    ///   full; when the garrison is full, militia training is redundant, so pick Festival and
    ///   Games (loyalty low), Irrigation (food low), or Housing (prosperity).
    /// The operator's existing queue and default are never replaced: the service only fills an
    /// empty queue and changes the default when the rule names a different building.
    /// Toggle: tbg.build_queue on|off|toggle|status|run|all (native console).
    /// </summary>
    public static class SettlementBuildQueueService
    {
        public const string NativeConsoleToggleCommand = "tbg.build_queue";
        public const string ResultFileName = "BlacksmithGuild_SettlementBuildQueue.json";
        private const int MaxQueueLength = 4;

        private static readonly List<string> _events = new List<string>();
        private static string _lastDetail = "idle";
        private static string _lastSettlement = null;
        private static int _visits;

        [CommandLineFunctionality.CommandLineArgumentFunction("build_queue", "tbg")]
        public static string BuildQueueNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0
                ? "status"
                : (arguments[0] ?? string.Empty).Trim().ToLowerInvariant();
            if (action.Length == 0)
            {
                action = "status";
            }

            if (action == "on" || action == "start" || action == "1")
            {
                DevToolsConfig.AutoConfigureSettlementBuildQueue = true;
                _lastDetail = "on";
                WriteReport("console.on");
                return "tbg.build_queue: on";
            }

            if (action == "off" || action == "stop" || action == "0")
            {
                DevToolsConfig.AutoConfigureSettlementBuildQueue = false;
                _lastDetail = "off";
                WriteReport("console.off");
                return "tbg.build_queue: off";
            }

            if (action == "toggle")
            {
                DevToolsConfig.AutoConfigureSettlementBuildQueue = !DevToolsConfig.AutoConfigureSettlementBuildQueue;
                _lastDetail = DevToolsConfig.AutoConfigureSettlementBuildQueue ? "on" : "off";
                WriteReport("console.toggle");
                return "tbg.build_queue: " + (DevToolsConfig.AutoConfigureSettlementBuildQueue ? "on" : "off");
            }

            if (action == "run" || action == "all")
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return "tbg.build_queue: campaign is not ready";
                }

                if (action == "run")
                {
                    var current = MobileParty.MainParty.CurrentSettlement;
                    if (current == null)
                    {
                        return "tbg.build_queue: stand in an owned town or castle";
                    }

                    return TryConfigureOnVisit(current, "console.run", out var detail)
                        ? "tbg.build_queue: " + detail
                        : "tbg.build_queue: failed: " + detail;
                }

                var count = 0;
                var changed = 0;
                foreach (var settlement in Settlement.All)
                {
                    if (settlement == null || !settlement.IsFortification || settlement.Town == null || !IsOwnedByPlayerFaction(settlement))
                    {
                        continue;
                    }

                    count++;
                    if (TryConfigureOnVisit(settlement, "console.all", out _))
                    {
                        changed++;
                    }
                }

                return "tbg.build_queue: checked " + count + " owned fief(s), changed " + changed;
            }

            return "tbg.build_queue: " + (DevToolsConfig.AutoConfigureSettlementBuildQueue ? "on" : "off")
                + " (" + (_lastDetail ?? "idle") + ")";
        }

        /// <summary>
        /// Configures the visited owned town or castle: fills an empty build queue with the
        /// best available projects and sets the daily default per the need rule.
        /// Returns true when it ran for this owned fortification (detail says what changed).
        /// </summary>
        public static bool TryConfigureOnVisit(Settlement settlement, string source, out string detail)
        {
            detail = null;
            if (settlement == null || !settlement.IsFortification || settlement.Town == null)
            {
                detail = "not a town or castle";
                return false;
            }

            if (!IsOwnedByPlayerFaction(settlement))
            {
                detail = "settlement is not owned by the player faction";
                return false;
            }

            if (!DevToolsConfig.AutoConfigureSettlementBuildQueue)
            {
                detail = "auto build queue is off";
                return false;
            }

            try
            {
                var town = settlement.Town;
                _visits++;
                _lastSettlement = SafeName(settlement);
                var changed = new List<string>();

                var queued = FillQueueIfEmpty(town, changed);
                var defaultNote = ApplyDefaultRule(settlement, town, changed);

                detail = SafeName(settlement) + ": " + (changed.Count == 0 ? "no change (" + defaultNote + ")" : string.Join("; ", changed.ToArray()));
                _lastDetail = detail;
                AddEvent(source + " " + detail);
                DebugLogger.Test("[TBG BUILD] " + source + " " + detail, showInGame: false);
                if (changed.Count > 0)
                {
                    InGameNotice.Info(ModDisplay.CompactLine("Build Queue", detail));
                }

                WriteReport(source);
                return true;
            }
            catch (Exception ex)
            {
                detail = "build queue failed: " + ex.Message;
                _lastDetail = detail;
                DebugLogger.Test("[TBG BUILD] " + detail, showInGame: false);
                return false;
            }
        }

        private static bool FillQueueIfEmpty(Town town, List<string> changed)
        {
            var queue = town.BuildingsInProgress;
            if (queue != null && queue.Count > 0)
            {
                return false;
            }

            if (town.CurrentBuilding != null)
            {
                return false;
            }

            var picks = PickProjects(town);
            if (picks.Count == 0)
            {
                return false;
            }

            global::Helpers.BuildingHelper.ChangeCurrentBuildingQueue(picks, town);
            var names = new List<string>();
            foreach (var building in picks)
            {
                names.Add(BuildingName(building) + "(L" + building.CurrentLevel + "->" + (building.CurrentLevel + 1) + ")");
            }

            changed.Add("queued " + string.Join(", ", names.ToArray()));
            return true;
        }

        private static List<Building> PickProjects(Town town)
        {
            var candidates = new List<Building>();
            if (town.Buildings != null)
            {
                foreach (var building in town.Buildings)
                {
                    if (building == null || building.BuildingType == null || building.BuildingType.IsDailyProject)
                    {
                        continue;
                    }

                    if (BuildingType.MaxLevel > 0 && building.CurrentLevel >= BuildingType.MaxLevel)
                    {
                        continue;
                    }

                    candidates.Add(building);
                }
            }

            var foodLow = town.FoodChange < 0f || town.FoodChangeWithoutMarketStocks < 0f || FoodStock(town) < 100f;
            var loyaltyLow = town.Loyalty < 40f || town.LoyaltyChange < 0f;
            var securityLow = town.Security < 50f || town.SecurityChange < 0f;
            var besieged = town.IsUnderSiege;

            candidates.Sort((left, right) =>
            {
                var scoreLeft = ScoreProject(left, foodLow, loyaltyLow, securityLow, besieged);
                var scoreRight = ScoreProject(right, foodLow, loyaltyLow, securityLow, besieged);
                if (scoreRight != scoreLeft)
                {
                    return scoreRight.CompareTo(scoreLeft);
                }

                return string.Compare(BuildingName(left), BuildingName(right), StringComparison.OrdinalIgnoreCase);
            });

            var picks = new List<Building>();
            foreach (var candidate in candidates)
            {
                if (ScoreProject(candidate, foodLow, loyaltyLow, securityLow, besieged) <= 0f)
                {
                    continue;
                }

                picks.Add(candidate);
                if (picks.Count >= MaxQueueLength)
                {
                    break;
                }
            }

            return picks;
        }

        /// <summary>Beneficial effect score at the next level, weighted by the town's needs.</summary>
        private static float ScoreProject(Building building, bool foodLow, bool loyaltyLow, bool securityLow, bool besieged)
        {
            var type = building.BuildingType;
            var level = building.CurrentLevel + 1;
            var score = 0f;

            score += Amount(type, BuildingEffectEnum.FoodProduction, level) * (foodLow ? 12f : 4f);
            score += Amount(type, BuildingEffectEnum.FoodStock, level) * (foodLow ? 10f : 2f);
            score += Amount(type, BuildingEffectEnum.FoodConsumption, level) * (foodLow ? 6f : 1f);
            score += Amount(type, BuildingEffectEnum.Loyalty, level) * (loyaltyLow ? 12f : 3f);
            score += Amount(type, BuildingEffectEnum.SecurityPerDay, level) * (securityLow ? 10f : 2f);
            score += Amount(type, BuildingEffectEnum.GarrisonCapacity, level) * (besieged ? 8f : 1.5f);
            score += Amount(type, BuildingEffectEnum.WallRepairSpeed, level) * (besieged ? 10f : 1f);
            score += Amount(type, BuildingEffectEnum.Militia, level) * (besieged ? 8f : 2f);
            score += Amount(type, BuildingEffectEnum.MilitiaVeterancyChance, level) * 2f;
            score += Amount(type, BuildingEffectEnum.ConstructionPerDay, level) * 6f;
            score += Amount(type, BuildingEffectEnum.Prosperity, level) * 5f;
            score += Amount(type, BuildingEffectEnum.TaxPerDay, level) * 4f;
            score += Amount(type, BuildingEffectEnum.TariffIncome, level) * 3f;
            score += Amount(type, BuildingEffectEnum.Influence, level) * 3f;
            score += Amount(type, BuildingEffectEnum.ExperiencePerDay, level) * 3f;
            score += Amount(type, BuildingEffectEnum.GarrisonAutoRecruitment, level) * 1.5f;
            score += Amount(type, BuildingEffectEnum.PrisonCapacity, level) * 0.5f;
            score += Amount(type, BuildingEffectEnum.MilitiaReduction, level) * -1f;
            score += Amount(type, BuildingEffectEnum.GarrisonWageReduction, level) * 1.5f;
            return score;
        }

        private static float Amount(BuildingType type, BuildingEffectEnum effect, int level)
        {
            try
            {
                if (!type.HasEffect(effect))
                {
                    return 0f;
                }

                return type.GetBaseBuildingEffectAmount(effect, level);
            }
            catch
            {
                return 0f;
            }
        }

        private static string ApplyDefaultRule(Settlement settlement, Town town, List<string> changed)
        {
            var current = town.CurrentDefaultBuilding;
            var daily = new List<Building>();
            if (town.Buildings != null)
            {
                foreach (var building in town.Buildings)
                {
                    if (building != null && building.BuildingType != null && building.BuildingType.IsDailyProject)
                    {
                        daily.Add(building);
                    }
                }
            }

            if (daily.Count == 0)
            {
                return "no daily default buildings";
            }

            var militiaDefault = FindDaily(daily, BuildingEffectEnum.Militia);
            var loyaltyDefault = FindDaily(daily, BuildingEffectEnum.Loyalty);
            var foodDefault = FindDaily(daily, BuildingEffectEnum.FoodProduction, BuildingEffectEnum.FoodStock);
            var prosperityDefault = FindDaily(daily, BuildingEffectEnum.Prosperity);

            var garrisonFull = IsGarrisonFull(settlement, town, out var garrisonCount, out var garrisonLimit);
            var militia = settlement.Militia;
            var militiaRedundant = garrisonFull && (militia >= 100f || (garrisonCount > 0 && militia >= garrisonCount));

            Building desired = null;
            var reason = string.Empty;
            if (militiaDefault != null && !militiaRedundant)
            {
                desired = militiaDefault;
                reason = "militia useful (garrison " + garrisonCount + "/" + garrisonLimit + ", militia " + (int)militia + ")";
            }
            else if (loyaltyDefault != null && (town.Loyalty < 40f || town.LoyaltyChange < 0f))
            {
                desired = loyaltyDefault;
                reason = "militia redundant; loyalty low (" + (int)town.Loyalty + ")";
            }
            else if (foodDefault != null && (town.FoodChange < 0f || town.FoodChangeWithoutMarketStocks < 0f || FoodStock(town) < 100f))
            {
                desired = foodDefault;
                reason = "militia redundant; food low";
            }
            else if (prosperityDefault != null)
            {
                desired = prosperityDefault;
                reason = "militia redundant; prosperity growth";
            }
            else if (militiaDefault != null)
            {
                desired = militiaDefault;
                reason = "fallback militia default";
            }

            if (desired == null)
            {
                return "no daily default choice";
            }

            if (current != null && ReferenceEquals(current, desired))
            {
                return "daily default kept: " + BuildingName(desired) + " (" + reason + ")";
            }

            global::Helpers.BuildingHelper.ChangeDefaultBuilding(desired, town);
            changed.Add(
                "daily default " + (current == null ? "(none)" : BuildingName(current)) + " -> " + BuildingName(desired)
                + " (" + reason + ")");
            return "daily default set: " + BuildingName(desired);
        }

        private static Building FindDaily(List<Building> daily, params BuildingEffectEnum[] effects)
        {
            foreach (var building in daily)
            {
                foreach (var effect in effects)
                {
                    if (Amount(building.BuildingType, effect, Math.Max(1, building.CurrentLevel + 1)) > 0f)
                    {
                        return building;
                    }
                }
            }

            return null;
        }

        private static bool IsGarrisonFull(Settlement settlement, Town town, out int count, out int limit)
        {
            count = 0;
            limit = 0;
            try
            {
                var garrisonParty = town.GarrisonParty;
                if (garrisonParty != null)
                {
                    count = garrisonParty.MemberRoster == null ? 0 : garrisonParty.MemberRoster.TotalManCount;
                    limit = garrisonParty.Party == null ? 0 : garrisonParty.Party.PartySizeLimit;
                }

                if (limit <= 0)
                {
                    var model = Campaign.Current?.Models?.PartySizeLimitModel;
                    if (model != null)
                    {
                        limit = (int)Math.Floor(model.CalculateGarrisonPartySizeLimit(settlement, false).ResultNumber);
                    }
                }

                return limit > 0 && count >= limit;
            }
            catch
            {
                return false;
            }
        }

        private static float FoodStock(Town town)
        {
            try
            {
                return town.FoodStocks;
            }
            catch
            {
                return 0f;
            }
        }

        private static bool IsOwnedByPlayerFaction(Settlement settlement)
        {
            try
            {
                var playerClan = Hero.MainHero?.Clan;
                if (playerClan == null || settlement.OwnerClan == null)
                {
                    return false;
                }

                if (ReferenceEquals(settlement.OwnerClan, playerClan))
                {
                    return true;
                }

                var kingdom = playerClan.Kingdom;
                return kingdom != null && ReferenceEquals(settlement.OwnerClan.Kingdom, kingdom);
            }
            catch
            {
                return false;
            }
        }

        private static string BuildingName(Building building)
        {
            try
            {
                var name = building?.BuildingType?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? building?.BuildingType?.StringId ?? "(unknown)" : name;
            }
            catch
            {
                return "(unknown)";
            }
        }

        private static string SafeName(Settlement settlement)
        {
            var name = settlement?.Name?.ToString();
            return string.IsNullOrWhiteSpace(name) ? settlement?.StringId ?? "(unknown)" : name;
        }

        private static void AddEvent(string text)
        {
            _events.Add(DateTime.UtcNow.ToString("o") + " " + text);
            if (_events.Count > 20)
            {
                _events.RemoveAt(0);
            }
        }

        private static void WriteReport(string source)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.settlement-build-queue/v1\",");
                builder.AppendLine("  \"enabled\": " + (DevToolsConfig.AutoConfigureSettlementBuildQueue ? "true" : "false") + ",");
                builder.AppendLine("  \"visits\": " + _visits + ",");
                builder.AppendLine("  \"lastSettlement\": " + FormatNullable(_lastSettlement) + ",");
                builder.AppendLine("  \"lastSource\": \"" + Escape(source) + "\",");
                builder.AppendLine("  \"lastDetail\": \"" + Escape(_lastDetail) + "\",");
                builder.AppendLine("  \"generatedUtc\": \"" + DateTime.UtcNow.ToString("o") + "\",");
                builder.AppendLine("  \"events\": [");
                for (var i = 0; i < _events.Count; i++)
                {
                    builder.Append("    \"" + Escape(_events[i]) + "\"" + (i < _events.Count - 1 ? "," : string.Empty));
                    builder.AppendLine();
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(
                    Path.Combine(BasePath.Name, ResultFileName),
                    builder.ToString(),
                    new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG BUILD] write report failed: " + ex.Message, showInGame: false);
            }
        }

        private static string FormatNullable(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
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
    }
}
