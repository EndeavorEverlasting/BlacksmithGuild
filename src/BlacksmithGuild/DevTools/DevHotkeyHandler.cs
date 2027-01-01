using System;
using BlacksmithGuild.Forge;
using BlacksmithGuild.GuildLoop;
using BlacksmithGuild.Market;
using BlacksmithGuild.PlayerKingdom;
using BlacksmithGuild.Smithing;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.Trainer;
using TaleWorlds.InputSystem;

namespace BlacksmithGuild.DevTools
{
    public static class DevHotkeyHandler
    {
        private static bool _f7WasDown;
        private static bool _f8WasDown;
        private static bool _f9WasDown;
        private static bool _f10WasDown;
        private static bool _f11WasDown;
        private static bool _f12WasDown;
        private static bool _fallback7WasDown;
        private static bool _fallback8WasDown;
        private static bool _fallback9WasDown;
        private static bool _fallback0WasDown;
        private static bool _fallback1WasDown;
        private static bool _legacyDWasDown;
        private static bool _legacyFWasDown;
        private static bool _legacyLWasDown;
        private static bool _legacySWasDown;
        private static bool _legacyXWasDown;
        private static bool _legacyCWasDown;
        private static bool _legacyMWasDown;
        private static bool _legacyRWasDown;
        private static bool _legacyGWasDown;
        private static bool _legacyBWasDown;
        private static bool _legacyTWasDown;
        private static bool _legacyPWasDown;
        private static bool _legacyHWasDown;
        private static bool _legacyNWasDown;
        private static bool _legacyJWasDown;
        private static bool _legacyKWasDown;
        private static bool _legacyUWasDown;
        private static bool _rescueYWasDown;
        private static bool _rescueNWasDown;
        private static bool _autoTravelYWasDown;
        private static bool _autoTravelNWasDown;
        private static bool _ctrlAltAWasDown;
        private static bool _ctrlAltEWasDown;
        private static bool _leftMouseWasDown;

        public static void Poll()
        {
            if (!DevToolsConfig.DevToolsEnabled)
            {
                return;
            }

            if (MapTransitionGuard.ShouldDeferHeavyCampaignTouch())
            {
                RuntimeTrace.LogDeferOnce(
                    "hotkey_poll",
                    "DevHotkeyHandler",
                    "Poll",
                    MapTransitionGuard.GetDeferReason());
                return;
            }

            RuntimeTrace.Run("DevHotkeyHandler", "NextOperation", () =>
            {
                GameSessionState.Refresh();

                if (GameSessionState.CanPollHelpHotkeys)
                {
                    HotkeyTraceService.OnPollingActive();
                }
                else
                {
                    HotkeyTraceService.OnPollBlocked(GameSessionState.GetCampaignMapBlockDetail());
                }

                PollHotkeys();
            });
        }

        private static void PollHotkeys()
        {
            if (AutoTravelConsentService.HasPendingInquiry)
            {
                if (TryAutoTravelAnswerHotkey(InputKey.Y, approve: true, "Y", ref _autoTravelYWasDown))
                {
                    return;
                }

                if (TryAutoTravelAnswerHotkey(InputKey.N, approve: false, "N", ref _autoTravelNWasDown))
                {
                    return;
                }
            }
            else
            {
                _autoTravelYWasDown = Input.IsKeyDown(InputKey.Y);
                _autoTravelNWasDown = Input.IsKeyDown(InputKey.N);
            }

            if (PartyRescueService.HasPendingInquiry)
            {
                if (TryPartyRescueAnswerHotkey(InputKey.Y, approve: true, "Y", ref _rescueYWasDown))
                {
                    return;
                }

                if (TryPartyRescueAnswerHotkey(InputKey.N, approve: false, "N", ref _rescueNWasDown))
                {
                    return;
                }
            }
            else
            {
                _rescueYWasDown = Input.IsKeyDown(InputKey.Y);
                _rescueNWasDown = Input.IsKeyDown(InputKey.N);
            }

            bool leftMouseDown = Input.IsKeyDown(InputKey.LeftMouseButton);
            bool leftClickFired = leftMouseDown && !_leftMouseWasDown;
            _leftMouseWasDown = leftMouseDown;
            if (leftClickFired && TryTeleportClickHotkey())
            {
                return;
            }

            if (TryHelpHotkey(InputKey.F7, "F7", DevCommandRegistry.ShowForgeStatusCommand, ref _f7WasDown))
            {
                return;
            }

            if (TryHelpHotkey(InputKey.F8, "F8", DevCommandRegistry.ListScenariosCommand, ref _f8WasDown))
            {
                return;
            }

            if (TryRiskyHotkey(InputKey.F9, "F9", DevCommandRegistry.AdvanceOneDayCommand, ref _f9WasDown))
            {
                return;
            }

            if (TryRiskyHotkey(InputKey.F10, "F10", DevCommandRegistry.ToggleFastForwardCommand, ref _f10WasDown))
            {
                return;
            }

            if (TryRiskyHotkey(
                    InputKey.F11,
                    "F11",
                    EconomyTestScenarios.RichPlayerEconomyTestName,
                    ref _f11WasDown))
            {
                return;
            }

            if (DevToolsConfig.LegacyF12MarketHotkey &&
                TryHelpHotkey(
                    InputKey.F12,
                    "F12",
                    MarketIntelligenceService.MarketSnapshotNowCommand,
                    ref _f12WasDown))
            {
                return;
            }

            if (IsCtrlAltDown())
            {
                if (TryHelpHotkey(
                        InputKey.M,
                        "Ctrl+Alt+M",
                        MarketIntelligenceService.MarketSnapshotNowCommand,
                        ref _legacyMWasDown))
                {
                    return;
                }

                if (TryHelpHotkey(
                        InputKey.G,
                        "Ctrl+Alt+G",
                        GuildLoopService.RunGuildLoopNowCommand,
                        ref _legacyGWasDown))
                {
                    return;
                }

                if (TryEngineToggleHotkey(InputKey.T, "Ctrl+Alt+T", ref _legacyTWasDown))
                {
                    return;
                }

                if (TryRiskyHotkey(
                        InputKey.P,
                        "Ctrl+Alt+P",
                        CharacterProgressionTestScenarios.GrantProgressionPointsCommand,
                        ref _legacyPWasDown))
                {
                    return;
                }

                if (TryRiskyHotkey(
                        InputKey.H,
                        "Ctrl+Alt+H",
                        TrainerModelService.ApplyCommand,
                        ref _legacyHWasDown))
                {
                    return;
                }

                if (TryHelpHotkey(
                        InputKey.N,
                        "Ctrl+Alt+N",
                        PlayerKingdomService.OperateAsKingdomCommand,
                        ref _legacyNWasDown))
                {
                    return;
                }

                if (TryHelpHotkey(
                        InputKey.E,
                        "Ctrl+Alt+E",
                        BattleStartService.StartBattleHotkeyCommand,
                        ref _ctrlAltEWasDown))
                {
                    return;
                }

                if (TryHelpHotkey(
                        InputKey.A,
                        "Ctrl+Alt+A",
                        SettlementDefenseService.AutoGarrisonHotkeyCommand,
                        ref _ctrlAltAWasDown))
                {
                    return;
                }

                if (TryHelpHotkey(InputKey.D7, "Ctrl+Alt+7", DevCommandRegistry.ShowForgeStatusCommand, ref _fallback7WasDown))
                {
                    return;
                }

                if (TryHelpHotkey(InputKey.D8, "Ctrl+Alt+8", DevCommandRegistry.ListScenariosCommand, ref _fallback8WasDown))
                {
                    return;
                }

                if (TryRiskyHotkey(InputKey.D9, "Ctrl+Alt+9", DevCommandRegistry.AdvanceOneDayCommand, ref _fallback9WasDown))
                {
                    return;
                }

                if (TryRiskyHotkey(InputKey.D0, "Ctrl+Alt+0", DevCommandRegistry.ToggleFastForwardCommand, ref _fallback0WasDown))
                {
                    return;
                }

                if (TryRiskyHotkey(
                        InputKey.D1,
                        "Ctrl+Alt+1",
                        EconomyTestScenarios.RichPlayerEconomyTestName,
                        ref _fallback1WasDown))
                {
                    return;
                }

                if (TryMovementAbortHotkey(InputKey.B, "Ctrl+Alt+B", ref _legacyBWasDown))
                {
                    return;
                }

                if (TryHelpHotkey(
                        InputKey.J,
                        "Ctrl+Alt+J",
                        BlacksmithingStaminaLoopService.LoopCommand,
                        ref _legacyJWasDown))
                {
                    return;
                }

                if (TryHelpHotkey(
                        InputKey.K,
                        "Ctrl+Alt+K",
                        BlacksmithingStaminaLoopService.AbortLoopCommand,
                        ref _legacyKWasDown))
                {
                    return;
                }

                if (TryClearNotificationsHotkey(InputKey.U, ref _legacyUWasDown))
                {
                    return;
                }

                if (TryFireEdge(InputKey.D, ref _legacyDWasDown))
                {
                    RunCommand("Ctrl+Alt+D", DevCommandRegistry.AdvanceOneDayCommand, "Ctrl+Alt+D");
                }
                else if (TryFireEdge(InputKey.F, ref _legacyFWasDown))
                {
                    RunCommand("Ctrl+Alt+F", DevCommandRegistry.ToggleFastForwardCommand, "Ctrl+Alt+F");
                }
                else if (TryFireEdge(InputKey.L, ref _legacyLWasDown))
                {
                    RunCommand("Ctrl+Alt+L", DevCommandRegistry.ListScenariosCommand, "Ctrl+Alt+L");
                }
                else if (TryFireEdge(InputKey.S, ref _legacySWasDown))
                {
                    RunCommand(
                        "Ctrl+Alt+S",
                        CharacterProgressionTestScenarios.RichSmithingProgressionTestName,
                        "Ctrl+Alt+S"
                    );
                }
                else if (TryFireEdge(InputKey.X, ref _legacyXWasDown))
                {
                    RunCommand(
                        "Ctrl+Alt+X",
                        CharacterProgressionTestScenarios.AddSmithingXpCommand,
                        "Ctrl+Alt+X"
                    );
                }
                else if (TryFireEdge(InputKey.C, ref _legacyCWasDown))
                {
                    RunCommand(
                        "Ctrl+Alt+C",
                        CharacterProgressionTestScenarios.AddSmithingFocusCommand,
                        "Ctrl+Alt+C"
                    );
                }
                else if (TryFireEdge(InputKey.R, ref _legacyRWasDown))
                {
                    RunCommand(
                        "Ctrl+Alt+R",
                        ForgeRecommendationService.RankForgeCandidatesCommand,
                        "Ctrl+Alt+R"
                    );
                }

                return;
            }

            _legacyDWasDown = Input.IsKeyDown(InputKey.D);
            _legacyFWasDown = Input.IsKeyDown(InputKey.F);
            _legacyLWasDown = Input.IsKeyDown(InputKey.L);
            _legacySWasDown = Input.IsKeyDown(InputKey.S);
            _legacyXWasDown = Input.IsKeyDown(InputKey.X);
            _legacyCWasDown = Input.IsKeyDown(InputKey.C);
            _legacyMWasDown = Input.IsKeyDown(InputKey.M);
            _legacyRWasDown = Input.IsKeyDown(InputKey.R);
            _legacyGWasDown = Input.IsKeyDown(InputKey.G);
            _legacyBWasDown = Input.IsKeyDown(InputKey.B);
            _legacyTWasDown = Input.IsKeyDown(InputKey.T);
            _legacyPWasDown = Input.IsKeyDown(InputKey.P);
            _legacyHWasDown = Input.IsKeyDown(InputKey.H);
            _legacyNWasDown = Input.IsKeyDown(InputKey.N);
            _legacyJWasDown = Input.IsKeyDown(InputKey.J);
            _legacyKWasDown = Input.IsKeyDown(InputKey.K);
            _legacyUWasDown = Input.IsKeyDown(InputKey.U);
            _ctrlAltAWasDown = Input.IsKeyDown(InputKey.A);
            _ctrlAltEWasDown = Input.IsKeyDown(InputKey.E);
        }

        private static bool TryTeleportClickHotkey()
        {
            bool alt = Input.IsKeyDown(InputKey.LeftAlt) || Input.IsKeyDown(InputKey.RightAlt);
            bool ctrl =
                Input.IsKeyDown(InputKey.LeftControl) || Input.IsKeyDown(InputKey.RightControl);
            if (!alt && !ctrl)
            {
                return false;
            }

            if (!string.Equals(GameSessionState.GetActiveStateName(), "MapState", StringComparison.Ordinal))
            {
                return false;
            }

            string label = alt ? "Alt+LeftClick" : "Ctrl+LeftClick";
            HotkeyTraceService.OnKeyDetected(label);
            TeleportClickGuard.Arm();
            TeleportService.TryTeleportToCursor(out _);
            return true;
        }

        private static bool TryHelpHotkey(InputKey key, string label, string commandName, ref bool wasDown)
        {
            if (!GameSessionState.CanPollHelpHotkeys)
            {
                return false;
            }

            if (!TryFireEdge(key, ref wasDown))
            {
                return false;
            }

            RunCommand(label, commandName, label);
            return true;
        }

        private static bool TryAutoTravelAnswerHotkey(InputKey key, bool approve, string label, ref bool wasDown)
        {
            if (!AutoTravelConsentService.HasPendingInquiry)
            {
                wasDown = Input.IsKeyDown(key);
                return false;
            }

            if (!OperatorModeService.GetSnapshot().GameForeground)
            {
                wasDown = Input.IsKeyDown(key);
                return false;
            }

            bool isDown = Input.IsKeyDown(key);
            bool fired = isDown && !wasDown;
            wasDown = isDown;
            if (!fired)
            {
                return false;
            }

            HotkeyTraceService.OnKeyDetected(label);
            var ok = AutoTravelConsentService.AnswerPendingInquiry(approve, "hotkey:" + label);
            if (ok)
            {
                InGameNotice.Info(ModDisplay.CompactLine(
                    "Auto-travel choice",
                    approve ? "Auto-travel approved." : "Natural travel; no move."));
            }

            return ok;
        }

        private static bool TryPartyRescueAnswerHotkey(InputKey key, bool approve, string label, ref bool wasDown)
        {
            if (!PartyRescueService.HasPendingInquiry)
            {
                wasDown = Input.IsKeyDown(key);
                return false;
            }

            if (!OperatorModeService.GetSnapshot().GameForeground)
            {
                wasDown = Input.IsKeyDown(key);
                return false;
            }

            bool isDown = Input.IsKeyDown(key);
            bool fired = isDown && !wasDown;
            wasDown = isDown;
            if (!fired)
            {
                return false;
            }

            HotkeyTraceService.OnKeyDetected(label);
            var ok = PartyRescueService.AnswerPendingInquiry(approve, "hotkey:" + label);
            if (ok)
            {
                InGameNotice.Info(ModDisplay.CompactLine("Rescue choice", approve ? "Sending rescue." : "Declining rescue."));
            }

            return ok;
        }

        private static bool TryClearNotificationsHotkey(InputKey key, ref bool wasDown)
        {
            if (!GameSessionState.CanPollHelpHotkeys)
            {
                wasDown = Input.IsKeyDown(key);
                return false;
            }

            bool isDown = Input.IsKeyDown(key);
            bool fired = isDown && !wasDown;
            wasDown = isDown;
            if (!fired)
            {
                return false;
            }

            HotkeyTraceService.OnKeyDetected("Ctrl+Alt+U");
            var result = TbgMapNotificationService.ClearMapNotifications(tbgOnly: false);
            InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+U", result));
            DebugLogger.Test("[TBG NOTIF] hotkey clear: " + result, showInGame: false);
            return true;
        }

        private static bool TryMovementAbortHotkey(InputKey key, string label, ref bool wasDown)
        {
            if (!GameSessionState.CanPollRiskyHotkeys)
            {
                return false;
            }

            if (!TryFireEdge(key, ref wasDown))
            {
                return false;
            }

            RunCommand(label, AutonomousGuildLoopService.AbortAutonomousGuildLoopNowCommand, label);
            return true;
        }

        private static bool TryEngineToggleHotkey(InputKey key, string label, ref bool wasDown)
        {
            if (!GameSessionState.CanPollHelpHotkeys)
            {
                return false;
            }

            if (!TryFireEdge(key, ref wasDown))
            {
                return false;
            }

            HotkeyTraceService.OnKeyDetected(label);
            var ok = EngineToggleAuthority.RunCommand(EngineToggleAuthority.CycleEngineToggleModeCommand, label);
            HotkeyTraceService.OnCommandResult(
                label,
                EngineToggleAuthority.CycleEngineToggleModeCommand,
                ok ? DevCommandResult.Success : DevCommandResult.Failed);
            return true;
        }

        private static bool TryRiskyHotkey(InputKey key, string label, string commandName, ref bool wasDown)
        {
            if (!GameSessionState.CanPollHelpHotkeys)
            {
                return false;
            }

            if (!TryFireEdge(key, ref wasDown))
            {
                return false;
            }

            RunCommand(label, commandName, label);
            return true;
        }

        private static void RunCommand(string source, string commandName, string hotkeyLabel)
        {
            HotkeyTraceService.OnKeyDetected(hotkeyLabel);
            DevCommandBus.TryRun(commandName, source, hotkeyLabel: hotkeyLabel);
        }

        private static bool TryFireEdge(InputKey key, ref bool wasDown)
        {
            bool isDown = Input.IsKeyDown(key);
            bool fired = isDown && !wasDown;
            wasDown = isDown;
            return fired;
        }

        private static bool IsCtrlAltDown()
        {
            bool ctrl =
                Input.IsKeyDown(InputKey.LeftControl) || Input.IsKeyDown(InputKey.RightControl);
            bool alt = Input.IsKeyDown(InputKey.LeftAlt) || Input.IsKeyDown(InputKey.RightAlt);
            return ctrl && alt;
        }
    }
}
