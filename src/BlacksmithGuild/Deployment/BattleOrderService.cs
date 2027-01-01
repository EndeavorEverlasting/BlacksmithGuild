using System;
using System.Collections.Generic;
using BlacksmithGuild.DevTools;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;

namespace BlacksmithGuild.Deployment
{
    /// <summary>
    /// Autonomous battle orders for the player team (deterministic, code only):
    /// 1. After the deployment screen is finished (the operator pressed Ready or Enter),
    ///    set every formation to the Skein arrangement (the F2, F6 skein order), with the
    ///    horse archers included.
    /// 2. Then select all formations and give Charge (F1, F1 charge). The units charge at
    ///    once; the game can auto-start the battle while the men are already charging.
    /// 3. When player units make contact with the enemy (any player agent within the contact
    ///    distance of an enemy agent), switch every formation from Skein to Circle so the
    ///    units encircle the enemy after the Skein contact, and give Charge again.
    /// 4. When reinforcements arrive (player team unit count grows), select all formations
    ///    again and give Charge again, so new units join the fight at once.
    /// The operator's own later orders are never overwritten; the mod issues Charge only at
    /// deployment finish, at the first contact switch, and on a reinforcement batch.
    /// Toggle: tbg.battle_orders on|off|status (native console), or DevToolsConfig.
    /// </summary>
    public static class BattleOrderService
    {
        public const string NativeConsoleToggleCommand = "tbg.battle_orders";
        public const string ResultFileName = "BlacksmithGuild_BattleOrders.json";

        public static string LastDetail { get; private set; }
        public static string LastMissionSummary { get; private set; }
        public static int OrdersIssued { get; private set; }

        [CommandLineFunctionality.CommandLineArgumentFunction("battle_orders", "tbg")]
        public static string BattleOrdersNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0
                ? "status"
                : (arguments[0] ?? string.Empty).Trim().ToLowerInvariant();
            if (action == "on" || action == "start" || action == "1")
            {
                DevToolsConfig.BattleOrderAutomationEnabled = true;
                RecordStatus("on");
                return "tbg.battle_orders: on (skein + charge at deployment, circle + charge on contact, charge on reinforcements)";
            }

            if (action == "off" || action == "stop" || action == "0")
            {
                DevToolsConfig.BattleOrderAutomationEnabled = false;
                RecordStatus("off");
                return "tbg.battle_orders: off";
            }

            if (action == "toggle")
            {
                DevToolsConfig.BattleOrderAutomationEnabled = !DevToolsConfig.BattleOrderAutomationEnabled;
                RecordStatus("toggle");
                return "tbg.battle_orders: " + (DevToolsConfig.BattleOrderAutomationEnabled ? "on" : "off");
            }

            return "tbg.battle_orders: " + (DevToolsConfig.BattleOrderAutomationEnabled ? "on" : "off")
                + " (" + (LastDetail ?? "idle") + ")";
        }

        internal static void RecordStatus(string detail)
        {
            LastDetail = detail;
            LastMissionSummary = "enabled=" + DevToolsConfig.BattleOrderAutomationEnabled
                + "; ordersIssued=" + OrdersIssued
                + "; last=" + (detail ?? string.Empty);
            try
            {
                var path = System.IO.Path.Combine(BasePath.Name, ResultFileName);
                System.IO.File.WriteAllText(
                    path,
                    "{\n"
                    + "  \"schema\": \"tbg.battle-orders/v1\",\n"
                    + "  \"enabled\": " + (DevToolsConfig.BattleOrderAutomationEnabled ? "true" : "false") + ",\n"
                    + "  \"ordersIssued\": " + OrdersIssued + ",\n"
                    + "  \"lastDetail\": \"" + Escape(detail) + "\",\n"
                    + "  \"generatedUtc\": \"" + DateTime.UtcNow.ToString("o") + "\"\n"
                    + "}\n");
            }
            catch
            {
            }
        }

        internal static void NoteOrderIssued(string detail)
        {
            OrdersIssued++;
            RecordStatus(detail);
        }

        internal static void ResetForNewMission()
        {
            RecordStatus("new mission");
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }
    }

    /// <summary>Mission behavior that applies the deployment arrangement, Charge orders and contact switch.</summary>
    public sealed class BattleOrderMissionBehavior : MissionBehavior
    {
        private const int WarmupMs = 1500;
        private const int ReinforcementDelta = 3;
        private const int RearmAfterMs = 2000;
        private const int ContactCheckIntervalMs = 250;
        private const float ContactDistanceMeters = 6.0f;

        private readonly DateTime _createdUtc = DateTime.UtcNow;
        private bool _ordersIssued;
        private bool _contactSwitchDone;
        private DateTime _lastChargeUtc = DateTime.MinValue;
        private DateTime _nextContactCheckUtc = DateTime.MinValue;
        private int _lastTeamUnitCount;
        private string _arrangementSummary = string.Empty;

        public override MissionBehaviorType BehaviorType => MissionBehaviorType.Other;

        public override void OnDeploymentFinished()
        {
            if (!DevToolsConfig.BattleOrderAutomationEnabled)
            {
                return;
            }

            ApplyDeploymentOrders("deployment_finished");
        }

        public override void OnMissionTick(float dt)
        {
            if (!DevToolsConfig.BattleOrderAutomationEnabled)
            {
                return;
            }

            try
            {
                var mission = Mission.Current;
                if (mission == null)
                {
                    return;
                }

                var team = mission.PlayerTeam;
                if (team == null || team.PlayerOrderController == null)
                {
                    return;
                }

                var total = CountTeamUnits(team);
                if (total <= 0)
                {
                    return;
                }

                if (!_ordersIssued)
                {
                    // Fallback for missions that start without a deployment screen.
                    if (mission.IsDeploymentFinished
                        || (DateTime.UtcNow - _createdUtc).TotalMilliseconds >= WarmupMs)
                    {
                        ApplyDeploymentOrders("battle_start");
                    }

                    return;
                }

                // First contact: switch from Skein to Circle and charge again so the units
                // encircle the enemy after the Skein contact.
                if (!_contactSwitchDone
                    && mission.IsDeploymentFinished
                    && DateTime.UtcNow >= _nextContactCheckUtc)
                {
                    _nextContactCheckUtc = DateTime.UtcNow.AddMilliseconds(ContactCheckIntervalMs);
                    if (HasEnemyContact(mission, team))
                    {
                        SwitchToCircleOnContact(team, mission.PlayerEnemyTeam);
                    }
                }

                // Reinforcements arrive as new units on the player team. Select all and
                // Charge again so they engage at once instead of standing idle.
                if (total >= _lastTeamUnitCount + ReinforcementDelta
                    && (DateTime.UtcNow - _lastChargeUtc).TotalMilliseconds >= RearmAfterMs)
                {
                    SelectAllAndCharge(
                        "reinforcements:" + _lastTeamUnitCount + "->" + total,
                        total);
                }
                else if (total > _lastTeamUnitCount)
                {
                    _lastTeamUnitCount = total;
                }
            }
            catch (Exception ex)
            {
                GuildLog.Info("[TBG BATTLE ORDERS] tick failed: " + ex.Message, showInGame: false);
            }
        }

        private void ApplyDeploymentOrders(string reason)
        {
            var mission = Mission.Current;
            var team = mission?.PlayerTeam;
            var controller = team?.PlayerOrderController;
            if (team == null || controller == null)
            {
                return;
            }

            var formations = team.FormationsIncludingEmpty;
            var total = 0;
            var summary = new List<string>();
            if (formations != null)
            {
                foreach (var formation in formations)
                {
                    if (formation == null || formation.CountOfUnits <= 0)
                    {
                        continue;
                    }

                    total += formation.CountOfUnits;
                    formation.SetArrangementOrder(ArrangementOrder.ArrangementOrderSkein);
                    summary.Add(formation.FormationIndex + ":" + formation.CountOfUnits + "=skein");
                }
            }

            if (total <= 0)
            {
                return;
            }

            controller.SelectAllFormations(false);
            controller.SetOrder(OrderType.Charge);
            _ordersIssued = true;
            _lastChargeUtc = DateTime.UtcNow;
            _lastTeamUnitCount = total;
            _arrangementSummary = string.Join(", ", summary.ToArray());

            var detail = reason
                + "; charge issued for " + total + " unit(s)"
                + (string.IsNullOrEmpty(_arrangementSummary) ? string.Empty : "; arrangements " + _arrangementSummary);
            BattleOrderService.NoteOrderIssued(detail);
            GuildLog.Info("[TBG BATTLE ORDERS] " + detail, showInGame: false);
        }

        private void SelectAllAndCharge(string reason, int total)
        {
            var team = Mission.Current?.PlayerTeam;
            var controller = team?.PlayerOrderController;
            if (team == null || controller == null)
            {
                return;
            }

            controller.SelectAllFormations(false);
            controller.SetOrder(OrderType.Charge);
            _lastChargeUtc = DateTime.UtcNow;
            _lastTeamUnitCount = total;

            var detail = reason + "; charge issued for " + total + " unit(s)";
            BattleOrderService.NoteOrderIssued(detail);
            GuildLog.Info("[TBG BATTLE ORDERS] " + detail, showInGame: false);
        }

        private void SwitchToCircleOnContact(Team team, Team enemyTeam)
        {
            var controller = team?.PlayerOrderController;
            if (team == null || controller == null)
            {
                return;
            }

            var formations = team.FormationsIncludingEmpty;
            var total = 0;
            var summary = new List<string>();
            if (formations != null)
            {
                foreach (var formation in formations)
                {
                    if (formation == null || formation.CountOfUnits <= 0)
                    {
                        continue;
                    }

                    total += formation.CountOfUnits;
                    formation.SetArrangementOrder(ArrangementOrder.ArrangementOrderCircle);
                    summary.Add(formation.FormationIndex + ":" + formation.CountOfUnits + "=circle");
                }
            }

            if (total <= 0)
            {
                return;
            }

            controller.SelectAllFormations(false);
            controller.SetOrder(OrderType.Charge);
            _contactSwitchDone = true;
            _lastChargeUtc = DateTime.UtcNow;
            _lastTeamUnitCount = total;

            var detail = "contact"
                + (enemyTeam == null ? string.Empty : ":" + enemyTeam.Side)
                + "; switched to circle and charge issued for " + total + " unit(s)"
                + (summary.Count == 0 ? string.Empty : "; arrangements " + string.Join(", ", summary.ToArray()));
            BattleOrderService.NoteOrderIssued(detail);
            GuildLog.Info("[TBG BATTLE ORDERS] " + detail, showInGame: false);
        }

        private static bool HasEnemyContact(Mission mission, Team playerTeam)
        {
            var enemyTeam = mission.PlayerEnemyTeam;
            if (enemyTeam == null
                || ReferenceEquals(enemyTeam, playerTeam)
                || !playerTeam.IsEnemyOf(enemyTeam))
            {
                return false;
            }

            var playerAgents = playerTeam.ActiveAgents;
            var enemyAgents = enemyTeam.ActiveAgents;
            if (playerAgents == null || enemyAgents == null
                || playerAgents.Count == 0 || enemyAgents.Count == 0)
            {
                return false;
            }

            var maxDistanceSquared = ContactDistanceMeters * ContactDistanceMeters;
            for (var i = 0; i < playerAgents.Count; i++)
            {
                var playerAgent = playerAgents[i];
                if (playerAgent == null || !playerAgent.IsActive())
                {
                    continue;
                }

                var playerPosition = playerAgent.Position;
                for (var j = 0; j < enemyAgents.Count; j++)
                {
                    var enemyAgent = enemyAgents[j];
                    if (enemyAgent == null || !enemyAgent.IsActive())
                    {
                        continue;
                    }

                    var enemyPosition = enemyAgent.Position;
                    var dx = playerPosition.X - enemyPosition.X;
                    var dy = playerPosition.Y - enemyPosition.Y;
                    var dz = playerPosition.Z - enemyPosition.Z;
                    if ((dx * dx) + (dy * dy) + (dz * dz) <= maxDistanceSquared)
                    {
                        return true;
                    }
                }
            }

            return false;
        }

        private static int CountTeamUnits(Team team)
        {
            var total = 0;
            var formations = team.FormationsIncludingEmpty;
            if (formations == null)
            {
                return 0;
            }

            foreach (var formation in formations)
            {
                if (formation != null && formation.CountOfUnits > 0)
                {
                    total += formation.CountOfUnits;
                }
            }

            return total;
        }
    }
}
