using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Party.PartyComponents;
using TaleWorlds.CampaignSystem.Roster;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Manual native console commands and automatic settlement-defense hooks:
    /// tbg.auto_garrison [troop] - fill every owned town/castle garrison to its full size.
    /// tbg.replenish_cavalry [troop] - fill remaining main-party capacity with cavalry.
    /// tbg.replenish_all [troop] - run both.
    /// Hotkey: Ctrl+Alt+A (AutoGarrisonOwnedFiefs) fills every owned garrison.
    /// Automatic fills run after reload and after a player conquest, but only on a safe
    /// console surface after at least 3000 ms of operator input idle.
    /// Default troop is Khuzait Khan's Guard (khuzait_khans_guard).
    /// </summary>
    public static class SettlementDefenseService
    {
        public const string AutoGarrisonConsoleCommand = "tbg.auto_garrison";
        public const string AutoGarrisonHotkeyCommand = "AutoGarrisonOwnedFiefs";
        public const string ReplenishCavalryConsoleCommand = "tbg.replenish_cavalry";
        public const string ReplenishAllConsoleCommand = "tbg.replenish_all";
        public const string ResultFileName = "BlacksmithGuild_SettlementDefense.json";

        private const string DefaultTroop = "khuzait_khans_guard";
        private const int AutoIdleThresholdMs = 3000;

        private static bool _pendingPostReloadFill;
        private static bool _pendingConquestGarrison;
        private static bool _pendingConquestCavalry;
        private static string _pendingConquestSource;
        private static DateTime _lastAutoTickUtc = DateTime.MinValue;

        private enum DefenseAction
        {
            Garrison,
            Cavalry,
            All
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("auto_garrison", "tbg")]
        public static string AutoGarrisonNativeConsoleCommand(List<string> arguments)
        {
            return RunConsole(DefenseAction.Garrison, AutoGarrisonConsoleCommand, arguments);
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("replenish_cavalry", "tbg")]
        public static string ReplenishCavalryNativeConsoleCommand(List<string> arguments)
        {
            return RunConsole(DefenseAction.Cavalry, ReplenishCavalryConsoleCommand, arguments);
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("replenish_all", "tbg")]
        public static string ReplenishAllNativeConsoleCommand(List<string> arguments)
        {
            return RunConsole(DefenseAction.All, ReplenishAllConsoleCommand, arguments);
        }

        public static bool IsDefenseCommand(string name)
        {
            return string.Equals(name, AutoGarrisonConsoleCommand, StringComparison.OrdinalIgnoreCase)
                || string.Equals(name, ReplenishCavalryConsoleCommand, StringComparison.OrdinalIgnoreCase)
                || string.Equals(name, ReplenishAllConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunFromArguments(string name, List<string> arguments, string source, out string detail)
        {
            DefenseAction action;
            if (string.Equals(name, AutoGarrisonConsoleCommand, StringComparison.OrdinalIgnoreCase))
            {
                action = DefenseAction.Garrison;
            }
            else if (string.Equals(name, ReplenishCavalryConsoleCommand, StringComparison.OrdinalIgnoreCase))
            {
                action = DefenseAction.Cavalry;
            }
            else if (string.Equals(name, ReplenishAllConsoleCommand, StringComparison.OrdinalIgnoreCase))
            {
                action = DefenseAction.All;
            }
            else
            {
                detail = $"Unknown defense command '{name}'.";
                return false;
            }

            return TryRun(action, JoinQuery(arguments), source, emitReceipt: true, recordStatus: true, out detail);
        }

        public static DevCommandResult AutoGarrisonOwnedFiefs()
        {
            var ok = TryRun(
                DefenseAction.Garrison,
                DefaultTroop,
                "hotkey.auto_garrison",
                emitReceipt: true,
                recordStatus: true,
                out _);
            return ok ? DevCommandResult.Success : DevCommandResult.Failed;
        }

        public static void OnDailyTick()
        {
            try
            {
                if (!DevToolsConfig.AutoGarrisonOwnedFiefs && !DevToolsConfig.AutoReplenishCavalryOnDailyTick)
                {
                    return;
                }

                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return;
                }

                if (DevToolsConfig.AutoGarrisonOwnedFiefs)
                {
                    TryRun(DefenseAction.Garrison, DefaultTroop, "daily-tick-auto", emitReceipt: false, recordStatus: false, out _);
                }

                if (DevToolsConfig.AutoReplenishCavalryOnDailyTick)
                {
                    TryRun(DefenseAction.Cavalry, DefaultTroop, "daily-tick-auto", emitReceipt: false, recordStatus: false, out _);
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG DEFENSE] daily auto tick failed: {ex.Message}", showInGame: false);
            }
        }

        public static void OnPostReloadReady()
        {
            _pendingPostReloadFill = true;
            DebugLogger.Test(
                "[TBG DEFENSE] post-reload auto fill queued; waiting for safe screen and 3000 ms operator idle.",
                showInGame: false);
        }

        public static void OnCampaignTick()
        {
            if (!_pendingPostReloadFill && !_pendingConquestGarrison && !_pendingConquestCavalry)
            {
                return;
            }

            var now = DateTime.UtcNow;
            if ((now - _lastAutoTickUtc).TotalMilliseconds < 500)
            {
                return;
            }

            _lastAutoTickUtc = now;

            try
            {
                if (!CanRunAutomaticDefenseNow(out _))
                {
                    return;
                }

                var runGarrison = _pendingPostReloadFill || _pendingConquestGarrison;
                var runCavalry = _pendingPostReloadFill || _pendingConquestCavalry;
                var source = !string.IsNullOrWhiteSpace(_pendingConquestSource)
                    ? _pendingConquestSource
                    : "post-reload-auto";

                _pendingPostReloadFill = false;
                _pendingConquestGarrison = false;
                _pendingConquestCavalry = false;
                _pendingConquestSource = null;

                if (runGarrison)
                {
                    TryRun(
                        DefenseAction.Garrison,
                        DefaultTroop,
                        source,
                        emitReceipt: false,
                        recordStatus: true,
                        out _);
                }

                if (runCavalry)
                {
                    TryRun(
                        DefenseAction.Cavalry,
                        DefaultTroop,
                        source,
                        emitReceipt: false,
                        recordStatus: true,
                        out _);
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG DEFENSE] automatic fill failed: {ex.Message}", showInGame: false);
            }
        }

        public static void OnSettlementOwnerChanged(
            Settlement settlement,
            bool openToClaim,
            Hero newOwner,
            Hero oldOwner,
            Hero capturerHero,
            ChangeOwnerOfSettlementAction.ChangeOwnerOfSettlementDetail detail)
        {
            try
            {
                if (settlement == null || !settlement.IsFortification || settlement.Town == null)
                {
                    return;
                }

                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return;
                }

                var playerClan = Hero.MainHero.Clan;
                if (playerClan == null || !ReferenceEquals(settlement.OwnerClan, playerClan))
                {
                    return;
                }

                var garrison = DevToolsConfig.AutoGarrisonOwnedFiefs;
                var cavalry = DevToolsConfig.AutoReplenishCavalryOnConquest;
                if (!garrison && !cavalry)
                {
                    return;
                }

                _pendingConquestGarrison |= garrison;
                _pendingConquestCavalry |= cavalry;
                _pendingConquestSource = "conquest-auto:" + settlement.StringId;
                DebugLogger.Test(
                    $"[TBG DEFENSE] conquest auto fill queued for {NameOf(settlement)} ({settlement.StringId}); waiting for safe screen and 3000 ms operator idle.",
                    showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG DEFENSE] conquest auto queue failed: {ex.Message}", showInGame: false);
            }
        }

        private static bool CanRunAutomaticDefenseNow(out string reason)
        {
            reason = null;
            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                reason = "campaign_not_ready";
                return false;
            }

            if (!GameSessionState.IsCampaignSessionReady || !GameSessionState.IsMainHeroReady)
            {
                reason = "session_not_ready";
                return false;
            }

            if (CampaignMapReadyOrchestrator.IsPostMapReadyStabilizationWindow)
            {
                reason = "post_map_ready_stabilization";
                return false;
            }

            if (MapTransitionGuard.ShouldDeferHeavyCampaignTouch())
            {
                reason = "map_transition";
                return false;
            }

            if (!NativeConsoleTransportService.CanUseNativeConsoleSurface(out var surfaceReason))
            {
                reason = surfaceReason;
                return false;
            }

            if (!IsOperatorIdle(AutoIdleThresholdMs, out var idleMs))
            {
                reason = $"operator_idle_{idleMs}ms";
                return false;
            }

            return true;
        }

        private static bool IsOperatorIdle(int minIdleMs, out long idleMs)
        {
            idleMs = -1;
            try
            {
                var info = new LastInputInfo
                {
                    cbSize = (uint)Marshal.SizeOf(typeof(LastInputInfo))
                };
                if (!GetLastInputInfo(ref info))
                {
                    return false;
                }

                var now = GetTickCount();
                idleMs = (long)((uint)(now - info.dwTime));
                return idleMs >= minIdleMs;
            }
            catch
            {
                return false;
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct LastInputInfo
        {
            public uint cbSize;
            public uint dwTime;
        }

        [DllImport("user32.dll")]
        private static extern bool GetLastInputInfo(ref LastInputInfo plii);

        [DllImport("kernel32.dll")]
        private static extern uint GetTickCount();

        private static string RunConsole(DefenseAction action, string commandName, List<string> arguments)
        {
            var ok = TryRun(
                action,
                JoinQuery(arguments),
                "console." + commandName,
                emitReceipt: true,
                recordStatus: true,
                out var detail);
            return ok ? detail : TitleFor(action) + " failed: " + detail;
        }

        private static bool TryRun(
            DefenseAction action,
            string troopQuery,
            string source,
            bool emitReceipt,
            bool recordStatus,
            out string detail)
        {
            detail = null;
            var report = new DefenseReport
            {
                Action = action,
                Source = source,
                Query = string.IsNullOrWhiteSpace(troopQuery) ? DefaultTroop : troopQuery.Trim()
            };

            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return Fail(report, "campaign is not ready; load a save first.", recordStatus, out detail);
                }

                if (!TroopSpawnService.TryResolveTroop(report.Query, out var character, out var resolveError) || character == null)
                {
                    return Fail(report, resolveError ?? $"Could not resolve troop '{report.Query}'.", recordStatus, out detail);
                }

                if (TroopSpawnService.IsBanditOccupation(character))
                {
                    return Fail(
                        report,
                        $"Troop '{report.Query}' is a bandit troop; choose a Soldier or Gangster troop.",
                        recordStatus,
                        out detail);
                }

                report.TroopId = character.StringId;
                report.TroopName = NameOf(character);

                if (action != DefenseAction.Cavalry)
                {
                    ApplyGarrison(character, report);
                }

                if (action != DefenseAction.Garrison)
                {
                    ApplyCavalry(character, report);
                }

                var passed = report.Failures.Count == 0;
                report.Status = passed ? "Ok" : "Failed";
                detail = BuildDetail(report);
                report.Detail = detail;
                WriteResult(report);

                var label = TitleFor(action);
                DebugLogger.Test(
                    $"[TBG DEFENSE] {CommandNameFor(action)} status={report.Status} {detail}",
                    showInGame: false);
                if (recordStatus)
                {
                    ForgeStatus.SetTest(CommandNameFor(action), passed ? "PASS" : "FAIL", detail);
                }

                if (emitReceipt)
                {
                    NativeConsoleReceipt.EmitCert(label, source, BuildReceiptLines(report), passed);
                }

                if (!passed)
                {
                    InGameNotice.Fail(ModDisplay.CompactLine(label, detail));
                    return false;
                }

                if (report.TotalAdded > 0 || emitReceipt)
                {
                    InGameNotice.Success(ModDisplay.CompactLine(label, detail));
                }

                return true;
            }
            catch (Exception ex)
            {
                return Fail(report, ex.Message, recordStatus, out detail);
            }
        }

        private static void ApplyGarrison(CharacterObject character, DefenseReport report)
        {
            var playerClan = Hero.MainHero.Clan;
            if (playerClan == null)
            {
                report.Failures.Add("player clan unavailable");
                return;
            }

            var model = Campaign.Current.Models?.PartySizeLimitModel;
            if (model == null)
            {
                report.Failures.Add("garrison size model unavailable");
                return;
            }

            var settlements = new List<Settlement>();
            foreach (var settlement in Settlement.All)
            {
                if (settlement == null || !settlement.IsFortification || settlement.Town == null)
                {
                    continue;
                }

                if (ReferenceEquals(settlement.OwnerClan, playerClan))
                {
                    settlements.Add(settlement);
                }
            }

            settlements.Sort((left, right) => string.Compare(
                NameOf(left),
                NameOf(right),
                StringComparison.OrdinalIgnoreCase));

            if (settlements.Count == 0)
            {
                report.Notes.Add("No player-owned towns or castles were found.");
                return;
            }

            foreach (var settlement in settlements)
            {
                var entry = new SettlementEntry
                {
                    Id = settlement.StringId ?? string.Empty,
                    Name = NameOf(settlement),
                    Militia = (int)Math.Ceiling(Math.Max(0d, (double)settlement.Militia))
                };

                try
                {
                    var garrisonParty = EnsureGarrisonParty(settlement, out var partyNote, out var partyError);
                    if (!string.IsNullOrWhiteSpace(partyNote))
                    {
                        report.Notes.Add($"{entry.Name}: {partyNote}");
                    }

                    var roster = garrisonParty?.MemberRoster;
                    if (roster == null)
                    {
                        entry.Status = "Failed";
                        entry.Detail = string.IsNullOrWhiteSpace(partyError) ? "garrison party unavailable" : partyError;
                        report.Failures.Add($"{entry.Name}: {entry.Detail}");
                        report.Settlements.Add(entry);
                        continue;
                    }

                    // The real cap is the int PartySizeLimit on the garrison party. The size
                    // model returns a float; Ceiling rounds it one above the cap, so vanilla
                    // desertion removes that extra troop every day. Use the real limit (or
                    // Floor of the model value as a fallback) and trim any existing excess.
                    var realLimit = 0;
                    try
                    {
                        if (garrisonParty.Party != null)
                        {
                            realLimit = garrisonParty.Party.PartySizeLimit;
                        }
                    }
                    catch
                    {
                        realLimit = 0;
                    }

                    var modelLimit = model.CalculateGarrisonPartySizeLimit(settlement, false).ResultNumber;
                    entry.Target = Math.Max(
                        0,
                        realLimit > 0
                            ? realLimit
                            : (int)Math.Floor(Math.Max(0d, modelLimit)));
                    if (entry.Target <= 0)
                    {
                        entry.Status = "Failed";
                        entry.Detail = "garrison size limit unavailable";
                        report.Failures.Add($"{entry.Name}: {entry.Detail}");
                        report.Settlements.Add(entry);
                        continue;
                    }

                    entry.Before = roster.TotalManCount;
                    if (entry.Before > entry.Target)
                    {
                        var excess = entry.Before - entry.Target;
                        var removed = TrimGarrisonRoster(roster, excess);
                        entry.After = roster.TotalManCount;
                        if (entry.After != entry.Target)
                        {
                            entry.Status = "Failed";
                            entry.Detail = $"roster trim mismatch: before={entry.Before}, after={entry.After}, target={entry.Target}";
                            report.Failures.Add($"{entry.Name}: {entry.Detail}");
                        }
                        else
                        {
                            entry.Status = "Ok";
                            entry.Trimmed = removed;
                            entry.Detail = $"trimmed {removed} extra troop(s) over the real garrison limit";
                            report.GarrisonTrimmed += removed;
                        }

                        report.Settlements.Add(entry);
                        continue;
                    }

                    var deficit = entry.Target - entry.Before;
                    if (deficit <= 0)
                    {
                        entry.After = entry.Before;
                        entry.Status = "Ok";
                        report.Settlements.Add(entry);
                        continue;
                    }

                    roster.AddToCounts(character, deficit);
                    entry.After = roster.TotalManCount;
                    entry.Added = entry.After - entry.Before;
                    if (entry.After != entry.Before + deficit)
                    {
                        entry.Status = "Failed";
                        entry.Detail = $"roster mismatch: before={entry.Before}, after={entry.After}, expected={entry.Before + deficit}";
                        report.Failures.Add($"{entry.Name}: {entry.Detail}");
                    }
                    else
                    {
                        entry.Status = "Ok";
                        report.GarrisonAdded += deficit;
                    }
                }
                catch (Exception ex)
                {
                    entry.Status = "Failed";
                    entry.Detail = ex.Message;
                    report.Failures.Add($"{entry.Name}: {ex.Message}");
                }

                report.Settlements.Add(entry);
            }
        }

        private static int TrimGarrisonRoster(TroopRoster roster, int excess)
        {
            var removed = 0;
            for (var i = roster.Count - 1; i >= 0 && removed < excess; i--)
            {
                var element = roster.GetElementCopyAtIndex(i);
                var character = element.Character;
                if (character == null || element.Number <= 0)
                {
                    continue;
                }

                var take = Math.Min(element.Number, excess - removed);
                roster.AddToCounts(character, -take);
                removed += take;
            }

            return removed;
        }

        private static MobileParty EnsureGarrisonParty(Settlement settlement, out string note, out string error)
        {
            note = null;
            error = null;
            var town = settlement?.Town;
            if (town == null)
            {
                error = "town unavailable";
                return null;
            }

            var garrisonParty = town.GarrisonParty;
            if (garrisonParty != null)
            {
                return garrisonParty;
            }

            // Newly captured towns and castles can lack a garrison party until the keep's
            // garrison screen creates one. Try the native helper first.
            try
            {
                settlement.AddGarrisonParty();
            }
            catch (Exception ex)
            {
                error = "AddGarrisonParty failed: " + ex.Message;
            }

            garrisonParty = town.GarrisonParty;
            if (garrisonParty != null)
            {
                note = "created garrison party";
                return garrisonParty;
            }

            // If AddGarrisonParty left the field null, attach an orphan party that already
            // belongs to this settlement before creating another one.
            try
            {
                var allParties = new List<MobileParty>(MobileParty.All);
                foreach (var candidate in allParties)
                {
                    var candidateComponent = candidate?.GarrisonPartyComponent;
                    if (candidateComponent == null)
                    {
                        continue;
                    }

                    if (!ReferenceEquals(candidateComponent.Settlement, settlement)
                        && !ReferenceEquals(candidate.HomeSettlement, settlement))
                    {
                        continue;
                    }

                    if (town.GarrisonPartyComponent == null)
                    {
                        town.GarrisonPartyComponent = candidateComponent;
                    }

                    note = "attached existing garrison party";
                    return town.GarrisonParty ?? candidate;
                }
            }
            catch (Exception ex)
            {
                error = "garrison party scan failed: " + ex.Message;
            }

            // Direct fallback: use the same native factory as AddGarrisonParty, but keep the
            // returned party and attach its component. The second id avoids a collision if the
            // vanilla id already exists without a usable Town.GarrisonParty reference.
            var ownerClanId = settlement.OwnerClan?.StringId ?? "none";
            var candidateIds = new[]
            {
                "garrison_party_" + settlement.StringId + "_" + ownerClanId + "_1",
                "garrison_party_" + settlement.StringId + "_" + ownerClanId + "_tbg"
            };

            foreach (var candidateId in candidateIds)
            {
                try
                {
                    var created = GarrisonPartyComponent.CreateGarrisonParty(candidateId, settlement);
                    if (created == null)
                    {
                        continue;
                    }

                    var createdComponent = created.GarrisonPartyComponent;
                    if (createdComponent != null && town.GarrisonPartyComponent == null)
                    {
                        town.GarrisonPartyComponent = createdComponent;
                    }

                    note = "created garrison party directly";
                    return town.GarrisonParty ?? created;
                }
                catch (Exception ex)
                {
                    error = "direct garrison party creation failed: " + ex.Message;
                }
            }

            if (string.IsNullOrWhiteSpace(error))
            {
                error = "garrison party unavailable";
            }

            return null;
        }

        private static void ApplyCavalry(CharacterObject character, DefenseReport report)
        {
            var party = MobileParty.MainParty;
            var roster = party?.MemberRoster;
            var partyBase = party?.Party;
            if (roster == null || partyBase == null)
            {
                report.Failures.Add("main party roster is unavailable");
                return;
            }

            var capacity = partyBase.PartySizeLimit;
            var before = roster.TotalManCount;
            report.PartyBefore = before;
            report.PartyCapacity = capacity;
            report.PartyAfter = before;
            if (capacity <= 0)
            {
                report.Failures.Add("main party size limit is unavailable");
                return;
            }

            var free = capacity - before;
            if (free <= 0)
            {
                report.Notes.Add($"Main party is already at capacity ({before}/{capacity}).");
                return;
            }

            roster.AddToCounts(character, free);
            var after = roster.TotalManCount;
            report.PartyAfter = after;
            if (after != before + free)
            {
                report.Failures.Add($"main party roster mismatch: before={before}, after={after}, expected={before + free}");
                return;
            }

            report.CavalryAdded = free;
        }

        private static string BuildDetail(DefenseReport report)
        {
            var parts = new List<string>();

            if (report.Action != DefenseAction.Cavalry)
            {
                if (report.Settlements.Count == 0 && report.Failures.Count == 0)
                {
                    parts.Add("No player-owned towns or castles were found.");
                }
                else
                {
                    var touched = 0;
                    foreach (var entry in report.Settlements)
                    {
                        if (entry.Added > 0)
                        {
                            touched++;
                        }
                    }

                    parts.Add(
                        $"Auto-garrison added {report.GarrisonAdded} {report.TroopName} across {touched} of {report.Settlements.Count} owned fief(s)");
                    if (report.GarrisonTrimmed > 0)
                    {
                        parts.Add($"trimmed {report.GarrisonTrimmed} extra troop(s) over the real garrison limit");
                    }
                }
            }

            if (report.Action != DefenseAction.Garrison)
            {
                if (report.CavalryAdded > 0)
                {
                    parts.Add(
                        $"main party +{report.CavalryAdded} {report.TroopName} ({report.PartyBefore} -> {report.PartyAfter}/{report.PartyCapacity})");
                }
                else if (report.Failures.Count == 0)
                {
                    parts.Add($"main party unchanged ({report.PartyBefore}/{report.PartyCapacity})");
                }
            }

            parts.AddRange(report.Notes);

            if (report.Failures.Count > 0)
            {
                parts.Add($"{report.Failures.Count} failure(s): " + string.Join("; ", report.Failures.ToArray()));
            }

            return string.Join("; ", parts.ToArray()) + ".";
        }

        private static List<string> BuildReceiptLines(DefenseReport report)
        {
            var lines = new List<string>();
            if (report.Action != DefenseAction.Cavalry)
            {
                foreach (var entry in report.Settlements)
                {
                    if (entry.Added > 0 || entry.Trimmed > 0 || entry.Status != "Ok")
                    {
                        lines.Add(
                            $"{entry.Name} ({entry.Id}): garrison {entry.Before} -> {entry.After} (+{entry.Added}{(entry.Trimmed > 0 ? ", -" + entry.Trimmed : string.Empty)}), militia {entry.Militia}, target {entry.Target}");
                    }
                }
            }

            if (report.Action != DefenseAction.Garrison && report.PartyCapacity > 0)
            {
                lines.Add(
                    $"Main party: {report.PartyBefore} -> {report.PartyAfter}/{report.PartyCapacity} (+{report.CavalryAdded})");
            }

            lines.AddRange(report.Notes);
            return lines;
        }

        private static bool Fail(DefenseReport report, string failure, bool recordStatus, out string detail)
        {
            detail = failure;
            report.Status = "Failed";
            report.Detail = failure;
            WriteResult(report);
            var label = TitleFor(report.Action);
            DebugLogger.Test(
                $"[TBG DEFENSE] {CommandNameFor(report.Action)} failed: {failure}",
                showInGame: false);
            if (recordStatus)
            {
                ForgeStatus.SetTest(CommandNameFor(report.Action), "FAIL", failure);
            }

            InGameNotice.Fail(ModDisplay.CompactLine(label, failure));
            return false;
        }

        private static void WriteResult(DefenseReport report)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.settlement-defense/v1\",");
                builder.AppendLine($"  \"status\": \"{Escape(report.Status ?? string.Empty)}\",");
                builder.AppendLine($"  \"detail\": \"{Escape(report.Detail ?? string.Empty)}\",");
                builder.AppendLine($"  \"source\": \"{Escape(report.Source ?? string.Empty)}\",");
                builder.AppendLine($"  \"operation\": \"{Escape(OperationName(report.Action))}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"query\": \"{Escape(report.Query ?? string.Empty)}\",");
                builder.AppendLine($"  \"troopId\": {FormatNullable(report.TroopId)},");
                builder.AppendLine($"  \"troopName\": {FormatNullable(report.TroopName)},");
                builder.AppendLine($"  \"garrisonAdded\": {report.GarrisonAdded},");
                builder.AppendLine($"  \"garrisonTrimmed\": {report.GarrisonTrimmed},");
                builder.AppendLine($"  \"cavalryAdded\": {report.CavalryAdded},");
                builder.AppendLine($"  \"partyBefore\": {report.PartyBefore},");
                builder.AppendLine($"  \"partyAfter\": {report.PartyAfter},");
                builder.AppendLine($"  \"partyCapacity\": {report.PartyCapacity},");
                builder.AppendLine("  \"settlements\": [");
                for (var i = 0; i < report.Settlements.Count; i++)
                {
                    var entry = report.Settlements[i];
                    builder.AppendLine("    {");
                    builder.AppendLine($"      \"settlementId\": \"{Escape(entry.Id ?? string.Empty)}\",");
                    builder.AppendLine($"      \"name\": \"{Escape(entry.Name ?? string.Empty)}\",");
                    builder.AppendLine($"      \"militia\": {entry.Militia},");
                    builder.AppendLine($"      \"target\": {entry.Target},");
                    builder.AppendLine($"      \"garrisonBefore\": {entry.Before},");
                    builder.AppendLine($"      \"garrisonAfter\": {entry.After},");
                    builder.AppendLine($"      \"added\": {entry.Added},");
                    builder.AppendLine($"      \"trimmed\": {entry.Trimmed},");
                    builder.AppendLine($"      \"status\": \"{Escape(entry.Status ?? string.Empty)}\",");
                    builder.AppendLine($"      \"detail\": \"{Escape(entry.Detail ?? string.Empty)}\"");
                    builder.Append(i < report.Settlements.Count - 1 ? "    }," : "    }");
                    builder.AppendLine();
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(
                    Path.Combine(BasePath.Name, ResultFileName),
                    builder.ToString(),
                    new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG DEFENSE] Failed to write result JSON: {ex.Message}", showInGame: false);
            }
        }

        private static string JoinQuery(List<string> arguments)
        {
            if (arguments == null)
            {
                return DefaultTroop;
            }

            var parts = new List<string>();
            foreach (var argument in arguments)
            {
                if (!string.IsNullOrWhiteSpace(argument))
                {
                    parts.Add(argument.Trim());
                }
            }

            return parts.Count == 0 ? DefaultTroop : string.Join(" ", parts.ToArray());
        }

        private static string OperationName(DefenseAction action)
        {
            if (action == DefenseAction.Cavalry)
            {
                return "cavalry";
            }

            if (action == DefenseAction.All)
            {
                return "all";
            }

            return "garrison";
        }

        private static string CommandNameFor(DefenseAction action)
        {
            if (action == DefenseAction.Cavalry)
            {
                return ReplenishCavalryConsoleCommand;
            }

            if (action == DefenseAction.All)
            {
                return ReplenishAllConsoleCommand;
            }

            return AutoGarrisonConsoleCommand;
        }

        private static string TitleFor(DefenseAction action)
        {
            if (action == DefenseAction.Cavalry)
            {
                return "Replenish Cavalry";
            }

            if (action == DefenseAction.All)
            {
                return "Replenish All";
            }

            return "Auto-Garrison";
        }

        private static string NameOf(CharacterObject character)
        {
            var name = character?.Name?.ToString();
            return string.IsNullOrWhiteSpace(name) ? character?.StringId ?? "(unknown)" : name;
        }

        private static string NameOf(Settlement settlement)
        {
            var name = settlement?.Name?.ToString();
            return string.IsNullOrWhiteSpace(name) ? settlement?.StringId ?? "(unknown)" : name;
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
                .Replace("\n", "\\n")
                .Replace("\t", "\\t");
        }

        private sealed class DefenseReport
        {
            public DefenseAction Action;
            public string Source;
            public string Query;
            public string Status;
            public string Detail;
            public string TroopId;
            public string TroopName;
            public int GarrisonAdded;
            public int GarrisonTrimmed;
            public int CavalryAdded;
            public int PartyBefore;
            public int PartyAfter;
            public int PartyCapacity;
            public readonly List<SettlementEntry> Settlements = new List<SettlementEntry>();
            public readonly List<string> Notes = new List<string>();
            public readonly List<string> Failures = new List<string>();

            public int TotalAdded => GarrisonAdded + CavalryAdded;
        }

        private sealed class SettlementEntry
        {
            public string Id;
            public string Name;
            public int Militia;
            public int Target;
            public int Before;
            public int After;
            public int Added;
            public int Trimmed;
            public string Status;
            public string Detail;
        }
    }
}
