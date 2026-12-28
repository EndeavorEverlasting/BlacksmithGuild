using System;
using System.Collections.Generic;
using System.Linq;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;

namespace BlacksmithGuild.ClanIntel
{
    public static class MarriageCandidateService
    {
        public const string AnalyzeMarriageCandidatesCommand = "AnalyzeMarriageCandidates";
        public const int ReportLineCount = 10;

        private static readonly string[] TraitOrder = { "Valor", "Mercy", "Honor", "Generosity", "Calculating" };

        private static MarriageCandidatesReport _lastReport;

        public static bool AnalyzeNow(string source = AnalyzeMarriageCandidatesCommand)
        {
            GameSessionState.Refresh();
            if (!GameSessionState.IsCampaignMapReady)
            {
                InGameNotice.Blocked($"TBG MARRIAGE: {GameSessionState.GetCampaignMapBlockDetail()}");
                return false;
            }

            var candidates = MarriageCandidateScanner.Scan(out var aliveCount, out var eligibleCount);
            var top = candidates.Count > 0 ? candidates[0] : null;
            var topWhere = top != null ? DescribeWhere(top) : string.Empty;
            var report = new MarriageCandidatesReport
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = source,
                ReadOnly = true,
                MutationApplied = false,
                Doctrine = ClanIntelDoctrine.DefaultDoctrine,
                AliveHeroCount = aliveCount,
                EligibleHeroCount = eligibleCount,
                Candidates = candidates,
                TopCandidate = top,
                Verdict = top != null
                    ? $"found {candidates.Count} suitor(s) world-wide ({aliveCount} living heroes scanned); top: {top.Candidate} ({top.Clan}) at {topWhere} — traits {FormatTraits(top)}, avg skill {top.SkillAverage:0}, clan risk {top.ClanRisk}, score {top.Score:0}"
                    : $"no eligible suitors among {aliveCount} living heroes"
            };

            _lastReport = report;
            ClanJsonWriter.WriteMarriageCandidates(report);
            var formatter = ReportFormatter.BeginReport("SUITOR SEARCH", source, "marriage-candidates");
            var rank = 0;
            foreach (var c in candidates.Take(ReportLineCount))
            {
                rank++;
                formatter.TableLine(
                    $"- #{rank} {c.Candidate} ({c.Clan}, {c.Culture}) at {DescribeWhere(c)} | traits {FormatTraits(c)} | skills avg {c.SkillAverage:0}, top {c.TopSkills} | clan risk {DescribeRisk(c)} | score {c.Score:0}");
            }

            formatter.SummaryLine(report.Verdict);
            formatter.EndReport();
            InGameNotice.Info($"TBG SUITORS: {report.Verdict}");
            return true;
        }

        public static MarriageCandidatesReport LastReport => _lastReport;

        private static string DescribeWhere(MarriageCandidateEntry c)
        {
            var where = string.IsNullOrEmpty(c.Location) ? (string.IsNullOrEmpty(c.Settlement) ? "unknown location" : c.Settlement) : c.Location;
            return c.Distance.HasValue ? $"{where} ({c.Distance.Value:0.0} map units away)" : where;
        }

        private static string DescribeRisk(MarriageCandidateEntry c)
        {
            if (c.ClanRiskReasons == null || c.ClanRiskReasons.Count == 0)
            {
                return c.ClanRisk;
            }

            return $"{c.ClanRisk} ({string.Join("; ", c.ClanRiskReasons)})";
        }

        private static string FormatTraits(MarriageCandidateEntry c)
        {
            if (c.Traits == null || c.Traits.Count == 0)
            {
                return "no traits read";
            }

            var parts = new List<string>();
            foreach (var key in TraitOrder)
            {
                if (c.Traits.TryGetValue(key, out var value))
                {
                    parts.Add($"{key} {(value > 0 ? "+" : string.Empty)}{value}");
                }
            }

            return parts.Count > 0 ? string.Join(" ", parts) : "no traits read";
        }
    }
}
