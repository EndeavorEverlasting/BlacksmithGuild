using System;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// In-game hotkey Ctrl+Alt+E (StartBattleHotkey): runs the enabled vanilla siege assault
    /// or encounter attack menu option, so the operator can start a battle from the keyboard.
    /// TryStartEncounterAttack is the same deterministic option runner used by the
    /// war-response life cycle to attack raiders at a village.
    /// </summary>
    public static class BattleStartService
    {
        public const string StartBattleHotkeyCommand = "StartBattleHotkey";

        public static DevCommandResult StartBattleNow()
        {
            if (TryStartEncounterAttack(out var detail, out var blocked))
            {
                DebugLogger.Test($"[TBG BATTLE] {detail}", showInGame: false);
                ForgeStatus.SetTest(StartBattleHotkeyCommand, "PASS", detail);
                InGameNotice.Success(ModDisplay.CompactLine("Ctrl+Alt+E", "Battle started."));
                return DevCommandResult.Success;
            }

            return Fail(blocked ? detail : "no enabled assault option in the current menu; open the siege menu first");
        }

        /// <summary>
        /// Runs the enabled native battle-start option in the open menu (siege assault,
        /// encounter assault, or encounter attack) and returns true when the option ran.
        /// blocked is false when there is simply nothing to start, true when the option failed.
        /// </summary>
        public static bool TryStartEncounterAttack(out string detail, out bool blocked)
        {
            detail = null;
            blocked = false;
            try
            {
                if (Campaign.Current == null)
                {
                    detail = "campaign is not ready";
                    blocked = true;
                    return false;
                }

                var context = Campaign.Current.CurrentMenuContext;
                var manager = Campaign.Current.GameMenuManager;
                if (context == null || manager == null)
                {
                    detail = "no battle menu is open; open the siege or encounter menu first";
                    return false;
                }

                var menuId = context.StringId ?? string.Empty;
                var count = manager.GetVirtualMenuOptionAmount(context);
                for (var i = 0; i < count; i++)
                {
                    if (!manager.GetVirtualMenuOptionConditionsHold(context, i)
                        || !manager.GetVirtualMenuOptionIsEnabled(context, i))
                    {
                        continue;
                    }

                    var optionId = manager.GetMenuOptionIdString(context, i);
                    if (string.IsNullOrEmpty(optionId) || !IsStartBattleOption(menuId, optionId))
                    {
                        continue;
                    }

                    manager.RunConsequencesOfMenuOption(context, i);
                    detail = $"started battle via menu '{menuId}' option '{optionId}'";
                    return true;
                }

                detail = "no enabled battle option in menu '" + menuId + "'";
                return false;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                blocked = true;
                return false;
            }
        }

        private static bool IsStartBattleOption(string menuId, string optionId)
        {
            if (optionId.IndexOf("lead_assault", StringComparison.OrdinalIgnoreCase) >= 0
                || optionId.IndexOf("encounter_assault", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                return true;
            }

            return menuId.IndexOf("encounter", StringComparison.OrdinalIgnoreCase) >= 0
                && optionId.IndexOf("attack", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private static DevCommandResult Fail(string reason)
        {
            DebugLogger.Test($"[TBG BATTLE] start battle failed: {reason}", showInGame: false);
            ForgeStatus.SetTest(StartBattleHotkeyCommand, "FAIL", reason);
            InGameNotice.Fail(ModDisplay.CompactLine("Ctrl+Alt+E", reason));
            return DevCommandResult.Blocked;
        }
    }
}
