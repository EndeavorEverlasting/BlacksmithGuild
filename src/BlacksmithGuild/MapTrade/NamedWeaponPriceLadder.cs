using System;
using System.Collections.Generic;

namespace BlacksmithGuild.MapTrade
{
    /// <summary>
    /// Named weapon price ladder for town-fund matching. The operator takes a town's gold at
    /// face value (never injects or edits town funds); the ladder gives a named weapon for
    /// every fund level so any town can be traded with:
    ///
    ///   3k, 5k, 10k, 20k, 30k, 40k, 50k ... (+10k steps) up to MaxTarget.
    ///
    /// Every ladder entry has a fixed target price and a deterministic weapon name
    /// ("Guild Edge 3K", "Guild Edge 5K", "Guild Edge 10K", "Guild Edge 20K", ...). The ladder
    /// is the money side of the trading lifecycle: a town with G gold can buy the highest
    /// ladder target that does not exceed G. For an item with a native average value A the
    /// smallest red (HighProfit) ladder target is the smallest target T with A &lt; T * 0.8,
    /// the same native rule as TradeProfitColorPolicy.
    ///
    /// Semantic naming: every ladder weapon title embeds what the weapon is worth and which
    /// authority made it (Human, Agent or Mod). The item authorship postfix then appends
    /// " forged by &lt;Hero Name&gt; (Smithing &lt;level&gt;)" so the final title carries all four
    /// facts at a glance: worth, maker hero, smithing level and provenance.
    /// </summary>
    public static class NamedWeaponPriceLadder
    {
        public const int LowestTarget = 3000;
        public const int FloorTarget = 5000;
        public const int SecondTarget = 10000;
        public const int SteppedBaseTarget = 20000;
        public const int Step = 10000;
        public const int MaxTarget = 1000000;
        public const string NamePrefix = "Guild Edge";

        public const string ProvenanceHuman = "Human";
        public const string ProvenanceAgent = "Agent";
        public const string ProvenanceMod = "Mod";

        public static IReadOnlyList<int> Targets(int maxTarget = MaxTarget)
        {
            var targets = new List<int> { LowestTarget, FloorTarget, SecondTarget };
            for (var value = SteppedBaseTarget; value <= maxTarget; value += Step)
            {
                targets.Add(value);
            }

            return targets;
        }

        public static bool IsLadderTarget(int value)
        {
            return value == LowestTarget
                || value == FloorTarget
                || value == SecondTarget
                || (value >= SteppedBaseTarget && value % Step == 0);
        }

        /// <summary>Deterministic named item for a ladder target, e.g. 40000 -> "Guild Edge 40K".</summary>
        public static string WeaponName(int target)
        {
            return NamePrefix + " " + (target / 1000) + "K";
        }

        /// <summary>
        /// Normalizes a provenance label to one of Human, Agent or Mod. Anything unknown is
        /// treated as Mod (the coded automation that forged the item).
        /// </summary>
        public static string NormalizeProvenance(string provenance)
        {
            if (string.Equals(provenance, ProvenanceHuman, StringComparison.OrdinalIgnoreCase))
            {
                return ProvenanceHuman;
            }

            if (string.Equals(provenance, ProvenanceAgent, StringComparison.OrdinalIgnoreCase))
            {
                return ProvenanceAgent;
            }

            return ProvenanceMod;
        }

        /// <summary>
        /// Semantic base title for a ladder weapon before the authorship postfix runs:
        /// "Guild Edge 5K | Worth 5120 | Sells 2470 at Marunath | Provenance: Mod". The target
        /// and Worth are native base value (the target when appraised is unknown). Sells is the
        /// native settlement sell quote when one is known; it is lower than Worth because the
        /// game applies the weapon sell penalty and the town supply/demand price factor.
        /// </summary>
        public static string BuildSemanticTitle(
            int target,
            int appraisedValue,
            string provenance,
            string heroName = null,
            int heroSmithingLevel = 0,
            int settlementSellPrice = 0,
            string settlementName = null)
        {
            var worth = appraisedValue > 0 ? appraisedValue : target;
            var title = WeaponName(target) + " | Worth " + worth;
            if (settlementSellPrice > 0)
            {
                title += " | Sells " + settlementSellPrice;
                if (!string.IsNullOrWhiteSpace(settlementName))
                {
                    title += " at " + settlementName.Trim();
                }
            }

            title += " | Provenance: " + NormalizeProvenance(provenance);
            if (!string.IsNullOrWhiteSpace(heroName))
            {
                title += " | forged by " + heroName + " (Smithing " + heroSmithingLevel + ")";
            }

            return title;
        }

        /// <summary>
        /// Parses the ladder target encoded in a ladder item title ("Guild Edge 5K ...").
        /// Returns 0 when the title is not a ladder weapon title.
        /// </summary>
        public static int ParseTargetFromTitle(string title)
        {
            if (string.IsNullOrWhiteSpace(title))
            {
                return 0;
            }

            var prefix = NamePrefix + " ";
            var index = title.IndexOf(prefix, StringComparison.OrdinalIgnoreCase);
            if (index < 0)
            {
                return 0;
            }

            var start = index + prefix.Length;
            var digits = 0;
            while (start + digits < title.Length && char.IsDigit(title[start + digits]))
            {
                digits++;
            }

            if (digits == 0 || start + digits >= title.Length)
            {
                return 0;
            }

            var suffix = char.ToUpperInvariant(title[start + digits]);
            if (suffix != 'K')
            {
                return 0;
            }

            int number;
            if (!int.TryParse(title.Substring(start, digits), out number) || number <= 0)
            {
                return 0;
            }

            return number * 1000;
        }

        public static bool IsLadderWeaponTitle(string title)
        {
            return ParseTargetFromTitle(title) > 0;
        }

        /// <summary>
        /// Highest nominal ladder target (native base value) that fits the town's gold G.
        /// This is only a planning helper: a sale is actually allowed when the native town
        /// sell quote fits the town gold, because the sell quote is lower than base value.
        /// The town's gold is never modified to fit the item. Returns 0 below the 3k floor.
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
