using System;
using System.Collections.Generic;
using BlacksmithGuild.DevTools;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;

namespace BlacksmithGuild.Deployment
{
    /// <summary>
    /// Autonomous battle orders for the player team (deterministic, code only):
    /// 1. On the deployment screen, before Ready is pressed, set the formation arrangement by
    ///    troop type: Cavalry takes Skein (F2, F6), Ranged and HorseArcher take Loose, and
    ///    Infantry takes Shield Wall. Then AutoDeployFormationClasses presses Ready.
    /// 2. After deployment finishes, apply the same per-type arrangements again (fallback for
    ///    a manual Ready or no deployment screen), set every formation to Circle when the
    ///    units engage, and give Charge (F1, F1 charge). The units charge at once.
    /// 3. Enemy contact is detected two ways: any player agent within the contact distance of
    ///    an enemy agent, or the kill fallback (3 enemy kills when proximity is not detected).
    ///    Then every formation switches to Circle so the units encircle the enemy, and Charge
    ///    is given again.
    /// 4. When reinforcements arrive (player team unit count grows), select all formations
    ///    again and give Charge again, so new units join the fight at once.
    /// 5. Siege assault (player team attacks in a siege battle): the men Hold Fire while they
    ///    cross to the walls. When the attacking force is a third to half of the way inside
    ///    the walls (progress 0.38 from the attacker start toward the defender start, between
    ///    1/3 and 1/2), the mod issues Fire at Will and Charge again, so the men unleash at a
    ///    safe point inside the walls. The contact switch to Circle is skipped in a siege
    ///    assault. Siege defense keeps the normal orders.
    /// The operator's own later orders are never overwritten; the mod issues orders only at
    /// deployment finish, at the first contact switch (or siege fire release), and on a
    /// reinforcement batch.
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
                return "tbg.battle_orders: on (cavalry skein, archery loose, infantry shield wall before Ready, then auto Ready; hold fire until 1/3-1/2 inside walls in a siege assault then fire at will; circle + charge on contact or after 3 kills in open battle; charge on reinforcements)";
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

        /// <summary>
        /// Applies the per-type deployment arrangements (Cavalry Skein, Ranged/HorseArcher Loose,
        /// Infantry ShieldWall) to the current mission's player team. Called before Ready by
        /// AutoDeployFormationClasses and again at deployment finish. Returns a summary string.
        /// </summary>
        public static string ApplyDeploymentArrangementsForMission()
        {
            var team = Mission.Current?.PlayerTeam;
            if (team == null)
            {
                return string.Empty;
            }

            var summary = new List<string>();
            ApplyFieldFormationArrangements(team, summary);
            return string.Join(", ", summary.ToArray());
        }

        internal static void ApplyFieldFormationArrangements(Team team, List<string> summary)
        {
            var formations = team.FormationsIncludingEmpty;
            if (formations == null)
            {
                return;
            }

            foreach (var formation in formations)
            {
                if (formation == null || formation.CountOfUnits <= 0)
                {
                    continue;
                }

                string label;
                var order = ResolveDeploymentArrangement(formation, out label);
                formation.SetArrangementOrder(order);
                summary.Add(formation.FormationIndex + ":" + formation.CountOfUnits + "=" + label);
            }
        }

        internal static ArrangementOrder ResolveDeploymentArrangement(Formation formation, out string label)
        {
            switch (formation.LogicalClass)
            {
                case FormationClass.Cavalry:
                case FormationClass.LightCavalry:
                case FormationClass.HeavyCavalry:
                    label = "skein";
                    return ArrangementOrder.ArrangementOrderSkein;
                case FormationClass.Ranged:
                case FormationClass.HorseArcher:
                case FormationClass.Skirmisher:
                    label = "loose";
                    return ArrangementOrder.ArrangementOrderLoose;
                case FormationClass.Infantry:
                case FormationClass.HeavyInfantry:
                    label = "shield_wall";
                    return ArrangementOrder.ArrangementOrderShieldWall;
                default:
                    if (formation.HasAnyMountedUnit)
                    {
                        label = "skein";
                        return ArrangementOrder.ArrangementOrderSkein;
                    }

                    label = "shield_wall";
                    return ArrangementOrder.ArrangementOrderShieldWall;
            }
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
        // Kill fallback: if proximity contact is not detected, switch to Circle after 3 kills.
        private const int KillFallbackThreshold = 3;
        // Siege assault: release fire between a third and half of the way inside the walls.
        private const float SiegeFireReleaseProgress = 0.38f;

        private readonly DateTime _createdUtc = DateTime.UtcNow;
        private bool _ordersIssued;
        private int _playerKills;
        private bool _contactSwitchDone;
        private bool _siegeAssault;
        private bool _siegeFireReleased;
        private bool _siegeReferenceValid;
        private Vec3 _siegeAttackerStart;
        private Vec3 _siegeDefenderStart;
        private DateTime _lastChargeUtc = DateTime.MinValue;
        private DateTime _nextContactCheckUtc = DateTime.MinValue;
        private DateTime _nextSiegeCheckUtc = DateTime.MinValue;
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
                // encircle the enemy after the Skein contact. Siege assault skips this:
                // the men keep their formation for the walls and wait for the fire release.
                if (!_contactSwitchDone
                    && !_siegeAssault
                    && mission.IsDeploymentFinished
                    && DateTime.UtcNow >= _nextContactCheckUtc)
                {
                    _nextContactCheckUtc = DateTime.UtcNow.AddMilliseconds(ContactCheckIntervalMs);
                    var contact = HasEnemyContact(mission, team);
                    if (contact || _playerKills >= KillFallbackThreshold)
                    {
                        SwitchToCircleOnContact(
                            team,
                            mission.PlayerEnemyTeam,
                            contact ? "contact" : "kill_fallback:" + _playerKills);
                    }
                }

                // Siege assault: hold fire on the approach, then release Fire at Will and
                // Charge when the attacking force is between 1/3 and 1/2 inside the walls.
                if (_siegeAssault
                    && !_siegeFireReleased
                    && mission.IsDeploymentFinished
                    && DateTime.UtcNow >= _nextSiegeCheckUtc)
                {
                    _nextSiegeCheckUtc = DateTime.UtcNow.AddMilliseconds(ContactCheckIntervalMs);
                    TryReleaseSiegeFire(team, mission.PlayerEnemyTeam);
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
                    if (formation != null && formation.CountOfUnits > 0)
                    {
                        total += formation.CountOfUnits;
                    }
                }
            }

            BattleOrderService.ApplyFieldFormationArrangements(team, summary);

            if (total <= 0)
            {
                return;
            }

            _siegeAssault = mission.IsSiegeBattle && ReferenceEquals(team, mission.AttackerTeam);
            if (_siegeAssault)
            {
                CaptureSiegeReference(team, mission.PlayerEnemyTeam);
            }

            controller.SelectAllFormations(false);
            controller.SetOrder(OrderType.Charge);
            if (_siegeAssault)
            {
                controller.SetOrder(OrderType.HoldFire);
            }

            _ordersIssued = true;
            _lastChargeUtc = DateTime.UtcNow;
            _lastTeamUnitCount = total;
            _arrangementSummary = string.Join(", ", summary.ToArray());

            var detail = reason
                + "; charge issued for " + total + " unit(s)"
                + (_siegeAssault ? "; siege assault hold fire" : string.Empty)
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
            if (_siegeAssault && !_siegeFireReleased)
            {
                controller.SetOrder(OrderType.HoldFire);
            }

            _lastChargeUtc = DateTime.UtcNow;
            _lastTeamUnitCount = total;

            var detail = reason + "; charge issued for " + total + " unit(s)"
                + (_siegeAssault && !_siegeFireReleased ? "; hold fire kept" : string.Empty);
            BattleOrderService.NoteOrderIssued(detail);
            GuildLog.Info("[TBG BATTLE ORDERS] " + detail, showInGame: false);
        }

        private void CaptureSiegeReference(Team team, Team enemyTeam)
        {
            var attackerStart = AverageTeamPosition(team);
            var defenderStart = AverageTeamPosition(enemyTeam);
            _siegeReferenceValid = false;
            if (!attackerStart.HasValue || !defenderStart.HasValue)
            {
                return;
            }

            var a = attackerStart.Value;
            var d = defenderStart.Value;
            var dx = d.X - a.X;
            var dy = d.Y - a.Y;
            var dz = d.Z - a.Z;
            if ((dx * dx) + (dy * dy) + (dz * dz) < 25f)
            {
                return;
            }

            _siegeAttackerStart = a;
            _siegeDefenderStart = d;
            _siegeReferenceValid = true;
        }

        private void TryReleaseSiegeFire(Team team, Team enemyTeam)
        {
            if (!_siegeReferenceValid)
            {
                CaptureSiegeReference(team, enemyTeam);
                if (!_siegeReferenceValid)
                {
                    return;
                }
            }

            var progress = ComputeSiegeProgress(team);
            if (progress < SiegeFireReleaseProgress)
            {
                return;
            }

            var controller = team.PlayerOrderController;
            if (controller == null)
            {
                return;
            }

            var total = CountTeamUnits(team);
            controller.SelectAllFormations(false);
            controller.SetOrder(OrderType.Charge);
            controller.SetOrder(OrderType.FireAtWill);
            _siegeFireReleased = true;
            _lastChargeUtc = DateTime.UtcNow;
            _lastTeamUnitCount = total;

            var detail = "siege_fire_released; progress=" + progress.ToString("0.00")
                + " (release at " + SiegeFireReleaseProgress.ToString("0.00") + ", between 1/3 and 1/2 inside the walls)"
                + "; fire at will + charge issued for " + total + " unit(s)";
            BattleOrderService.NoteOrderIssued(detail);
            GuildLog.Info("[TBG BATTLE ORDERS] " + detail, showInGame: false);
        }

        private float ComputeSiegeProgress(Team team)
        {
            var current = AverageTeamPosition(team);
            if (!current.HasValue)
            {
                return 0f;
            }

            var a = _siegeAttackerStart;
            var d = _siegeDefenderStart;
            var dx = d.X - a.X;
            var dy = d.Y - a.Y;
            var dz = d.Z - a.Z;
            var forwardLengthSquared = (dx * dx) + (dy * dy) + (dz * dz);
            if (forwardLengthSquared < 1f)
            {
                return 0f;
            }

            var c = current.Value;
            var cx = c.X - a.X;
            var cy = c.Y - a.Y;
            var cz = c.Z - a.Z;
            var progress = ((cx * dx) + (cy * dy) + (cz * dz)) / forwardLengthSquared;
            if (progress < 0f)
            {
                return 0f;
            }

            return progress > 1f ? 1f : progress;
        }

        private static Vec3? AverageTeamPosition(Team team)
        {
            if (team == null)
            {
                return null;
            }

            var agents = team.ActiveAgents;
            if (agents == null || agents.Count == 0)
            {
                return null;
            }

            float x = 0f;
            float y = 0f;
            float z = 0f;
            var count = 0;
            for (var i = 0; i < agents.Count; i++)
            {
                var agent = agents[i];
                if (agent == null || !agent.IsActive())
                {
                    continue;
                }

                var position = agent.Position;
                x += position.X;
                y += position.Y;
                z += position.Z;
                count++;
            }

            if (count == 0)
            {
                return null;
            }

            return new Vec3(x / count, y / count, z / count, -1f);
        }

        public override void OnAgentRemoved(
            Agent affectedAgent,
            Agent affectorAgent,
            AgentState agentState,
            KillingBlow blow)
        {
            if (!DevToolsConfig.BattleOrderAutomationEnabled
                || _contactSwitchDone
                || _siegeAssault
                || agentState != AgentState.Killed)
            {
                return;
            }

            try
            {
                var mission = Mission.Current;
                var affectedTeam = affectedAgent == null ? null : affectedAgent.Team;
                if (mission == null
                    || affectedTeam == null
                    || mission.PlayerEnemyTeam == null
                    || !ReferenceEquals(affectedTeam, mission.PlayerEnemyTeam))
                {
                    return;
                }

                _playerKills++;
                GuildLog.Info(
                    "[TBG BATTLE ORDERS] enemy kill counted: " + _playerKills + "/" + KillFallbackThreshold,
                    showInGame: false);
            }
            catch (Exception ex)
            {
                GuildLog.Info("[TBG BATTLE ORDERS] kill count failed: " + ex.Message, showInGame: false);
            }
        }

        private void SwitchToCircleOnContact(Team team, Team enemyTeam, string reason)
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

            var detail = reason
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
