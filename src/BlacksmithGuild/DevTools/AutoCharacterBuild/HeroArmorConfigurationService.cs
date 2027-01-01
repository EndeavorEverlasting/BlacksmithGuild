using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    public sealed class HeroArmorTargetResult
    {
        public string HeroName { get; set; }
        public string HeroId { get; set; }
        public string Kind { get; set; }
        public bool IsChild { get; set; }
        public bool IsCompanion { get; set; }
        public int SlotsApplied { get; set; }
        public int SlotsCleared { get; set; }
        public List<string> WeaponsSkipped { get; } = new List<string>();
        public List<string> Warnings { get; } = new List<string>();
        public List<string> Errors { get; } = new List<string>();
    }

    /// <summary>
    /// Copies the main hero's battle and civilian equipment to companions, clan heroes and children.
    /// Weapons are skill-gated: a target keeps its own weapon when its relevant skill is below the
    /// item difficulty. Armor and mount slots are always copied directly from the main hero's
    /// equipped items, without needing the items in the party inventory. Auto-apply is ON by
    /// default and re-syncs every target when the main hero gear changes. Entry points:
    ///   native console: tbg.apply_my_armor, tbg.auto_armor on|off|status
    ///   inbox commands: ApplyHeroArmorToParty, AutoApplyHeroArmorOn, AutoApplyHeroArmorOff
    ///   events: new companion added, hero joined party, hero changed clan
    ///   hooks: campaign map-ready, daily tick
    /// </summary>
    public static class HeroArmorConfigurationService
    {
        public const string ApplyCommand = "ApplyHeroArmorToParty";
        public const string AutoOnCommand = "AutoApplyHeroArmorOn";
        public const string AutoOffCommand = "AutoApplyHeroArmorOff";
        public const string ReportFileName = "BlacksmithGuild_HeroArmorConfiguration.json";
        public const string ConsoleApplyCommand = "tbg.apply_my_armor";
        public const string ConsoleAutoCommand = "tbg.auto_armor";

        private static AutoState _state;

        public static string LastFailReason { get; private set; }
        public static string LastSummary { get; private set; }

        public static bool IsAutoApplyEnabled
        {
            get { return GetState().Enabled; }
        }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleApplyCommand, StringComparison.OrdinalIgnoreCase)
                || string.Equals(name, ConsoleAutoCommand, StringComparison.OrdinalIgnoreCase);
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("apply_my_armor", "tbg")]
        public static string ApplyMyArmorNativeConsoleCommand(List<string> arguments)
        {
            if (HasArguments(arguments))
            {
                return $"Usage: {ConsoleApplyCommand} (no arguments). Copies the main hero armor to party, clan companions and children.";
            }

            return ApplyMainHeroArmor("console." + ConsoleApplyCommand)
                ? LastSummary
                : $"Armor apply failed: {LastFailReason ?? "unknown error"}";
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("auto_armor", "tbg")]
        public static string AutoArmorNativeConsoleCommand(List<string> arguments)
        {
            var mode = FirstArgument(arguments);
            if (string.IsNullOrWhiteSpace(mode) || string.Equals(mode, "status", StringComparison.OrdinalIgnoreCase))
            {
                return DescribeAutoStatus();
            }

            if (string.Equals(mode, "on", StringComparison.OrdinalIgnoreCase))
            {
                return EnableAutoApply("console." + ConsoleAutoCommand)
                    ? LastSummary
                    : $"Auto armor failed: {LastFailReason ?? "unknown error"}";
            }

            if (string.Equals(mode, "off", StringComparison.OrdinalIgnoreCase))
            {
                return DisableAutoApply("console." + ConsoleAutoCommand)
                    ? LastSummary
                    : $"Auto armor failed: {LastFailReason ?? "unknown error"}";
            }

            return $"Usage: {ConsoleAutoCommand} on|off|status";
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? "console." + name : source;
            if (string.Equals(name, ConsoleApplyCommand, StringComparison.OrdinalIgnoreCase))
            {
                if (HasArguments(arguments))
                {
                    detail = $"Command '{name}' takes no arguments.";
                    return false;
                }

                var applied = ApplyMainHeroArmor(effectiveSource);
                detail = applied ? LastSummary : LastFailReason ?? "armor apply failed";
                return applied;
            }

            if (string.Equals(name, ConsoleAutoCommand, StringComparison.OrdinalIgnoreCase))
            {
                var mode = FirstArgument(arguments);
                if (string.IsNullOrWhiteSpace(mode) || string.Equals(mode, "status", StringComparison.OrdinalIgnoreCase))
                {
                    detail = DescribeAutoStatus();
                    return true;
                }

                if (string.Equals(mode, "on", StringComparison.OrdinalIgnoreCase))
                {
                    var okOn = EnableAutoApply(effectiveSource);
                    detail = okOn ? LastSummary : LastFailReason ?? "auto armor failed";
                    return okOn;
                }

                if (string.Equals(mode, "off", StringComparison.OrdinalIgnoreCase))
                {
                    var okOff = DisableAutoApply(effectiveSource);
                    detail = okOff ? LastSummary : LastFailReason ?? "auto armor failed";
                    return okOff;
                }

                detail = $"Command '{name}' accepts on, off or status.";
                return false;
            }

            detail = $"TBG backend command '{name}' is not recognized.";
            return false;
        }

        public static bool ApplyMainHeroArmor(string source)
        {
            LastFailReason = null;
            LastSummary = null;
            var mainHero = Hero.MainHero;
            if (Campaign.Current == null || mainHero == null || mainHero.BattleEquipment == null)
            {
                return Fail("campaign is not ready; load a save first.");
            }

            if (!GameSessionState.IsCampaignMapReady)
            {
                return Fail("campaign map not ready.");
            }

            try
            {
                var targets = CollectTargets(mainHero);
                var results = new List<HeroArmorTargetResult>();
                foreach (var target in targets)
                {
                    results.Add(ApplyToHeroCore(mainHero, target, source));
                }

                WriteReport(source, results);
                var state = GetState();
                foreach (var result in results)
                {
                    state.Processed.Add(result.HeroId ?? string.Empty);
                }

                SaveState(state);

                var appliedSlots = results.Sum(entry => entry.SlotsApplied);
                var errorCount = results.Sum(entry => entry.Errors.Count);
                LastSummary =
                    $"main hero armor applied to {results.Count} hero(es), {appliedSlots} slot(s) written, {errorCount} error(s).";
                DebugLogger.Test($"[TBG ARMOR] {LastSummary} source={source}", showInGame: false);
                if (results.Count > 0)
                {
                    InGameNotice.Success(ModDisplay.CompactLine("TBG Armor", LastSummary));
                }

                if (errorCount > 0)
                {
                    LastFailReason = $"applied with {errorCount} error(s); see {ReportFileName}.";
                    return false;
                }

                return true;
            }
            catch (Exception ex)
            {
                return Fail($"armor apply failed: {ex.Message}");
            }
        }

        /// <summary>Applies the main hero armor to one hero. Used by the dynasty spawn service.</summary>
        public static HeroArmorTargetResult ApplyToHero(Hero target, string source, bool recordProcessed)
        {
            if (target == null)
            {
                return null;
            }

            var mainHero = Hero.MainHero;
            if (Campaign.Current == null || mainHero == null || mainHero.BattleEquipment == null)
            {
                LastFailReason = "campaign is not ready; load a save first.";
                return null;
            }

            if (ReferenceEquals(target, mainHero))
            {
                return null;
            }

            var result = ApplyToHeroCore(mainHero, target, source);
            WriteReport(source, new List<HeroArmorTargetResult> { result });
            if (recordProcessed)
            {
                var state = GetState();
                state.Processed.Add(result.HeroId ?? string.Empty);
                SaveState(state);
            }

            return result;
        }

        public static bool EnableAutoApply(string source)
        {
            LastFailReason = null;
            LastSummary = null;
            if (Campaign.Current == null || Hero.MainHero == null)
            {
                return Fail("campaign is not ready; load a save first.");
            }

            try
            {
                var state = GetState();
                state.Enabled = true;
                state.DisabledByOperator = false;
                SaveState(state);
                if (!ApplyMainHeroArmor(source))
                {
                    return false;
                }

                LastSummary = "auto armor ON: new clan heroes, companions and children get the main hero armor. " + LastSummary;
                return true;
            }
            catch (Exception ex)
            {
                return Fail($"auto armor enable failed: {ex.Message}");
            }
        }

        public static bool DisableAutoApply(string source)
        {
            LastFailReason = null;
            LastSummary = null;
            try
            {
                var state = GetState();
                state.Enabled = false;
                state.DisabledByOperator = true;
                SaveState(state);
                LastSummary = "auto armor OFF: new clan members keep their own equipment.";
                DebugLogger.Test($"[TBG ARMOR] {LastSummary} source={source}", showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("TBG Armor", LastSummary));
                return true;
            }
            catch (Exception ex)
            {
                return Fail($"auto armor disable failed: {ex.Message}");
            }
        }

        /// <summary>Campaign map-ready hook: brings existing clan heroes and companions to the main hero loadout.</summary>
        public static void OnCampaignMapReady()
        {
            RunAutoSync("auto:map-ready");
        }

        /// <summary>Campaign daily tick hook: keeps every clan hero, companion and child on the main hero loadout.</summary>
        public static void OnDailyTick()
        {
            RunAutoSync("auto:daily-tick");
        }

        /// <summary>Event hook: applies the main hero loadout as soon as a companion joins.</summary>
        public static void OnHeroJoined(Hero hero, string source)
        {
            try
            {
                var mainHero = Hero.MainHero;
                if (Campaign.Current == null || mainHero == null || mainHero.BattleEquipment == null || hero == null)
                {
                    return;
                }

                if (!GameSessionState.IsCampaignMapReady || !GetState().Enabled)
                {
                    return;
                }

                if (!IsEligibleTarget(mainHero, hero))
                {
                    return;
                }

                var result = ApplyToHeroCore(mainHero, hero, source);
                if (result.SlotsApplied == 0 && result.SlotsCleared == 0)
                {
                    return;
                }

                var state = GetState();
                state.Processed.Add(KeyFor(hero));
                SaveState(state);
                WriteReport(source, new List<HeroArmorTargetResult> { result });
                LastSummary = $"auto armor applied to {result.HeroName}: {result.SlotsApplied} slot(s) written.";
                DebugLogger.Test($"[TBG ARMOR] {LastSummary} source={source}", showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("TBG Armor", LastSummary));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG ARMOR] join hook failed: {ex.Message}", showInGame: false);
            }
        }

        private static void RunAutoSync(string source)
        {
            try
            {
                var mainHero = Hero.MainHero;
                if (Campaign.Current == null || mainHero == null || !GameSessionState.IsCampaignMapReady)
                {
                    return;
                }

                var state = GetState();
                if (!state.Enabled)
                {
                    return;
                }

                var targets = CollectTargets(mainHero);
                if (targets.Count == 0)
                {
                    return;
                }

                var results = new List<HeroArmorTargetResult>();
                foreach (var target in targets)
                {
                    results.Add(ApplyToHeroCore(mainHero, target, source));
                    state.Processed.Add(KeyFor(target));
                }

                SaveState(state);
                var changed = results.Where(entry => entry.SlotsApplied > 0 || entry.SlotsCleared > 0).ToList();
                if (changed.Count == 0)
                {
                    return;
                }

                WriteReport(source, changed);
                var appliedSlots = changed.Sum(entry => entry.SlotsApplied);
                LastSummary = $"auto armor synced {changed.Count} hero(es), {appliedSlots} slot(s) written.";
                DebugLogger.Test($"[TBG ARMOR] {LastSummary} source={source}", showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("TBG Armor", LastSummary));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG ARMOR] auto sync failed: {ex.Message}", showInGame: false);
            }
        }

        private static bool IsEligibleTarget(Hero mainHero, Hero hero)
        {
            if (hero == null || ReferenceEquals(hero, mainHero) || !hero.IsAlive)
            {
                return false;
            }

            var mainParty = MobileParty.MainParty;
            var playerClan = Clan.PlayerClan ?? mainHero.Clan;
            var inParty = mainParty != null && ReferenceEquals(hero.PartyBelongedTo, mainParty);
            var inClan = playerClan != null && ReferenceEquals(hero.Clan, playerClan);
            return inParty || inClan || SafeIsCompanion(hero) || HeroAutoProvisionService.IsFamilyOf(hero, mainHero);
        }

        private static HeroArmorTargetResult ApplyToHeroCore(Hero mainHero, Hero target, string source)
        {
            var kind = ResolveKind(target);
            var config = HeroArmorConfigurationRegistry.GenerateByKind(kind);
            var result = new HeroArmorTargetResult
            {
                HeroName = SafeHeroLabel(target),
                HeroId = KeyFor(target),
                Kind = kind.ToString(),
                IsChild = SafeIsChild(target),
                IsCompanion = SafeIsCompanion(target)
            };

            if (SafeIsChild(target))
            {
                result.Warnings.Add("child: armor applied directly to the hero equipment slots.");
            }

            if (config.CopyBattleEquipment && target.BattleEquipment != null)
            {
                CopyEquipmentSet(mainHero, target, mainHero.BattleEquipment, target.BattleEquipment, config, result, "battle");
            }
            else if (config.CopyBattleEquipment)
            {
                result.Errors.Add("battle equipment is unavailable");
            }

            if (config.CopyCivilianEquipment && target.CivilianEquipment != null)
            {
                CopyEquipmentSet(mainHero, target, mainHero.CivilianEquipment, target.CivilianEquipment, config, result, "civilian");
            }
            else if (config.CopyCivilianEquipment)
            {
                result.Errors.Add("civilian equipment is unavailable");
            }

            DebugLogger.Test(
                $"[TBG ARMOR] {result.HeroName} kind={result.Kind} applied={result.SlotsApplied} cleared={result.SlotsCleared} skippedWeapons={result.WeaponsSkipped.Count} errors={result.Errors.Count} source={source}",
                showInGame: false);
            return result;
        }

        private static void CopyEquipmentSet(
            Hero mainHero,
            Hero target,
            Equipment sourceEquipment,
            Equipment targetEquipment,
            ArmorLoadoutConfiguration config,
            HeroArmorTargetResult result,
            string setLabel)
        {
            foreach (var slot in config.Slots)
            {
                try
                {
                    var slotIndex = (EquipmentIndex)slot.Index;
                    var sourceElement = sourceEquipment.GetEquipmentFromSlot(slotIndex);
                    var targetElement = targetEquipment.GetEquipmentFromSlot(slotIndex);
                    var sourceItem = sourceElement.Item;
                    if (sourceItem == null)
                    {
                        if (config.ClearUnusedSlots && targetElement.Item != null)
                        {
                            targetEquipment.AddEquipmentToSlotWithoutAgent(slotIndex, default(EquipmentElement));
                            result.SlotsCleared++;
                        }

                        continue;
                    }

                    if (slot.SkillGated && config.WeaponsSkillGated)
                    {
                        var relevantSkill = sourceItem.RelevantSkill;
                        var difficulty = sourceItem.Difficulty;
                        if (relevantSkill != null && difficulty > 0)
                        {
                            var skillValue = target.GetSkillValue(relevantSkill);
                            if (skillValue < difficulty)
                            {
                                result.WeaponsSkipped.Add(
                                    $"{setLabel}.{slot.Slot}: kept target weapon; {sourceItem.Name} needs {relevantSkill.StringId} {difficulty}, target has {skillValue}");
                                continue;
                            }
                        }
                    }

                    if (!Equipment.IsItemFitsToSlot(slotIndex, sourceItem))
                    {
                        result.Warnings.Add($"{setLabel}.{slot.Slot}: item does not fit this slot");
                        continue;
                    }

                    var copy = new EquipmentElement(sourceItem, sourceElement.ItemModifier);
                    if (targetElement.Item == copy.Item && targetElement.ItemModifier == copy.ItemModifier)
                    {
                        continue;
                    }

                    targetEquipment.AddEquipmentToSlotWithoutAgent(slotIndex, copy);
                    result.SlotsApplied++;
                }
                catch (Exception ex)
                {
                    result.Errors.Add($"{setLabel}.{slot.Slot}: {ex.Message}");
                }
            }
        }

        private static List<Hero> CollectTargets(Hero mainHero)
        {
            var targets = new List<Hero>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var mainParty = MobileParty.MainParty;
            var playerClan = Clan.PlayerClan ?? mainHero.Clan;

            void TryAdd(Hero hero)
            {
                if (hero == null || ReferenceEquals(hero, mainHero) || !hero.IsAlive)
                {
                    return;
                }

                var inParty = mainParty != null && ReferenceEquals(hero.PartyBelongedTo, mainParty);
                var inClan = playerClan != null && ReferenceEquals(hero.Clan, playerClan);
                if (!inParty && !inClan && !SafeIsCompanion(hero) && !HeroAutoProvisionService.IsFamilyOf(hero, mainHero))
                {
                    return;
                }

                var key = KeyFor(hero);
                if (string.IsNullOrWhiteSpace(key) || seen.Add(key))
                {
                    targets.Add(hero);
                }
            }

            try
            {
                foreach (var hero in HeroProgressionDevTools.GetPartyProgressionTargets())
                {
                    TryAdd(hero);
                }
            }
            catch
            {
            }

            try
            {
                if (playerClan != null)
                {
                    foreach (var hero in playerClan.Heroes)
                    {
                        TryAdd(hero);
                    }

                    foreach (var hero in playerClan.Companions)
                    {
                        TryAdd(hero);
                    }
                }
            }
            catch
            {
            }

            try
            {
                foreach (var hero in Hero.AllAliveHeroes)
                {
                    TryAdd(hero);
                }
            }
            catch
            {
            }

            return targets;
        }

        private static HeroArmorKind ResolveKind(Hero hero)
        {
            if (SafeIsChild(hero))
            {
                return HeroArmorKind.Child;
            }

            if (SafeIsCompanion(hero))
            {
                return HeroArmorKind.Companion;
            }

            return HeroArmorKind.Hero;
        }

        private static bool SafeIsChild(Hero hero)
        {
            try
            {
                return hero != null && hero.IsChild;
            }
            catch
            {
                return false;
            }
        }

        private static bool SafeIsCompanion(Hero hero)
        {
            try
            {
                if (hero == null)
                {
                    return false;
                }

                if (hero.IsPlayerCompanion)
                {
                    return true;
                }

                var clan = Clan.PlayerClan ?? Hero.MainHero?.Clan;
                if (clan?.Companions != null)
                {
                    foreach (var companion in clan.Companions)
                    {
                        if (ReferenceEquals(companion, hero))
                        {
                            return true;
                        }
                    }
                }
            }
            catch
            {
            }

            return false;
        }

        private static string KeyFor(Hero hero)
        {
            if (hero == null)
            {
                return string.Empty;
            }

            try
            {
                if (!string.IsNullOrWhiteSpace(hero.StringId))
                {
                    return hero.StringId;
                }

                return hero.Name?.ToString() ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        private static string SafeHeroLabel(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                if (!string.IsNullOrWhiteSpace(name))
                {
                    return name;
                }

                return hero?.StringId ?? "hero";
            }
            catch
            {
                return "hero";
            }
        }

        private static AutoState GetState()
        {
            if (_state != null)
            {
                return _state;
            }

            var state = new AutoState();
            try
            {
                var path = Path.Combine(BasePath.Name, HeroArmorConfigurationRegistry.AutoStateFileName);
                if (File.Exists(path))
                {
                    var raw = File.ReadAllText(path);
                    state.DisabledByOperator = Regex.IsMatch(raw, "\"disabledByOperator\"\\s*:\\s*true", RegexOptions.IgnoreCase);
                    state.Enabled = !state.DisabledByOperator;
                    var arrayMatch = Regex.Match(raw, "\"processedHeroIds\"\\s*:\\s*\\[(.*?)\\]", RegexOptions.IgnoreCase | RegexOptions.Singleline);
                    if (arrayMatch.Success)
                    {
                        foreach (Match match in Regex.Matches(arrayMatch.Groups[1].Value, "\"((?:\\\\.|[^\"\\\\])*)\""))
                        {
                            state.Processed.Add(Regex.Unescape(match.Groups[1].Value));
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG ARMOR] could not read auto state: {ex.Message}", showInGame: false);
            }

            _state = state;
            return _state;
        }

        private static void SaveState(AutoState state)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.hero-armor-autoapply.v1\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"enabled\": {(state.Enabled ? "true" : "false")},");
                builder.AppendLine($"  \"disabledByOperator\": {(state.DisabledByOperator ? "true" : "false")},");
                builder.AppendLine("  \"processedHeroIds\": [");
                var ids = state.Processed.OrderBy(value => value, StringComparer.OrdinalIgnoreCase).ToList();
                for (var index = 0; index < ids.Count; index++)
                {
                    builder.AppendLine($"    \"{Escape(ids[index])}\"" + (index < ids.Count - 1 ? "," : string.Empty));
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                var path = Path.Combine(BasePath.Name, HeroArmorConfigurationRegistry.AutoStateFileName);
                File.WriteAllText(path, builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG ARMOR] could not write auto state: {ex.Message}", showInGame: false);
            }
        }

        private static string DescribeAutoStatus()
        {
            var state = GetState();
            return $"auto armor is {(state.Enabled ? "ON" : "OFF")}; {state.Processed.Count} hero(es) tracked.";
        }

        private static void WriteReport(string source, List<HeroArmorTargetResult> results)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine($"  \"schema\": \"{HeroArmorConfigurationRegistry.Schema}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"source\": \"{Escape(source)}\",");
                builder.AppendLine($"  \"autoApplyEnabled\": {(GetState().Enabled ? "true" : "false")},");
                builder.AppendLine($"  \"heroCount\": {results.Count},");
                builder.AppendLine($"  \"slotsWritten\": {results.Sum(entry => entry.SlotsApplied)},");
                builder.AppendLine($"  \"slotsCleared\": {results.Sum(entry => entry.SlotsCleared)},");
                builder.AppendLine("  \"heroes\": [");
                for (var index = 0; index < results.Count; index++)
                {
                    var entry = results[index];
                    builder.AppendLine("    {");
                    builder.AppendLine($"      \"heroName\": \"{Escape(entry.HeroName)}\",");
                    builder.AppendLine($"      \"heroId\": \"{Escape(entry.HeroId)}\",");
                    builder.AppendLine($"      \"kind\": \"{Escape(entry.Kind)}\",");
                    builder.AppendLine($"      \"isChild\": {(entry.IsChild ? "true" : "false")},");
                    builder.AppendLine($"      \"isCompanion\": {(entry.IsCompanion ? "true" : "false")},");
                    builder.AppendLine($"      \"slotsApplied\": {entry.SlotsApplied},");
                    builder.AppendLine($"      \"slotsCleared\": {entry.SlotsCleared},");
                    builder.AppendLine($"      \"weaponsSkipped\": {StringArray(entry.WeaponsSkipped)},");
                    builder.AppendLine($"      \"warnings\": {StringArray(entry.Warnings)},");
                    builder.AppendLine($"      \"errors\": {StringArray(entry.Errors)}");
                    builder.AppendLine(index < results.Count - 1 ? "    }," : "    }");
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, ReportFileName), builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG ARMOR] could not write {ReportFileName}: {ex.Message}", showInGame: false);
            }
        }

        private static bool HasArguments(List<string> arguments)
        {
            return arguments != null && arguments.Exists(argument => !string.IsNullOrWhiteSpace(argument));
        }

        private static string FirstArgument(List<string> arguments)
        {
            if (arguments == null)
            {
                return null;
            }

            foreach (var argument in arguments)
            {
                if (!string.IsNullOrWhiteSpace(argument))
                {
                    return argument.Trim();
                }
            }

            return null;
        }

        private static string StringArray(IEnumerable<string> values)
        {
            return "[" + string.Join(", ", values.Select(value => $"\"{Escape(value)}\"")) + "]";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }

        private static bool Fail(string reason)
        {
            LastFailReason = reason;
            DebugLogger.Test($"[TBG ARMOR] failed: {reason}", showInGame: false);
            InGameNotice.Fail(ModDisplay.CompactLine("TBG Armor", reason));
            return false;
        }

        private sealed class AutoState
        {
            public bool Enabled = true;
            public bool DisabledByOperator;
            public HashSet<string> Processed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        }
    }
}
