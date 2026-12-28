using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using BlacksmithGuild.DevTools;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.ObjectSystem;

namespace BlacksmithGuild.ClanIntel
{
    public static class MarriageCandidateScanner
    {
        private const string CourtshipNotCertified = "Courtship dialogue path not yet certified";

        private static readonly string[] GoodTraitIds = { "Valor", "Mercy", "Honor", "Generosity" };
        private const string CalculatingTraitId = "Calculating";
        private const int MarriageMinimumAge = 18;

        public static List<MarriageCandidateEntry> Scan(out int aliveHeroCount, out int eligibleHeroCount)
        {
            aliveHeroCount = 0;
            eligibleHeroCount = 0;
            var results = new List<MarriageCandidateEntry>();
            var main = Hero.MainHero;
            if (main == null || main.Spouse != null)
            {
                return results;
            }

            var marriageModel = Campaign.Current?.Models?.MarriageModel;
            var traitObjects = ResolveTraitObjects();
            var skillObjects = ResolveSkillObjects();
            var mainClan = main.Clan;
            var mainFaction = main.MapFaction;
            var hostileSafety = ClanRouteSafetyHelper.EvaluateRouteSafety(0f);
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var hero in Hero.AllAliveHeroes ?? Enumerable.Empty<Hero>())
            {
                if (hero == null || hero == main || hero.IsDead)
                {
                    continue;
                }

                aliveHeroCount++;

                if (!seen.Add(hero.StringId))
                {
                    continue;
                }

                if (hero.Spouse != null)
                {
                    continue;
                }

                if (mainClan != null && hero.Clan != null && ReferenceEquals(hero.Clan, mainClan))
                {
                    continue;
                }

                if (hero.Age < MarriageMinimumAge)
                {
                    continue;
                }

                if (!IsMarriageCandidate(hero, main, marriageModel))
                {
                    continue;
                }

                eligibleHeroCount++;

                var settlement = NobleNetworkScanner.ResolveHeroSettlementPublic(hero);
                var liveSettlement = ResolveLiveSettlement(hero);
                var movingParty = liveSettlement == null && !hero.IsPrisoner ? hero.PartyBelongedTo : null;
                var distance = liveSettlement != null
                    ? CampaignMapMovementHelper.Distance(MobileParty.MainParty, liveSettlement)
                    : movingParty != null && !ReferenceEquals(movingParty, MobileParty.MainParty)
                        ? CampaignMapMovementHelper.Distance(MobileParty.MainParty, movingParty)
                        : settlement != null
                            ? CampaignMapMovementHelper.Distance(MobileParty.MainParty, settlement)
                            : float.MaxValue;

                var candidate = new MarriageCandidateEntry
                {
                    HeroId = hero.StringId,
                    Candidate = hero.Name?.ToString() ?? hero.StringId,
                    Culture = hero.Culture?.Name?.ToString() ?? hero.Culture?.StringId,
                    Clan = hero.Clan?.Name?.ToString() ?? hero.Clan?.StringId,
                    Faction = hero.MapFaction?.Name?.ToString() ?? hero.MapFaction?.StringId,
                    Settlement = settlement?.Name?.ToString(),
                    Location = ResolveHeroLocation(hero, liveSettlement, movingParty),
                    Age = TryGetAge(hero),
                    ClanTier = hero.Clan?.Tier,
                    ClanRole = ResolveClanRole(hero),
                    Relation = SafeRelation(main, hero),
                    AtWarWithPlayerFaction = ResolveAtWar(mainFaction, hero.MapFaction),
                    Distance = distance == float.MaxValue ? (float?)null : distance,
                    RouteSafety = ResolveRouteSafety(distance, hostileSafety),
                    CourtshipAvailable = null,
                    Warnings = new List<string> { CourtshipNotCertified }
                };

                foreach (var traitObject in traitObjects)
                {
                    var value = SafeTraitLevel(hero, traitObject);
                    candidate.Traits[traitObject.StringId] = value;
                }

                foreach (var skillObject in skillObjects)
                {
                    candidate.Skills[skillObject.StringId] = SafeSkillValue(hero, skillObject);
                }

                ApplyTraitSummary(candidate);
                ApplySkillSummary(candidate);
                ApplyClanRisk(candidate);

                results.Add(candidate);
            }

            return MarriageCandidateScorer.ScoreAll(results, main);
        }

        private static bool IsMarriageCandidate(Hero candidate, Hero main, object marriageModel)
        {
            if (!(candidate.IsLord || candidate.IsNotable || candidate.IsFactionLeader || candidate.Clan?.Leader == candidate))
            {
                return false;
            }

            var modelResult = TryMarriageModelEligibility(main, candidate, marriageModel);
            if (modelResult.HasValue)
            {
                return modelResult.Value;
            }

            if (main.IsFemale == candidate.IsFemale)
            {
                return false;
            }

            if (!candidate.IsAlive)
            {
                return false;
            }

            return candidate.Age >= MarriageMinimumAge;
        }

        private static bool? TryMarriageModelEligibility(Hero main, Hero candidate, object marriageModel)
        {
            if (marriageModel == null)
            {
                return null;
            }

            try
            {
                var methods = marriageModel.GetType().GetMethods(BindingFlags.Public | BindingFlags.Instance);
                foreach (var method in methods)
                {
                    if (method.Name != "IsCoupleSuitableForMarriage" && method.Name != "CanHeroesMarry")
                    {
                        continue;
                    }

                    var parameters = method.GetParameters();
                    object[] args;
                    if (parameters.Length == 2)
                    {
                        args = new object[] { main, candidate };
                    }
                    else if (parameters.Length == 3 && parameters[2].ParameterType == typeof(bool))
                    {
                        args = new object[] { main, candidate, false };
                    }
                    else
                    {
                        continue;
                    }

                    var suitable = method.Invoke(marriageModel, args);
                    if (suitable is bool boolResult)
                    {
                        return boolResult;
                    }
                }
            }
            catch
            {
            }

            return null;
        }

        private static List<TraitObject> ResolveTraitObjects()
        {
            var list = new List<TraitObject>();
            try
            {
                var registered = MBObjectManager.Instance?.GetObjectTypeList<TraitObject>();
                if (registered != null)
                {
                    list.AddRange(registered.Where(t => t != null));
                }
            }
            catch
            {
            }

            if (list.Count == 0)
            {
                list.AddRange(new[]
                {
                    DefaultTraits.Valor,
                    DefaultTraits.Mercy,
                    DefaultTraits.Honor,
                    DefaultTraits.Generosity,
                    DefaultTraits.Calculating
                }.Where(t => t != null));
            }

            return list;
        }

        private static List<SkillObject> ResolveSkillObjects()
        {
            var list = new List<SkillObject>();
            try
            {
                var registered = MBObjectManager.Instance?.GetObjectTypeList<SkillObject>();
                if (registered != null)
                {
                    list.AddRange(registered.Where(s => s != null));
                }
            }
            catch
            {
            }

            if (list.Count == 0)
            {
                list.AddRange(new[]
                {
                    DefaultSkills.OneHanded, DefaultSkills.TwoHanded, DefaultSkills.Polearm,
                    DefaultSkills.Bow, DefaultSkills.Crossbow, DefaultSkills.Throwing,
                    DefaultSkills.Riding, DefaultSkills.Athletics, DefaultSkills.Crafting,
                    DefaultSkills.Tactics, DefaultSkills.Scouting, DefaultSkills.Roguery,
                    DefaultSkills.Charm, DefaultSkills.Leadership, DefaultSkills.Trade,
                    DefaultSkills.Steward, DefaultSkills.Medicine, DefaultSkills.Engineering
                }.Where(s => s != null));
            }

            return list;
        }

        private static int SafeTraitLevel(Hero hero, TraitObject trait)
        {
            try
            {
                return hero.GetTraitLevel(trait);
            }
            catch
            {
                return 0;
            }
        }

        private static int SafeSkillValue(Hero hero, SkillObject skill)
        {
            try
            {
                return hero.GetSkillValue(skill);
            }
            catch
            {
                return 0;
            }
        }

        private static void ApplyTraitSummary(MarriageCandidateEntry candidate)
        {
            var goodCount = 0;
            var strengthenedCount = 0;
            var badCount = 0;

            foreach (var pair in candidate.Traits)
            {
                var level = pair.Value;
                if (level >= 2)
                {
                    strengthenedCount++;
                }

                if (string.Equals(pair.Key, CalculatingTraitId, StringComparison.OrdinalIgnoreCase))
                {
                    if (level > 0)
                    {
                        badCount++;
                    }

                    continue;
                }

                if (level > 0)
                {
                    goodCount++;
                }
                else if (level < 0)
                {
                    badCount++;
                }
            }

            candidate.GoodTraitCount = goodCount;
            candidate.StrengthenedTraitCount = strengthenedCount;
            candidate.BadTraitCount = badCount;
        }

        private static void ApplySkillSummary(MarriageCandidateEntry candidate)
        {
            var total = 0;
            var max = 0;
            var topCount = 0;
            var ranked = new List<KeyValuePair<string, int>>();
            foreach (var pair in candidate.Skills)
            {
                var value = pair.Value;
                total += value;
                if (value > max)
                {
                    max = value;
                }

                if (value >= 200)
                {
                    topCount++;
                }

                ranked.Add(pair);
            }

            candidate.SkillTotal = total;
            candidate.SkillMax = max;
            candidate.SkillTopCount = topCount;
            var skillCount = candidate.Skills.Count;
            candidate.SkillAverage = skillCount > 0 ? (float)total / skillCount : 0f;
            candidate.TopSkills = string.Join(
                ", ",
                ranked
                    .OrderByDescending(p => p.Value)
                    .ThenBy(p => p.Key, StringComparer.OrdinalIgnoreCase)
                    .Take(3)
                    .Select(p => $"{p.Key} {p.Value}"));
        }

        private static void ApplyClanRisk(MarriageCandidateEntry candidate)
        {
            var reasons = new List<string>();
            var risky = false;

            if (candidate.AtWarWithPlayerFaction == true)
            {
                reasons.Add("At war with your faction");
                risky = true;
            }

            if (candidate.Relation.HasValue && candidate.Relation.Value <= -10)
            {
                reasons.Add($"Dislikes you (relation {candidate.Relation.Value})");
                risky = true;
            }
            else if (candidate.Relation.HasValue && candidate.Relation.Value < 0)
            {
                reasons.Add($"Relation {candidate.Relation.Value}");
            }

            foreach (var pair in candidate.Traits)
            {
                if (string.Equals(pair.Key, CalculatingTraitId, StringComparison.OrdinalIgnoreCase))
                {
                    if (pair.Value > 0)
                    {
                        reasons.Add($"Calculating +{pair.Value} (scheming)");
                    }

                    continue;
                }

                if (pair.Value < 0)
                {
                    var label = pair.Key == "Honor" ? "dishonest"
                        : pair.Key == "Mercy" ? "cruel"
                        : pair.Key == "Generosity" ? "stingy"
                        : pair.Key == "Valor" ? "cowardly"
                        : pair.Key;
                    reasons.Add($"{pair.Key} {pair.Value} ({label})");
                    if (pair.Key == "Honor")
                    {
                        risky = true;
                    }
                }
            }

            candidate.ClanRiskReasons = reasons;
            candidate.ClanRisk = risky ? "Risky" : reasons.Count > 0 ? "Watch" : "Safe";
        }

        private static Settlement ResolveLiveSettlement(Hero hero)
        {
            try
            {
                if (hero.CurrentSettlement != null)
                {
                    return hero.CurrentSettlement;
                }

                if (hero.PartyBelongedTo?.CurrentSettlement != null)
                {
                    return hero.PartyBelongedTo.CurrentSettlement;
                }

                if (hero.StayingInSettlement != null)
                {
                    return hero.StayingInSettlement;
                }
            }
            catch
            {
            }

            return null;
        }

        private static string ResolveHeroLocation(Hero hero, Settlement liveSettlement, MobileParty movingParty)
        {
            try
            {
                if (liveSettlement != null)
                {
                    return liveSettlement.Name?.ToString() ?? liveSettlement.StringId;
                }

                if (hero.IsPrisoner)
                {
                    return "Prisoner";
                }

                if (movingParty != null && !ReferenceEquals(movingParty, MobileParty.MainParty))
                {
                    var partyName = movingParty.Name?.ToString();
                    return string.IsNullOrEmpty(partyName) ? "Traveling" : $"Traveling with {partyName}";
                }

                var home = hero.HomeSettlement?.Name?.ToString();
                return string.IsNullOrEmpty(home) ? "Unknown" : $"Home base: {home}";
            }
            catch
            {
                return "Unknown";
            }
        }

        private static int? TryGetAge(Hero hero)
        {
            try
            {
                return (int)Math.Floor(hero.Age);
            }
            catch
            {
                return null;
            }
        }

        private static string ResolveClanRole(Hero hero)
        {
            try
            {
                if (hero.Clan == null)
                {
                    return hero.IsNotable ? "Notable" : "Independent";
                }

                if (ReferenceEquals(hero.Clan.Leader, hero))
                {
                    return "Clan leader";
                }

                if (hero.IsFactionLeader)
                {
                    return "Faction leader";
                }

                if (hero.IsLord)
                {
                    return "Clan member";
                }

                return hero.IsNotable ? "Notable" : hero.Occupation.ToString();
            }
            catch
            {
                return "Unknown";
            }
        }

        private static int? SafeRelation(Hero main, Hero other)
        {
            try
            {
                return main.GetRelation(other);
            }
            catch
            {
                return null;
            }
        }

        private static bool? ResolveAtWar(IFaction mainFaction, IFaction otherFaction)
        {
            try
            {
                if (mainFaction == null || otherFaction == null)
                {
                    return null;
                }

                return FactionManager.IsAtWarAgainstFaction(mainFaction, otherFaction);
            }
            catch
            {
                return null;
            }
        }

        private static string ResolveRouteSafety(float distance, string hostileSafety)
        {
            if (hostileSafety == "Unsafe")
            {
                return "Unsafe";
            }

            if (hostileSafety == "Medium")
            {
                return "Medium";
            }

            if (distance == float.MaxValue)
            {
                return "Unknown";
            }

            if (distance > ClanIntelDoctrine.MaxScanDistance * 0.75f)
            {
                return "LogisticallyBad";
            }

            return "Safe";
        }
    }

    public static class MarriageCandidateScorer
    {
        public const float DistancePenaltyPerUnit = 0.05f;

        public static List<MarriageCandidateEntry> ScoreAll(List<MarriageCandidateEntry> candidates, Hero main)
        {
            foreach (var candidate in candidates)
            {
                var score = 10f;
                var reasons = new List<string>();

                // Personality: the four good traits count most when strengthened (+2).
                var traitScore = 0f;
                foreach (var pair in candidate.Traits)
                {
                    var level = pair.Value;
                    if (string.Equals(pair.Key, "Calculating", StringComparison.OrdinalIgnoreCase))
                    {
                        traitScore -= Math.Max(0, level) * 6f;
                        continue;
                    }

                    traitScore += level * 8f;
                }

                score += traitScore;
                if (candidate.StrengthenedTraitCount > 0)
                {
                    reasons.Add($"{candidate.StrengthenedTraitCount} strengthened trait(s)");
                }

                if (candidate.GoodTraitCount > 0)
                {
                    reasons.Add($"{candidate.GoodTraitCount} good trait(s)");
                }

                if (candidate.BadTraitCount > 0)
                {
                    reasons.Add($"{candidate.BadTraitCount} bad trait(s)");
                }

                // Skills: average across every skill + bonus for maximized skills.
                var skillScore = candidate.SkillAverage * 0.5f + candidate.SkillTopCount * 4f;
                score += skillScore;
                if (candidate.SkillTopCount > 0)
                {
                    reasons.Add($"{candidate.SkillTopCount} skill(s) at 200+");
                }

                // Clan impact: never pick a suitor who will drag the clan into trouble.
                if (candidate.ClanRisk == "Risky")
                {
                    score -= 60f;
                    reasons.Add("Clan risk: " + string.Join("; ", candidate.ClanRiskReasons));
                }
                else if (candidate.ClanRisk == "Watch")
                {
                    score -= 12f;
                    if (candidate.ClanRiskReasons.Count > 0)
                    {
                        reasons.Add("Watch: " + string.Join("; ", candidate.ClanRiskReasons));
                    }
                }
                else
                {
                    score += 20f;
                }

                if (string.Equals(candidate.ClanRole, "Clan leader", StringComparison.OrdinalIgnoreCase))
                {
                    score += 8f;
                    reasons.Add("Binds a whole clan");
                }

                if (candidate.ClanTier.HasValue)
                {
                    score += candidate.ClanTier.Value * 3f;
                }

                if (main?.MapFaction != null && candidate.AtWarWithPlayerFaction == false
                    && SameFaction(main.MapFaction, candidate.Faction))
                {
                    score += 12f;
                    reasons.Add("Same faction as you");
                }

                if (main?.Culture != null && string.Equals(main.Culture.Name?.ToString(), candidate.Culture, StringComparison.OrdinalIgnoreCase))
                {
                    score += 4f;
                }

                if (candidate.Age.HasValue)
                {
                    if (candidate.Age.Value <= 35)
                    {
                        score += (35 - candidate.Age.Value) * 0.4f;
                    }
                    else if (candidate.Age.Value > 50)
                    {
                        score -= 5f;
                    }
                }

                if (candidate.RouteSafety == "Unsafe")
                {
                    score -= 25f;
                }
                else if (candidate.RouteSafety == "LogisticallyBad")
                {
                    score -= 8f;
                }

                if (candidate.Distance.HasValue)
                {
                    score -= candidate.Distance.Value * DistancePenaltyPerUnit;
                }

                candidate.Score = score;
                candidate.Reasons = reasons;
                candidate.PoliticalValue = candidate.ClanTier.HasValue && candidate.ClanTier.Value >= 4
                    || string.Equals(candidate.ClanRole, "Clan leader", StringComparison.OrdinalIgnoreCase)
                    ? "High"
                    : candidate.ClanTier.HasValue && candidate.ClanTier.Value >= 2 ? "Medium" : "Low";
                candidate.SkillsValue = candidate.SkillAverage >= 200f
                    ? "Exceptional"
                    : candidate.SkillAverage >= 140f ? "Strong"
                    : candidate.SkillAverage >= 90f ? "Solid" : "Modest";
                candidate.RecommendedAction = candidate.ClanRisk == "Risky"
                    ? "Avoid"
                    : score >= 120f ? "TravelAndCourt" : score >= 80f ? "Shortlist" : "Monitor";
                candidate.Category = ResolveCategory(candidate, score);
            }

            return candidates
                .OrderByDescending(c => c.Score)
                .ThenBy(c => c.Candidate, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        private static bool SameFaction(IFaction mainFaction, string candidateFactionName)
        {
            if (mainFaction == null || string.IsNullOrEmpty(candidateFactionName))
            {
                return false;
            }

            return string.Equals(mainFaction.Name?.ToString(), candidateFactionName, StringComparison.OrdinalIgnoreCase);
        }

        private static string ResolveCategory(MarriageCandidateEntry candidate, float score)
        {
            if (candidate.ClanRisk == "Risky")
            {
                return "Clan Risk";
            }

            if (candidate.RouteSafety == "Unsafe")
            {
                return "Unsafe Route";
            }

            if (score >= 140f)
            {
                return "Prime Suitor";
            }

            if (score >= 100f)
            {
                return "Good Suitor";
            }

            if (score >= 60f)
            {
                return "Backup Suitor";
            }

            return "Low Priority";
        }
    }
}
