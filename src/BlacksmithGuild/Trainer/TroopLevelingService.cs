using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Roster;
using TaleWorlds.Library;

namespace BlacksmithGuild.Trainer
{
    /// <summary>
    /// Repo-owned, operator-directed troop leveling. Lets the operator choose one party troop
    /// stack and either grant it XP or promote it along the game's real upgrade path without
    /// relying on battle performance or RNG. All roster changes go through native game APIs.
    /// </summary>
    public static class TroopLevelingService
    {
        public const string LevelTroopNowCommand = "LevelTroopNow";
        public const string ShowCandidatesCommand = "ShowTroopLevelingCandidates";
        public const string TrainTroopsConsoleCommand = "tbg.train_troops";
        public const string ConfigFileName = "BlacksmithGuild_TroopLeveling.json";
        public const string ResultFileName = "BlacksmithGuild_TroopLevelingResult.json";
        public const string CandidatesFileName = "BlacksmithGuild_PartyTroopLevels.json";

        private static string _lastFailReason;

        public static string LastFailReason => _lastFailReason;

        public static string ConfigPath => Path.Combine(BasePath.Name, ConfigFileName);
        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);
        public static string CandidatesPath => Path.Combine(BasePath.Name, CandidatesFileName);

        public static DevCommandResult LevelTroopNow()
        {
            _lastFailReason = null;
            var result = new TroopLevelingResult
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = LevelTroopNowCommand,
                Status = "Failed"
            };

            try
            {
                if (!CanUse(out var blockDetail))
                {
                    return Fail(result, blockDetail, "Blocked");
                }

                if (!File.Exists(ConfigPath))
                {
                    return Fail(result, $"request config not found: {ConfigPath}", "Blocked");
                }

                var request = ReadRequest(ConfigPath);
                if (request == null)
                {
                    return Fail(result, "request config is empty or unreadable", "Blocked");
                }

                result.Mode = request.Mode;
                result.TroopQuery = request.Troop;
                result.TargetQuery = request.Target;
                result.Count = request.Count;
                result.NativeXpCostPerTroop = 0;
                result.NativeGoldCostPerTroop = 0;

                if (string.IsNullOrWhiteSpace(request.Troop))
                {
                    return Fail(result, "troop query is empty; set troop in the request config", "Blocked");
                }

                var party = MobileParty.MainParty;
                var roster = party.MemberRoster;
                if (roster == null)
                {
                    return Fail(result, "main party roster is unavailable", "Blocked");
                }

                if (!TryFindTroopStack(roster, request.Troop, out var rosterIndex, out var character, out var matchError))
                {
                    return Fail(result, matchError, "Blocked");
                }

                result.TroopId = character.StringId;
                result.TroopName = SafeName(character);
                result.PartyCountBefore = roster.GetElementNumber(rosterIndex);
                result.TargetCountBefore = result.PartyCountBefore;
                result.XpBefore = roster.GetElementXp(rosterIndex);
                result.XpAfter = result.XpBefore;
                result.GoldBefore = SafeGold();
                result.GoldAfter = result.GoldBefore;

                if (string.Equals(request.Mode, "GrantXp", StringComparison.OrdinalIgnoreCase))
                {
                    return GrantXp(result, roster, rosterIndex, character, request.XpAmount);
                }

                if (!string.Equals(request.Mode, "Promote", StringComparison.OrdinalIgnoreCase))
                {
                    return Fail(result, $"unknown mode '{request.Mode}' (use Promote or GrantXp)", "Blocked");
                }

                return Promote(result, party, roster, rosterIndex, character, request.Target, request.Count, request.ChargeGold);
            }
            catch (Exception ex)
            {
                return Fail(result, ex.Message, "Failed");
            }
        }

        /// <summary>
        /// Native console / hidden TBG backend command: converts every healthy Borrowed Troop
        /// in the player party to a Veteran Borrowed Troop and updates the Train Troops quest.
        /// </summary>
        public static bool TryTrainTroops(out string detail)
        {
            _lastFailReason = null;
            detail = null;
            try
            {
                if (!CanUse(out var blockDetail))
                {
                    detail = blockDetail;
                    return false;
                }

                var party = MobileParty.MainParty;
                var roster = party.MemberRoster;
                if (roster == null)
                {
                    detail = "main party roster is unavailable";
                    return false;
                }

                if (!TryFindTroopStack(roster, "borrowed_troop", out var rosterIndex, out var character, out _))
                {
                    detail = "no Borrowed Troops are in the player party";
                    return false;
                }

                var healthy = roster.GetElementNumber(rosterIndex) - roster.GetElementWoundedNumber(rosterIndex);
                if (healthy <= 0)
                {
                    detail = $"no healthy {SafeName(character)} ready to promote";
                    return false;
                }

                var result = new TroopLevelingResult
                {
                    GeneratedUtc = DateTime.UtcNow.ToString("o"),
                    Source = TrainTroopsConsoleCommand,
                    Status = "Failed",
                    Mode = "Promote",
                    TroopQuery = "borrowed_troop",
                    TargetQuery = "veteran_borrowed_troop",
                    Count = healthy,
                    TroopId = character.StringId,
                    TroopName = SafeName(character),
                    PartyCountBefore = roster.GetElementNumber(rosterIndex),
                    TargetCountBefore = roster.GetElementNumber(rosterIndex),
                    XpBefore = roster.GetElementXp(rosterIndex),
                    XpAfter = roster.GetElementXp(rosterIndex),
                    GoldBefore = SafeGold(),
                    GoldAfter = SafeGold()
                };

                var commandResult = Promote(
                    result,
                    party,
                    roster,
                    rosterIndex,
                    character,
                    "veteran_borrowed_troop",
                    healthy,
                    false);
                detail = result.Detail;
                return commandResult == DevCommandResult.Success;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return false;
            }
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("train_troops", "tbg")]
        public static string TrainTroopsNativeConsoleCommand(List<string> arguments)
        {
            if (arguments != null && arguments.Exists(a => !string.IsNullOrWhiteSpace(a)))
            {
                return "Usage: tbg.train_troops (no arguments). Converts all Borrowed Troops in the player party to Veteran Borrowed Troops.";
            }

            return TryTrainTroops(out var detail)
                ? "Train Troops: " + detail
                : "Train Troops failed: " + detail;
        }

        public static DevCommandResult ShowTroopLevelingCandidates()
        {
            _lastFailReason = null;
            var report = new TroopLevelsReport
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = ShowCandidatesCommand,
                Status = "Failed"
            };

            try
            {
                if (!CanUse(out var blockDetail))
                {
                    report.Detail = blockDetail;
                    _lastFailReason = blockDetail;
                    WriteCandidatesReport(report);
                    DebugLogger.Test($"[TBG TROOP] {ShowCandidatesCommand} blocked: {blockDetail}", showInGame: false);
                    ForgeStatus.SetTest(ShowCandidatesCommand, "BLOCKED", blockDetail);
                    return DevCommandResult.Blocked;
                }

                var party = MobileParty.MainParty;
                var roster = party.MemberRoster;
                for (var i = 0; i < roster.Count; i++)
                {
                    var character = roster.GetCharacterAtIndex(i);
                    if (character == null || character.IsHero)
                    {
                        continue;
                    }

                    var entry = new TroopLevelCandidate
                    {
                        RosterIndex = i,
                        TroopId = character.StringId,
                        Name = SafeName(character),
                        Tier = SafeTier(character),
                        Count = roster.GetElementNumber(i),
                        Wounded = roster.GetElementWoundedNumber(i),
                        Xp = roster.GetElementXp(i)
                    };

                    var targets = character.UpgradeTargets;
                    if (targets != null)
                    {
                        for (var t = 0; t < targets.Length; t++)
                        {
                            var target = targets[t];
                            if (target == null)
                            {
                                continue;
                            }

                            var xpCost = 0;
                            var goldCost = 0;
                            try
                            {
                                xpCost = character.GetUpgradeXpCost(party.Party, t);
                                goldCost = character.GetUpgradeGoldCost(party.Party, t);
                            }
                            catch
                            {
                            }

                            entry.UpgradeTargets.Add(new TroopUpgradeOption
                            {
                                Index = t,
                                TroopId = target.StringId,
                                Name = SafeName(target),
                                XpCost = xpCost,
                                GoldCost = goldCost
                            });
                        }
                    }

                    report.Troops.Add(entry);
                }

                report.Status = "Ok";
                report.Detail = $"partyTroopStacks={report.Troops.Count}";
                WriteCandidatesReport(report);
                DebugLogger.Test($"[TBG TROOP] {ShowCandidatesCommand} status=Ok stacks={report.Troops.Count}", showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("Troop Levels", $"stacks={report.Troops.Count}"));
                InGameNotice.Info(ModDisplay.CompactLine("Troop Levels", $"json={CandidatesFileName}"));
                ForgeStatus.SetTest(ShowCandidatesCommand, "PASS");
                return DevCommandResult.Success;
            }
            catch (Exception ex)
            {
                report.Detail = ex.Message;
                _lastFailReason = ex.Message;
                WriteCandidatesReport(report);
                DebugLogger.Test($"[TBG TROOP] {ShowCandidatesCommand} failed: {ex.Message}", showInGame: false);
                ForgeStatus.SetTest(ShowCandidatesCommand, "FAIL", ex.Message);
                return DevCommandResult.Failed;
            }
        }

        private static DevCommandResult GrantXp(
            TroopLevelingResult result,
            TroopRoster roster,
            int rosterIndex,
            CharacterObject character,
            int xpAmount)
        {
            if (xpAmount <= 0)
            {
                return Fail(result, "GrantXp requires xpAmount greater than 0", "Blocked");
            }

            var beforeCount = roster.GetElementNumber(rosterIndex);
            var beforeXp = roster.GetElementXp(rosterIndex);
            roster.AddXpToTroop(character, xpAmount);
            var afterXp = roster.GetElementXp(rosterIndex);
            var afterCount = roster.GetElementNumber(rosterIndex);

            result.Promoted = false;
            result.XpBefore = beforeXp;
            result.XpGranted = xpAmount;
            result.XpAfter = afterXp;
            result.PartyCountAfter = afterCount;
            result.TargetCountAfter = afterCount;
            result.Status = "Ok";
            result.Detail = $"granted {xpAmount} XP to {result.TroopName} ({result.TroopId}); stack xp {beforeXp}->{afterXp}, count {beforeCount}->{afterCount}";
            Complete(result, $"Troop XP granted: {result.TroopName} +{xpAmount} xp ({beforeXp}->{afterXp})");
            return DevCommandResult.Success;
        }

        private static DevCommandResult Promote(
            TroopLevelingResult result,
            MobileParty party,
            TroopRoster roster,
            int rosterIndex,
            CharacterObject character,
            string targetQuery,
            int count,
            bool chargeGoldRequested)
        {
            if (count <= 0)
            {
                return Fail(result, "count must be 1 or greater", "Blocked");
            }

            var sourceCountBefore = roster.GetElementNumber(rosterIndex);
            result.PartyCountBefore = sourceCountBefore;
            var healthy = sourceCountBefore - roster.GetElementWoundedNumber(rosterIndex);
            if (healthy <= 0)
            {
                return Fail(result, $"no healthy {result.TroopName} ready to promote (healthy={healthy})", "Blocked");
            }

            if (count > healthy)
            {
                return Fail(result, $"count {count} exceeds healthy {result.TroopName} count {healthy}", "Blocked");
            }

            var targets = character.UpgradeTargets;
            if (targets == null || targets.Length == 0)
            {
                return Fail(result, $"{result.TroopName} ({result.TroopId}) has no upgrade path", "Blocked");
            }

            var targetIndex = -1;
            CharacterObject targetCharacter = null;
            var targetOptions = new List<string>();
            for (var t = 0; t < targets.Length; t++)
            {
                var candidate = targets[t];
                if (candidate == null)
                {
                    continue;
                }

                targetOptions.Add($"{candidate.StringId} ({SafeName(candidate)})");
                if (string.IsNullOrWhiteSpace(targetQuery))
                {
                    if (targetIndex == -1)
                    {
                        targetIndex = t;
                        targetCharacter = candidate;
                    }
                    else
                    {
                        targetIndex = -2;
                    }
                }
                else if (MatchesCharacter(candidate, targetQuery))
                {
                    if (targetIndex >= 0)
                    {
                        targetIndex = -3;
                    }
                    else
                    {
                        targetIndex = t;
                        targetCharacter = candidate;
                    }
                }
            }

            if (targetIndex == -2)
            {
                return Fail(result, $"{result.TroopName} has multiple upgrade targets: {string.Join(", ", targetOptions)}. Set target in the request (use -Target).", "Blocked");
            }

            if (targetIndex == -3)
            {
                return Fail(result, $"target '{targetQuery}' matches more than one upgrade target for {result.TroopName}: {string.Join(", ", targetOptions)}.", "Blocked");
            }

            if (targetIndex < 0 || targetCharacter == null)
            {
                return Fail(result, $"target '{targetQuery}' is not an upgrade target for {result.TroopName}. Valid targets: {string.Join(", ", targetOptions)}.", "Blocked");
            }

            var xpCostPerTroop = 0;
            var nativeGoldCostPerTroop = 0;
            try
            {
                xpCostPerTroop = character.GetUpgradeXpCost(party.Party, targetIndex);
                nativeGoldCostPerTroop = character.GetUpgradeGoldCost(party.Party, targetIndex);
            }
            catch (Exception ex)
            {
                return Fail(result, $"could not read native upgrade cost: {ex.Message}", "Failed");
            }

            if (xpCostPerTroop < 0 || nativeGoldCostPerTroop < 0)
            {
                return Fail(result, $"invalid native upgrade cost xp={xpCostPerTroop} gold={nativeGoldCostPerTroop}", "Failed");
            }

            var totalXpCost = xpCostPerTroop * count;
            var xpBefore = roster.GetElementXp(rosterIndex);
            var xpGranted = Math.Max(0, totalXpCost - xpBefore);
            if (xpGranted > 0)
            {
                roster.AddXpToTroop(character, xpGranted);
            }

            var xpAfterTopUp = roster.GetElementXp(rosterIndex);
            if (xpAfterTopUp < totalXpCost)
            {
                return Fail(result, $"could not supply required upgrade XP (need {totalXpCost}, have {xpAfterTopUp})", "Failed");
            }

            var goldBefore = SafeGold();
            var chargeGold = chargeGoldRequested ? nativeGoldCostPerTroop : 0;
            var totalGoldCharge = chargeGold * count;
            if (chargeGold > 0 && goldBefore < totalGoldCharge)
            {
                result.XpBefore = xpBefore;
                result.XpGranted = xpGranted;
                result.XpAfter = xpAfterTopUp;
                result.GoldBefore = goldBefore;
                result.GoldAfter = goldBefore;
                return Fail(result, $"not enough gold for native upgrade cost: need {totalGoldCharge}, have {goldBefore} (drop -ChargeGold to promote without charging gold)", "Blocked");
            }

            var targetCountBefore = roster.GetElementNumber(targetCharacter);
            try
            {
                // Same sequence as the native party screen: spend the upgrade XP, convert the
                // roster counts, apply the gold cost when requested, then raise the native
                // PlayerUpgradedTroops event. That event drives Leadership XP and quest tracking
                // (for example the Train Troops borrowed-troop counter).
                roster.SetElementXp(rosterIndex, roster.GetElementXp(rosterIndex) - totalXpCost);
                roster.AddToCounts(character, -count);
                roster.AddToCounts(targetCharacter, count);
                if (totalGoldCharge > 0)
                {
                    GiveGoldAction.ApplyBetweenCharacters(Hero.MainHero, null, totalGoldCharge, disableNotification: true);
                }

                CampaignEventDispatcher.Instance.OnPlayerUpgradedTroops(character, targetCharacter, count);
            }
            catch (Exception ex)
            {
                return Fail(result, $"native troop upgrade failed: {ex.Message}", "Failed");
            }

            var sourceCountAfter = roster.GetElementNumber(character);
            var targetCountAfter = roster.GetElementNumber(targetCharacter);
            var expectedSourceAfter = sourceCountBefore - count;
            var expectedTargetAfter = targetCountBefore + count;
            if (sourceCountAfter != expectedSourceAfter || targetCountAfter != expectedTargetAfter)
            {
                return Fail(
                    result,
                    $"troop upgrade did not match expected roster delta: {result.TroopId} {sourceCountBefore}->{sourceCountAfter} (expected {expectedSourceAfter}), {targetCharacter.StringId} {targetCountBefore}->{targetCountAfter} (expected {expectedTargetAfter})",
                    "Failed");
            }

            result.TargetId = targetCharacter.StringId;
            result.TargetName = SafeName(targetCharacter);
            result.Promoted = true;
            result.XpBefore = xpBefore;
            result.XpGranted = xpGranted;
            var remainingIndex = roster.FindIndexOfTroop(character);
            result.XpAfter = remainingIndex >= 0 ? roster.GetElementXp(remainingIndex) : 0;
            if (string.IsNullOrEmpty(result.TroopId))
            {
                result.TroopId = character.StringId;
            }

            result.NativeXpCostPerTroop = xpCostPerTroop;
            result.NativeGoldCostPerTroop = nativeGoldCostPerTroop;
            result.GoldCharged = totalGoldCharge;
            result.GoldBefore = goldBefore;
            result.GoldAfter = SafeGold();
            result.PartyCountAfter = sourceCountAfter;
            result.TargetCountBefore = targetCountBefore;
            result.TargetCountAfter = targetCountAfter;
            result.Status = "Ok";
            result.Detail =
                $"promoted {count} {result.TroopName} ({result.TroopId}) -> {result.TargetName} ({result.TargetId}); " +
                $"xp {xpBefore}->{result.XpAfter} (granted {xpGranted}, native cost/troop {xpCostPerTroop}); " +
                $"gold charged {totalGoldCharge} (native cost/troop {nativeGoldCostPerTroop})";
            Complete(result, $"Promoted {count} {result.TroopName} -> {result.TargetName}");
            return DevCommandResult.Success;
        }

        private static void Complete(TroopLevelingResult result, string notice)
        {
            WriteResult(result);
            DebugLogger.Test($"[TBG TROOP] {result.Source} status={result.Status} detail={result.Detail}", showInGame: false);
            InGameNotice.Success(ModDisplay.CompactLine("Troop Level", notice));
            InGameNotice.Info(ModDisplay.CompactLine("Troop Level", $"json={ResultFileName}"));
            ForgeStatus.SetTest(LevelTroopNowCommand, "PASS");
        }

        private static DevCommandResult Fail(TroopLevelingResult result, string detail, string status)
        {
            _lastFailReason = detail;
            result.Status = status ?? "Failed";
            result.Detail = detail;
            WriteResult(result);
            DebugLogger.Test($"[TBG TROOP] {LevelTroopNowCommand} {result.Status}: {detail}", showInGame: false);
            ForgeStatus.SetTest(LevelTroopNowCommand, result.Status == "Failed" ? "FAIL" : "BLOCKED", detail);
            return result.Status == "Failed" ? DevCommandResult.Failed : DevCommandResult.Blocked;
        }

        private static bool CanUse(out string detail)
        {
            detail = null;
            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                detail = "campaign is not ready; load a save first";
                return false;
            }

            try
            {
                if (!GameSessionState.IsCampaignMapReady)
                {
                    detail = "campaign map is not ready; return to the campaign map and retry";
                    return false;
                }
            }
            catch
            {
            }

            return true;
        }

        private static bool TryFindTroopStack(
            TroopRoster roster,
            string query,
            out int rosterIndex,
            out CharacterObject character,
            out string error)
        {
            rosterIndex = -1;
            character = null;
            error = null;
            var matches = new List<int>();
            for (var i = 0; i < roster.Count; i++)
            {
                var candidate = roster.GetCharacterAtIndex(i);
                if (candidate == null || candidate.IsHero)
                {
                    continue;
                }

                if (MatchesCharacter(candidate, query))
                {
                    matches.Add(i);
                }
            }

            if (matches.Count == 0)
            {
                error = $"troop '{query}' is not in the player party; run -List or check the name/id";
                return false;
            }

            if (matches.Count > 1)
            {
                var names = matches
                    .Select(i => roster.GetCharacterAtIndex(i))
                    .Where(c => c != null)
                    .Select(c => $"{c.StringId} ({SafeName(c)})")
                    .Distinct()
                    .ToList();
                error = $"troop '{query}' matches multiple party stacks: {string.Join(", ", names)}. Use an exact troop id.";
                return false;
            }

            rosterIndex = matches[0];
            character = roster.GetCharacterAtIndex(rosterIndex);
            return character != null;
        }

        private static bool MatchesCharacter(CharacterObject character, string query)
        {
            if (character == null || string.IsNullOrWhiteSpace(query))
            {
                return false;
            }

            var trimmed = query.Trim();
            if (string.Equals(character.StringId, trimmed, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            var name = SafeName(character);
            if (string.Equals(name, trimmed, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            return string.Equals(Normalize(name), Normalize(trimmed), StringComparison.OrdinalIgnoreCase);
        }

        private static string Normalize(string value)
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                return string.Empty;
            }

            var builder = new StringBuilder();
            foreach (var ch in value)
            {
                if (char.IsLetterOrDigit(ch))
                {
                    builder.Append(char.ToLowerInvariant(ch));
                }
            }

            return builder.ToString();
        }

        private static string SafeName(CharacterObject character)
        {
            try
            {
                var name = character?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? character?.StringId ?? "(unknown)" : name;
            }
            catch
            {
                return character?.StringId ?? "(unknown)";
            }
        }

        private static int SafeTier(CharacterObject character)
        {
            try
            {
                return character?.Tier ?? 0;
            }
            catch
            {
                return 0;
            }
        }

        private static int SafeGold()
        {
            try
            {
                return Hero.MainHero?.Gold ?? 0;
            }
            catch
            {
                return 0;
            }
        }

        private static TroopLevelingRequest ReadRequest(string path)
        {
            try
            {
                var raw = File.ReadAllText(path);
                if (string.IsNullOrWhiteSpace(raw))
                {
                    return null;
                }

                var request = new TroopLevelingRequest
                {
                    Mode = ReadString(raw, "mode") ?? "Promote",
                    Troop = ReadString(raw, "troop") ?? string.Empty,
                    Target = ReadString(raw, "target") ?? string.Empty,
                    Count = ReadInt(raw, "count") ?? 1,
                    XpAmount = ReadInt(raw, "xpAmount") ?? 0,
                    ChargeGold = ReadBool(raw, "chargeGold") ?? false
                };
                return request;
            }
            catch
            {
                return null;
            }
        }

        private static string ReadString(string raw, string name)
        {
            var match = Regex.Match(raw, "\"" + name + "\"\\s*:\\s*\"((?:\\\\.|[^\"])*)\"", RegexOptions.IgnoreCase);
            if (!match.Success)
            {
                return null;
            }

            return match.Groups[1].Value
                .Replace("\\\"", "\"")
                .Replace("\\\\", "\\")
                .Trim();
        }

        private static int? ReadInt(string raw, string name)
        {
            var match = Regex.Match(raw, "\"" + name + "\"\\s*:\\s*(-?\\d+)", RegexOptions.IgnoreCase);
            if (match.Success && int.TryParse(match.Groups[1].Value, out var value))
            {
                return value;
            }

            return null;
        }

        private static bool? ReadBool(string raw, string name)
        {
            var match = Regex.Match(raw, "\"" + name + "\"\\s*:\\s*(true|false)", RegexOptions.IgnoreCase);
            if (match.Success)
            {
                return string.Equals(match.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
            }

            return null;
        }

        private static void WriteResult(TroopLevelingResult result)
        {
            var sb = new StringBuilder();
            sb.AppendLine("{");
            sb.AppendLine("  \"schemaVersion\": 1,");
            sb.AppendLine($"  \"generatedUtc\": \"{Escape(result.GeneratedUtc)}\",");
            sb.AppendLine($"  \"source\": \"{Escape(result.Source)}\",");
            sb.AppendLine($"  \"status\": \"{Escape(result.Status)}\",");
            sb.AppendLine($"  \"detail\": \"{Escape(result.Detail)}\",");
            sb.AppendLine($"  \"mode\": \"{Escape(result.Mode)}\",");
            sb.AppendLine($"  \"troopQuery\": \"{Escape(result.TroopQuery)}\",");
            sb.AppendLine($"  \"troopId\": {FormatNullable(result.TroopId)},");
            sb.AppendLine($"  \"troopName\": {FormatNullable(result.TroopName)},");
            sb.AppendLine($"  \"targetQuery\": \"{Escape(result.TargetQuery)}\",");
            sb.AppendLine($"  \"targetId\": {FormatNullable(result.TargetId)},");
            sb.AppendLine($"  \"targetName\": {FormatNullable(result.TargetName)},");
            sb.AppendLine($"  \"count\": {result.Count},");
            sb.AppendLine($"  \"promoted\": {result.Promoted.ToString().ToLowerInvariant()},");
            sb.AppendLine($"  \"xpBefore\": {result.XpBefore},");
            sb.AppendLine($"  \"xpGranted\": {result.XpGranted},");
            sb.AppendLine($"  \"xpAfter\": {result.XpAfter},");
            sb.AppendLine($"  \"nativeXpCostPerTroop\": {result.NativeXpCostPerTroop},");
            sb.AppendLine($"  \"nativeGoldCostPerTroop\": {result.NativeGoldCostPerTroop},");
            sb.AppendLine($"  \"goldBefore\": {result.GoldBefore},");
            sb.AppendLine($"  \"goldCharged\": {result.GoldCharged},");
            sb.AppendLine($"  \"goldAfter\": {result.GoldAfter},");
            sb.AppendLine($"  \"partyCountBefore\": {result.PartyCountBefore},");
            sb.AppendLine($"  \"partyCountAfter\": {result.PartyCountAfter},");
            sb.AppendLine($"  \"targetCountBefore\": {result.TargetCountBefore},");
            sb.AppendLine($"  \"targetCountAfter\": {result.TargetCountAfter}");
            sb.AppendLine("}");
            File.WriteAllText(ResultPath, sb.ToString(), new UTF8Encoding(false));
        }

        private static void WriteCandidatesReport(TroopLevelsReport report)
        {
            var sb = new StringBuilder();
            sb.AppendLine("{");
            sb.AppendLine("  \"schemaVersion\": 1,");
            sb.AppendLine($"  \"generatedUtc\": \"{Escape(report.GeneratedUtc)}\",");
            sb.AppendLine($"  \"source\": \"{Escape(report.Source)}\",");
            sb.AppendLine($"  \"status\": \"{Escape(report.Status)}\",");
            sb.AppendLine($"  \"detail\": \"{Escape(report.Detail)}\",");
            sb.AppendLine("  \"troops\": [");
            for (var i = 0; i < report.Troops.Count; i++)
            {
                var troop = report.Troops[i];
                sb.AppendLine("    {");
                sb.AppendLine($"      \"rosterIndex\": {troop.RosterIndex},");
                sb.AppendLine($"      \"troopId\": \"{Escape(troop.TroopId)}\",");
                sb.AppendLine($"      \"name\": \"{Escape(troop.Name)}\",");
                sb.AppendLine($"      \"tier\": {troop.Tier},");
                sb.AppendLine($"      \"count\": {troop.Count},");
                sb.AppendLine($"      \"wounded\": {troop.Wounded},");
                sb.AppendLine($"      \"xp\": {troop.Xp},");
                sb.AppendLine("      \"upgradeTargets\": [");
                for (var t = 0; t < troop.UpgradeTargets.Count; t++)
                {
                    var target = troop.UpgradeTargets[t];
                    sb.Append("        { ");
                    sb.Append($"\"index\": {target.Index}, \"troopId\": \"{Escape(target.TroopId)}\", \"name\": \"{Escape(target.Name)}\", ");
                    sb.Append($"\"xpCost\": {target.XpCost}, \"goldCost\": {target.GoldCost} ");
                    sb.Append("}");
                    sb.AppendLine(t < troop.UpgradeTargets.Count - 1 ? "," : string.Empty);
                }

                sb.AppendLine("      ]");
                sb.AppendLine(i < report.Troops.Count - 1 ? "    }," : "    }");
            }

            sb.AppendLine("  ]");
            sb.AppendLine("}");
            File.WriteAllText(CandidatesPath, sb.ToString(), new UTF8Encoding(false));
        }

        private static string FormatNullable(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }

        private sealed class TroopLevelingRequest
        {
            public string Mode { get; set; }
            public string Troop { get; set; }
            public string Target { get; set; }
            public int Count { get; set; }
            public int XpAmount { get; set; }
            public bool ChargeGold { get; set; }
        }

        private sealed class TroopLevelingResult
        {
            public string GeneratedUtc { get; set; }
            public string Source { get; set; }
            public string Status { get; set; }
            public string Detail { get; set; }
            public string Mode { get; set; }
            public string TroopQuery { get; set; }
            public string TroopId { get; set; }
            public string TroopName { get; set; }
            public string TargetQuery { get; set; }
            public string TargetId { get; set; }
            public string TargetName { get; set; }
            public int Count { get; set; }
            public bool Promoted { get; set; }
            public int XpBefore { get; set; }
            public int XpGranted { get; set; }
            public int XpAfter { get; set; }
            public int NativeXpCostPerTroop { get; set; }
            public int NativeGoldCostPerTroop { get; set; }
            public int GoldBefore { get; set; }
            public int GoldCharged { get; set; }
            public int GoldAfter { get; set; }
            public int PartyCountBefore { get; set; }
            public int PartyCountAfter { get; set; }
            public int TargetCountBefore { get; set; }
            public int TargetCountAfter { get; set; }
        }

        private sealed class TroopLevelsReport
        {
            public string GeneratedUtc { get; set; }
            public string Source { get; set; }
            public string Status { get; set; }
            public string Detail { get; set; }
            public List<TroopLevelCandidate> Troops { get; } = new List<TroopLevelCandidate>();
        }

        private sealed class TroopLevelCandidate
        {
            public int RosterIndex { get; set; }
            public string TroopId { get; set; }
            public string Name { get; set; }
            public int Tier { get; set; }
            public int Count { get; set; }
            public int Wounded { get; set; }
            public int Xp { get; set; }
            public List<TroopUpgradeOption> UpgradeTargets { get; } = new List<TroopUpgradeOption>();
        }

        private sealed class TroopUpgradeOption
        {
            public int Index { get; set; }
            public string TroopId { get; set; }
            public string Name { get; set; }
            public int XpCost { get; set; }
            public int GoldCost { get; set; }
        }
    }
}
