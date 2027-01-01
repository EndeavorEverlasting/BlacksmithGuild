using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools.Reporting;
using Helpers;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.InputSystem;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;
using SandBox.View.Map;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Operator-directed teleport of the player party to a known settlement or living hero.
    /// Resolves town/castle/village or hero names/ids and moves the main party to the
    /// settlement gate or the hero's live location through the native MobileParty.Position API.
    /// It does not start encounters, enter menus, mutate saves, or move other parties.
    /// </summary>
    public static class TeleportService
    {
        public const string TeleportToConsoleCommand = "tbg.teleport_to";
        public const string TeleportToHotkeySource = "hotkey.teleport_click";
        public const string TeleportListConsoleCommand = "tbg.teleport_list";
        public const string TeleportBackConsoleCommand = "tbg.teleport_back";
        public const string TeleportCursorConsoleCommand = "tbg.teleport_cursor";
        public const string TeleportCursorSource = "console.teleport_cursor";
        public const string CursorTargetConsoleCommand = "tbg.cursor_target";
        public const string CursorTargetSource = "console.cursor_target";
        public const string ResultFileName = "BlacksmithGuild_TeleportResult.json";
        public const string SettlementListFileName = "BlacksmithGuild_Settlements.json";
        public const string CursorTargetFileName = "BlacksmithGuild_CursorTarget.json";
        public const string ReturnFileName = "BlacksmithGuild_TeleportReturn.json";

        private static readonly HashSet<string> SafeCampaignMenuStates = new HashSet<string>(StringComparer.Ordinal)
        {
            "CharacterDeveloperState",
            "InventoryState",
            "PartyState",
            "QuestsState",
            "ClanState",
            "KingdomState"
        };

        private static string _lastFailReason;
        private static bool _hasReturnCampaignPosition;
        private static CampaignVec2 _lastReturnCampaignPosition;
        private static DateTime _postTeleportHoldUntilUtc = DateTime.MinValue;

        public static string LastFailReason => _lastFailReason;
        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);
        public static string SettlementListPath => Path.Combine(BasePath.Name, SettlementListFileName);
        public static string ReturnPath => Path.Combine(BasePath.Name, ReturnFileName);
        public static string CursorTargetPath => Path.Combine(BasePath.Name, CursorTargetFileName);

        [CommandLineFunctionality.CommandLineArgumentFunction("teleport_to", "tbg")]
        public static string TeleportToNativeConsoleCommand(List<string> arguments)
        {
            var target = JoinArguments(arguments);
            if (string.IsNullOrWhiteSpace(target))
            {
                return "Usage: tbg.teleport_to <settlement or hero name or id>. Run tbg.teleport_list to see settlements.";
            }

            return TryTeleportTo(target, out var detail)
                ? "Teleport: " + detail
                : "Teleport failed: " + detail;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("teleport_cursor", "tbg")]
        public static string TeleportCursorNativeConsoleCommand(List<string> arguments)
        {
            if (!string.IsNullOrWhiteSpace(JoinArguments(arguments)))
            {
                return "Usage: tbg.teleport_cursor (no arguments). Teleports the main party to the party, town, castle, village, or traversable terrain under the live cursor on the plain campaign map.";
            }

            return TryTeleportToCursor(TeleportCursorSource, out var detail)
                ? "Teleport: " + detail
                : "Teleport failed: " + detail;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("cursor_target", "tbg")]
        public static string CursorTargetNativeConsoleCommand(List<string> arguments)
        {
            if (!string.IsNullOrWhiteSpace(JoinArguments(arguments)))
            {
                return "Usage: tbg.cursor_target (no arguments). Reports the party, settlement, or terrain point under the live cursor and whether the native campaign navigation accepts it. Read-only; writes BlacksmithGuild_CursorTarget.json.";
            }

            TryDescribeCursorTarget(out var detail);
            return "Cursor target: " + detail;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("teleport_list", "tbg")]
        public static string TeleportListNativeConsoleCommand(List<string> arguments)
        {
            if (!string.IsNullOrWhiteSpace(JoinArguments(arguments)))
            {
                return "Usage: tbg.teleport_list (no arguments). Lists towns, castles, and villages as teleport targets.";
            }

            return TryListSettlements(out var detail)
                ? detail
                : "Teleport list failed: " + detail;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("teleport_back", "tbg")]
        public static string TeleportBackNativeConsoleCommand(List<string> arguments)
        {
            if (!string.IsNullOrWhiteSpace(JoinArguments(arguments)))
            {
                return "Usage: tbg.teleport_back (no arguments). Returns the main party to the position saved before the last teleport.";
            }

            return TryTeleportBack(out var detail)
                ? "Teleport back: " + detail
                : "Teleport back failed: " + detail;
        }

        public static bool TryTeleportTo(string target, out string detail)
        {
            return TryTeleportTo(target, TeleportToConsoleCommand, out detail);
        }

        /// <summary>
        /// Hotkey path: Alt+LeftClick or Ctrl+LeftClick on the plain campaign map.
        /// Any party under the cursor wins over its settlement; otherwise the nearest
        /// town, castle, or village is used; otherwise the party goes to traversable
        /// map terrain under the cursor. Traversability uses the same native check as
        /// the campaign map cursor (NavigationHelper.CanPlayerNavigateToPosition).
        /// </summary>
        public static bool TryTeleportToCursor(out string detail)
        {
            return TryTeleportToCursor(TeleportToHotkeySource, out detail);
        }

        public static bool TryTeleportToCursor(string source, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? TeleportToHotkeySource : source;
            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                detail = "campaign is not ready; load a save first";
                _lastFailReason = detail;
                return false;
            }

            try
            {
                if (!string.Equals(GameSessionState.GetActiveStateName(), "MapState", StringComparison.Ordinal))
                {
                    detail = "hover teleport works only on the plain campaign map; close the menu and Alt-click or Ctrl-click a party, a settlement, or traversable ground";
                    _lastFailReason = detail;
                    InGameNotice.Warn("Teleport: close the menu first. Alt-click works on the plain campaign map.");
                    return false;
                }

                var mapScreen = MapScreen.Instance;
                var camera = mapScreen?.MapCameraView?.Camera;
                if (camera == null)
                {
                    detail = "campaign map camera is not available";
                    _lastFailReason = detail;
                    return false;
                }

                var mouse = Input.MousePositionPixel;
                var resolution = Input.Resolution;
                if (!TryResolveCursorTarget(mouse, resolution, camera, out var target, out var targetDetail))
                {
                    detail = targetDetail ?? "no teleport target under the cursor";
                    _lastFailReason = detail;
                    var missReceipt = new TeleportReceipt
                    {
                        GeneratedUtc = DateTime.UtcNow.ToString("o"),
                        Source = effectiveSource,
                        TargetQuery = "cursor",
                        Status = "Failed"
                    };
                    Fail(missReceipt, detail, "Blocked");
                    InGameNotice.Warn($"Teleport: {detail}");
                    return false;
                }

                switch (target.Kind)
                {
                    case CursorTargetKind.Hero:
                    case CursorTargetKind.Settlement:
                        return TryTeleportTo(target.Id, effectiveSource, out detail);
                    case CursorTargetKind.Party:
                        return TryTeleportToMobileParty(target.Party, effectiveSource, out detail);
                    case CursorTargetKind.Terrain:
                        return TryTeleportToMapPoint(target.Position, effectiveSource, out detail);
                    default:
                        detail = "no teleport target under the cursor";
                        _lastFailReason = detail;
                        return false;
                }
            }
            catch (Exception ex)
            {
                detail = $"hover teleport failed: {ex.Message}";
                _lastFailReason = detail;
                DebugLogger.Test($"[TBG TELEPORT] {effectiveSource} failed: {detail}", showInGame: false);
                ForgeStatus.SetTest(effectiveSource, "FAIL", detail);
                InGameNotice.Warn("Teleport: hover teleport failed. See the log for the reason.");
                return false;
            }
        }

        /// <summary>
        /// Read-only probe: reports the party, settlement, or terrain point under the live
        /// cursor and whether the native campaign navigation check accepts it. Writes
        /// BlacksmithGuild_CursorTarget.json and never moves a party.
        /// </summary>
        public static bool TryDescribeCursorTarget(out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    detail = "campaign is not ready; load a save first";
                    return false;
                }

                if (!string.Equals(GameSessionState.GetActiveStateName(), "MapState", StringComparison.Ordinal))
                {
                    detail = "cursor_target works only on the plain campaign map; close the menu first";
                    return false;
                }

                var mapScreen = MapScreen.Instance;
                var camera = mapScreen?.MapCameraView?.Camera;
                if (camera == null)
                {
                    detail = "campaign map camera is not available";
                    return false;
                }

                var mouse = Input.MousePositionPixel;
                var resolution = Input.Resolution;
                var resolved = TryResolveCursorTarget(mouse, resolution, camera, out var target, out var targetDetail);
                var kind = resolved && target != null ? target.KindName : "none";
                var status = resolved ? "Ok" : "None";
                detail = resolved
                    ? $"{target.Detail}; native campaign cursor accepts this target"
                    : (targetDetail ?? "no teleport target under the cursor");
                WriteCursorTargetReport(status, kind, target, detail, mouse);
                DebugLogger.Test($"[TBG TELEPORT] {CursorTargetSource}: {detail}", showInGame: false);
                ForgeStatus.SetTest(CursorTargetSource, resolved ? "PASS" : "BLOCKED", detail);
                return true;
            }
            catch (Exception ex)
            {
                detail = $"cursor target probe failed: {ex.Message}";
                DebugLogger.Test($"[TBG TELEPORT] {CursorTargetSource} failed: {detail}", showInGame: false);
                ForgeStatus.SetTest(CursorTargetSource, "FAIL", detail);
                return false;
            }
        }

        private enum CursorTargetKind
        {
            None,
            Hero,
            Party,
            Settlement,
            Terrain
        }

        private sealed class CursorTarget
        {
            public CursorTargetKind Kind;
            public string Id;
            public string Name;
            public string TargetType;
            public string Detail;
            public CampaignVec2 Position;
            public bool HasPosition;
            public MobileParty Party;

            public string KindName
            {
                get
                {
                    switch (Kind)
                    {
                        case CursorTargetKind.Hero: return "hero";
                        case CursorTargetKind.Party: return "party";
                        case CursorTargetKind.Settlement: return "settlement";
                        case CursorTargetKind.Terrain: return "terrain";
                        default: return "none";
                    }
                }
            }
        }

        private static bool TryResolveCursorTarget(
            Vec2 mouse,
            Vec2 resolution,
            TaleWorlds.Engine.Camera camera,
            out CursorTarget target,
            out string detail)
        {
            target = null;
            detail = null;
            if (resolution.x <= 0f || resolution.y <= 0f)
            {
                detail = "screen resolution is not available";
                return false;
            }

            var mapScreen = MapScreen.Instance;
            if (mapScreen == null)
            {
                detail = "campaign map screen is not available";
                return false;
            }

            var radius = Math.Max(72f, 0.065f * Math.Min(resolution.x, resolution.y));

            MobileParty nearestParty = null;
            var nearestPartyDistance = radius;
            foreach (var party in MobileParty.All)
            {
                if (party == null || ReferenceEquals(party, MobileParty.MainParty))
                {
                    continue;
                }

                var partyPosition = party.Position;
                if (!partyPosition.IsValid())
                {
                    continue;
                }

                if (!TryProjectToScreen(camera, partyPosition, out var partyScreenX, out var partyScreenY))
                {
                    continue;
                }

                var partyDx = partyScreenX - mouse.x;
                var partyDy = partyScreenY - mouse.y;
                var partyDistance = (float)Math.Sqrt((partyDx * partyDx) + (partyDy * partyDy));
                if (partyDistance <= nearestPartyDistance)
                {
                    nearestParty = party;
                    nearestPartyDistance = partyDistance;
                }
            }

            if (nearestParty != null)
            {
                var hero = nearestParty.LeaderHero;
                if (hero != null && !hero.IsDead)
                {
                    target = new CursorTarget
                    {
                        Kind = CursorTargetKind.Hero,
                        Id = hero.StringId,
                        Name = SafeHeroName(hero),
                        TargetType = "hero",
                        Detail = $"hero party {SafeHeroName(hero)} ({hero.StringId})",
                        Position = nearestParty.Position,
                        HasPosition = true
                    };
                }
                else
                {
                    target = new CursorTarget
                    {
                        Kind = CursorTargetKind.Party,
                        Id = SafePartyId(nearestParty),
                        Name = SafePartyName(nearestParty),
                        TargetType = "party",
                        Detail = $"party {SafePartyName(nearestParty)} ({SafePartyId(nearestParty)})",
                        Position = nearestParty.Position,
                        HasPosition = true,
                        Party = nearestParty
                    };
                }

                return true;
            }

            Settlement nearestSettlement = null;
            var nearestSettlementDistance = radius;
            foreach (var settlement in Settlement.All)
            {
                if (settlement == null || !(settlement.IsTown || settlement.IsCastle || settlement.IsVillage))
                {
                    continue;
                }

                var position = settlement.Position;
                if (!position.IsValid())
                {
                    continue;
                }

                if (!TryProjectToScreen(camera, position, out var screenX, out var screenY))
                {
                    continue;
                }

                var dx = screenX - mouse.x;
                var dy = screenY - mouse.y;
                var distance = (float)Math.Sqrt((dx * dx) + (dy * dy));
                if (distance <= nearestSettlementDistance)
                {
                    nearestSettlement = settlement;
                    nearestSettlementDistance = distance;
                }
            }

            if (nearestSettlement != null)
            {
                target = new CursorTarget
                {
                    Kind = CursorTargetKind.Settlement,
                    Id = nearestSettlement.StringId,
                    Name = SafeName(nearestSettlement),
                    TargetType = SettlementType(nearestSettlement),
                    Detail = $"{SettlementType(nearestSettlement)} {SafeName(nearestSettlement)} ({nearestSettlement.StringId})",
                    Position = nearestSettlement.Position,
                    HasPosition = true
                };
                return true;
            }

            if (TryResolveCursorMapPoint(camera, mouse, resolution, out var mapPoint, out var navigationType, out var mapDetail))
            {
                target = new CursorTarget
                {
                    Kind = CursorTargetKind.Terrain,
                    Id = $"map_{Format(mapPoint.X)}_{Format(mapPoint.Y)}",
                    Name = "map point",
                    TargetType = "map",
                    Detail = $"traversable terrain at ({Format(mapPoint.X)}, {Format(mapPoint.Y)}) via {navigationType} navigation",
                    Position = mapPoint,
                    HasPosition = true
                };
                return true;
            }

            detail = mapDetail ?? "the point under the cursor is not a party, a settlement, or traversable terrain";
            return false;
        }

        private static void WriteCursorTargetReport(
            string status,
            string kind,
            CursorTarget target,
            string detail,
            Vec2 mouse)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schemaVersion\": 1,");
                sb.AppendLine($"  \"generatedUtc\": \"{Escape(DateTime.UtcNow.ToString("o"))}\",");
                sb.AppendLine($"  \"source\": \"{Escape(CursorTargetSource)}\",");
                sb.AppendLine($"  \"status\": \"{Escape(status)}\",");
                sb.AppendLine($"  \"kind\": \"{Escape(kind ?? "none")}\",");
                sb.AppendLine($"  \"targetId\": \"{Escape(target?.Id ?? string.Empty)}\",");
                sb.AppendLine($"  \"targetName\": \"{Escape(target?.Name ?? string.Empty)}\",");
                sb.AppendLine($"  \"targetType\": \"{Escape(target?.TargetType ?? string.Empty)}\",");
                sb.AppendLine($"  \"traversable\": {(status == "Ok" ? "true" : "false")},");
                sb.AppendLine($"  \"detail\": \"{Escape(detail ?? string.Empty)}\",");
                sb.AppendLine($"  \"mouseX\": {Format(mouse.x)},");
                sb.AppendLine($"  \"mouseY\": {Format(mouse.y)},");
                if (target != null && target.HasPosition)
                {
                    sb.AppendLine($"  \"x\": {Format(target.Position.X)},");
                    sb.AppendLine($"  \"y\": {Format(target.Position.Y)},");
                }
                sb.AppendLine($"  \"campaignUniqueId\": \"{Escape(SafeCampaignId())}\"");
                sb.AppendLine("}");
                File.WriteAllText(CursorTargetPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TELEPORT] Failed to write cursor target report: {ex.Message}", showInGame: false);
            }
        }

        private static string SafePartyId(MobileParty party)
        {
            try
            {
                return party?.StringId ?? "(unknown)";
            }
            catch
            {
                return "(unknown)";
            }
        }

        private static string SafePartyName(MobileParty party)
        {
            try
            {
                var name = party?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? SafePartyId(party) : name;
            }
            catch
            {
                return SafePartyId(party);
            }
        }

        private static bool TryResolveCursorMapPoint(
            TaleWorlds.Engine.Camera camera,
            Vec2 mouse,
            Vec2 resolution,
            out CampaignVec2 point,
            out MobileParty.NavigationType navigationType,
            out string detail)
        {
            point = default(CampaignVec2);
            navigationType = MobileParty.NavigationType.Default;
            detail = null;
            if (resolution.x <= 0f || resolution.y <= 0f)
            {
                detail = "screen resolution is not available";
                return false;
            }

            var mapScreen = MapScreen.Instance;
            if (mapScreen == null)
            {
                detail = "campaign map screen is not available";
                return false;
            }

            var normalized = new Vec2(mouse.x / resolution.x, mouse.y / resolution.y);
            Vec3 rayBegin = default(Vec3);
            Vec3 rayEnd = default(Vec3);
            camera.ScreenSpaceRayProjection(normalized, ref rayBegin, ref rayEnd);

            var currentFace = PathFaceRecord.NullFaceRecord;
            float closestDistanceSquared;
            Vec3 intersection;
            bool isOnLand;
            mapScreen.GetCursorIntersectionPoint(
                ref rayBegin,
                ref rayEnd,
                out closestDistanceSquared,
                out intersection,
                ref currentFace,
                out isOnLand);

            if (float.IsNaN(intersection.x) || float.IsNaN(intersection.y) || float.IsNaN(intersection.z)
                || float.IsInfinity(intersection.x) || float.IsInfinity(intersection.y) || float.IsInfinity(intersection.z)
                || (intersection.x == 0f && intersection.y == 0f && intersection.z == 0f))
            {
                detail = "the cursor is not over the campaign map terrain";
                return false;
            }

            if (!isOnLand)
            {
                detail = $"the point under the cursor ({Format(intersection.x)}, {Format(intersection.y)}) is over water or has no land navigation face; the native campaign cursor marks it not traversable for the main party";
                return false;
            }

            var candidate = new CampaignVec2(new Vec2(intersection.x, intersection.y), true);
            if (!NavigationHelper.CanPlayerNavigateToPosition(candidate, out navigationType))
            {
                detail = $"the point under the cursor ({Format(intersection.x)}, {Format(intersection.y)}) is not traversable for the main party; the native campaign map cursor marks this terrain as blocked (for example mountains, rocks, or water)";
                return false;
            }

            point = candidate;
            return true;
        }

        private static bool TryProjectToScreen(TaleWorlds.Engine.Camera camera, CampaignVec2 position, out float screenX, out float screenY)
        {
            screenX = 0f;
            screenY = 0f;
            float depth = 0f;
            MBWindowManager.WorldToScreen(camera, position.AsVec3(), ref screenX, ref screenY, ref depth);
            return depth > 0f && !float.IsNaN(screenX) && !float.IsNaN(screenY);
        }

        private static bool TryTeleportTo(string target, string source, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var receipt = new TeleportReceipt
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = source,
                TargetQuery = target ?? string.Empty,
                Status = "Failed"
            };

            try
            {
                if (!CanUseTeleportSurface(out var blockDetail))
                {
                    detail = blockDetail;
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                if (string.IsNullOrWhiteSpace(target))
                {
                    detail = "target settlement or hero name or id is empty";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                var matches = FindMatches(target);

                if (matches.Count > 1)
                {
                    var names = matches
                        .Select(s => $"{SafeName(s)} ({s.StringId})")
                        .Distinct()
                        .ToList();
                    detail = $"'{target}' matches multiple settlements: {string.Join(", ", names)}. Use an exact name or id.";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                TeleportDestination destination;
                if (matches.Count == 1)
                {
                    var settlement = matches[0];
                    var settlementPosition = settlement.GatePosition;
                    if (!settlementPosition.IsValid())
                    {
                        settlementPosition = settlement.Position;
                    }

                    if (!settlementPosition.IsValid())
                    {
                        detail = $"settlement '{SafeName(settlement)}' ({settlement.StringId}) has no valid map position";
                        _lastFailReason = detail;
                        return Fail(receipt, detail, "Blocked");
                    }

                    destination = new TeleportDestination
                    {
                        Position = settlementPosition,
                        TargetId = settlement.StringId,
                        TargetName = SafeName(settlement),
                        TargetType = SettlementType(settlement),
                        LocationDetail = string.Empty
                    };
                }
                else if (!TryResolveHeroDestination(target, out destination, out var heroDetail))
                {
                    detail = heroDetail;
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                return ApplyTeleportDestination(destination, receipt, out detail);
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                _lastFailReason = detail;
                return Fail(receipt, detail, "Failed");
            }
        }

        public static bool TryTeleportToMapPoint(float x, float y, out string detail)
        {
            return TryTeleportToMapPoint(
                new CampaignVec2(new Vec2(x, y), true),
                TeleportToHotkeySource,
                out detail);
        }

        private static bool TryTeleportToMapPoint(CampaignVec2 mapPoint, string source, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? TeleportToHotkeySource : source;
            var x = mapPoint.X;
            var y = mapPoint.Y;
            var receipt = new TeleportReceipt
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = effectiveSource,
                TargetQuery = "map_point",
                Status = "Failed"
            };

            try
            {
                if (!CanUseTeleportSurface(out var blockDetail))
                {
                    detail = blockDetail;
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                MobileParty.NavigationType navigationType;
                if (!NavigationHelper.CanPlayerNavigateToPosition(mapPoint, out navigationType))
                {
                    detail = $"map point under the cursor is not traversable for the main party at ({Format(x)}, {Format(y)}); the native campaign navigation check rejects this terrain. Point at a party, a settlement, or traversable ground.";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                if (float.IsNaN(x) || float.IsNaN(y) || float.IsInfinity(x) || float.IsInfinity(y))
                {
                    detail = $"map point under the cursor is not valid at ({Format(x)}, {Format(y)})";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                // NavigationHelper.CanPlayerNavigateToPosition above is the same native
                // check the campaign cursor uses. CampaignVec2.IsValid() applies a stricter
                // terrain-type rule and must not override that native cursor decision.
                var destination = new TeleportDestination
                {
                    Position = mapPoint,
                    TargetId = $"map_{Format(x)}_{Format(y)}",
                    TargetName = "map point",
                    TargetType = "map",
                    LocationDetail = $"at ({Format(x)}, {Format(y)}) via {navigationType} navigation"
                };

                return ApplyTeleportDestination(destination, receipt, out detail);
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                _lastFailReason = detail;
                return Fail(receipt, detail, "Failed");
            }
        }

        public static bool TryTeleportToParty(MobileParty party, string source, out string detail)
        {
            return TryTeleportToMobileParty(party, string.IsNullOrWhiteSpace(source) ? TeleportToHotkeySource : source, out detail);
        }

        private static bool TryTeleportToMobileParty(MobileParty party, string source, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? TeleportToHotkeySource : source;
            var partyId = SafePartyId(party);
            var receipt = new TeleportReceipt
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = effectiveSource,
                TargetQuery = partyId,
                Status = "Failed"
            };

            try
            {
                if (!CanUseTeleportSurface(out var blockDetail))
                {
                    detail = blockDetail;
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                if (party == null || ReferenceEquals(party, MobileParty.MainParty))
                {
                    detail = "the party under the cursor is no longer available";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                var partyPosition = party.Position;
                if (!partyPosition.IsValid())
                {
                    detail = $"party '{SafePartyName(party)}' ({partyId}) has no valid map position";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                var destination = new TeleportDestination
                {
                    Position = partyPosition,
                    TargetId = partyId,
                    TargetName = SafePartyName(party),
                    TargetType = "party",
                    LocationDetail = "at their party on the campaign map"
                };
                return ApplyTeleportDestination(destination, receipt, out detail);
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                _lastFailReason = detail;
                return Fail(receipt, detail, "Failed");
            }
        }

        private static bool ApplyTeleportDestination(TeleportDestination destination, TeleportReceipt receipt, out string detail)
        {
            detail = null;
            var party = MobileParty.MainParty;
            var fromPosition = party.GetPosition2D;
            var fromCampaignPosition = party.Position;
            var targetPosition = destination.Position;
            var targetVec = targetPosition.ToVec2();
            var distanceBefore = fromPosition.Distance(targetVec);

            try
            {
                party.SetMoveModeHold();
                party.Position = targetPosition;
                party.SetMoveModeHold();
            }
            catch (Exception ex)
            {
                detail = $"native party position update failed: {ex.Message}";
                _lastFailReason = detail;
                return Fail(receipt, detail, "Failed");
            }

            // Stay paused and on hold after the teleport, and keep enforcing it for a
            // short window while the mouse click is released.
            _postTeleportHoldUntilUtc = DateTime.UtcNow.AddSeconds(1.0);
            EnforcePauseAndHold();

            var afterPosition = party.GetPosition2D;
            var remainingDistance = afterPosition.Distance(targetVec);

            receipt.TargetId = destination.TargetId;
            receipt.TargetName = destination.TargetName;
            receipt.TargetType = destination.TargetType;
            receipt.FromX = fromPosition.X;
            receipt.FromY = fromPosition.Y;
            receipt.ToX = afterPosition.X;
            receipt.ToY = afterPosition.Y;
            receipt.DistanceBefore = distanceBefore;
            receipt.RemainingDistance = remainingDistance;

            if (remainingDistance > 5f)
            {
                detail = $"teleport did not land on {receipt.TargetName} ({receipt.TargetId}); remaining distance {Format(remainingDistance)}";
                _lastFailReason = detail;
                return Fail(receipt, detail, "Failed");
            }

            var snapshotWritten = WriteReturnSnapshot(fromCampaignPosition, destination.TargetId, destination.TargetName);
            if (snapshotWritten)
            {
                _lastReturnCampaignPosition = fromCampaignPosition;
                _hasReturnCampaignPosition = true;
            }

            var locationDetail = string.IsNullOrWhiteSpace(destination.LocationDetail)
                ? string.Empty
                : " " + destination.LocationDetail;
            receipt.Status = "Ok";
            receipt.Detail =
                $"teleported main party to {receipt.TargetName} ({receipt.TargetId}){locationDetail}; " +
                $"moved {Format(distanceBefore)} map units; remaining distance {Format(remainingDistance)}" +
                "; undo snapshot " + (snapshotWritten ? ReturnFileName : "not written");
            detail = receipt.Detail;
            WriteReceipt(receipt);
            DebugLogger.Test($"[TBG TELEPORT] {detail}", showInGame: false);
            InGameNotice.Success(ModDisplay.CompactLine("Teleport", $"Teleported to {receipt.TargetName}"));
            ForgeStatus.SetTest(TeleportToConsoleCommand, "PASS", detail);
            return true;
        }

        /// <summary>
        /// Re-applies hold and pause for a short window after a teleport so no native
        /// click or tick can start travel or make campaign time pass.
        /// </summary>
        public static void MaintainPostTeleportHold()
        {
            if (_postTeleportHoldUntilUtc == DateTime.MinValue)
            {
                return;
            }

            if (DateTime.UtcNow > _postTeleportHoldUntilUtc)
            {
                _postTeleportHoldUntilUtc = DateTime.MinValue;
                return;
            }

            if (Campaign.Current == null || MobileParty.MainParty == null)
            {
                return;
            }

            EnforcePauseAndHold();
        }

        private static void EnforcePauseAndHold()
        {
            try
            {
                var party = MobileParty.MainParty;
                if (party != null)
                {
                    party.SetMoveModeHold();
                }

                if (Campaign.Current != null
                    && Campaign.Current.TimeControlMode != CampaignTimeControlMode.Stop)
                {
                    Campaign.Current.TimeControlMode = CampaignTimeControlMode.Stop;
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TELEPORT] pause and hold enforcement failed: {ex.Message}", showInGame: false);
            }
        }

        public static void ClearPostTeleportHold()
        {
            _postTeleportHoldUntilUtc = DateTime.MinValue;
        }

        public static bool TryTeleportBack(out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var receipt = new TeleportReceipt
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = TeleportBackConsoleCommand,
                TargetQuery = "previous_position",
                Status = "Failed"
            };

            try
            {
                if (!CanUseTeleportSurface(out var blockDetail))
                {
                    detail = blockDetail;
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                if (!File.Exists(ReturnPath))
                {
                    detail = "no pre-teleport position is recorded; teleport somewhere first";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                var snapshot = ReadReturnSnapshot(ReturnPath);
                if (snapshot == null)
                {
                    detail = $"pre-teleport position file is unreadable: {ReturnPath}";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                var campaignId = SafeCampaignId();
                if (!string.IsNullOrWhiteSpace(snapshot.CampaignUniqueId)
                    && !string.IsNullOrWhiteSpace(campaignId)
                    && !string.Equals(snapshot.CampaignUniqueId, campaignId, StringComparison.Ordinal))
                {
                    detail = "pre-teleport position belongs to a different campaign; it was not applied";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Blocked");
                }

                var party = MobileParty.MainParty;
                var fromPosition = party.GetPosition2D;
                var returnVec = new Vec2(snapshot.X, snapshot.Y);
                var returnCampaignPosition = new CampaignVec2(returnVec, true);
                if (_hasReturnCampaignPosition
                    && Math.Abs(_lastReturnCampaignPosition.X - snapshot.X) < 0.01f
                    && Math.Abs(_lastReturnCampaignPosition.Y - snapshot.Y) < 0.01f)
                {
                    returnCampaignPosition = _lastReturnCampaignPosition;
                }

                try
                {
                    party.SetMoveModeHold();
                    party.Position = returnCampaignPosition;
                    party.SetMoveModeHold();
                }
                catch (Exception ex)
                {
                    detail = $"native party position update failed: {ex.Message}";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Failed");
                }

                var afterPosition = party.GetPosition2D;
                var remainingDistance = afterPosition.Distance(returnVec);
                receipt.TargetId = snapshot.TargetId;
                receipt.TargetName = snapshot.TargetName;
                receipt.TargetType = "previous_position";
                receipt.FromX = fromPosition.X;
                receipt.FromY = fromPosition.Y;
                receipt.ToX = afterPosition.X;
                receipt.ToY = afterPosition.Y;
                receipt.DistanceBefore = fromPosition.Distance(returnVec);
                receipt.RemainingDistance = remainingDistance;

                if (remainingDistance > 5f)
                {
                    detail = $"teleport back did not land on the saved position; remaining distance {Format(remainingDistance)}";
                    _lastFailReason = detail;
                    return Fail(receipt, detail, "Failed");
                }

                receipt.Status = "Ok";
                receipt.Detail =
                    $"returned main party to pre-teleport position ({Format(snapshot.X)}, {Format(snapshot.Y)}); " +
                    $"remaining distance {Format(remainingDistance)}";
                detail = receipt.Detail;
                WriteReceipt(receipt);
                TryDeleteReturnSnapshot();
                _hasReturnCampaignPosition = false;
                DebugLogger.Test($"[TBG TELEPORT] {detail}", showInGame: false);
                InGameNotice.Success(ModDisplay.CompactLine("Teleport", "Returned to pre-teleport position"));
                ForgeStatus.SetTest(TeleportBackConsoleCommand, "PASS", detail);
                return true;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                _lastFailReason = detail;
                return Fail(receipt, detail, "Failed");
            }
        }

        public static bool TryListSettlements(out string detail)
        {
            _lastFailReason = null;
            detail = null;
            try
            {
                if (!CanUseTeleportSurface(out var blockDetail))
                {
                    detail = blockDetail;
                    _lastFailReason = detail;
                    return false;
                }

                var main = MobileParty.MainParty;
                var mainPosition = main.GetPosition2D;
                var entries = Settlement.All
                    .Where(s => s != null && (s.IsTown || s.IsCastle || s.IsVillage))
                    .Select(s => new SettlementEntry
                    {
                        Id = s.StringId,
                        Name = SafeName(s),
                        Type = SettlementType(s),
                        Distance = mainPosition.Distance(s.GetPosition2D)
                    })
                    .OrderBy(e => TypeOrder(e.Type))
                    .ThenBy(e => e.Name, StringComparer.OrdinalIgnoreCase)
                    .ToList();

                WriteSettlementList(entries);
                detail = $"listed {entries.Count} teleport targets; json={SettlementListFileName}";
                DebugLogger.Test($"[TBG TELEPORT] {TeleportListConsoleCommand}: {detail}", showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("Teleport", $"targets={entries.Count} json={SettlementListFileName}"));
                ForgeStatus.SetTest(TeleportListConsoleCommand, "PASS", detail);
                return true;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                _lastFailReason = detail;
                DebugLogger.Test($"[TBG TELEPORT] {TeleportListConsoleCommand} failed: {detail}", showInGame: false);
                ForgeStatus.SetTest(TeleportListConsoleCommand, "FAIL", detail);
                return false;
            }
        }

        private static bool Fail(TeleportReceipt receipt, string detail, string status)
        {
            receipt.Status = status ?? "Failed";
            receipt.Detail = detail ?? string.Empty;
            WriteReceipt(receipt);
            DebugLogger.Test($"[TBG TELEPORT] {receipt.Source} {receipt.Status}: {receipt.Detail}", showInGame: false);
            ForgeStatus.SetTest(receipt.Source, receipt.Status == "Failed" ? "FAIL" : "BLOCKED", receipt.Detail);
            return false;
        }

        /// <summary>
        /// Teleport is safe on the campaign map, settlement/encounter game menus, and the
        /// paused campaign menu screens (character, inventory, party, quests, clan, kingdom).
        /// Mission scenes, conversations, trade, and crafting are excluded.
        /// </summary>
        public static bool CanUseTeleportSurface(out string detail)
        {
            detail = null;
            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                detail = "campaign is not ready; load a save first";
                return false;
            }

            try
            {
                if (GameSessionState.IsMissionActiveForTrace())
                {
                    detail = "a mission or conversation is active; finish or leave it first";
                    return false;
                }
            }
            catch
            {
            }

            try
            {
                if (Campaign.Current.SaveHandler != null && Campaign.Current.SaveHandler.IsSaving)
                {
                    detail = "a save is in progress; wait for it to finish before teleporting";
                    return false;
                }
            }
            catch
            {
            }

            var activeState = GameSessionState.GetActiveStateName();
            if (string.Equals(activeState, "MapState", StringComparison.Ordinal)
                || SafeCampaignMenuStates.Contains(activeState))
            {
                return true;
            }

            detail = $"screen '{activeState}' is not a safe campaign screen; open the campaign map, a town/encounter menu, or a campaign menu (character, inventory, party, quests, clan, kingdom)";
            return false;
        }

        private static string SafeCampaignId()
        {
            try
            {
                return Campaign.Current?.UniqueGameId ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        private static bool WriteReturnSnapshot(CampaignVec2 fromPosition, string targetId, string targetName)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schemaVersion\": 1,");
                sb.AppendLine($"  \"generatedUtc\": \"{Escape(DateTime.UtcNow.ToString("o"))}\",");
                sb.AppendLine($"  \"campaignUniqueId\": \"{Escape(SafeCampaignId())}\",");
                sb.AppendLine($"  \"x\": {Format(fromPosition.X)},");
                sb.AppendLine($"  \"y\": {Format(fromPosition.Y)},");
                sb.AppendLine($"  \"teleportedToId\": \"{Escape(targetId ?? string.Empty)}\",");
                sb.AppendLine($"  \"teleportedToName\": \"{Escape(targetName ?? string.Empty)}\"");
                sb.AppendLine("}");
                File.WriteAllText(ReturnPath, sb.ToString(), new UTF8Encoding(false));
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TELEPORT] Failed to write return snapshot: {ex.Message}", showInGame: false);
                return false;
            }
        }

        private static ReturnSnapshot ReadReturnSnapshot(string path)
        {
            try
            {
                var raw = File.ReadAllText(path);
                if (string.IsNullOrWhiteSpace(raw))
                {
                    return null;
                }

                var xText = ReadString(raw, "x");
                var yText = ReadString(raw, "y");
                if (!float.TryParse(xText, NumberStyles.Float, CultureInfo.InvariantCulture, out var x)
                    || !float.TryParse(yText, NumberStyles.Float, CultureInfo.InvariantCulture, out var y))
                {
                    return null;
                }

                return new ReturnSnapshot
                {
                    CampaignUniqueId = ReadString(raw, "campaignUniqueId") ?? string.Empty,
                    X = x,
                    Y = y,
                    TargetId = ReadString(raw, "teleportedToId") ?? "previous_position",
                    TargetName = ReadString(raw, "teleportedToName") ?? "previous position"
                };
            }
            catch
            {
                return null;
            }
        }

        private static string ReadString(string raw, string name)
        {
            var match = Regex.Match(raw, "\"" + name + "\"\\s*:\\s*\"?([^\"\\r\\n,}]*)\"?", RegexOptions.IgnoreCase);
            return match.Success ? match.Groups[1].Value.Trim() : null;
        }

        private static void TryDeleteReturnSnapshot()
        {
            try
            {
                if (File.Exists(ReturnPath))
                {
                    File.Delete(ReturnPath);
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TELEPORT] Failed to delete return snapshot: {ex.Message}", showInGame: false);
            }
        }

        private static bool TryResolveHeroDestination(string target, out TeleportDestination destination, out string detail)
        {
            destination = null;
            detail = null;
            var normalized = Normalize(target);
            var matches = new List<Hero>();
            foreach (var candidate in Hero.AllAliveHeroes ?? Enumerable.Empty<Hero>())
            {
                if (candidate == null || candidate.IsDead)
                {
                    continue;
                }

                if (string.Equals(Normalize(candidate.StringId), normalized, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(Normalize(SafeHeroName(candidate)), normalized, StringComparison.OrdinalIgnoreCase))
                {
                    matches.Add(candidate);
                }
            }

            if (matches.Count == 0)
            {
                detail = $"no town, castle, village, or living hero matches '{target}'. Run tbg.teleport_list to see settlements, or use a hero name or id.";
                return false;
            }

            if (matches.Count > 1)
            {
                var names = matches
                    .Select(h => $"{SafeHeroName(h)} ({h.StringId})")
                    .Distinct()
                    .ToList();
                detail = $"'{target}' matches multiple living heroes: {string.Join(", ", names)}. Use an exact name or id.";
                return false;
            }

            var hero = matches[0];
            var heroName = SafeHeroName(hero);
            if (ReferenceEquals(hero, Hero.MainHero))
            {
                detail = $"hero '{heroName}' ({hero.StringId}) is the main hero; the main party is already with them";
                return false;
            }

            var settlement = hero.CurrentSettlement
                ?? hero.PartyBelongedTo?.CurrentSettlement
                ?? hero.StayingInSettlement;
            if (settlement != null)
            {
                var settlementPosition = settlement.GatePosition;
                if (!settlementPosition.IsValid())
                {
                    settlementPosition = settlement.Position;
                }

                if (!settlementPosition.IsValid())
                {
                    detail = $"settlement '{SafeName(settlement)}' ({settlement.StringId}) for hero '{heroName}' ({hero.StringId}) has no valid map position";
                    return false;
                }

                destination = new TeleportDestination
                {
                    Position = settlementPosition,
                    TargetId = hero.StringId,
                    TargetName = heroName,
                    TargetType = "hero",
                    LocationDetail = $"at {SafeName(settlement)} ({settlement.StringId})"
                };
                return true;
            }

            var party = hero.PartyBelongedTo;
            if (party == null)
            {
                detail = $"hero '{heroName}' ({hero.StringId}) has no live map location; they may be a prisoner or off-map";
                return false;
            }

            if (ReferenceEquals(party, MobileParty.MainParty))
            {
                detail = $"hero '{heroName}' ({hero.StringId}) is already in the main party";
                return false;
            }

            var partyPosition = party.Position;
            if (!partyPosition.IsValid())
            {
                detail = $"hero '{heroName}' ({hero.StringId}) party has no valid map position";
                return false;
            }

            destination = new TeleportDestination
            {
                Position = partyPosition,
                TargetId = hero.StringId,
                TargetName = heroName,
                TargetType = "hero",
                LocationDetail = "at their party on the campaign map"
            };
            return true;
        }

        private static string SafeHeroName(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? hero?.StringId ?? "(unknown)" : name;
            }
            catch
            {
                return hero?.StringId ?? "(unknown)";
            }
        }

        private static List<Settlement> FindMatches(string target)
        {
            var trimmed = (target ?? string.Empty).Trim();
            var normalized = Normalize(trimmed);
            var results = new List<Settlement>();
            if (string.IsNullOrEmpty(normalized))
            {
                return results;
            }

            foreach (var settlement in Settlement.All)
            {
                if (settlement == null || !(settlement.IsTown || settlement.IsCastle || settlement.IsVillage))
                {
                    continue;
                }

                if (string.Equals(Normalize(settlement.StringId), normalized, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(Normalize(SafeName(settlement)), normalized, StringComparison.OrdinalIgnoreCase))
                {
                    results.Add(settlement);
                }
            }

            return results;
        }

        private static string JoinArguments(List<string> arguments)
        {
            if (arguments == null || arguments.Count == 0)
            {
                return string.Empty;
            }

            return string.Join(" ", arguments.Where(a => !string.IsNullOrWhiteSpace(a)).Select(a => a.Trim()));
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

        private static string SafeName(Settlement settlement)
        {
            try
            {
                var name = settlement?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? settlement?.StringId ?? "(unknown)" : name;
            }
            catch
            {
                return settlement?.StringId ?? "(unknown)";
            }
        }

        private static string SettlementType(Settlement settlement)
        {
            if (settlement == null)
            {
                return "unknown";
            }

            if (settlement.IsTown)
            {
                return "town";
            }

            if (settlement.IsCastle)
            {
                return "castle";
            }

            if (settlement.IsVillage)
            {
                return "village";
            }

            return "other";
        }

        private static int TypeOrder(string type)
        {
            switch (type)
            {
                case "town":
                    return 0;
                case "castle":
                    return 1;
                case "village":
                    return 2;
                default:
                    return 3;
            }
        }

        private static string Format(float value)
        {
            return value.ToString("0.##", CultureInfo.InvariantCulture);
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }

        private static void WriteReceipt(TeleportReceipt receipt)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schemaVersion\": 1,");
                sb.AppendLine($"  \"generatedUtc\": \"{Escape(receipt.GeneratedUtc)}\",");
                sb.AppendLine($"  \"source\": \"{Escape(receipt.Source)}\",");
                sb.AppendLine($"  \"status\": \"{Escape(receipt.Status)}\",");
                sb.AppendLine($"  \"detail\": \"{Escape(receipt.Detail)}\",");
                sb.AppendLine($"  \"targetQuery\": \"{Escape(receipt.TargetQuery)}\",");
                sb.AppendLine($"  \"targetId\": {FormatNullable(receipt.TargetId)},");
                sb.AppendLine($"  \"targetName\": {FormatNullable(receipt.TargetName)},");
                sb.AppendLine($"  \"targetType\": {FormatNullable(receipt.TargetType)},");
                sb.AppendLine($"  \"fromX\": {Format(receipt.FromX)},");
                sb.AppendLine($"  \"fromY\": {Format(receipt.FromY)},");
                sb.AppendLine($"  \"toX\": {Format(receipt.ToX)},");
                sb.AppendLine($"  \"toY\": {Format(receipt.ToY)},");
                sb.AppendLine($"  \"distanceBefore\": {Format(receipt.DistanceBefore)},");
                sb.AppendLine($"  \"remainingDistance\": {Format(receipt.RemainingDistance)}");
                sb.AppendLine("}");
                File.WriteAllText(ResultPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TELEPORT] Failed to write receipt: {ex.Message}", showInGame: false);
            }
        }

        private static void WriteSettlementList(List<SettlementEntry> entries)
        {
            var sb = new StringBuilder();
            sb.AppendLine("{");
            sb.AppendLine("  \"schemaVersion\": 1,");
            sb.AppendLine($"  \"generatedUtc\": \"{Escape(DateTime.UtcNow.ToString("o"))}\",");
            sb.AppendLine($"  \"source\": \"{Escape(TeleportListConsoleCommand)}\",");
            sb.AppendLine($"  \"count\": {entries.Count},");
            sb.AppendLine("  \"settlements\": [");
            for (var i = 0; i < entries.Count; i++)
            {
                var entry = entries[i];
                sb.AppendLine("    {");
                sb.AppendLine($"      \"id\": \"{Escape(entry.Id)}\",");
                sb.AppendLine($"      \"name\": \"{Escape(entry.Name)}\",");
                sb.AppendLine($"      \"type\": \"{Escape(entry.Type)}\",");
                sb.AppendLine($"      \"distance\": {Format(entry.Distance)}");
                sb.AppendLine(i < entries.Count - 1 ? "    }," : "    }");
            }

            sb.AppendLine("  ]");
            sb.AppendLine("}");
            File.WriteAllText(SettlementListPath, sb.ToString(), new UTF8Encoding(false));
        }

        private static string FormatNullable(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
        }

        private sealed class TeleportReceipt
        {
            public string GeneratedUtc { get; set; }
            public string Source { get; set; }
            public string Status { get; set; }
            public string Detail { get; set; }
            public string TargetQuery { get; set; }
            public string TargetId { get; set; }
            public string TargetName { get; set; }
            public string TargetType { get; set; }
            public float FromX { get; set; }
            public float FromY { get; set; }
            public float ToX { get; set; }
            public float ToY { get; set; }
            public float DistanceBefore { get; set; }
            public float RemainingDistance { get; set; }
        }

        private sealed class SettlementEntry
        {
            public string Id { get; set; }
            public string Name { get; set; }
            public string Type { get; set; }
            public float Distance { get; set; }
        }

        private sealed class TeleportDestination
        {
            public CampaignVec2 Position { get; set; }
            public string TargetId { get; set; }
            public string TargetName { get; set; }
            public string TargetType { get; set; }
            public string LocationDetail { get; set; }
        }

        private sealed class ReturnSnapshot
        {
            public string CampaignUniqueId { get; set; }
            public float X { get; set; }
            public float Y { get; set; }
            public string TargetId { get; set; }
            public string TargetName { get; set; }
        }
    }
}
