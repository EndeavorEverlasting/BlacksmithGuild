using TaleWorlds.CampaignSystem;

namespace BlacksmithGuild.DevTools
{
    public static class EconomyTestScenarios
    {
        public const string RichPlayerEconomyTestName = "RichPlayerEconomyTest";
        public const string RestoreHeroGoldCommand = "RestoreHeroGoldNow";
        public const int RichPlayerGoldDelta = 100_000;
        public const int RestoredHeroGoldTarget = 20_000_000;

        /// <summary>Restores the main hero's gold to 20,000,000 (top-up when below target).</summary>
        public static DevCommandResult RunRestoreHeroGold()
        {
            LastFailReason = null;
            Hero hero;
            try
            {
                hero = Hero.MainHero;
            }
            catch
            {
                hero = null;
            }

            if (hero == null)
            {
                LastFailReason = "MainHero is null";
                ForgeStatus.SetTest(RestoreHeroGoldCommand, "FAIL", LastFailReason);
                return DevCommandResult.Failed;
            }

            var goldBefore = hero.Gold;
            var delta = RestoredHeroGoldTarget - goldBefore;
            if (delta > 0)
            {
                hero.ChangeHeroGold(delta);
            }

            var goldAfter = hero.Gold;
            DebugLogger.Test($"RestoreHeroGold: {goldBefore:N0} -> {goldAfter:N0} (target {RestoredHeroGoldTarget:N0})");
            if (goldAfter >= RestoredHeroGoldTarget)
            {
                ForgeStatus.SetTest(RestoreHeroGoldCommand, "PASS", $"hero gold {goldBefore:N0} -> {goldAfter:N0}");
                return DevCommandResult.Success;
            }

            LastFailReason = $"hero gold {goldAfter:N0} is below target {RestoredHeroGoldTarget:N0}";
            ForgeStatus.SetTest(RestoreHeroGoldCommand, "FAIL", LastFailReason);
            return DevCommandResult.Failed;
        }

        public static string LastFailReason { get; private set; }

        public static DevCommandResult RunRichPlayerEconomyTest()
        {
            LastFailReason = null;

            Hero hero;
            try
            {
                hero = Hero.MainHero;
            }
            catch
            {
                hero = null;
            }

            if (hero == null)
            {
                LastFailReason = "MainHero is null";
                DebugLogger.Test("Scenario: RichPlayerEconomyTest");
                DebugLogger.Test("FAIL — MainHero is null.");
                ForgeStatus.SetTest(RichPlayerEconomyTestName, "FAIL", "MainHero is null");
                return DevCommandResult.Failed;
            }

            int goldBefore = hero.Gold;
            int goldDelta = RichPlayerGoldDelta;

            DebugLogger.Test($"Scenario: {RichPlayerEconomyTestName}");
            DebugLogger.Test($"Gold before: {goldBefore:N0}");

            hero.ChangeHeroGold(goldDelta);

            int goldAfter = hero.Gold;
            int actualDelta = goldAfter - goldBefore;

            DebugLogger.Test($"Gold added: {goldDelta:N0}");
            DebugLogger.Test($"Gold after: {goldAfter:N0}");

            if (actualDelta == goldDelta)
            {
                DebugLogger.Test("PASS");
                ForgeStatus.SetTest(RichPlayerEconomyTestName, "PASS");
                ForgeStatus.RecordGoldTest(true, goldBefore, goldAfter, actualDelta);
                return DevCommandResult.Success;
            }

            var message = $"expected delta {goldDelta:N0}, actual delta {actualDelta:N0}";
            LastFailReason = message;
            DebugLogger.Test($"FAIL — {message}.");
            ForgeStatus.SetTest(RichPlayerEconomyTestName, "FAIL", message);
            ForgeStatus.RecordGoldTest(false, goldBefore, goldAfter, actualDelta);
            return DevCommandResult.Failed;
        }
    }
}
