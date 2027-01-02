using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Reflection;
using BlacksmithGuild.DevTools.Assistive;
using BlacksmithGuild.DevTools.Automation;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.Forge;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    public static class AutoTravelService
    {
        public const string ShowAutoTravelChoicesCommand = "ShowAutoTravelChoices";
        public const string AutoTravelToRecommendedCommand = "AutoTravelToRecommended";
        public const string AutoTravelChoice1Command = "AutoTravelChoice1";
        public const string AutoTravelChoice2Command = "AutoTravelChoice2";
        public const string AutoTravelChoice3Command = "AutoTravelChoice3";
        public const string AutoTravelChoice4Command = "AutoTravelChoice4";
        public const string AutoTravelChoice5Command = "AutoTravelChoice5";
        public const string AutoTravelPrefix = "AutoTravel:";

        private const int ChoiceCount = 5;
        private const float HostilePreFilterDistance = 10f;
        private const int HostileCheckIntervalTicks = 5;
        private const float AssistMovementThreshold = 0.30f;
        private static readonly List<AutoTravelChoice> _choices = new List<AutoTravelChoice>();
        private static string _lastFailReason;
        private static Settlement _activeDestination;
        private static MobileParty _activeParty;
        private static CampaignVec2 _lastPartyRouteTarget;
        private static int _partyRouteTickCounter;
        private static int _hostileCheckTickCounter;
        private static bool _activeRouteAutonomous;
        private static bool _activeRouteOperatorApproved;

        private static AssistiveTravelExecutionResult _assistResult;
        private static Vec2 _assistStartPos;
        private static DateTime _assistStartUtc;
        private static double _assistMaxDistance;
        private static bool _assistMovementObserved;
        private static string _assistLastMovementSampleSignature;
        private static string _assistLastMovementClassification;

        public static string LastFailReason => _lastFailReason;

        public static bool HasActiveRoute => _activeDestination != null || _activeParty != null;

        // True while an assistive travel is actively driving the party with the campaign clock
        // running. Heavy diagnostic scans (e.g. faction-power posture) skip while this is set to
        // avoid touching transient parties mid-simulation.
        public static bool IsAssistTravelActive => _assistResult != null && (_activeDestination != null || _activeParty != null);

        public static Settlement ActiveRouteDestination => _activeDestination;
        public static MobileParty ActiveRouteParty => _activeParty;

        public static void OnCampaignTick()
        {
            if (OperatorModeService.IsOperatorInputActive() || IsRoutePausedForOperator())
            {
                if ((_activeDestination != null || _activeParty != null) && MobileParty.MainParty != null)
                {
                    TryInvokeHold(MobileParty.MainParty);
                    CampaignClockResumeHelper.PauseAutomationClockForOperator("AutoTravelService.OnCampaignTick", includePlay: true);
                }

                return;
            }

            if (!GameSessionState.IsCampaignMapReady || MobileParty.MainParty == null)
            {
                return;
            }

            if (_activeDestination == null && _activeParty == null)
            {
                return;
            }

            if (_activeParty != null)
            {
                OnPartyRouteCampaignTick();
                return;
            }

            if (MobileParty.MainParty.GetPosition2D.Distance(_activeDestination.GetPosition2D) <= 1.5f)
            {
                var arrived = _activeDestination.Name?.ToString() ?? _activeDestination.StringId;
                _activeDestination = null;
                _activeRouteOperatorApproved = false;
                FinalizeAssistArrival();
                InGameNotice.Success($"TBG TRAVEL: arrived near {arrived}.");
                DebugLogger.Test($"[TBG TRAVEL] arrived near {arrived}.", showInGame: false);
                return;
            }

            if (!ShouldCheckHostilesThisTick())
            {
                return;
            }

            if (TryDetectBlockingHostiles(MobileParty.MainParty, out var hostileDetail))
            {
                if (TryInvokeHold(MobileParty.MainParty))
                {
                    _activeDestination = null;
                    _assistResult = null;
                    _lastFailReason = hostileDetail;
                    AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TravelBlocked, reason: hostileDetail);
                    InGameNotice.Blocked($"TBG TRAVEL paused: {hostileDetail}");
                    DebugLogger.Test($"[TBG TRAVEL] paused route monitor: {hostileDetail}", showInGame: false);
                }
                else
                {
                    DebugLogger.Test(
                        $"[TBG TRAVEL] hold failed; route monitor stays active: {hostileDetail}",
                        showInGame: false
                    );
                }
            }
        }

        public static DevCommandResult ShowChoices()
        {
            if (!RefreshChoices())
            {
                return DevCommandResult.Failed;
            }

            InGameNotice.Info("TBG TRAVEL choices: type AutoTravelChoice1-5 or AutoTravel:<town>.");
            foreach (var choice in _choices)
            {
                InGameNotice.Info($"{choice.Number}) {choice.Name} — {choice.Reason}");
                DebugLogger.Test($"[TBG TRAVEL] {choice.Number}) {choice.Name} id={choice.StringId} reason={choice.Reason}", showInGame: false);
            }

            return DevCommandResult.Success;
        }

        public static DevCommandResult TravelToRecommended()
        {
            return TravelByChoiceNumber(1);
        }

        public static DevCommandResult TravelByChoiceNumber(int number)
        {
            if (_choices.Count == 0 && !RefreshChoices())
            {
                return DevCommandResult.Failed;
            }

            var choice = _choices.FirstOrDefault(c => c.Number == number);
            if (choice == null)
            {
                _lastFailReason = $"choice {number} is not available; run {ShowAutoTravelChoicesCommand}";
                return DevCommandResult.Failed;
            }

            return StartTravel(choice.Settlement, $"choice {number}");
        }

        private static void OnPartyRouteCampaignTick()
        {
            var main = MobileParty.MainParty;
            var target = _activeParty;
            if (main == null || target == null)
            {
                _activeParty = null;
                _assistResult = null;
                return;
            }

            var targetName = target.Name?.ToString() ?? target.StringId ?? "party";
            if (!target.IsActive || (target.LeaderHero != null && !target.LeaderHero.IsAlive))
            {
                _activeParty = null;
                _assistResult = null;
                _lastFailReason = "rescue target party is no longer active";
                DebugLogger.Test("[TBG TRAVEL] party route ended: " + _lastFailReason, showInGame: false);
                return;
            }

            if (main.MapEvent != null && target.MapEvent != null && ReferenceEquals(main.MapEvent, target.MapEvent))
            {
                _activeParty = null;
                FinalizeAssistArrival();
                InGameNotice.Success($"TBG TRAVEL: joined the fight near {targetName}.");
                DebugLogger.Test($"[TBG TRAVEL] joined the fight near {targetName}.", showInGame: false);
                return;
            }

            if (main.GetPosition2D.Distance(target.GetPosition2D) <= 2.5f)
            {
                _activeParty = null;
                FinalizeAssistArrival();
                InGameNotice.Success($"TBG TRAVEL: arrived near {targetName}.");
                DebugLogger.Test($"[TBG TRAVEL] arrived near {targetName}.", showInGame: false);
                return;
            }

            _partyRouteTickCounter++;
            var moved = !_lastPartyRouteTarget.IsValid()
                || _lastPartyRouteTarget.ToVec2().Distance(target.GetPosition2D) > 1.5f;
            if (moved || _partyRouteTickCounter % 8 == 0)
            {
                if (TryInvokeMoveToParty(main, target))
                {
                    _lastPartyRouteTarget = target.Position;
                    try
                    {
                        CampaignClockResumeHelper.EnsureClockRunning("AutoTravelService.party");
                    }
                    catch
                    {
                    }
                }
            }
        }

        public static bool TryStartTravelToParty(MobileParty destinationParty, string selector, out string detail)
        {
            detail = null;
            if (!GameSessionState.IsCampaignMapReady || MobileParty.MainParty == null)
            {
                detail = GameSessionState.GetCampaignMapBlockDetail();
                return false;
            }

            if (destinationParty == null || ReferenceEquals(destinationParty, MobileParty.MainParty) || !destinationParty.IsActive)
            {
                detail = "destination party is not available";
                return false;
            }

            TeleportService.ClearPostTeleportHold();
            if (!TryInvokeMoveToParty(MobileParty.MainParty, destinationParty))
            {
                detail = "travel_api_unavailable";
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TravelBlocked, reason: detail);
                return false;
            }

            _activeDestination = null;
            _activeParty = destinationParty;
            _activeRouteAutonomous = IsAutonomousSelector(selector);
            _activeRouteOperatorApproved = false;
            _lastPartyRouteTarget = destinationParty.Position;
            _partyRouteTickCounter = 0;
            _hostileCheckTickCounter = 0;
            var name = destinationParty.Name?.ToString() ?? destinationParty.StringId ?? "party";
            detail = $"SetMoveGoToPoint ok via {selector} to party {name}";
            AutomationRuntimeEventEmitter.Emit(
                AutomationRuntimeEventEmitter.TravelStarted,
                reason: selector,
                payloadJson: "{\"destination\":\"" + EscapeJson(name) + "\"}");
            DebugLogger.Test($"[TBG TRAVEL] party route started to {name} via {selector}.", showInGame: false);
            GranularActivityService.RouteStep("party_route", "party route started to " + name + " via " + selector, name, "party", selector);
            return true;
        }

        public static bool CancelPartyRoute(MobileParty party)
        {
            if (_activeParty == null || party == null || !ReferenceEquals(_activeParty, party))
            {
                return false;
            }

            _activeParty = null;
            _activeRouteOperatorApproved = false;
            _assistResult = null;
            _lastPartyRouteTarget = default(CampaignVec2);
            _partyRouteTickCounter = 0;
            return true;
        }

        public static bool TryStartTravelToSettlement(
            Settlement destination,
            string selector,
            out string detail,
            AssistiveTravelExecutionResult assistResult = null,
            bool operatorApproved = false)
        {
            detail = null;
            if (!GameSessionState.IsCampaignMapReady || MobileParty.MainParty == null)
            {
                detail = GameSessionState.GetCampaignMapBlockDetail();
                return false;
            }

            if (destination == null)
            {
                detail = "destination was not resolved";
                return false;
            }

            // Central auto-travel consent for every route through this service unless the caller
            // already obtained an affirmative center-screen answer (operatorApproved: true).
            // Natural map travel is the default; auto-travel starts only when the auto-travel
            // setting is explicitly on (default off) and the operator approves this trip.
            var autonomousRequest = IsAutonomousSelector(selector);
            if (!operatorApproved)
            {
                var criticalEmergency = IsCriticalEmergencySelector(selector);
                var consent = AutoTravelConsentService.RequestAutoTravel(
                    destination,
                    selector,
                    criticalEmergency,
                    out var consentDetail);
                if (consent != AutoTravelConsentDecision.Approved)
                {
                    detail = consentDetail ?? "waiting for operator auto-travel choice";
                    return false;
                }

                operatorApproved = true;
            }

            if (HostileSettlementGuard.IsHostileToPlayer(destination))
            {
                detail = $"travel blocked: {destination.Name} is a hostile town (faction at war with you); choose a friendly settlement";
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TravelBlocked, reason: detail);
                return false;
            }

            if (TryDetectBlockingHostiles(MobileParty.MainParty, out var hostileDetail))
            {
                detail = hostileDetail;
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TravelBlocked, reason: hostileDetail);
                return false;
            }

            if (!TryInvokeMoveToSettlement(MobileParty.MainParty, destination))
            {
                detail = "travel_api_unavailable";
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TravelBlocked, reason: detail);
                return false;
            }

            _activeDestination = destination;
            _activeParty = null;
            _activeRouteAutonomous = autonomousRequest;
            _activeRouteOperatorApproved = autonomousRequest && operatorApproved;
            _hostileCheckTickCounter = 0;
            if (assistResult != null)
            {
                BeginAssistTravel(assistResult);
            }

            var name = destination.Name?.ToString() ?? destination.StringId;
            detail = $"SetMoveGoToSettlement ok via {selector} to {name}";
            AutomationRuntimeEventEmitter.Emit(
                AutomationRuntimeEventEmitter.TravelStarted,
                reason: selector,
                payloadJson: "{\"destination\":\"" + EscapeJson(name) + "\"}");
            DebugLogger.Test($"[TBG TRAVEL] assist execute started to {name} via {selector}; cautious route monitor active.", showInGame: false);
            GranularActivityService.RouteStep("settlement_route", "route started to " + name + " via " + selector, name, "settlement", selector);
            return true;
        }

        // Begins authoritative real-movement observation for an assistive travel command and
        // resumes the campaign clock so the party actually moves on the map (not just route intent).
        private static void BeginAssistTravel(AssistiveTravelExecutionResult result)
        {
            _assistResult = result;
            _assistStartUtc = DateTime.UtcNow;
            _assistStartPos = MobileParty.MainParty != null ? MobileParty.MainParty.GetPosition2D : default(Vec2);
            _assistMaxDistance = 0;
            _assistMovementObserved = false;
            _assistLastMovementSampleSignature = null;
            _assistLastMovementClassification = null;

            if (result != null)
            {
                result.MovementObservationStartedAtUtc = _assistStartUtc;
                result.MovementObservationEndedAtUtc = _assistStartUtc;
                result.MovementObservationAttempts = 0;
                result.MovementIntentSet = true;
                result.ActualExecutionObserved = false;
                result.MovementObservationPassed = false;
                result.Arrived = false;
                result.PartyMovedDistance = 0;
                result.MovementProof = MovementProofLedgerService.Begin(result, _activeDestination, "AutoTravelService.BeginAssistTravel");
            }

            ReassertRunningClock();
            if (result != null)
            {
                result.TravelClockRunning = IsClockRunning();
                MovementProofLedgerService.CaptureSample(result.MovementProof, "begin_observation", "assist_travel_started");
                RefreshMovementProof(result, fairWindowElapsed: false, forceWrite: true);
            }
        }

        // Frame-rate observation of REAL party position delta. Only flips ActualExecutionObserved
        // once the party has actually moved on the map, never on route intent alone.
        public static void OnRealtimeTick()
        {
            var result = _assistResult;
            if (result == null || MobileParty.MainParty == null || !GameSessionState.IsCampaignMapReady)
            {
                return;
            }

            var pos = MobileParty.MainParty.GetPosition2D;
            var movedFromStart = pos.Distance(_assistStartPos);
            if (movedFromStart > _assistMaxDistance)
            {
                _assistMaxDistance = movedFromStart;
            }

            var now = DateTime.UtcNow;
            result.PartyMovedDistance = _assistMaxDistance;
            result.MovementObservationEndedAtUtc = now;
            result.MovementObservationMs = (int)Math.Max(0, (now - _assistStartUtc).TotalMilliseconds);
            result.MovementObservationAttempts++;
            result.TravelClockRunning = IsClockRunning();
            MovementProofLedgerService.CaptureSample(result.MovementProof, "realtime_tick", "travel_tick");

            var changed = false;

            if (!_assistMovementObserved && _assistMaxDistance >= AssistMovementThreshold)
            {
                _assistMovementObserved = true;
                result.MovementIntentSet = true;
                result.ActualExecutionObserved = true;
                result.MovementObservationPassed = true;
                result.MovementObservationFailureReason = null;
                result.Steps.Add(new AssistiveTravelStep
                {
                    Name = "MovementObservation",
                    Method = "PositionDelta",
                    Status = "Observed",
                    Detail = $"distance={_assistMaxDistance.ToString("0.###", CultureInfo.InvariantCulture)} clockRunning={IsClockRunning().ToString().ToLowerInvariant()}"
                });
                changed = true;
            }

            var dest = _activeDestination;
            if (dest != null && pos.Distance(dest.GetPosition2D) <= 1.5f)
            {
                result.Arrived = true;
                changed = true;
            }
            else if (_activeParty != null)
            {
                var targetParty = _activeParty;
                var arrived = !targetParty.IsActive
                    || pos.Distance(targetParty.GetPosition2D) <= 2.5f
                    || (MobileParty.MainParty != null
                        && MobileParty.MainParty.MapEvent != null
                        && targetParty.MapEvent != null
                        && ReferenceEquals(MobileParty.MainParty.MapEvent, targetParty.MapEvent));
                if (arrived)
                {
                    result.Arrived = true;
                    changed = true;
                }
            }

            if (!result.Arrived && (_activeDestination != null || _activeParty != null))
            {
                if (OperatorModeService.IsOperatorInputActive() || IsRoutePausedForOperator())
                {
                    TryInvokeHold(MobileParty.MainParty);
                    CampaignClockResumeHelper.PauseAutomationClockForOperator("AutoTravelService.OnRealtimeTick", includePlay: true);
                }
                else
                {
                    ReassertRunningClock();
                }
            }

            changed |= RefreshMovementProof(result, fairWindowElapsed: false, forceWrite: false);

            if (changed)
            {
                AssistiveTravelEvidenceWriter.Write(result);
                if (result.Arrived)
                {
                    _assistResult = null;
                }
            }
        }

        private static void FinalizeAssistArrival()
        {
            var result = _assistResult;
            if (result == null)
            {
                return;
            }

            if (MobileParty.MainParty != null)
            {
                var moved = MobileParty.MainParty.GetPosition2D.Distance(_assistStartPos);
                if (moved > _assistMaxDistance)
                {
                    _assistMaxDistance = moved;
                }
            }

            result.Arrived = true;
            result.PartyMovedDistance = _assistMaxDistance;
            result.MovementIntentSet = true;

            MovementProofLedgerService.CaptureSample(result.MovementProof, "arrival", "arrival_observed");
            RefreshMovementProof(result, fairWindowElapsed: true, forceWrite: true);

            AutomationRuntimeEventEmitter.Emit(
                AutomationRuntimeEventEmitter.TravelCompleted,
                reason: "arrived",
                payloadJson: "{\"partyMovedDistance\":" + _assistMaxDistance.ToString("0.###", CultureInfo.InvariantCulture) + "}");

            AssistiveTravelEvidenceWriter.Write(result);
            _assistResult = null;
        }

        private static bool RefreshMovementProof(
            AssistiveTravelExecutionResult result,
            bool fairWindowElapsed,
            bool forceWrite)
        {
            if (result == null || result.MovementProof == null)
            {
                return false;
            }

            result.MovementProof.PartyMovedDistance = result.PartyMovedDistance;
            var deltas = MovementProofLedgerService.ComputeDeltas(result.MovementProof);
            var classification = MovementProofLedgerService.Classify(result.MovementProof, fairWindowElapsed: fairWindowElapsed);
            var durableMovementObserved = classification == MovementProofClassification.MovementDistanceObserved
                || classification == MovementProofClassification.MovementCheckpointObserved
                || classification == MovementProofClassification.MovementMetricDisagreement;
            var checkpointObserved = classification == MovementProofClassification.MovementCheckpointObserved
                || classification == MovementProofClassification.MovementMetricDisagreement;

            result.MovementProofClassification = classification.ToString();
            result.MovementProofReason = result.MovementProof.ClassificationReason;
            result.MovementMetricDisagreement = (classification == MovementProofClassification.MovementMetricDisagreement);
            result.MovementCheckpointObserved = checkpointObserved;
            result.ActualExecutionObserved = durableMovementObserved;
            result.MovementObservationPassed = durableMovementObserved;
            if (durableMovementObserved)
            {
                result.MovementObservationFailureReason = null;
                result.MovementIntentSet = true;
            }
            else if (fairWindowElapsed)
            {
                result.MovementObservationFailureReason = result.MovementProof.ClassificationReason;
            }

            var lastSample = result.MovementProof.Samples.Count > 0
                ? result.MovementProof.Samples[result.MovementProof.Samples.Count - 1]
                : null;
            var sampleSignature = BuildMovementSampleSignature(lastSample, deltas);
            var classificationText = classification.ToString();
            var sampleChanged = !string.Equals(_assistLastMovementSampleSignature, sampleSignature, StringComparison.Ordinal);
            var classificationChanged = !string.Equals(_assistLastMovementClassification, classificationText, StringComparison.Ordinal);
            if (forceWrite || sampleChanged || classificationChanged)
            {
                MovementProofLedgerService.Write(result.MovementProof);
                _assistLastMovementSampleSignature = sampleSignature;
                _assistLastMovementClassification = classificationText;
                return true;
            }

            return false;
        }

        private static string BuildMovementSampleSignature(MovementProofSample sample, MovementProofDeltas deltas)
        {
            if (sample == null)
            {
                return "none";
            }

            return string.Join("|",
                sample.Phase ?? string.Empty,
                sample.CurrentSettlementId ?? string.Empty,
                sample.NearestSettlementId ?? string.Empty,
                sample.TargetSettlementId ?? string.Empty,
                sample.DistanceToTarget?.ToString("0.###", CultureInfo.InvariantCulture) ?? "null",
                sample.DistanceFromStart?.ToString("0.###", CultureInfo.InvariantCulture) ?? "null",
                sample.MapTimeText ?? string.Empty,
                sample.CampaignClockRunning ? "1" : "0",
                sample.MovementIntentSet ? "1" : "0",
                deltas.PositionChanged ? "1" : "0",
                deltas.DistanceToTargetChanged ? "1" : "0");
        }

        private static string EscapeJson(string value) =>
            (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");

        private static bool IsClockRunning()
        {
            return CampaignClockResumeHelper.IsClockRunning();
        }

        private static void ReassertRunningClock()
        {
            CampaignClockResumeHelper.EnsureClockRunning("AutoTravelService");
        }

        public static DevCommandResult TravelByName(string name)
        {
            if (string.IsNullOrWhiteSpace(name))
            {
                _lastFailReason = "destination name was empty";
                return DevCommandResult.Failed;
            }

            var destination = FindSettlement(name.Trim());
            if (destination == null)
            {
                _lastFailReason = $"could not find town/village named '{name}'";
                InGameNotice.Fail($"TBG TRAVEL: {_lastFailReason}.");
                ShowChoices();
                return DevCommandResult.Failed;
            }

            return StartTravel(destination, "name");
        }

        public static bool AbortNow()
        {
            if (_activeDestination == null && _activeParty == null)
            {
                return false;
            }

            var destination = _activeDestination != null
                ? _activeDestination.Name?.ToString() ?? _activeDestination.StringId
                : _activeParty.Name?.ToString() ?? _activeParty.StringId ?? "party";
            TryInvokeHold(MobileParty.MainParty);
            _activeDestination = null;
            _activeParty = null;
            _activeRouteAutonomous = false;
            _activeRouteOperatorApproved = false;
            _assistResult = null;
            _lastFailReason = "Aborted by command";
            InGameNotice.Blocked($"TBG TRAVEL: route to {destination} aborted.");
            DebugLogger.Test("[TBG TRAVEL] route aborted by command.", showInGame: false);
            return true;
        }

        // Clears the tracked route after an out-of-band move (teleport). A route to the same
        // settlement can survive a save load in static state; without this clear, callers that
        // skip routing when the destination is already active never issue the route again.
        public static bool ClearStaleRouteAfterTeleport(string caller)
        {
            var destination = _activeDestination;
            var destinationParty = _activeParty;
            _activeDestination = null;
            _activeParty = null;
            _activeRouteAutonomous = false;
            _activeRouteOperatorApproved = false;
            _assistResult = null;
            _lastPartyRouteTarget = default(CampaignVec2);
            _partyRouteTickCounter = 0;
            _hostileCheckTickCounter = 0;
            if (destination == null && destinationParty == null)
            {
                return false;
            }

            var name = destination != null
                ? destination.Name?.ToString() ?? destination.StringId
                : destinationParty.Name?.ToString() ?? destinationParty.StringId ?? "party";
            DebugLogger.Test(
                $"[TBG TRAVEL] cleared stale route to {name} after teleport caller={(string.IsNullOrWhiteSpace(caller) ? "unknown" : caller)}",
                showInGame: false);
            return true;
        }

        public static bool CancelRouteForOperator(string caller)
        {
            if (_activeDestination == null && _activeParty == null)
            {
                return false;
            }

            var destination = _activeDestination != null
                ? _activeDestination.Name?.ToString() ?? _activeDestination.StringId
                : _activeParty?.Name?.ToString() ?? _activeParty?.StringId ?? "party";
            TryInvokeHold(MobileParty.MainParty);
            _activeDestination = null;
            _activeParty = null;
            _activeRouteAutonomous = false;
            _activeRouteOperatorApproved = false;
            _assistResult = null;
            _lastFailReason = "operator present; main party travel left to operator";
            DebugLogger.Test(
                $"[TBG TRAVEL] route to {destination} held for operator caller={(string.IsNullOrWhiteSpace(caller) ? "unknown" : caller)}",
                showInGame: false);
            return true;
        }

        private static bool IsAutonomousSelector(string selector)
        {
            var value = (selector ?? string.Empty).ToLowerInvariant();
            return value.Contains("loop")
                || value.Contains("war_response")
                || value.Contains("campaign_tick")
                || value.Contains("governor")
                || value.Contains("assist")
                || value.Contains("complete_dagger")
                || value.Contains("map_trade")
                || value.Contains("guild")
                || value.Contains("crafting")
                || value.Contains("cohesion")
                || value.Contains("auto_travel");
        }

        private static bool IsCriticalEmergencySelector(string selector)
        {
            var value = (selector ?? string.Empty).ToLowerInvariant();
            return value.Contains("war_response") || value.Contains("rescue");
        }

        private static bool IsRoutePausedForOperator()
        {
            return _activeRouteAutonomous
                && !_activeRouteOperatorApproved
                && !OperatorModeService.GetSnapshot().AutoTraverseAllowed;
        }

        private static bool ShouldCheckHostilesThisTick()
        {
            _hostileCheckTickCounter++;
            return _hostileCheckTickCounter % HostileCheckIntervalTicks == 0;
        }

        private static bool RefreshChoices()
        {
            _choices.Clear();
            _lastFailReason = null;

            if (!GameSessionState.IsCampaignMapReady || MobileParty.MainParty == null)
            {
                _lastFailReason = GameSessionState.GetCampaignMapBlockDetail();
                return false;
            }

            var main = MobileParty.MainParty;
            var ranked = Settlement.All
                .Where(IsTownOrVillage)
                .Where(s => !TownTargetGuard.IsLootedOrRaided(s))
                .Select(s => new { Settlement = s, Score = ScoreSettlement(s, main), Reason = BuildReason(s) })
                .OrderByDescending(x => x.Score)
                .ThenBy(x => x.Settlement.Name?.ToString())
                .Take(ChoiceCount)
                .ToList();

            var number = 1;
            foreach (var item in ranked)
            {
                _choices.Add(new AutoTravelChoice
                {
                    Number = number++,
                    Settlement = item.Settlement,
                    Name = item.Settlement.Name?.ToString() ?? item.Settlement.StringId,
                    StringId = item.Settlement.StringId,
                    Reason = item.Reason
                });
            }

            if (_choices.Count == 0)
            {
                _lastFailReason = "no towns or villages found";
                return false;
            }

            return true;
        }

        private static DevCommandResult StartTravel(Settlement destination, string selector)
        {
            if (!GameSessionState.IsCampaignMapReady || MobileParty.MainParty == null)
            {
                _lastFailReason = GameSessionState.GetCampaignMapBlockDetail();
                return DevCommandResult.Failed;
            }

            if (destination == null)
            {
                _lastFailReason = "destination was not resolved";
                return DevCommandResult.Failed;
            }

            if (HostileSettlementGuard.IsHostileToPlayer(destination))
            {
                _lastFailReason = $"destination {destination.Name} is a hostile town (faction at war with you); choose a friendly settlement";
                InGameNotice.Blocked($"TBG TRAVEL blocked: {_lastFailReason}");
                return DevCommandResult.Blocked;
            }

            if (TownTargetGuard.IsLootedOrRaided(destination))
            {
                _lastFailReason = $"destination {destination.Name} is looted or raided; choose another settlement";
                InGameNotice.Blocked($"TBG TRAVEL blocked: {_lastFailReason}");
                return DevCommandResult.Blocked;
            }

            if (TryDetectBlockingHostiles(MobileParty.MainParty, out var hostileDetail))
            {
                _lastFailReason = hostileDetail;
                InGameNotice.Blocked($"TBG TRAVEL blocked: {hostileDetail}");
                return DevCommandResult.Blocked;
            }

            if (!TryInvokeMoveToSettlement(MobileParty.MainParty, destination))
            {
                _lastFailReason = "Bannerlord move-to-settlement API was unavailable";
                return DevCommandResult.Failed;
            }

            var name = destination.Name?.ToString() ?? destination.StringId;
            _activeDestination = destination;
            _activeParty = null;
            _activeRouteAutonomous = IsAutonomousSelector(selector);
            _activeRouteOperatorApproved = false;
            _hostileCheckTickCounter = 0;
            DebugLogger.Test($"[TBG TRAVEL] auto-travel started to {name} via {selector}; cautious route monitor active.", showInGame: false);
            InGameNotice.Success($"TBG TRAVEL: heading to {name}. Travel pauses if war-hostiles block the route.");
            return DevCommandResult.Success;
        }

        private static bool TryInvokeHold(MobileParty party)
        {
            if (party == null)
            {
                return false;
            }

            try
            {
                party.SetMoveModeHold();
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TRAVEL] SetMoveModeHold failed: {ex.Message}", showInGame: false);
            }

            return TryInvokeParameterless(party, "SetMoveModeHold");
        }

        private static bool TryInvokeMoveToParty(MobileParty party, MobileParty target)
        {
            if (party == null || target == null)
            {
                return false;
            }

            try
            {
                party.SetMoveGoToPoint(target.Position, MobileParty.NavigationType.Default);
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TRAVEL] direct SetMoveGoToPoint failed: {ex.Message}", showInGame: false);
            }

            try
            {
                party.SetMoveEscortParty(target, MobileParty.NavigationType.Default, false);
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TRAVEL] direct SetMoveEscortParty failed: {ex.Message}", showInGame: false);
            }

            return false;
        }

        private static bool TryInvokeMoveToSettlement(MobileParty party, Settlement destination)
        {
            if (party == null || destination == null)
            {
                return false;
            }

            try
            {
                party.SetMoveGoToSettlement(destination, MobileParty.NavigationType.Default, false);
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TRAVEL] direct SetMoveGoToSettlement failed: {ex.Message}", showInGame: false);
            }

            if (TryInvokeOnTarget(party.Ai, destination, "SetMoveGoToSettlement"))
            {
                return true;
            }

            if (TryInvokeOnTarget(party, destination, "SetMoveGoToSettlement"))
            {
                return true;
            }

            if (TryInvokeOnTarget(party, destination, "SetMoveGoToSettlementWithShorterPath"))
            {
                return true;
            }

            DebugLogger.Test("[TBG TRAVEL] all movement methods failed", showInGame: false);
            return false;
        }

        private static bool TryInvokeOnTarget(object target, Settlement destination, string methodName)
        {
            if (target == null)
            {
                return false;
            }

            var targetType = target.GetType();
            var methods = targetType.GetMethods(BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic)
                .Where(m => string.Equals(m.Name, methodName, StringComparison.Ordinal))
                .ToList();

            foreach (var method in methods)
            {
                var parameters = method.GetParameters();
                if (parameters.Length == 0 || parameters[0].ParameterType != typeof(Settlement))
                {
                    continue;
                }

                var args = new object[parameters.Length];
                args[0] = destination;
                for (var i = 1; i < parameters.Length; i++)
                {
                    var parameterType = parameters[i].ParameterType;
                    if (parameterType == typeof(bool))
                    {
                        args[i] = false;
                    }
                    else if (parameterType.IsEnum)
                    {
                        args[i] = Enum.GetValues(parameterType).GetValue(0);
                    }
                    else
                    {
                        args[i] = parameterType.IsValueType ? Activator.CreateInstance(parameterType) : null;
                    }
                }

                if (TryInvokeMethod(method, target, args))
                {
                    return true;
                }
            }

            return false;
        }

        private static bool TryInvokeParameterless(object target, string methodName)
        {
            if (target == null)
            {
                return false;
            }

            var method = target.GetType().GetMethod(
                methodName,
                BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic,
                null,
                Type.EmptyTypes,
                null);

            return method != null && TryInvokeMethod(method, target, Array.Empty<object>());
        }

        private static bool TryInvokeMethod(MethodInfo method, object target, object[] args)
        {
            try
            {
                method.Invoke(target, args);
                return true;
            }
            catch (TargetInvocationException ex)
            {
                DebugLogger.Test(
                    $"[TBG TRAVEL] {method.Name} invoke failed: {ex.InnerException?.Message ?? ex.Message}",
                    showInGame: false
                );
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TRAVEL] {method.Name} invoke failed: {ex.Message}", showInGame: false);
            }

            return false;
        }

        private static bool TryDetectBlockingHostiles(MobileParty main, out string detail)
        {
            detail = null;
            foreach (var party in MobileParty.All)
            {
                if (party == null || party == main || party.MapFaction == null || main.MapFaction == null ||
                    !party.MapFaction.IsAtWarWith(main.MapFaction))
                {
                    continue;
                }

                var distance = main.GetPosition2D.Distance(party.GetPosition2D);
                if (distance > HostilePreFilterDistance)
                {
                    continue;
                }

                var hostileStrength = party.Party == null ? 0 : party.Party.NumberOfAllMembers;
                var mainStrength = main.Party == null ? 0 : main.Party.NumberOfAllMembers;
                if (distance <= 6f && hostileStrength >= mainStrength)
                {
                    detail = $"nearby war-hostile {party.Name} is too close/strong; wait or move manually";
                    return true;
                }
            }

            return false;
        }

        private static Settlement FindSettlement(string name)
        {
            var normalized = Normalize(name);
            if (string.IsNullOrEmpty(normalized))
            {
                return null;
            }

            return Settlement.All.Where(IsTownOrVillage).FirstOrDefault(s =>
                string.Equals(Normalize(s.Name?.ToString()), normalized, StringComparison.OrdinalIgnoreCase) ||
                string.Equals(Normalize(s.StringId), normalized, StringComparison.OrdinalIgnoreCase));
        }

        private static bool IsTownOrVillage(Settlement settlement)
        {
            return settlement != null && (settlement.IsTown || settlement.IsVillage);
        }

        private static float ScoreSettlement(Settlement settlement, MobileParty main)
        {
            var distancePenalty = main == null ? 0f : main.GetPosition2D.Distance(settlement.GetPosition2D) * 2f;
            var townBonus = settlement.IsTown ? 100f : 35f;
            var forgeBonus = ForgeRecommendationService.Summary.HasRankings ? 25f : 0f;
            return townBonus + forgeBonus - distancePenalty;
        }

        private static string BuildReason(Settlement settlement)
        {
            if (settlement.IsTown && ForgeRecommendationService.Summary.HasRankings)
            {
                return "trade/forge engine-friendly town";
            }

            return settlement.IsTown ? "nearby town market" : "nearby village stop";
        }

        private static string Normalize(string value)
        {
            return (value ?? string.Empty).Trim().Replace(" ", string.Empty).Replace("-", string.Empty).ToLowerInvariant();
        }

        private sealed class AutoTravelChoice
        {
            public int Number { get; set; }
            public Settlement Settlement { get; set; }
            public string Name { get; set; }
            public string StringId { get; set; }
            public string Reason { get; set; }
        }
    }
}
