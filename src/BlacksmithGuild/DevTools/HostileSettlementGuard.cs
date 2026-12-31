using System;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Cross-lifecycle governance: a settlement whose faction is at war with the player
    /// faction offers no town options. The game only opens the hostile gate menu
    /// ("town_outside": approach, disguise, besiege, leave), so blacksmithing, crafting
    /// orders, resupply, auto travel and the stamina loop must never target a hostile
    /// settlement. They choose a friendly settlement instead.
    /// </summary>
    public static class HostileSettlementGuard
    {
        public static bool IsHostileToPlayer(Settlement settlement)
        {
            try
            {
                if (settlement == null)
                {
                    return false;
                }

                var mainFaction = MobileParty.MainParty?.MapFaction
                    ?? Hero.MainHero?.MapFaction
                    ?? Clan.PlayerClan;
                var settlementFaction = settlement.MapFaction;
                if (mainFaction == null || settlementFaction == null)
                {
                    return false;
                }

                if (ReferenceEquals(mainFaction, settlementFaction))
                {
                    return false;
                }

                return mainFaction.IsAtWarWith(settlementFaction)
                       || FactionManager.IsAtWarAgainstFaction(mainFaction, settlementFaction);
            }
            catch
            {
                return false;
            }
        }
    }
}
