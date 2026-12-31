using System.Collections.Generic;

namespace BlacksmithGuild.MapTrade
{
    /// <summary>
    /// Named weapon price ladder for town-fund matching. The operator takes a town's gold at
    /// face value (never injects or edits town funds); the ladder gives a named weapon for
    /// every fund level so any town can be traded with:
    ///
    ///   5k, 10k, 20k, 30k, 40k, 50k ... (+10k steps) up to MaxTarget.
    ///
    /// Every ladder entry has a fixed target price and a deterministic weapon name
    /// ("Guild Edge 5K", "Guild Edge 10K", "Guild Edge 20K", ...). The ladder is the money
    /// side of the trading lifecycle: a town with G gold can buy the highest ladder target
    /// that does not exceed G. For an item with a native average value A the smallest red
    /// (HighProfit) ladder target is the smallest target T with A &lt; T * 0.8, the same
    /// native rule as TradeProfitColorPolicy.
    ///
    /// The crafted designs that reach each target value are built from the design doctrine
    /// (ForgeDesignDoctrine) when the high-value weapon formulas are pinned; this class is
    /// the game-free ladder contract those designs and the trade pass name their items with.
    /// </summary>
    public static class NamedWeaponPriceLadder
    {
        public const int FloorTarget = 5000;
        public const int SecondTarget = 10000;
        public const int SteppedBaseTarget = 20000;
        public const int Step = 10000;
        public const int MaxTarget = 1000000;
        public const string NamePrefix = "Guild Edge";

        public static IReadOnlyList<int> Targets(int maxTarget = MaxTarget)
        {
            var targets = new List<int> { FloorTarget, SecondTarget };
            for (var value = SteppedBaseTarget; value <= maxTarget; value += Step)
            {
                targets.Add(value);
            }

            return targets;
        }

        public static bool IsLadderTarget(int value)
        {
            return value == FloorTarget
                || value == SecondTarget
                || (value >= SteppedBaseTarget && value % Step == 0);
        }

        /// <summary>Deterministic named item for a ladder target, e.g. 40000 -> "Guild Edge 40K".</summary>
        public static string WeaponName(int target)
        {
            return NamePrefix + " " + (target / 1000) + "K";
        }

        /// <summary>
        /// Highest ladder target the town can pay at face value: the town's gold G is never
        /// modified to fit the item, the item is chosen to fit the town. Returns 0 when the
        /// town has less than the 5k floor.
        /// </summary>
        public static int SelectTargetForTownFunds(int townGold, int maxTarget = MaxTarget)
        {
            var best = 0;
            foreach (var target in Targets(maxTarget))
            {
                if (target <= townGold)
                {
                    best = target;
                }
            }

            return best;
        }

        /// <summary>
        /// Smallest ladder target that lands in the native red (HighProfit) band for an item
        /// whose native average value is averageValue: averageValue &lt; target * 0.8.
        /// Returns 0 when the average is unknown (native color Default, never sold) or when
        /// no ladder target reaches the red band.
        /// </summary>
        public static int SelectRedTarget(int averageValue, int maxTarget = MaxTarget)
        {
            if (averageValue <= 0)
            {
                return 0;
            }

            foreach (var target in Targets(maxTarget))
            {
                if (averageValue < target * TradeProfitColorPolicy.HighProfitFactor)
                {
                    return target;
                }
            }

            return 0;
        }
    }
}
