using System;
using System.Reflection;
using BlacksmithGuild.DevTools;
using TaleWorlds.CampaignSystem;

namespace BlacksmithGuild.Trainer
{
    /// <summary>
    /// Opt-in trainer lever for the player clan's renown and tier. Nothing runs unless
    /// the operator calls the lever (hidden backend command or trainer config).
    /// </summary>
    public static class ClanTierTrainerService
    {
        public const float MinRenown = 0f;
        public const float MaxRenown = 10000000f;

        public static bool TryApplyConfigured(TrainerConfig config, out string detail)
        {
            detail = null;
            if (config == null || !config.Enabled)
            {
                return true;
            }

            if (config.ClanTier >= 0)
            {
                return TrySetPlayerClanTier(config.ClanTier, out detail);
            }

            if (config.RenownTarget >= 0)
            {
                return TrySetPlayerClanRenown(config.RenownTarget, out detail);
            }

            return true;
        }

        public static bool TrySetPlayerClanRenown(float target, out string detail)
        {
            detail = null;
            try
            {
                var campaign = Campaign.Current;
                var clan = Clan.PlayerClan;
                var tierModel = campaign?.Models?.ClanTierModel;
                if (campaign == null || clan == null || tierModel == null)
                {
                    detail = "Player clan or ClanTierModel is unavailable (load a campaign first).";
                    DebugLogger.Test($"[TBG TRAINER] {detail}", showInGame: false);
                    return false;
                }

                if (float.IsNaN(target) || float.IsInfinity(target))
                {
                    detail = "Renown target is not a valid number.";
                    return false;
                }

                target = Math.Max(MinRenown, Math.Min(MaxRenown, target));
                var beforeRenown = clan.Renown;
                var beforeTier = clan.Tier;

                clan.Renown = target;
                var expectedTier = tierModel.CalculateTier(clan);
                // AddRenown recalculates Tier from Renown and fires the tier-changed event.
                clan.AddRenown(0f, false);
                if (clan.Tier != expectedTier)
                {
                    SetTierDirect(clan, expectedTier);
                }

                detail = $"Clan renown {beforeRenown:0} -> {clan.Renown:0}, tier {beforeTier} -> {clan.Tier} (requested renown {target:0}).";
                DebugLogger.Test($"[TBG TRAINER] {detail}", showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                detail = $"Could not set clan renown: {ex.Message}";
                DebugLogger.Test($"[TBG TRAINER] {detail}", showInGame: false);
                return false;
            }
        }

        public static bool TrySetPlayerClanTier(int tier, out string detail)
        {
            detail = null;
            try
            {
                var campaign = Campaign.Current;
                var tierModel = campaign?.Models?.ClanTierModel;
                if (campaign == null || Clan.PlayerClan == null || tierModel == null)
                {
                    detail = "Player clan or ClanTierModel is unavailable (load a campaign first).";
                    DebugLogger.Test($"[TBG TRAINER] {detail}", showInGame: false);
                    return false;
                }

                if (tier < tierModel.MinClanTier || tier > tierModel.MaxClanTier)
                {
                    detail = $"Clan tier must be {tierModel.MinClanTier}..{tierModel.MaxClanTier} (got {tier}).";
                    DebugLogger.Test($"[TBG TRAINER] {detail}", showInGame: false);
                    return false;
                }

                var requiredRenown = tierModel.GetRequiredRenownForTier(tier);
                var target = Math.Max(MinRenown, (float)requiredRenown);
                var ok = TrySetPlayerClanRenown(target, out var renownDetail);
                if (!ok)
                {
                    detail = renownDetail;
                    return false;
                }

                detail = $"Clan tier set to {Clan.PlayerClan.Tier} (requested {tier}); {renownDetail}";
                return true;
            }
            catch (Exception ex)
            {
                detail = $"Could not set clan tier: {ex.Message}";
                DebugLogger.Test($"[TBG TRAINER] {detail}", showInGame: false);
                return false;
            }
        }

        private static void SetTierDirect(Clan clan, int tier)
        {
            try
            {
                var property = typeof(Clan).GetProperty(
                    "Tier",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                var setter = property?.GetSetMethod(true);
                setter?.Invoke(clan, new object[] { tier });
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TRAINER] Direct tier set failed: {ex.Message}", showInGame: false);
            }
        }
    }
}
