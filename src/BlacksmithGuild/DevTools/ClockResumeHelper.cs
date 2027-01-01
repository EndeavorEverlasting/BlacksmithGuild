using System;
using TaleWorlds.CampaignSystem;

namespace BlacksmithGuild.DevTools
{
    // Shared clock-resume policy for every movement driver. A travel command only becomes visible
    // mechanics when the campaign clock is running, so all drivers route through this single helper
    // instead of duplicating (and drifting on) TimeControlMode logic.
    public static class CampaignClockResumeHelper
    {
        // Resumes a stopped campaign clock when it is safe to do so, logging before/after.
        // Returns true when the clock is running after the call.
        public static bool EnsureClockRunning(string caller)
        {
            var who = string.IsNullOrWhiteSpace(caller) ? "unknown" : caller;
            try
            {
                if (Campaign.Current == null
                    || GameSessionState.IsMapMenuOpen
                    || GameSessionState.IsMissionActiveForTrace())
                {
                    DebugLogger.Test(
                        $"[TBG CLOCK] resume skipped caller={who} reason=unsafe_surface running={IsClockRunning().ToString().ToLowerInvariant()}",
                        showInGame: false);
                    return IsClockRunning();
                }

                if (OperatorModeService.IsOperatorInputActive())
                {
                    DebugLogger.Test(
                        $"[TBG CLOCK] resume skipped caller={who} reason=operator_input_active running={IsClockRunning().ToString().ToLowerInvariant()}",
                        showInGame: false);
                    return IsClockRunning();
                }

                if (Campaign.Current.TimeControlMode == CampaignTimeControlMode.Stop
                    || Campaign.Current.TimeControlMode == CampaignTimeControlMode.FastForwardStop)
                {
                    DebugLogger.Test(
                        $"[TBG CLOCK] resume caller={who} before={Campaign.Current.TimeControlMode} after=StoppablePlay",
                        showInGame: false);
                    Campaign.Current.TimeControlMode = CampaignTimeControlMode.StoppablePlay;
                    return true;
                }

                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG CLOCK] resume failed caller={who}: {ex.Message}", showInGame: false);
                return false;
            }
        }

        // Operator-first hardening: when automation owns the clock and the operator clicks
        // around (for example to pin a hideout), holding the party is not enough: fast-forward
        // must stop too so campaign time cannot keep advancing at triple speed while the party
        // stands still. Natural operator Play is left alone unless includePlay is requested.
        public static bool PauseAutomationClockForOperator(string caller, bool includePlay)
        {
            var who = string.IsNullOrWhiteSpace(caller) ? "unknown" : caller;
            try
            {
                if (Campaign.Current == null)
                {
                    return false;
                }

                var mode = Campaign.Current.TimeControlMode;
                var isFastForward = mode == CampaignTimeControlMode.UnstoppableFastForward
                    || mode == CampaignTimeControlMode.StoppableFastForward
                    || mode == CampaignTimeControlMode.UnstoppableFastForwardForPartyWaitTime;
                var isPlay = includePlay
                    && (mode == CampaignTimeControlMode.StoppablePlay || mode == CampaignTimeControlMode.UnstoppablePlay);
                if (!isFastForward && !isPlay)
                {
                    return false;
                }

                Campaign.Current.TimeControlMode = CampaignTimeControlMode.Stop;
                DebugLogger.Test(
                    $"[TBG CLOCK] operator pause caller={who} before={mode} after=Stop",
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG CLOCK] operator pause failed caller={who}: {ex.Message}", showInGame: false);
                return false;
            }
        }

        public static bool IsClockRunning()
        {
            try
            {
                return Campaign.Current != null
                    && Campaign.Current.TimeControlMode != CampaignTimeControlMode.Stop
                    && Campaign.Current.TimeControlMode != CampaignTimeControlMode.FastForwardStop;
            }
            catch
            {
                return false;
            }
        }
    }
}
