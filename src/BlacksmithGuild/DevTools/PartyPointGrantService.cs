using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using BlacksmithGuild;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Deterministic native console command for party point grants:
    /// tbg.grant_party_points [amount]
    /// tbg.grant_party_points [attributePoints] [focusPoints]
    /// Default (no arguments): +30 attribute and +30 focus for the main hero and every companion hero.
    /// </summary>
    public static class PartyPointGrantService
    {
        public const string GrantPartyPointsConsoleCommand = "tbg.grant_party_points";
        public const int DefaultPoints = 30;
        public const string ResultFileName = "BlacksmithGuild_PartyPointGrant.json";

        private static string _lastFailReason;

        public static string LastFailReason => _lastFailReason;
        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);

        private const string Usage =
            "Usage: tbg.grant_party_points (default +30 attribute/+30 focus) or tbg.grant_party_points <amount> or tbg.grant_party_points <attributePoints> <focusPoints>. Amounts 0..1,000,000; targets main hero and every companion hero.";

        [CommandLineFunctionality.CommandLineArgumentFunction("grant_party_points", "tbg")]
        public static string GrantPartyPointsNativeConsoleCommand(List<string> arguments)
        {
            return TryRunFromArguments(arguments, "console." + GrantPartyPointsConsoleCommand, out var detail)
                ? detail
                : "Party points failed: " + detail;
        }

        public static bool TryRunFromArguments(List<string> arguments, string source, out string detail)
        {
            _lastFailReason = null;
            var values = new List<string>();
            if (arguments != null)
            {
                foreach (var argument in arguments)
                {
                    if (!string.IsNullOrWhiteSpace(argument))
                    {
                        values.Add(argument.Trim());
                    }
                }
            }

            if (values.Count > 2)
            {
                detail = "Too many arguments. " + Usage;
                _lastFailReason = detail;
                ForgeStatus.SetTest(GrantPartyPointsConsoleCommand, "FAIL", detail);
                return false;
            }

            int attributePoints;
            int focusPoints;
            if (values.Count == 0)
            {
                attributePoints = DefaultPoints;
                focusPoints = DefaultPoints;
            }
            else if (values.Count == 1)
            {
                if (!TryParseAmount(values[0], out attributePoints))
                {
                    detail = $"Invalid amount '{values[0]}'. " + Usage;
                    _lastFailReason = detail;
                    ForgeStatus.SetTest(GrantPartyPointsConsoleCommand, "FAIL", detail);
                    return false;
                }

                focusPoints = attributePoints;
            }
            else
            {
                if (!TryParseAmount(values[0], out attributePoints) || !TryParseAmount(values[1], out focusPoints))
                {
                    detail = "Invalid attribute or focus amount. " + Usage;
                    _lastFailReason = detail;
                    ForgeStatus.SetTest(GrantPartyPointsConsoleCommand, "FAIL", detail);
                    return false;
                }
            }

            if (attributePoints == 0 && focusPoints == 0)
            {
                detail = "At least one of attributePoints or focusPoints must be greater than 0. " + Usage;
                _lastFailReason = detail;
                ForgeStatus.SetTest(GrantPartyPointsConsoleCommand, "FAIL", detail);
                return false;
            }

            return TryGrantPartyPoints(attributePoints, focusPoints, source, out detail);
        }

        public static bool TryGrantPartyPoints(int attributePoints, int focusPoints, string source, out string detail)
        {
            _lastFailReason = null;
            var snapshots = new List<HeroGrantSnapshot>();
            var receiptLines = new List<string>();
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? GrantPartyPointsConsoleCommand : source;

            if (attributePoints < 0 || focusPoints < 0
                || attributePoints > HeroProgressionDevTools.MaxGrantPoints
                || focusPoints > HeroProgressionDevTools.MaxGrantPoints
                || (attributePoints == 0 && focusPoints == 0))
            {
                return Fail(
                    $"Point amounts must be 0..{HeroProgressionDevTools.MaxGrantPoints} and at least one pool must be above 0. " + Usage,
                    effectiveSource,
                    attributePoints,
                    focusPoints,
                    snapshots,
                    receiptLines,
                    out detail);
            }

            try
            {
                var mainHero = Hero.MainHero;
                if (mainHero == null || mainHero.HeroDeveloper == null)
                {
                    return Fail(
                        "campaign is not ready; load a save first.",
                        effectiveSource,
                        attributePoints,
                        focusPoints,
                        snapshots,
                        receiptLines,
                        out detail);
                }

                var targets = HeroProgressionDevTools.GetPartyProgressionTargets();
                if (targets == null || targets.Count == 0)
                {
                    return Fail(
                        "no eligible heroes were found for the grant.",
                        effectiveSource,
                        attributePoints,
                        focusPoints,
                        snapshots,
                        receiptLines,
                        out detail);
                }

                foreach (var targetHero in targets)
                {
                    if (targetHero?.HeroDeveloper == null)
                    {
                        return Fail(
                            "HeroDeveloper unavailable for one grant target.",
                            effectiveSource,
                            attributePoints,
                            focusPoints,
                            snapshots,
                            receiptLines,
                            out detail);
                    }

                    var before = CharacterProgressionSnapshot.Capture(targetHero);
                    if (!before.UnspentAttributeAvailable || !before.UnspentFocusAvailable)
                    {
                        return Fail(
                            "unspent point values are unavailable for one grant target.",
                            effectiveSource,
                            attributePoints,
                            focusPoints,
                            snapshots,
                            receiptLines,
                            out detail);
                    }
                }

                foreach (var targetHero in targets)
                {
                    var mainHeroTarget = targetHero == mainHero;
                    var heroLabel = mainHeroTarget ? "main hero" : SafeHeroLabel(targetHero);
                    var before = CharacterProgressionSnapshot.Capture(targetHero);
                    if (attributePoints > 0 && !HeroProgressionDevTools.AddUnspentAttributePoints(targetHero, attributePoints))
                    {
                        return Fail(
                            $"could not add unspent attribute points for {heroLabel}.",
                            effectiveSource,
                            attributePoints,
                            focusPoints,
                            snapshots,
                            receiptLines,
                            out detail);
                    }

                    if (focusPoints > 0 && !HeroProgressionDevTools.AddUnspentFocusPoints(targetHero, focusPoints))
                    {
                        return Fail(
                            $"could not add unspent focus points for {heroLabel}.",
                            effectiveSource,
                            attributePoints,
                            focusPoints,
                            snapshots,
                            receiptLines,
                            out detail);
                    }

                    var after = CharacterProgressionSnapshot.Capture(targetHero);
                    var expectedAttributes = Math.Min(
                        HeroProgressionDevTools.MaxUnspentPoints,
                        before.UnspentAttributePoints + attributePoints);
                    var expectedFocus = Math.Min(
                        HeroProgressionDevTools.MaxUnspentPoints,
                        before.UnspentFocusPoints + focusPoints);
                    if (attributePoints > 0 && after.UnspentAttributePoints != expectedAttributes)
                    {
                        return Fail(
                            $"attribute point total mismatch for {heroLabel}: after={after.UnspentAttributePoints}, expected={expectedAttributes}.",
                            effectiveSource,
                            attributePoints,
                            focusPoints,
                            snapshots,
                            receiptLines,
                            out detail);
                    }

                    if (focusPoints > 0 && after.UnspentFocusPoints != expectedFocus)
                    {
                        return Fail(
                            $"focus point total mismatch for {heroLabel}: after={after.UnspentFocusPoints}, expected={expectedFocus}.",
                            effectiveSource,
                            attributePoints,
                            focusPoints,
                            snapshots,
                            receiptLines,
                            out detail);
                    }

                    var inMainParty = mainHeroTarget
                        || (MobileParty.MainParty != null && targetHero.PartyBelongedTo == MobileParty.MainParty);
                    snapshots.Add(new HeroGrantSnapshot
                    {
                        Name = SafeHeroLabel(targetHero),
                        IsMainHero = mainHeroTarget,
                        InMainParty = inMainParty,
                        AttributeBefore = before.UnspentAttributePoints,
                        AttributeAfter = after.UnspentAttributePoints,
                        FocusBefore = before.UnspentFocusPoints,
                        FocusAfter = after.UnspentFocusPoints
                    });
                    receiptLines.Add(
                        $"{heroLabel}: attributes {before.UnspentAttributePoints} -> {after.UnspentAttributePoints} (+{attributePoints}), focus {before.UnspentFocusPoints} -> {after.UnspentFocusPoints} (+{focusPoints})"
                        + (inMainParty ? string.Empty : " (away from main party)"));
                }

                detail = $"Party points: +{attributePoints} attribute, +{focusPoints} focus to {snapshots.Count} hero(es) (main hero and companions, including heroes away from the main party).";
                WriteResult("Ok", detail, effectiveSource, attributePoints, focusPoints, snapshots);
                DebugLogger.Test(
                    $"PASS - {GrantPartyPointsConsoleCommand}: added attribute +{attributePoints}, focus +{focusPoints} on {snapshots.Count} hero(es) (main hero and companions; cap {HeroProgressionDevTools.MaxUnspentPoints:N0} per point pool).");
                foreach (var line in receiptLines)
                {
                    DebugLogger.Test($"[TBG POINTS] {line}", showInGame: false);
                }

                ForgeStatus.SetTest(GrantPartyPointsConsoleCommand, "PASS", detail);
                NativeConsoleReceipt.EmitCert("PARTY POINTS", GrantPartyPointsConsoleCommand, receiptLines, passed: true);
                return true;
            }
            catch (Exception ex)
            {
                return Fail(ex.Message, effectiveSource, attributePoints, focusPoints, snapshots, receiptLines, out detail);
            }
        }

        private static bool TryParseAmount(string value, out int amount)
        {
            if (!int.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out amount))
            {
                return false;
            }

            return amount >= 0 && amount <= HeroProgressionDevTools.MaxGrantPoints;
        }

        private static bool Fail(
            string failure,
            string source,
            int attributePoints,
            int focusPoints,
            List<HeroGrantSnapshot> snapshots,
            List<string> receiptLines,
            out string detail)
        {
            detail = failure;
            _lastFailReason = failure;
            WriteResult("Failed", failure, source, attributePoints, focusPoints, snapshots);
            DebugLogger.Test($"[TBG POINTS] {GrantPartyPointsConsoleCommand} failed: {failure}", showInGame: false);
            ForgeStatus.SetTest(GrantPartyPointsConsoleCommand, "FAIL", failure);
            if (receiptLines != null && receiptLines.Count > 0)
            {
                receiptLines.Add(failure);
                NativeConsoleReceipt.EmitCert("PARTY POINTS", GrantPartyPointsConsoleCommand, receiptLines, passed: false);
            }

            return false;
        }

        private static string SafeHeroLabel(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? "companion" : name;
            }
            catch
            {
                return "companion";
            }
        }

        private static void WriteResult(
            string status,
            string detail,
            string source,
            int attributePoints,
            int focusPoints,
            List<HeroGrantSnapshot> snapshots)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.party-point-grant/v1\",");
                builder.AppendLine($"  \"status\": \"{Escape(status)}\",");
                builder.AppendLine($"  \"detail\": \"{Escape(detail ?? string.Empty)}\",");
                builder.AppendLine($"  \"source\": \"{Escape(source ?? string.Empty)}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"attributePointsAdded\": {attributePoints},");
                builder.AppendLine($"  \"focusPointsAdded\": {focusPoints},");
                builder.AppendLine($"  \"heroCount\": {(snapshots == null ? 0 : snapshots.Count)},");
                builder.AppendLine("  \"heroes\": [");
                if (snapshots != null)
                {
                    for (var i = 0; i < snapshots.Count; i++)
                    {
                        var hero = snapshots[i];
                        builder.Append("    {");
                        builder.Append($"\"name\": \"{Escape(hero.Name ?? string.Empty)}\", ");
                        builder.Append($"\"isMainHero\": {(hero.IsMainHero ? "true" : "false")}, ");
                        builder.Append($"\"inMainParty\": {(hero.InMainParty ? "true" : "false")}, ");
                        builder.Append($"\"attributeBefore\": {hero.AttributeBefore}, ");
                        builder.Append($"\"attributeAfter\": {hero.AttributeAfter}, ");
                        builder.Append($"\"focusBefore\": {hero.FocusBefore}, ");
                        builder.Append($"\"focusAfter\": {hero.FocusAfter}");
                        builder.Append("}");
                        builder.AppendLine(i == snapshots.Count - 1 ? string.Empty : ",");
                    }
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(ResultPath, builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG POINTS] Failed to write result JSON: {ex.Message}", showInGame: false);
            }
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n")
                .Replace("\t", "\\t");
        }

        private sealed class HeroGrantSnapshot
        {
            public string Name;
            public bool IsMainHero;
            public bool InMainParty;
            public int AttributeBefore;
            public int AttributeAfter;
            public int FocusBefore;
            public int FocusAfter;
        }
    }
}
