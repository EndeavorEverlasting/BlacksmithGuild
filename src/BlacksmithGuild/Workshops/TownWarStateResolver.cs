using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Settlements;

namespace BlacksmithGuild.Workshops
{
    // Shared war-state evaluation for town observations (workshop watch and goods price watch).
    // warState is active_war when the town kingdom is at war with any other kingdom or the
    // player faction is at war with the town; none when neither; unknown when not evaluated.
    internal static class TownWarStateResolver
    {
        public static string Resolve(Town town, out bool? playerAtWar, out int? warKingdomCount)
        {
            playerAtWar = null;
            warKingdomCount = null;
            try
            {
                var townClan = town?.OwnerClan;
                var playerClan = Clan.PlayerClan;
                if (townClan == null || playerClan == null)
                {
                    return "unknown";
                }

                var townKingdom = townClan.Kingdom;

                // Player-war signal: the player faction (kingdom when in one, otherwise
                // the independent clan) at war with the town's faction.
                var pAtWar = false;
                if (townClan != playerClan)
                {
                    var playerKingdom = playerClan.Kingdom;
                    IFaction playerFaction = playerKingdom != null ? (IFaction)playerKingdom : playerClan;
                    IFaction townFaction = townKingdom != null ? (IFaction)townKingdom : townClan;
                    if (playerFaction != townFaction)
                    {
                        pAtWar = playerFaction.IsAtWarWith(townFaction)
                                 || FactionManager.IsAtWarAgainstFaction(playerFaction, townFaction);
                    }
                }
                playerAtWar = pAtWar;

                // Town-at-war signal: the town's kingdom at war with any other kingdom.
                // This works when the player has no kingdom and cannot be at war with anyone.
                var kingdomCount = 0;
                if (townKingdom != null)
                {
                    foreach (var other in Kingdom.All)
                    {
                        if (other == null || other == townKingdom)
                        {
                            continue;
                        }

                        if (townKingdom.IsAtWarWith(other)
                            || FactionManager.IsAtWarAgainstFaction(townKingdom, other))
                        {
                            kingdomCount++;
                        }
                    }
                }
                warKingdomCount = kingdomCount;

                return (kingdomCount > 0 || pAtWar) ? "active_war" : "none";
            }
            catch
            {
                return "unknown";
            }
        }
    }
}
