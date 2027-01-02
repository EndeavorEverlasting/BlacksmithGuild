using BlacksmithGuild.DevTools;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;

namespace BlacksmithGuild.MapTrade
{
    public static class MapTradeVisibleMovementDriver
    {
        public static bool TryStartTravel(MapTradeMission mission, out string detail)
        {
            return TryStartTravel(mission, "map_trade", out detail);
        }

        public static bool TryStartTravel(MapTradeMission mission, string source, out string detail)
        {
            detail = null;
            if (mission?.TargetSettlement == null)
            {
                detail = "no target settlement";
                return false;
            }

            // Every MapTrade/GuildLoop move goes through the central auto-travel gate:
            // explicit setting on (default off), explicit auto mode, and center-prompt consent.
            return AutoTravelService.TryStartTravelToSettlement(
                mission.TargetSettlement,
                string.IsNullOrWhiteSpace(source) ? "map_trade" : source,
                out detail);
        }

        public static bool HasArrived(MapTradeMission mission)
        {
            if (mission?.TargetSettlement == null)
            {
                return false;
            }

            return CampaignMapMovementHelper.HasArrived(MobileParty.MainParty, mission.TargetSettlement);
        }

        public static bool TryDuckToNearestSafeTown(out string detail)
        {
            detail = null;
            var town = Cohesion.CohesionPartyScanner.FindNearestSafeTown(MobileParty.MainParty);
            if (town == null)
            {
                detail = "no safe town";
                return false;
            }

            return AutoTravelService.TryStartTravelToSettlement(
                town,
                "map_trade_duck",
                out detail,
                null,
                operatorApproved: true);
        }

        public static bool ShouldHoldForHostiles()
        {
            return MapTradeBanditAvoidanceService.HasBlockingHostiles(out _, out _);
        }

        public static void Hold()
        {
            CampaignMapMovementHelper.TryHold(MobileParty.MainParty);
        }
    }
}
