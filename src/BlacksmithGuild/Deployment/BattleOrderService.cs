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
    ///    set the formation arrangement by class:
    ///      HorseArcher -> Circle, Infantry -> Shield Wall, Ranged -> Loose.
    /// 2. Then select all formations and give Advance (the F1, F3 advance order).
    /// 3. When reinforcements arrive (player team unit count grows), select all formations
    ///    again and give Advance again, so new units join the fight at once.
    /// The operator's own later orders are never overwritten; the mod issues Advance only at
    /// deployment finish and on a reinforcement batch.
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
                return "tbg.battle_orders: on (arrangement + advance at deployment, advance on reinforcements)";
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

    /// <summary>Mission behavior that applies the deployment arrangement and Advance orders.</summary>
    public sealed class BattleOrderMissionBehavior : MissionBehavior
    {
        private const int WarmupMs = 1500;
        private const int ReinforcementDelta = 3;
        private const int RearmAfterMs = 2000;

        private readonly DateTime _createdUtc = DateTime.UtcNow;
        private bool _ordersIssued;
        private DateTime _lastAdvanceUtc = DateTime.MinValue;
        private int _lastTeamUnitCount;
        private string _arrangementSummary = string.Empty;

        public override MissionBehaviorType BehaviorType => MissionBehaviorType.Other;

        public override void OnDeploymentFinished()
        {
            if (!DevToolsConfig.BattleOrderAutomationEnabled)
            {
                return;
            }

            ApplyArrangementsAndAdvance("deployment_finished", force: true);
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
                        ApplyArrangementsAndAdvance("battle_start", force: true);
                    }

                    return;
                }

                // Reinforcements arrive as new units on the player team. Select all and
                // Advance again so they engage at once instead of standing idle.
                if (total >= _lastTeamUnitCount + ReinforcementDelta
                    && (DateTime.UtcNow - _lastAdvanceUtc).TotalMilliseconds >= RearmAfterMs)
                {
                    ApplyArrangementsAndAdvance(
                        "reinforcements:" + _lastTeamUnitCount + "->" + total,
                        force: false);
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

        private void ApplyArrangementsAndAdvance(string reason, bool force)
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
            var summary = new System.Collections.Generic.List<string>();
            if (formations != null)
            {
                foreach (var formation in formations)
                {
                    if (formation == null || formation.CountOfUnits <= 0)
                    {
                        continue;
                    }

                    total += formation.CountOfUnits;
                    if (!force)
                    {
                        continue;
                    }

                    summary.Add(formation.FormationIndex + ":" + formation.CountOfUnits + "=" + ApplyArrangement(formation));
                }
            }

            if (total <= 0)
            {
                return;
            }

            controller.SelectAllFormations(false);
            controller.SetOrder(OrderType.Advance);
            _ordersIssued = true;
            _lastAdvanceUtc = DateTime.UtcNow;
            _lastTeamUnitCount = total;
            if (force)
            {
                _arrangementSummary = string.Join(", ", summary.ToArray());
            }

            var detail = reason
                + "; advance issued for " + total + " unit(s)"
                + (string.IsNullOrEmpty(_arrangementSummary) ? string.Empty : "; arrangements " + _arrangementSummary);
            BattleOrderService.NoteOrderIssued(detail);
            GuildLog.Info("[TBG BATTLE ORDERS] " + detail, showInGame: false);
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

        /// <summary>
        /// Horse archers form a circle, infantry forms a shield wall, archers form a loose
        /// formation. Cavalry and other classes keep the operator's arrangement.
        /// </summary>
        private static string ApplyArrangement(Formation formation)
        {
            var formationClass = formation.FormationIndex.ToString();
            if (string.Equals(formationClass, "HorseArcher", StringComparison.OrdinalIgnoreCase))
            {
                formation.SetArrangementOrder(ArrangementOrder.ArrangementOrderCircle);
                return "circle";
            }

            if (string.Equals(formationClass, "Infantry", StringComparison.OrdinalIgnoreCase))
            {
                formation.SetArrangementOrder(ArrangementOrder.ArrangementOrderShieldWall);
                return "shield_wall";
            }

            if (string.Equals(formationClass, "Ranged", StringComparison.OrdinalIgnoreCase))
            {
                formation.SetArrangementOrder(ArrangementOrder.ArrangementOrderLoose);
                return "loose";
            }

            return "unchanged";
        }
    }
}
