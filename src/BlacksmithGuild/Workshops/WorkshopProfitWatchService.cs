using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.CampaignSystem.Settlements.Workshops;
using TaleWorlds.Library;

namespace BlacksmithGuild.Workshops
{
    // Read-only workshop profit time series for this campaign.
    //
    // Sampling policy (matches what the player can see in the game UI):
    //  - every workshop in a town is sampled when the player party enters that town;
    //  - player-owned workshops are sampled on each daily tick from anywhere on the map.
    //
    // Each sample records the game's own workshop fields: Capital, InitialCapital, ProfitMade,
    // Expense, LastRunCampaignTime. A delta row compares the sample with the previous sample of
    // the same settlement + workshop type + owner, so two same-type workshops in one town keep
    // separate baselines and never reset each other.
    //    elapsedDays = campaignDay - previousCampaignDay
    //    profitDelta = profitMade - previousProfitMade          (game ProfitMade = max(capital - initialCapital, 0))
    //    capitalDelta = capital - previousCapital              (signed net change, shows losses too)
    //    capitalPerDay = capitalDelta / elapsedDays
    // The service sends no game input and mutates no game state. It writes two files in the game
    // root: BlacksmithGuild_WorkshopProfitWatch.json (latest state) and
    // BlacksmithGuild_WorkshopProfitLog.jsonl (append-only observation log).
    public static class WorkshopProfitWatchService
    {
        public const string SnapshotNowCommand = "WorkshopProfitSnapshotNow";
        public const string ObservationSchema = "tbg.workshop-profit-observation/v1";
        public const string ReportSchema = "tbg.workshop-profit-watch/v1";
        public const string ReportFileName = "BlacksmithGuild_WorkshopProfitWatch.json";
        public const string LogFileName = "BlacksmithGuild_WorkshopProfitLog.jsonl";

        private const double MinElapsedDays = 0.001;
        private const int MaxRecentObservationsInReport = 200;
        private const int MaxWarnings = 20;

        private static readonly object Sync = new object();
        private static readonly string ReportPath = Path.Combine(BasePath.Name, ReportFileName);
        private static readonly string LogPath = Path.Combine(BasePath.Name, LogFileName);
        private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
        private static readonly Dictionary<string, WorkshopProfitObservation> PriorByKey =
            new Dictionary<string, WorkshopProfitObservation>(StringComparer.OrdinalIgnoreCase);
        private static readonly List<WorkshopProfitObservation> RecentObservations =
            new List<WorkshopProfitObservation>();
        private static readonly Dictionary<string, BusinessAccumulator> Aggregates =
            new Dictionary<string, BusinessAccumulator>(StringComparer.OrdinalIgnoreCase);
        private sealed class BusinessAccumulator
        {
            public string Town;
            public string Business;
            public string BusinessId;
            public bool OwnedByPlayer;
            public double TotalCapitalDelta;
            public double DaysObserved;
            public int DeltaCount;
        }
        private static readonly List<string> Warnings = new List<string>();
        private static bool _initialized;
        private static bool _enabled;
        private static int _generation;
        private static int _observationCount;
        private static string _lastTownVisitKey;

        public static bool Enabled => _enabled;
        public static int Generation => _generation;
        public static int ObservationCount => _observationCount;
        public static string ReportFile => ReportFileName;
        public static string LogFile => LogFileName;

        public static void OnCampaignMapReady()
        {
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null)
                {
                    return;
                }

                lock (Sync)
                {
                    EnsureInitialized();
                    ObserveAllTownsLocked("map_ready_all_towns");
                    WriteReportLocked();
                }
            }
            catch (Exception ex)
            {
                RecordWarning("map-ready failed: " + ex.Message);
            }
        }

        public static void OnSettlementEntered(MobileParty party, Settlement settlement, Hero hero)
        {
            try
            {
                if (party == null || !party.IsMainParty)
                {
                    return;
                }

                if (settlement == null || settlement.Town == null)
                {
                    return;
                }

                if (Campaign.Current == null || Hero.MainHero == null)
                {
                    return;
                }

                lock (Sync)
                {
                    EnsureInitialized();
                    var day = ReadCampaignDay();
                    var visitKey = settlement.StringId + "|" + day.ToString("F4", Invariant);
                    if (string.Equals(visitKey, _lastTownVisitKey, StringComparison.Ordinal))
                    {
                        return;
                    }

                    _lastTownVisitKey = visitKey;
                    var before = _observationCount;
                    ObserveTownLocked(settlement.Town, "town_visit");
                    if (_observationCount != before)
                    {
                        WriteReportLocked();
                    }
                }
            }
            catch (Exception ex)
            {
                RecordWarning("settlement-entered failed: " + ex.Message);
            }
        }

        public static void OnDailyTick()
        {
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null)
                {
                    return;
                }

                lock (Sync)
                {
                    EnsureInitialized();
                    var before = _observationCount;
                    ObserveAllTownsLocked("daily_all_towns");
                    if (_observationCount != before)
                    {
                        WriteReportLocked();
                    }
                }
            }
            catch (Exception ex)
            {
                RecordWarning("daily-tick failed: " + ex.Message);
            }
        }

        public static bool RunSnapshotNow()
        {
            if (Campaign.Current == null || Hero.MainHero == null)
            {
                DebugLogger.Test("[TBG WORKSHOPS] WorkshopProfitSnapshotNow blocked: campaign not ready.", showInGame: false);
                return false;
            }

            try
            {
                lock (Sync)
                {
                    EnsureInitialized();
                    ObserveAllTownsLocked("manual_all_towns");
                    WriteReportLocked();
                }

                DebugLogger.Test(
                    $"[TBG WORKSHOPS] WorkshopProfitSnapshotNow generation={_generation} observations={_observationCount}",
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                RecordWarning("manual snapshot failed: " + ex.Message);
                DebugLogger.Test("[TBG WORKSHOPS] WorkshopProfitSnapshotNow failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        public static WorkshopProfitWatchSummary GetSummary()
        {
            lock (Sync)
            {
                return new WorkshopProfitWatchSummary
                {
                    Enabled = _enabled,
                    Generation = _generation,
                    ObservationCount = _observationCount,
                    BusinessesTracked = PriorByKey.Count,
                    OwnedBusinessesTracked = PriorByKey.Values.Count(x => x.OwnedByPlayer),
                    ReportPath = ReportFileName,
                    LogPath = LogFileName,
                    Warnings = new List<string>(Warnings)
                };
            }
        }

        public static List<WorkshopProfitCandidate> GetTopPurchaseCandidates(int max)
        {
            lock (Sync)
            {
                var rows = new List<WorkshopProfitCandidate>();
                foreach (var accumulator in Aggregates.Values)
                {
                    if (accumulator.OwnedByPlayer || accumulator.DaysObserved <= 0 || accumulator.DeltaCount <= 0)
                    {
                        continue;
                    }

                    rows.Add(new WorkshopProfitCandidate
                    {
                        Town = accumulator.Town,
                        Business = accumulator.Business,
                        BusinessId = accumulator.BusinessId,
                        NetPerDayWeighted = Math.Round(accumulator.TotalCapitalDelta / accumulator.DaysObserved, 1),
                        DaysObserved = Math.Round(accumulator.DaysObserved, 1),
                        DeltaCount = accumulator.DeltaCount,
                        OwnedByPlayer = accumulator.OwnedByPlayer,
                        Confidence = accumulator.DeltaCount >= 3 ? "confirmed" : "provisional"
                    });
                }

                return rows
                    .OrderByDescending(x => x.NetPerDayWeighted)
                    .ThenBy(x => x.Town, StringComparer.OrdinalIgnoreCase)
                    .ThenBy(x => x.Business, StringComparer.OrdinalIgnoreCase)
                    .Take(Math.Max(0, max))
                    .ToList();
            }
        }

        private static void AccumulateLineLocked(string line)
        {
            var schema = ExtractString(line, "schema");
            if (!string.Equals(schema, ObservationSchema, StringComparison.Ordinal))
            {
                return;
            }

            var settlementId = ExtractString(line, "settlementId");
            var typeId = ExtractString(line, "workshopTypeId");
            if (string.IsNullOrEmpty(settlementId) || string.IsNullOrEmpty(typeId))
            {
                return;
            }

            var hasBaseline = ExtractBool(line, "hasBaseline");
            var elapsed = ExtractDouble(line, "elapsedDays");
            var capitalDeltaRaw = ExtractDouble(line, "capitalDelta");
            int? capitalDelta = capitalDeltaRaw.HasValue ? (int?)Math.Round(capitalDeltaRaw.Value) : null;
            AccumulateObservationLocked(
                settlementId + "|" + typeId,
                ExtractString(line, "town") ?? settlementId,
                ExtractString(line, "business") ?? typeId,
                typeId,
                ExtractBool(line, "ownedByPlayer"),
                hasBaseline,
                elapsed,
                capitalDelta);
        }

        private static void AccumulateObservationLocked(
            string groupKey,
            string town,
            string business,
            string businessId,
            bool ownedByPlayer,
            bool hasBaseline,
            double? elapsedDays,
            int? capitalDelta)
        {
            BusinessAccumulator accumulator;
            if (!Aggregates.TryGetValue(groupKey, out accumulator))
            {
                accumulator = new BusinessAccumulator();
                Aggregates[groupKey] = accumulator;
            }

            accumulator.Town = town;
            accumulator.Business = business;
            accumulator.BusinessId = businessId;
            accumulator.OwnedByPlayer = ownedByPlayer;
            if (hasBaseline && elapsedDays.HasValue && elapsedDays.Value > MinElapsedDays && capitalDelta.HasValue)
            {
                accumulator.TotalCapitalDelta += capitalDelta.Value;
                accumulator.DaysObserved += elapsedDays.Value;
                accumulator.DeltaCount++;
            }
        }

        private static void EnsureInitialized()
        {
            if (_initialized)
            {
                return;
            }

            _initialized = true;
            _enabled = true;
            try
            {
                if (!File.Exists(LogPath))
                {
                    return;
                }

                foreach (var line in File.ReadLines(LogPath))
                {
                    if (string.IsNullOrWhiteSpace(line))
                    {
                        continue;
                    }

                    var prior = TryParsePriorLine(line);
                    AccumulateLineLocked(line);
                    if (prior == null)
                    {
                        continue;
                    }

                    PriorByKey[prior.Key] = prior;
                }
            }
            catch (Exception ex)
            {
                RecordWarningLocked("init log read failed: " + ex.Message);
            }

            DebugLogger.Test(
                $"[TBG WORKSHOPS] Workshop profit watch initialized; prior businesses={PriorByKey.Count}",
                showInGame: false);
        }

        private static void ObserveTownLocked(Town town, string trigger)
        {
            if (town == null)
            {
                return;
            }

            var settlement = town.Settlement;
            if (settlement == null || string.IsNullOrEmpty(settlement.StringId))
            {
                return;
            }

            var workshops = town.Workshops;
            if (workshops == null)
            {
                return;
            }

            var day = ReadCampaignDay();
            var prosperity = ReadProsperity(town);
            foreach (var workshop in workshops)
            {
                RecordWorkshopLocked(settlement, town, workshop, day, trigger, prosperity);
            }
        }

        private static void ObserveAllTownsLocked(string trigger)
        {
            var day = ReadCampaignDay();
            foreach (var town in Town.AllTowns)
            {
                if (town == null)
                {
                    continue;
                }

                var settlement = town.Settlement;
                if (settlement == null || string.IsNullOrEmpty(settlement.StringId))
                {
                    continue;
                }

                var workshops = town.Workshops;
                if (workshops == null)
                {
                    continue;
                }

                var prosperity = ReadProsperity(town);
                foreach (var workshop in workshops)
                {
                    RecordWorkshopLocked(settlement, town, workshop, day, trigger, prosperity);
                }
            }
        }

        private static void ObserveOwnedLocked(string trigger)
        {
            var day = ReadCampaignDay();
            foreach (var town in Town.AllTowns)
            {
                if (town == null)
                {
                    continue;
                }

                var settlement = town.Settlement;
                if (settlement == null || string.IsNullOrEmpty(settlement.StringId))
                {
                    continue;
                }

                var workshops = town.Workshops;
                if (workshops == null)
                {
                    continue;
                }

                var prosperity = ReadProsperity(town);
                foreach (var workshop in workshops)
                {
                    if (!IsPlayerOwned(workshop))
                    {
                        continue;
                    }

                    RecordWorkshopLocked(settlement, town, workshop, day, trigger, prosperity);
                }
            }
        }

        private static void RecordWorkshopLocked(
            Settlement settlement,
            Town town,
            Workshop workshop,
            double day,
            string trigger,
            int prosperity)
        {
            if (workshop == null)
            {
                return;
            }

            var workshopType = workshop.WorkshopType;
            if (workshopType == null)
            {
                return;
            }

            var typeId = workshopType.StringId;
            if (string.IsNullOrEmpty(typeId))
            {
                return;
            }

            var owner = workshop.Owner;
            var ownerName = owner == null ? string.Empty : (owner.Name?.ToString() ?? owner.StringId ?? string.Empty);
            var ownerRelation = ReadOwnerRelation(owner);
            var ownedByPlayer = IsPlayerOwned(workshop);
            int capital;
            int initialCapital;
            int profitMade;
            int expensePerDay;
            double lastRunDay;
            try
            {
                capital = workshop.Capital;
                initialCapital = workshop.InitialCapital;
                profitMade = workshop.ProfitMade;
                expensePerDay = workshop.Expense;
                lastRunDay = workshop.LastRunCampaignTime.ToDays;
            }
            catch (Exception ex)
            {
                RecordWarningLocked("workshop read failed: " + ex.Message);
                return;
            }

            var key = BuildPriorKey(settlement.StringId, typeId, ownerName);
            WorkshopProfitObservation prior;
            PriorByKey.TryGetValue(key, out prior);

            string baselineReason = null;
            var hasBaseline = false;
            double? elapsedDays = null;
            int? profitDelta = null;
            int? capitalDelta = null;
            double? profitPerDay = null;
            double? capitalPerDay = null;
            double? previousDay = null;
            int? previousCapital = null;
            int? previousProfitMade = null;

            if (prior == null)
            {
                baselineReason = "first_observation";
            }
            else if (day < prior.CampaignDay - MinElapsedDays)
            {
                baselineReason = "time_regression";
            }
            else if (prior.InitialCapital != initialCapital)
            {
                baselineReason = "workshop_basis_changed";
            }
            else
            {
                var elapsed = day - prior.CampaignDay;
                if (elapsed < MinElapsedDays)
                {
                    // Too close to the previous sample to produce a meaningful rate.
                    return;
                }

                hasBaseline = true;
                elapsedDays = Math.Round(elapsed, 4);
                previousDay = prior.CampaignDay;
                previousCapital = prior.Capital;
                previousProfitMade = prior.ProfitMade;
                profitDelta = profitMade - prior.ProfitMade;
                capitalDelta = capital - prior.Capital;
                profitPerDay = Math.Round(profitDelta.Value / elapsed, 1);
                capitalPerDay = Math.Round(capitalDelta.Value / elapsed, 1);
            }

            var observedAtUtc = DateTime.UtcNow;
            bool? playerAtWar;
            int? warKingdomCount;
            var warState = ResolveWarState(town, out playerAtWar, out warKingdomCount);
            var observation = new WorkshopProfitObservation
            {
                Key = key,
                ObservationId = settlement.StringId + "|" + typeId + "|" + observedAtUtc.Ticks.ToString(Invariant) + "|" + (trigger ?? string.Empty),
                ObservedAtUtc = observedAtUtc.ToString("o", Invariant),
                CampaignDay = Math.Round(day, 4),
                Trigger = trigger ?? string.Empty,
                SettlementId = settlement.StringId,
                Town = settlement.Name != null ? settlement.Name.ToString() : settlement.StringId,
                WorkshopTypeId = typeId,
                Business = workshopType.Name != null ? workshopType.Name.ToString() : typeId,
                Owner = ownerName,
                OwnedByPlayer = ownedByPlayer,
                OwnerClan = owner?.Clan?.Name?.ToString() ?? string.Empty,
                OwnerRelation = ownerRelation,
                TownOwnerClan = town.OwnerClan?.Name?.ToString() ?? string.Empty,
                TownOwnerKingdom = town.OwnerClan?.Kingdom?.Name?.ToString() ?? string.Empty,
                WarState = warState,
                PlayerAtWar = playerAtWar,
                WarKingdomCount = warKingdomCount,
                Prosperity = prosperity,
                Capital = capital,
                InitialCapital = initialCapital,
                ProfitMade = profitMade,
                ExpensePerDay = expensePerDay,
                LastRunCampaignDay = Math.Round(lastRunDay, 4),
                HasBaseline = hasBaseline,
                BaselineReason = baselineReason,
                PreviousCampaignDay = previousDay,
                PreviousCapital = previousCapital,
                PreviousProfitMade = previousProfitMade,
                ElapsedDays = elapsedDays,
                ProfitDelta = profitDelta,
                CapitalDelta = capitalDelta,
                ProfitPerDay = profitPerDay,
                CapitalPerDay = capitalPerDay
            };

            PriorByKey[key] = observation;
            AccumulateObservationLocked(
                settlement.StringId + "|" + typeId,
                observation.Town,
                observation.Business,
                typeId,
                observation.OwnedByPlayer,
                observation.HasBaseline,
                observation.ElapsedDays,
                observation.CapitalDelta);
            RecentObservations.Add(observation);
            while (RecentObservations.Count > MaxRecentObservationsInReport)
            {
                RecentObservations.RemoveAt(0);
            }

            _observationCount++;
            _generation++;
            AppendLogLocked(observation);
            DebugLogger.Test(
                $"[TBG WORKSHOPS] obs {observation.ObservationId} town={observation.Town} business={observation.WorkshopTypeId} day={observation.CampaignDay} baseline={observation.HasBaseline} capitalPerDay={observation.CapitalPerDay}",
                showInGame: false);
        }

        private static double? ReadOwnerRelation(Hero owner)
        {
            try
            {
                if (owner == null || Hero.MainHero == null)
                {
                    return null;
                }

                return Math.Round((double)owner.GetRelationWithPlayer(), 1);
            }
            catch
            {
                return null;
            }
        }

        private static bool IsPlayerOwned(Workshop workshop)
        {
            try
            {
                var owner = workshop?.Owner;
                if (owner == null)
                {
                    return false;
                }

                if (owner == Hero.MainHero)
                {
                    return true;
                }

                var playerClan = Clan.PlayerClan;
                return playerClan != null && owner.Clan == playerClan;
            }
            catch
            {
                return false;
            }
        }

        private static string ResolveWarState(Town town, out bool? playerAtWar, out int? warKingdomCount)
        {
            return TownWarStateResolver.Resolve(town, out playerAtWar, out warKingdomCount);
        }

        private static int ReadProsperity(Town town)
        {
            try
            {
                return (int)Math.Round(town.Prosperity);
            }
            catch
            {
                return 0;
            }
        }

        private static double ReadCampaignDay()
        {
            try
            {
                return CampaignTime.Now.ToDays;
            }
            catch
            {
                return 0d;
            }
        }

        private static void AppendLogLocked(WorkshopProfitObservation observation)
        {
            try
            {
                var dir = Path.GetDirectoryName(LogPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                var builder = new StringBuilder();
                WriteObservationJson(builder, observation, compact: true);
                File.AppendAllText(LogPath, builder.ToString() + Environment.NewLine, new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                RecordWarningLocked("append log failed: " + ex.Message);
            }
        }

        private static void WriteReportLocked()
        {
            try
            {
                var builder = new StringBuilder();
                var generatedUtc = DateTime.UtcNow.ToString("o", Invariant);
                var latest = PriorByKey.Values
                    .OrderBy(x => x.Town, StringComparer.OrdinalIgnoreCase)
                    .ThenBy(x => x.WorkshopTypeId, StringComparer.OrdinalIgnoreCase)
                    .ToList();

                builder.AppendLine("{");
                builder.AppendLine($"  \"schema\": \"{ReportSchema}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{Escape(generatedUtc)}\",");
                builder.AppendLine($"  \"campaignDay\": {(latest.Count > 0 ? latest[0].CampaignDay.ToString("0.####", Invariant) : "0")},");
                builder.AppendLine($"  \"generation\": {_generation},");
                builder.AppendLine($"  \"observationCount\": {_observationCount},");
                builder.AppendLine($"  \"businessesTracked\": {latest.Count},");
                builder.AppendLine($"  \"ownedBusinessesTracked\": {latest.Count(x => x.OwnedByPlayer)},");
                builder.AppendLine("  \"capturePolicy\": \"map ready, daily tick, and manual snapshot sample every town's workshops; town entry samples that town; read-only, no game input\",");
                builder.AppendLine("  \"levelAvailability\": \"installed game API exposes no Workshop.Level; prosperity is the available town-level indicator\",");
                builder.AppendLine("  \"semantics\": {");
                builder.AppendLine("    \"profitMade\": \"game value max(capital - initialCapital, 0)\",");
                builder.AppendLine("    \"profitDelta\": \"profitMade minus previous profitMade for the same town + workshop type\",");
                builder.AppendLine("    \"capitalDelta\": \"signed capital minus previous capital; shows losses too\",");
                builder.AppendLine("    \"capitalPerDay\": \"capitalDelta divided by elapsedDays\",");
                builder.AppendLine("    \"profitPerDay\": \"profitDelta divided by elapsedDays\"");
                builder.AppendLine("  },");
                builder.AppendLine("  \"requiredSchema\": \"" + ObservationSchema + "\",");
                builder.AppendLine("  \"logPath\": \"" + Escape(LogFileName) + "\",");
                builder.AppendLine("  \"latest\": [");
                AppendObservationList(builder, latest);
                builder.AppendLine("  ],");
                builder.AppendLine("  \"recentObservations\": [");
                AppendObservationList(builder, RecentObservations);
                builder.AppendLine("  ],");
                builder.AppendLine("  \"warnings\": [");
                for (var i = 0; i < Warnings.Count; i++)
                {
                    builder.Append("    \"").Append(Escape(Warnings[i])).Append("\"");
                    builder.AppendLine(i < Warnings.Count - 1 ? "," : string.Empty);
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");

                File.WriteAllText(ReportPath, builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG WORKSHOPS] failed to write watch report: " + ex.Message, showInGame: false);
            }
        }

        private static void AppendObservationList(StringBuilder builder, IList<WorkshopProfitObservation> items)
        {
            for (var i = 0; i < items.Count; i++)
            {
                if (i > 0)
                {
                    builder.AppendLine(",");
                }

                WriteObservationJson(builder, items[i], compact: false, indent: "    ");
            }

            if (items.Count > 0)
            {
                builder.AppendLine();
            }
        }

        private static void WriteObservationJson(
            StringBuilder builder,
            WorkshopProfitObservation o,
            bool compact,
            string indent = "")
        {
            if (compact)
            {
                builder.Append("{");
                builder.Append("\"schema\":\"").Append(ObservationSchema).Append("\",");
                builder.Append("\"observationId\":\"").Append(Escape(o.ObservationId)).Append("\",");
                builder.Append("\"observedAtUtc\":\"").Append(Escape(o.ObservedAtUtc)).Append("\",");
                builder.Append("\"campaignDay\":").Append(o.CampaignDay.ToString("0.####", Invariant)).Append(",");
                builder.Append("\"trigger\":\"").Append(Escape(o.Trigger)).Append("\",");
                builder.Append("\"settlementId\":\"").Append(Escape(o.SettlementId)).Append("\",");
                builder.Append("\"town\":\"").Append(Escape(o.Town)).Append("\",");
                builder.Append("\"workshopTypeId\":\"").Append(Escape(o.WorkshopTypeId)).Append("\",");
                builder.Append("\"business\":\"").Append(Escape(o.Business)).Append("\",");
                builder.Append("\"owner\":\"").Append(Escape(o.Owner)).Append("\",");
                builder.Append("\"ownedByPlayer\":").Append(o.OwnedByPlayer ? "true" : "false").Append(",");
                builder.Append("\"ownerClan\":\"").Append(Escape(o.OwnerClan)).Append("\",");
                builder.Append("\"ownerRelation\":").Append(NullableNumber(o.OwnerRelation)).Append(",");
                builder.Append("\"townOwnerClan\":\"").Append(Escape(o.TownOwnerClan)).Append("\",");
                builder.Append("\"townOwnerKingdom\":\"").Append(Escape(o.TownOwnerKingdom)).Append("\",");
                builder.Append("\"warState\":\"").Append(Escape(o.WarState)).Append("\",");
                builder.Append("\"playerAtWar\":").Append(NullableBool(o.PlayerAtWar)).Append(",");
                builder.Append("\"warKingdomCount\":").Append(NullableInt(o.WarKingdomCount)).Append(",");
                builder.Append("\"prosperity\":").Append(o.Prosperity.ToString(Invariant)).Append(",");
                builder.Append("\"capital\":").Append(o.Capital.ToString(Invariant)).Append(",");
                builder.Append("\"initialCapital\":").Append(o.InitialCapital.ToString(Invariant)).Append(",");
                builder.Append("\"profitMade\":").Append(o.ProfitMade.ToString(Invariant)).Append(",");
                builder.Append("\"expensePerDay\":").Append(o.ExpensePerDay.ToString(Invariant)).Append(",");
                builder.Append("\"lastRunCampaignDay\":").Append(o.LastRunCampaignDay.ToString("0.####", Invariant)).Append(",");
                builder.Append("\"hasBaseline\":").Append(o.HasBaseline ? "true" : "false").Append(",");
                builder.Append("\"baselineReason\":").Append(NullableString(o.BaselineReason)).Append(",");
                builder.Append("\"previousCampaignDay\":").Append(NullableNumber(o.PreviousCampaignDay)).Append(",");
                builder.Append("\"previousCapital\":").Append(NullableInt(o.PreviousCapital)).Append(",");
                builder.Append("\"previousProfitMade\":").Append(NullableInt(o.PreviousProfitMade)).Append(",");
                builder.Append("\"elapsedDays\":").Append(NullableNumber(o.ElapsedDays)).Append(",");
                builder.Append("\"profitDelta\":").Append(NullableInt(o.ProfitDelta)).Append(",");
                builder.Append("\"capitalDelta\":").Append(NullableInt(o.CapitalDelta)).Append(",");
                builder.Append("\"profitPerDay\":").Append(NullableNumber(o.ProfitPerDay)).Append(",");
                builder.Append("\"capitalPerDay\":").Append(NullableNumber(o.CapitalPerDay));
                builder.Append("}");
                return;
            }

            builder.AppendLine(indent + "{");
            builder.AppendLine(indent + "  \"schema\": \"" + ObservationSchema + "\",");
            builder.AppendLine(indent + "  \"observationId\": \"" + Escape(o.ObservationId) + "\",");
            builder.AppendLine(indent + "  \"observedAtUtc\": \"" + Escape(o.ObservedAtUtc) + "\",");
            builder.AppendLine(indent + "  \"campaignDay\": " + o.CampaignDay.ToString("0.####", Invariant) + ",");
            builder.AppendLine(indent + "  \"trigger\": \"" + Escape(o.Trigger) + "\",");
            builder.AppendLine(indent + "  \"settlementId\": \"" + Escape(o.SettlementId) + "\",");
            builder.AppendLine(indent + "  \"town\": \"" + Escape(o.Town) + "\",");
            builder.AppendLine(indent + "  \"workshopTypeId\": \"" + Escape(o.WorkshopTypeId) + "\",");
            builder.AppendLine(indent + "  \"business\": \"" + Escape(o.Business) + "\",");
            builder.AppendLine(indent + "  \"owner\": \"" + Escape(o.Owner) + "\",");
            builder.AppendLine(indent + "  \"ownedByPlayer\": " + (o.OwnedByPlayer ? "true" : "false") + ",");
            builder.AppendLine(indent + "  \"ownerClan\": \"" + Escape(o.OwnerClan) + "\",");
            builder.AppendLine(indent + "  \"ownerRelation\": " + NullableNumber(o.OwnerRelation) + ",");
            builder.AppendLine(indent + "  \"townOwnerClan\": \"" + Escape(o.TownOwnerClan) + "\",");
            builder.AppendLine(indent + "  \"townOwnerKingdom\": \"" + Escape(o.TownOwnerKingdom) + "\",");
            builder.AppendLine(indent + "  \"warState\": \"" + Escape(o.WarState) + "\",");
            builder.AppendLine(indent + "  \"playerAtWar\": " + NullableBool(o.PlayerAtWar) + ",");
            builder.AppendLine(indent + "  \"warKingdomCount\": " + NullableInt(o.WarKingdomCount) + ",");
            builder.AppendLine(indent + "  \"prosperity\": " + o.Prosperity.ToString(Invariant) + ",");
            builder.AppendLine(indent + "  \"capital\": " + o.Capital.ToString(Invariant) + ",");
            builder.AppendLine(indent + "  \"initialCapital\": " + o.InitialCapital.ToString(Invariant) + ",");
            builder.AppendLine(indent + "  \"profitMade\": " + o.ProfitMade.ToString(Invariant) + ",");
            builder.AppendLine(indent + "  \"expensePerDay\": " + o.ExpensePerDay.ToString(Invariant) + ",");
            builder.AppendLine(indent + "  \"lastRunCampaignDay\": " + o.LastRunCampaignDay.ToString("0.####", Invariant) + ",");
            builder.AppendLine(indent + "  \"hasBaseline\": " + (o.HasBaseline ? "true" : "false") + ",");
            builder.AppendLine(indent + "  \"baselineReason\": " + NullableString(o.BaselineReason) + ",");
            builder.AppendLine(indent + "  \"previousCampaignDay\": " + NullableNumber(o.PreviousCampaignDay) + ",");
            builder.AppendLine(indent + "  \"previousCapital\": " + NullableInt(o.PreviousCapital) + ",");
            builder.AppendLine(indent + "  \"previousProfitMade\": " + NullableInt(o.PreviousProfitMade) + ",");
            builder.AppendLine(indent + "  \"elapsedDays\": " + NullableNumber(o.ElapsedDays) + ",");
            builder.AppendLine(indent + "  \"profitDelta\": " + NullableInt(o.ProfitDelta) + ",");
            builder.AppendLine(indent + "  \"capitalDelta\": " + NullableInt(o.CapitalDelta) + ",");
            builder.AppendLine(indent + "  \"profitPerDay\": " + NullableNumber(o.ProfitPerDay) + ",");
            builder.AppendLine(indent + "  \"capitalPerDay\": " + NullableNumber(o.CapitalPerDay));
            builder.Append(indent + "}");
        }

        private static string BuildPriorKey(string settlementId, string typeId, string ownerName)
        {
            // Two workshops of the same type can exist in one town with different owners.
            // The owner name keeps their prior samples in separate slots.
            return settlementId + "|" + typeId + "|" + (ownerName ?? string.Empty).Trim().ToLowerInvariant();
        }

        private static WorkshopProfitObservation TryParsePriorLine(string line)
        {
            var schema = ExtractString(line, "schema");
            if (!string.Equals(schema, ObservationSchema, StringComparison.Ordinal))
            {
                return null;
            }

            var settlementId = ExtractString(line, "settlementId");
            var typeId = ExtractString(line, "workshopTypeId");
            var campaignDay = ExtractDouble(line, "campaignDay");
            if (string.IsNullOrEmpty(settlementId) || string.IsNullOrEmpty(typeId) || !campaignDay.HasValue)
            {
                return null;
            }

            var owner = ExtractString(line, "owner") ?? string.Empty;
            return new WorkshopProfitObservation
            {
                Key = BuildPriorKey(settlementId, typeId, owner),
                ObservationId = ExtractString(line, "observationId") ?? string.Empty,
                Town = ExtractString(line, "town") ?? settlementId,
                SettlementId = settlementId,
                WorkshopTypeId = typeId,
                Owner = owner,
                OwnedByPlayer = ExtractBool(line, "ownedByPlayer"),
                CampaignDay = campaignDay.Value,
                Capital = (int)(ExtractDouble(line, "capital") ?? 0),
                InitialCapital = (int)(ExtractDouble(line, "initialCapital") ?? 0),
                ProfitMade = (int)(ExtractDouble(line, "profitMade") ?? 0)
            };
        }

        private static string ExtractString(string line, string name)
        {
            var match = Regex.Match(line, "\"" + Regex.Escape(name) + "\":\"((?:\\\\.|[^\"\\\\])*)\"");
            if (!match.Success)
            {
                return null;
            }

            return match.Groups[1].Value.Replace("\\\"", "\"").Replace("\\\\", "\\");
        }

        private static double? ExtractDouble(string line, string name)
        {
            var match = Regex.Match(line, "\"" + Regex.Escape(name) + "\":(-?[0-9]+(?:\\.[0-9]+)?)");
            if (!match.Success)
            {
                return null;
            }

            double value;
            if (double.TryParse(match.Groups[1].Value, NumberStyles.Float, Invariant, out value))
            {
                return value;
            }

            return null;
        }

        private static bool ExtractBool(string line, string name)
        {
            var match = Regex.Match(line, "\"" + Regex.Escape(name) + "\":(true|false)");
            return match.Success && string.Equals(match.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
        }

        private static void RecordWarning(string message)
        {
            lock (Sync)
            {
                RecordWarningLocked(message);
            }
        }

        private static void RecordWarningLocked(string message)
        {
            if (string.IsNullOrEmpty(message) || Warnings.Contains(message))
            {
                return;
            }

            Warnings.Add(message);
            while (Warnings.Count > MaxWarnings)
            {
                Warnings.RemoveAt(0);
            }

            DebugLogger.Test("[TBG WORKSHOPS] warning: " + message, showInGame: false);
        }

        private static string NullableString(string value)
        {
            if (value == null)
            {
                return "null";
            }

            return "\"" + Escape(value) + "\"";
        }

        private static string NullableInt(int? value)
        {
            return value.HasValue ? value.Value.ToString(Invariant) : "null";
        }

        private static string NullableBool(bool? value)
        {
            if (!value.HasValue)
            {
                return "null";
            }

            return value.Value ? "true" : "false";
        }

        private static string NullableNumber(double? value)
        {
            return value.HasValue ? value.Value.ToString("0.####", Invariant) : "null";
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
