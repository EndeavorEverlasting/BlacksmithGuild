using System.Collections.Generic;

namespace BlacksmithGuild.Workshops
{
    // One read-only workshop observation written by the mod. A baseline row has no delta fields.
    // A delta row compares the current workshop state with the previous observation of the same
    // settlement + workshop type taken by this mod (in memory or reloaded from the JSONL log).
    public sealed class WorkshopProfitObservation
    {
        public string Key { get; set; }
        public string ObservationId { get; set; }
        public string ObservedAtUtc { get; set; }
        public double CampaignDay { get; set; }
        public string Trigger { get; set; }
        public string SettlementId { get; set; }
        public string Town { get; set; }
        public string WorkshopTypeId { get; set; }
        public string Business { get; set; }
        public string Owner { get; set; }
        public bool OwnedByPlayer { get; set; }
        public string OwnerClan { get; set; }
        public double? OwnerRelation { get; set; }
        public string TownOwnerClan { get; set; }
        public string TownOwnerKingdom { get; set; }
        public string WarState { get; set; }
        public bool? PlayerAtWar { get; set; }
        public int? WarKingdomCount { get; set; }
        public int Prosperity { get; set; }
        public int Capital { get; set; }
        public int InitialCapital { get; set; }
        public int ProfitMade { get; set; }
        public int ExpensePerDay { get; set; }
        public double LastRunCampaignDay { get; set; }

        public bool HasBaseline { get; set; }
        public string BaselineReason { get; set; }
        public double? PreviousCampaignDay { get; set; }
        public int? PreviousCapital { get; set; }
        public int? PreviousProfitMade { get; set; }
        public double? ElapsedDays { get; set; }
        public int? ProfitDelta { get; set; }
        public int? CapitalDelta { get; set; }
        public double? ProfitPerDay { get; set; }
        public double? CapitalPerDay { get; set; }
    }

    // One ranked workshop purchase candidate for console summaries: net capital change per day
    // over all delta rows of the same town + workshop type.
    public sealed class WorkshopProfitCandidate
    {
        public string Town { get; set; }
        public string Business { get; set; }
        public string BusinessId { get; set; }
        public double NetPerDayWeighted { get; set; }
        public double DaysObserved { get; set; }
        public int DeltaCount { get; set; }
        public bool OwnedByPlayer { get; set; }
        public string Confidence { get; set; }
    }

    public sealed class WorkshopProfitWatchSummary
    {
        public bool Enabled { get; set; }
        public int Generation { get; set; }
        public int ObservationCount { get; set; }
        public int BusinessesTracked { get; set; }
        public int OwnedBusinessesTracked { get; set; }
        public string ReportPath { get; set; }
        public string LogPath { get; set; }
        public List<string> Warnings { get; set; } = new List<string>();
    }
}
