using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Assistive;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.Smithing;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.CraftingSystem;
using TaleWorlds.CampaignSystem.GameState;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Inspects and completes crafting orders, including the gang leader dagger quest
    /// (Special Weapon Order). It evaluates every unlocked piece combination and slider
    /// scale for the order template, picks the design with the best stat margin against
    /// the client's requested weapon, crafts it through the native crafting-order path
    /// (so the item-authorship hook and the normal stamina/materials/XP rules apply) and
    /// delivers it with the native CompleteOrder call.
    /// </summary>
    public static class CraftingOrderService
    {
        public const string InspectCommand = "InspectCraftingOrdersNow";
        public const string CompleteDaggerOrderCommand = "CompleteDaggerOrderNow";
        public const string ResearchDaggerCommand = "ResearchDaggerPartsNow";
        public const string ReportFileName = "BlacksmithGuild_CraftingOrders.json";

        private const string DaggerTemplateId = "Dagger";
        // Design doctrine (ForgeDesignDoctrine, .tbg/workflows/blacksmithing-design-doctrine.contract.json):
        // every unlocked piece is a candidate, older parts stay in the search because they can beat
        // newer parts on the order's damage stats, and the Size slider range is swept in fine steps.
        private const int MinScalePercent = 60;
        private const int MaxScalePercent = 140;
        private const int ScaleStep = 5;
        private const int MaxPiecesPerSlot = 10;
        private const int MaxCombos = 6000;

        private static readonly string ReportPath = Path.Combine(BasePath.Name, ReportFileName);

        private static bool _pending;
        private static string _pendingOrderTownId;
        private static DateTime _pendingDeadlineUtc;
        private static DateTime _lastGateAttemptUtc = DateTime.MinValue;

        // Part research: craft weapons of the research focus type from the highest-quality
        // unlocked pieces, then smelt them. Both native calls grant research points, so every
        // pair unlocks locked parts of that type (lowest tier first). The loop alternates
        // craft and smelt until the unlocked parts can satisfy the order.
        private const int ResearchMaxActionsPerRun = 8;
        private static readonly List<ItemObject> ResearchCraftedItems = new List<ItemObject>();
        private static readonly List<string> ResearchUnlocked = new List<string>();
        private static int _researchRuns;
        private static int _researchCrafted;
        private static int _researchSmelted;
        private static bool _researchSatisfiable;
        private static string _researchLastDetail;
        private static string _researchTemplateId;

        // Research focus order (operator rule): daggers -> pikes -> javelins -> two-handed
        // weapons (sword, axe, mace) -> polearms -> the rest of the weapon types. When a
        // template has no locked parts left, research moves on to the next template in this
        // list that still has locked parts.
        private static readonly string[] ResearchTemplateOrder = new string[]
        {
            DaggerTemplateId, "Pike", "Javelin",
            "TwoHandedSword", "TwoHandedAxe", "TwoHandedMace",
            "TwoHandedPolearm",
            "OneHandedSword", "OneHandedAxe", "Mace", "ThrowingAxe", "ThrowingKnife"
        };

        public static string LastFailReason { get; private set; }

        public static bool IsPending => _pending;

        public static string ReportPathValue => ReportPath;

        // ------------------------------------------------------------------
        // Command entry points
        // ------------------------------------------------------------------

        public static bool InspectNow(string source = InspectCommand)
        {
            LastFailReason = null;
            try
            {
                GameSessionState.Refresh();
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    LastFailReason = "campaign is not ready; load a save first";
                    ForgeStatus.SetTest(InspectCommand, "BLOCKED", LastFailReason);
                    return false;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    LastFailReason = "CraftingCampaignBehavior unavailable";
                    ForgeStatus.SetTest(InspectCommand, "BLOCKED", LastFailReason);
                    return false;
                }

                WriteReport("inspect", source, null, null);
                ForgeStatus.SetTest(InspectCommand, "PASS");
                DebugLogger.Test("[TBG ORDER] inspect written: " + ReportPath, showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("Crafting Orders", "report=" + ReportFileName));
                return true;
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                ForgeStatus.SetTest(InspectCommand, "FAIL", ex.Message);
                DebugLogger.Test("[TBG ORDER] inspect failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        public static bool CompleteDaggerOrderNow(string source = CompleteDaggerOrderCommand)
        {
            LastFailReason = null;
            try
            {
                GameSessionState.Refresh();
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return Block("campaign is not ready; load a save first");
                }

                if (GameSessionState.IsMissionActiveForTrace())
                {
                    return Block("mission active");
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return Block("CraftingCampaignBehavior unavailable");
                }

                var target = FindBestDaggerOrder(behavior, out var findDetail);
                if (target == null)
                {
                    return Block("no dagger crafting order in a friendly town found (" + (findDetail ?? "none") + ")");
                }

                var party = MobileParty.MainParty;
                if (party.CurrentSettlement == null || party.CurrentSettlement != target.Town.Settlement)
                {
                    if (!_pending)
                    {
                        if (!TryStartTravelToOrderTown(target, out var travelDetail))
                        {
                            return Block("cannot travel to " + SafeSettlementName(target.Town.Settlement) + ": " + (travelDetail ?? "travel failed"));
                        }

                        _pending = true;
                        _pendingOrderTownId = target.Town.Settlement.StringId;
                        _pendingDeadlineUtc = DateTime.UtcNow.AddSeconds(300);
                        _lastGateAttemptUtc = DateTime.MinValue;
                        DebugLogger.Test(
                            "[TBG ORDER] pending travel to " + SafeSettlementName(target.Town.Settlement) + " detail=" + travelDetail,
                            showInGame: false);
                        WriteReport("traveling", source, null, null);
                        InGameNotice.Info(ModDisplay.CompactLine("Crafting Orders", "traveling to " + SafeSettlementName(target.Town.Settlement) + " for the dagger order."));
                        return true;
                    }

                    return true;
                }

                _pending = false;
                var ok = TryCraftAndDeliver(target, behavior, source, out var detail);
                if (!ok)
                {
                    LastFailReason = detail ?? "dagger order completion failed";
                    WriteReport("failed", source, null, detail);
                    ForgeStatus.SetTest(CompleteDaggerOrderCommand, "BLOCKED", LastFailReason);
                    DebugLogger.Test("[TBG ORDER] complete failed: " + LastFailReason, showInGame: false);
                    return false;
                }

                ForgeStatus.SetTest(CompleteDaggerOrderCommand, "PASS");
                return true;
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                WriteReport("failed", source, null, "exception: " + ex.Message);
                ForgeStatus.SetTest(CompleteDaggerOrderCommand, "FAIL", ex.Message);
                DebugLogger.Test("[TBG ORDER] complete exception: " + ex, showInGame: false);
                return false;
            }
        }

        /// <summary>Called every campaign tick by SubModule. Drives the pending travel for the dagger order.</summary>
        public static void OnRealtimeTick()
        {
            if (!_pending || OperatorModeService.IsOperatorInputActive())
            {
                return;
            }

            try
            {
                if (Campaign.Current == null || MobileParty.MainParty == null)
                {
                    _pending = false;
                    return;
                }

                if (DateTime.UtcNow > _pendingDeadlineUtc)
                {
                    _pending = false;
                    LastFailReason = "travel to dagger order town timed out";
                    WriteReport("failed", "tick", null, LastFailReason);
                    ForgeStatus.SetTest(CompleteDaggerOrderCommand, "BLOCKED", LastFailReason);
                    DebugLogger.Test("[TBG ORDER] pending travel timed out", showInGame: false);
                    return;
                }

                var party = MobileParty.MainParty;
                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    _pending = false;
                    return;
                }

                var target = FindBestDaggerOrder(behavior, out _);
                if (target == null)
                {
                    _pending = false;
                    LastFailReason = "dagger order disappeared while traveling";
                    WriteReport("failed", "tick", null, LastFailReason);
                    return;
                }

                var settlement = target.Town.Settlement;
                if (party.CurrentSettlement != null && party.CurrentSettlement == settlement)
                {
                    _pending = false;
                    var ok = TryCraftAndDeliver(target, behavior, CompleteDaggerOrderCommand, out var detail);
                    if (!ok)
                    {
                        LastFailReason = detail ?? "dagger order completion failed";
                        WriteReport("failed", "tick", null, detail);
                        ForgeStatus.SetTest(CompleteDaggerOrderCommand, "BLOCKED", LastFailReason);
                        DebugLogger.Test("[TBG ORDER] complete failed after travel: " + LastFailReason, showInGame: false);
                        return;
                    }

                    ForgeStatus.SetTest(CompleteDaggerOrderCommand, "PASS");
                    return;
                }

                // Teleport lands the party at the settlement gate. Issue the native move-to-settlement
                // from the gate so vanilla enters town, then complete on the next tick.
                if (party.CurrentSettlement == null)
                {
                    var now = DateTime.UtcNow;
                    if ((now - _lastGateAttemptUtc).TotalMilliseconds < 1500)
                    {
                        return;
                    }

                    _lastGateAttemptUtc = now;
                    if (!AutoTravelService.HasActiveRoute || AutoTravelService.ActiveRouteDestination != settlement)
                    {
                        if (AutoTravelService.TryStartTravelToSettlement(settlement, CompleteDaggerOrderCommand, out var routeDetail, null))
                        {
                            CampaignClockResumeHelper.EnsureClockRunning(CompleteDaggerOrderCommand);
                            try
                            {
                                Campaign.Current.TimeControlMode = CampaignTimeControlMode.UnstoppableFastForward;
                            }
                            catch
                            {
                            }

                            DebugLogger.Test("[TBG ORDER] gate route issued to " + SafeSettlementName(settlement) + ": " + routeDetail, showInGame: false);
                        }
                    }
                    else if (Campaign.Current.TimeControlMode == CampaignTimeControlMode.Stop)
                    {
                        CampaignClockResumeHelper.EnsureClockRunning(CompleteDaggerOrderCommand);
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG ORDER] tick exception: " + ex.Message, showInGame: false);
            }
        }

        private static bool Block(string reason)
        {
            LastFailReason = reason;
            ForgeStatus.SetTest(CompleteDaggerOrderCommand, "BLOCKED", reason);
            DebugLogger.Test("[TBG ORDER] blocked: " + reason, showInGame: false);
            InGameNotice.Blocked(ModDisplay.CompactLine("Crafting Orders", reason));
            return false;
        }

        // ------------------------------------------------------------------
        // Dagger part research: craft with the highest-quality unlocked pieces, then smelt
        // ------------------------------------------------------------------

        public static bool ResearchDaggerPartsNow(string source = ResearchDaggerCommand)
        {
            LastFailReason = null;
            try
            {
                GameSessionState.Refresh();
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return BlockResearch("campaign is not ready; load a save first");
                }

                if (GameSessionState.IsMissionActiveForTrace())
                {
                    return BlockResearch("mission active");
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return BlockResearch("CraftingCampaignBehavior unavailable");
                }

                var template = FindResearchTemplate(behavior, FindDaggerTemplate());
                if (template == null)
                {
                    return BlockResearch("every part of every weapon type is already unlocked");
                }

                _researchTemplateId = template.StringId;
                var ok = RunResearchBatch(behavior, template, ResearchMaxActionsPerRun, out var detail);
                _researchLastDetail = detail;
                if (!ok)
                {
                    WriteReport("research-blocked", source, null, detail);
                    return BlockResearch(detail);
                }

                WriteReport("research", source, null, detail);
                ForgeStatus.SetTest(ResearchDaggerCommand, "PASS");
                DebugLogger.Test("[TBG ORDER] research: " + detail, showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("Smithing Research", detail));
                return true;
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                WriteReport("research-failed", source, null, "exception: " + ex.Message);
                ForgeStatus.SetTest(ResearchDaggerCommand, "FAIL", ex.Message);
                DebugLogger.Test("[TBG ORDER] research exception: " + ex, showInGame: false);
                return false;
            }
        }

        /// <summary>
        /// Loop hook: while the gang leader dagger order cannot be satisfied with the unlocked
        /// parts, do one bounded craft+smelt research step. Runs only when the step can actually
        /// happen (materials and stamina); otherwise the normal loop (charcoal, smelt, wait) runs.
        /// </summary>
        public static bool TryRunLoopDaggerResearch(string source, out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || MobileParty.MainParty == null || GameSessionState.IsMissionActiveForTrace())
                {
                    return false;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return false;
                }

                var order = (FindDaggerQuest())?.CurrentOrder;
                var orderTemplate = order?.WeaponDesignTemplate?.Template
                    ?? order?.PreCraftedWeaponDesignItem?.WeaponDesign?.Template
                    ?? FindDaggerTemplate();
                if (orderTemplate == null)
                {
                    return false;
                }

                if (AnyDaggerOrderSatisfiable(behavior, out var satDetail))
                {
                    detail = satDetail;
                    return false;
                }

                // Focus order: dagger parts first, then ResearchTemplateOrder.
                var template = FindResearchTemplate(behavior, orderTemplate);
                if (template == null)
                {
                    detail = "all weapon parts are unlocked (0 locked remain)";
                    return false;
                }

                _researchTemplateId = template.StringId;
                if (!RunResearchBatch(behavior, template, 2, out var batchDetail))
                {
                    detail = batchDetail;
                    return false;
                }

                _researchLastDetail = batchDetail;
                detail = batchDetail;
                WriteReport("loop-research", source ?? "RunBlacksmithingLoopNow", null, batchDetail);
                DebugLogger.Test("[TBG ORDER] loop research: " + batchDetail, showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return false;
            }
        }

        /// <summary>
        /// The template the resupply pass should buy first: the current research focus type
        /// from ResearchTemplateOrder (dagger -> pike -> javelin -> two-handed -> polearm ->
        /// rest). Null when every template is unlocked or the campaign is not ready.
        /// </summary>
        public static string GetResearchFocusTemplateId()
        {
            try
            {
                if (Campaign.Current == null)
                {
                    return _researchTemplateId;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return _researchTemplateId;
                }

                var order = (FindDaggerQuest())?.CurrentOrder;
                var orderTemplate = order?.WeaponDesignTemplate?.Template
                    ?? order?.PreCraftedWeaponDesignItem?.WeaponDesign?.Template
                    ?? FindDaggerTemplate();
                var template = FindResearchTemplate(behavior, orderTemplate);
                return template?.StringId ?? _researchTemplateId;
            }
            catch
            {
                return _researchTemplateId;
            }
        }

        // Loop order lifecycle: one cached lookup of the first friendly town with a dagger
        // order that the unlocked parts satisfy (refreshed every 5 s), one separate 5 s
        // throttle for the actual craft-and-deliver attempt.
        private static DateTime _lastOrderProbeUtc = DateTime.MinValue;
        private static OrderRef _cachedSatisfiableOrder;
        private static string _cachedSatisfiableDetail;
        private static DateTime _lastLoopOrderTryUtc = DateTime.MinValue;
        private static DateTime _lastQuestTurnInTryUtc = DateTime.MinValue;
        private static DateTime _lastIssueAcceptTryUtc = DateTime.MinValue;

        /// <summary>
        /// Picks up an available gang leader Special Weapon Order issue in the current town
        /// and starts its native quest in code. The loop calls this on town visits so special
        /// weapon orders are part of the default paid work, not a human conversation gate.
        /// </summary>
        public static bool TryAcceptSpecialWeaponOrderInTown(string source, out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null
                    || GameSessionState.IsMissionActiveForTrace())
                {
                    return false;
                }

                var settlement = MobileParty.MainParty.CurrentSettlement;
                if (settlement == null || !settlement.IsTown
                    || HostileSettlementGuard.IsHostileToPlayer(settlement)
                    || TownTargetGuard.IsBesieged(settlement))
                {
                    return false;
                }

                if (FindDaggerQuest()?.Ongoing == true)
                {
                    detail = "a Special Weapon Order quest is already active";
                    return false;
                }

                var now = DateTime.UtcNow;
                if ((now - _lastIssueAcceptTryUtc).TotalMilliseconds < 5000)
                {
                    return false;
                }

                _lastIssueAcceptTryUtc = now;
                var issueManager = Campaign.Current.IssueManager;
                if (issueManager == null)
                {
                    return false;
                }

                var questType = Type.GetType(
                    "TaleWorlds.CampaignSystem.Issues.GangLeaderNeedsSpecialWeaponsIssueBehavior+GangLeaderNeedsSpecialWeaponsIssueQuest, TaleWorlds.CampaignSystem");
                var acceptMethod = questType?.GetMethod(
                    "QuestAcceptedConsequences",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                if (acceptMethod == null)
                {
                    detail = "Special Weapon Order accept method not found";
                    return false;
                }

                foreach (var hero in settlement.Notables)
                {
                    if (hero == null || !hero.IsGangLeader || hero.Issue == null)
                    {
                        continue;
                    }

                    var issue = hero.Issue;
                    if (issue.IssueQuest != null || !issue.IsOngoingWithoutQuest)
                    {
                        continue;
                    }

                    var issueType = issue.GetType().FullName ?? string.Empty;
                    if (issueType.IndexOf("GangLeaderNeedsSpecialWeaponsIssue", StringComparison.OrdinalIgnoreCase) < 0)
                    {
                        continue;
                    }

                    if (hero.GetRelationWithPlayer() < -10f
                        || FactionManager.IsAtWarAgainstFaction(hero.MapFaction, Hero.MainHero.MapFaction)
                        || Hero.MainHero.GetSkillValue(DefaultSkills.Crafting) < 30)
                    {
                        detail = "Special Weapon Order from " + SafeHeroName(hero) + " does not meet the native take conditions";
                        continue;
                    }

                    if (!issueManager.StartIssueQuest(hero) || issue.IssueQuest == null)
                    {
                        detail = "StartIssueQuest failed for Special Weapon Order from " + SafeHeroName(hero);
                        continue;
                    }

                    acceptMethod.Invoke(issue.IssueQuest, null);
                    var accepted = FindDaggerQuest();
                    if (accepted == null || !accepted.Ongoing)
                    {
                        detail = "Special Weapon Order quest did not start after native accept";
                        continue;
                    }

                    detail = "accepted Special Weapon Order from " + SafeHeroName(hero) + " in "
                        + SafeSettlementName(settlement) + "; requested=" + accepted.Requested
                        + "; template=" + (accepted.CurrentOrder != null ? ReadTemplateId(accepted.CurrentOrder) : "pending");
                    DebugLogger.Test("[TBG ORDER] issue accepted: " + detail, showInGame: false);
                    WriteReport("issue-accepted", source ?? "RunBlacksmithingLoopNow", null, detail);
                    InGameNotice.Info(ModDisplay.CompactLine("Crafting Orders", detail));
                    return true;
                }
            }
            catch (Exception ex)
            {
                detail = "Special Weapon Order accept failed: " + (ex.InnerException?.Message ?? ex.Message);
            }

            return false;
        }

        private static bool IsDaggerQuestReadyForTurnIn(out Hero giver, out QuestInfo quest, out string detail)
        {
            giver = null;
            quest = null;
            detail = null;
            var info = FindDaggerQuest();
            if (info == null || info.Quest == null)
            {
                return false;
            }

            if (!info.Ongoing || info.Requested <= 0 || info.Completed < info.Requested || info.CurrentOrder != null)
            {
                return false;
            }

            var questGiver = GetMember(info.Quest, "QuestGiver") as Hero
                ?? GetMember(info.Quest, "_questGiver") as Hero;
            if (questGiver == null)
            {
                detail = "dagger quest giver unavailable";
                return false;
            }

            giver = questGiver;
            quest = info;
            detail = "dagger quest ready for handover to " + info.GiverName + " in " + SafeSettlementName(questGiver.CurrentSettlement);
            return true;
        }

        private static bool TryCompleteDaggerQuestTurnIn(QuestInfo quest, Hero giver, string source, out string detail)
        {
            detail = null;
            try
            {
                var party = MobileParty.MainParty;
                var settlement = giver?.CurrentSettlement;
                if (party == null || settlement == null || party.CurrentSettlement != settlement)
                {
                    detail = "dagger quest handover town is " + SafeSettlementName(settlement);
                    return false;
                }

                var succeed = quest.Quest.GetType().GetMethod(
                    "SucceedQuest",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                if (succeed == null)
                {
                    detail = "dagger quest SucceedQuest method not found";
                    return false;
                }

                succeed.Invoke(quest.Quest, null);
                if (ReadBool(GetMember(quest.Quest, "IsOngoing")))
                {
                    detail = "dagger quest handover ran but the quest is still ongoing";
                    return false;
                }

                detail = "handed over " + quest.Completed + "/" + quest.Requested + " daggers to "
                    + quest.GiverName + " in " + SafeSettlementName(settlement)
                    + "; quest completed (relation +8, power +15)";
                DebugLogger.Test("[TBG ORDER] quest turn-in: " + detail, showInGame: false);
                WriteReport("quest-turn-in", source ?? "RunBlacksmithingLoopNow", null, detail);
                InGameNotice.Success(ModDisplay.CompactLine("Crafting Orders", detail));
                return true;
            }
            catch (Exception ex)
            {
                detail = "dagger quest handover failed: " + (ex.InnerException?.Message ?? ex.Message);
                return false;
            }
        }

        private static OrderRef GetSatisfiableDaggerTarget(out string detail)
        {
            detail = null;
            var now = DateTime.UtcNow;
            if ((now - _lastOrderProbeUtc).TotalMilliseconds < 5000)
            {
                detail = _cachedSatisfiableDetail;
                return _cachedSatisfiableOrder;
            }

            _lastOrderProbeUtc = now;
            _cachedSatisfiableOrder = null;
            _cachedSatisfiableDetail = "no satisfiable dagger order";
            try
            {
                var behavior = Campaign.Current?.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    _cachedSatisfiableDetail = "CraftingCampaignBehavior unavailable";
                    detail = _cachedSatisfiableDetail;
                    return null;
                }

                foreach (var candidate in EnumerateDaggerOrderCandidates(behavior))
                {
                    var settlement = candidate?.Town?.Settlement;
                    if (settlement == null || !settlement.IsTown || HostileSettlementGuard.IsHostileToPlayer(settlement))
                    {
                        continue;
                    }

                    // A besieged town cannot offer its town menu; skip its orders.
                    if (TownTargetGuard.IsBesieged(settlement))
                    {
                        continue;
                    }

                    if (TryCheckOrderSatisfiable(behavior, candidate, out var satDetail))
                    {
                        _cachedSatisfiableOrder = candidate;
                        _cachedSatisfiableDetail = satDetail;
                        break;
                    }

                    _cachedSatisfiableDetail = satDetail ?? _cachedSatisfiableDetail;
                }
            }
            catch (Exception ex)
            {
                _cachedSatisfiableDetail = ex.Message;
            }

            detail = _cachedSatisfiableDetail;
            return _cachedSatisfiableOrder;
        }

        private static List<OrderRef> EnumerateDaggerOrderCandidates(CraftingCampaignBehavior behavior)
        {
            var candidates = new List<OrderRef>();
            var questOrder = GetQuestCurrentOrder();
            if (questOrder != null)
            {
                var owner = questOrder.OrderOwner;
                var town = owner?.CurrentSettlement?.Town;
                if (town != null)
                {
                    candidates.Add(new OrderRef
                    {
                        Town = town,
                        Order = questOrder,
                        IsCustom = true,
                        TemplateId = ReadTemplateId(questOrder),
                        OwnerName = SafeHeroName(owner),
                        OwnerOccupation = SafeOccupation(owner),
                        TownName = SafeSettlementName(town.Settlement)
                    });
                }
            }

            var all = EnumerateOrders(behavior, out _);
            foreach (var entry in all
                .Where(e => string.Equals(e.TemplateId, DaggerTemplateId, StringComparison.OrdinalIgnoreCase))
                .OrderByDescending(e => e.IsCustom)
                .ThenBy(e => e.TownName, StringComparer.OrdinalIgnoreCase))
            {
                if (questOrder != null && ReferenceEquals(entry.Order, questOrder))
                {
                    continue;
                }

                candidates.Add(entry);
            }

            return candidates;
        }

        private static bool AnyDaggerOrderSatisfiable(CraftingCampaignBehavior behavior, out string detail)
        {
            detail = null;
            var target = GetSatisfiableDaggerTarget(out detail);
            return target != null;
        }

        /// <summary>
        /// Loop hook: complete a satisfiable dagger crafting order in code when the party is in
        /// the order town. The blacksmithing loop calls this during Decide, so order completion
        /// is part of the coded town-to-town lifecycle instead of a separate agentic
        /// "complete-order" step between loop cycles.
        /// </summary>
        public static bool TryRunLoopOrderCompletion(string source, out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || MobileParty.MainParty == null || GameSessionState.IsMissionActiveForTrace())
                {
                    return false;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return false;
                }

                var party = MobileParty.MainParty;
                var now = DateTime.UtcNow;

                // Quest turn-in: after all requested daggers are crafted the native quest
                // waits for the player to return to the quest giver. Do that handover in
                // code instead of leaving it as a human gate.
                if (IsDaggerQuestReadyForTurnIn(out var turnInGiver, out var turnInQuest, out var turnInTownDetail))
                {
                    var turnInSettlement = turnInGiver.CurrentSettlement;
                    if (party.CurrentSettlement == null || party.CurrentSettlement != turnInSettlement)
                    {
                        detail = turnInTownDetail ?? ("dagger quest handover town is " + SafeSettlementName(turnInSettlement));
                        return false;
                    }

                    if ((now - _lastQuestTurnInTryUtc).TotalMilliseconds < 5000)
                    {
                        return false;
                    }

                    _lastQuestTurnInTryUtc = now;
                    var handoverSource = source ?? "RunBlacksmithingLoopNow";
                    if (!TryCompleteDaggerQuestTurnIn(turnInQuest, turnInGiver, handoverSource, out detail))
                    {
                        return false;
                    }

                    _pending = false;
                    return true;
                }

                if (turnInTownDetail != null && string.IsNullOrEmpty(detail))
                {
                    detail = turnInTownDetail;
                }

                var target = GetSatisfiableDaggerTarget(out var findDetail);
                if (target == null)
                {
                    detail = findDetail ?? "no satisfiable dagger order";
                    return false;
                }

                if (party.CurrentSettlement == null || party.CurrentSettlement != target.Town.Settlement)
                {
                    detail = "order town is " + SafeSettlementName(target.Town.Settlement);
                    return false;
                }

                if ((now - _lastLoopOrderTryUtc).TotalMilliseconds < 5000)
                {
                    return false;
                }

                _lastLoopOrderTryUtc = now;
                if (!TryCheckOrderSatisfiable(behavior, target, out var satDetail))
                {
                    detail = satDetail ?? "order not satisfiable yet";
                    return false;
                }

                var orderSource = source ?? "RunBlacksmithingLoopNow";
                if (!TryCraftAndDeliver(target, behavior, orderSource, out var deliverDetail))
                {
                    detail = deliverDetail ?? "order completion failed";
                    return false;
                }

                _pending = false;
                WriteReport("loop-complete", orderSource, null, deliverDetail);
                detail = "completed dagger order in " + SafeSettlementName(target.Town.Settlement) + ": " + (deliverDetail ?? "delivered");
                DebugLogger.Test("[TBG ORDER] loop completion: " + detail, showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return false;
            }
        }

        /// <summary>
        /// Loop hook: the friendly town of a satisfiable dagger order, so the loop can travel to
        /// the order town and complete the order in code.
        /// </summary>
        public static Settlement GetLoopOrderTown(out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || MobileParty.MainParty == null || GameSessionState.IsMissionActiveForTrace())
                {
                    return null;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return null;
                }

                if (IsDaggerQuestReadyForTurnIn(out var turnInGiver, out _, out var turnInTownDetail))
                {
                    var turnInSettlement = turnInGiver?.CurrentSettlement;
                    if (turnInSettlement != null
                        && turnInSettlement.IsTown
                        && !HostileSettlementGuard.IsHostileToPlayer(turnInSettlement)
                        && !TownTargetGuard.IsBesieged(turnInSettlement))
                    {
                        detail = turnInTownDetail ?? ("dagger quest handover in " + SafeSettlementName(turnInSettlement));
                        return turnInSettlement;
                    }
                }

                var target = GetSatisfiableDaggerTarget(out detail);
                var settlement = target?.Town?.Settlement;
                if (settlement == null || !settlement.IsTown || HostileSettlementGuard.IsHostileToPlayer(settlement))
                {
                    return null;
                }

                if (TownTargetGuard.IsBesieged(settlement))
                {
                    return null;
                }

                detail = _cachedSatisfiableDetail ?? ("satisfiable dagger order in " + SafeSettlementName(settlement));
                return settlement;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return null;
            }
        }

        private static bool BlockResearch(string reason)
        {
            LastFailReason = reason;
            ForgeStatus.SetTest(ResearchDaggerCommand, "BLOCKED", reason);
            DebugLogger.Test("[TBG ORDER] research blocked: " + reason, showInGame: false);
            InGameNotice.Blocked(ModDisplay.CompactLine("Smithing Research", reason));
            return false;
        }

        private static CraftingTemplate FindDaggerTemplate()
        {
            return FindTemplateById(DaggerTemplateId);
        }

        private static CraftingTemplate FindTemplateById(string templateId)
        {
            try
            {
                foreach (var template in CraftingTemplate.All)
                {
                    if (template != null && string.Equals(template.StringId, templateId, StringComparison.OrdinalIgnoreCase))
                    {
                        return template;
                    }
                }
            }
            catch
            {
            }

            return null;
        }

        /// <summary>
        /// Research target: the preferred template (the active order's template, otherwise
        /// Dagger) while it still has locked parts, then the next weapon type in
        /// ResearchTemplateOrder with locked parts. After every dagger part is unlocked the
        /// research moves on to the next weapon type and its parts.
        /// </summary>
        private static CraftingTemplate FindResearchTemplate(CraftingCampaignBehavior behavior, CraftingTemplate preferred)
        {
            if (behavior == null)
            {
                return null;
            }

            if (preferred != null && CountLockedPieces(behavior, preferred) > 0)
            {
                return preferred;
            }

            foreach (var templateId in ResearchTemplateOrder)
            {
                var template = FindTemplateById(templateId);
                if (template != null && CountLockedPieces(behavior, template) > 0)
                {
                    return template;
                }
            }

            return null;
        }

        private static bool RunResearchBatch(CraftingCampaignBehavior behavior, CraftingTemplate template, int maxActions, out string detail)
        {
            _researchRuns++;
            var notes = new List<string>();
            var actions = 0;
            while (actions < maxActions)
            {
                var satTarget = GetSatisfiableDaggerTarget(out _);
                if (satTarget != null && TryCheckOrderSatisfiable(behavior, satTarget, out var satDetail))
                {
                    notes.Add(satDetail);
                    break;
                }

                // Smelt a crafted research dagger first so the materials flow back before the
                // next craft, then craft the next one from the best unlocked pieces.
                if (ResearchCraftedItems.Count > 0)
                {
                    if (TrySmeltResearchDagger(behavior, template, out var smeltDetail))
                    {
                        actions++;
                        notes.Add(smeltDetail);
                        continue;
                    }

                    notes.Add(smeltDetail);
                    break;
                }

                if (TryCraftResearchDagger(behavior, template, out var craftDetail))
                {
                    actions++;
                    notes.Add(craftDetail);
                    continue;
                }

                notes.Add(craftDetail);
                break;
            }

            detail = "template=" + (_researchTemplateId ?? template.StringId) +
                "; actions=" + actions + "; crafted=" + _researchCrafted + "; smelted=" + _researchSmelted +
                "; unlocked=[" + string.Join(",", ResearchUnlocked.Distinct()) + "]" +
                "; satisfiable=" + _researchSatisfiable + "; " + string.Join(" | ", notes);
            return actions > 0;
        }

        private static bool TryCheckOrderSatisfiable(CraftingCampaignBehavior behavior, OrderRef target, out string detail)
        {
            detail = null;
            try
            {
                var order = target?.Order;
                if (order == null)
                {
                    return false;
                }

                var template = order.WeaponDesignTemplate?.Template
                    ?? order.PreCraftedWeaponDesignItem?.WeaponDesign?.Template;
                if (template == null)
                {
                    return false;
                }

                var probeHero = CompanionSmithingQueueService.GetSmithyAvailableHeroes().FirstOrDefault(h => h != null) ?? Hero.MainHero;
                var choice = FindBestDesign(order, template, behavior, probeHero, out _);
                if (choice == null || choice.Eval == null || !choice.Eval.Ok)
                {
                    detail = "no unlocked design satisfies the order yet (template=" + (template.StringId ?? "?") + ")";
                    return false;
                }

                _researchSatisfiable = true;
                detail = "unlocked " + (template.StringId ?? "weapon") + " parts now satisfy the order for " +
                    (target.OwnerName ?? "client") + " in " + (target.TownName ?? "town") + " (margin=" +
                    choice.Eval.Margin.ToString("0.##", CultureInfo.InvariantCulture) +
                    "; pieces=" + string.Join("/", choice.PieceIds) + "; scales=" + string.Join("/", choice.Scales) + ")";
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static long PieceQualityScore(CraftingPiece piece)
        {
            if (piece == null)
            {
                return 0;
            }

            return (long)piece.SwingDamageBonus + piece.ThrustDamageBonus + piece.SwingSpeedBonus +
                piece.ThrustSpeedBonus + piece.HandlingBonus + piece.AccuracyBonus;
        }

        // Order-satisfaction contribution of a piece. Swing cut and thrust pierce damage decide
        // the client's verdict, so they weigh 3x; speed, handling and accuracy weigh 1x.
        // Tier is only a tie-breaker: the newest part is not always the best part.
        private static long OrderPieceContribution(CraftingPiece piece)
        {
            if (piece == null)
            {
                return 0;
            }

            return 3L * piece.SwingDamageBonus + 3L * piece.ThrustDamageBonus +
                piece.SwingSpeedBonus + piece.ThrustSpeedBonus + piece.HandlingBonus + piece.AccuracyBonus;
        }

        private static bool TryCraftResearchDagger(CraftingCampaignBehavior behavior, CraftingTemplate template, out string detail)
        {
            detail = null;
            try
            {
                var smithingModel = Campaign.Current.Models?.SmithingModel;
                if (smithingModel == null)
                {
                    detail = "SmithingModel unavailable";
                    return false;
                }

                var culture = heroCulture(null);
                var elements = new WeaponDesignElement[4];
                for (var s = 0; s < 4; s++)
                {
                    elements[s] = WeaponDesignElement.GetInvalidPieceForType((CraftingPiece.PieceTypes)s);
                }

                var pieceTypes = new List<CraftingPiece.PieceTypes>();
                if (template.BuildOrders != null)
                {
                    foreach (var buildOrder in template.BuildOrders)
                    {
                        if (!pieceTypes.Contains(buildOrder.PieceType))
                        {
                            pieceTypes.Add(buildOrder.PieceType);
                        }
                    }
                }

                var pieceNames = new List<string>();
                var researchScales = new List<int>();
                foreach (var pieceType in pieceTypes)
                {
                    CraftingPiece best = null;
                    foreach (var piece in template.Pieces)
                    {
                        if (piece == null || !piece.IsValid || piece.PieceType != pieceType || piece.IsHiddenOnDesigner)
                        {
                            continue;
                        }

                        bool opened;
                        try
                        {
                            opened = behavior.IsOpened(piece, template);
                        }
                        catch
                        {
                            opened = piece.IsGivenByDefault;
                        }

                        if (!opened)
                        {
                            continue;
                        }

                        if (best == null
                            || piece.PieceTier > best.PieceTier
                            || (piece.PieceTier == best.PieceTier && PieceQualityScore(piece) > PieceQualityScore(best))
                            || (piece.PieceTier == best.PieceTier && PieceQualityScore(piece) == PieceQualityScore(best)
                                && string.CompareOrdinal(piece.StringId, best.StringId) < 0))
                        {
                            best = piece;
                        }
                    }

                    if (best == null)
                    {
                        detail = "no unlocked piece for slot " + pieceType;
                        return false;
                    }

                    elements[(int)pieceType] = WeaponDesignElement.CreateUsablePiece(best, 100);
                    pieceNames.Add(best.Name?.ToString() ?? best.StringId);
                    researchScales.Add(100);
                }

                // Research uses the newest unlocked parts to unlock more parts, but the
                // research dagger still gets a semantic title before the craft finishes.
                var name = new TextObject(ForgeDesignDoctrine.BuildSemanticResearchTitle(
                    template.TemplateName?.ToString(), pieceNames, researchScales.ToArray()));
                var design = new WeaponDesign(template, name, elements, template.StringId + "_research");

                var costs = smithingModel.GetSmithingCostsForWeaponDesign(design);
                var roster = MobileParty.MainParty?.ItemRoster;
                if (costs != null && roster != null)
                {
                    var limit = Math.Min(costs.Length, (int)CraftingMaterials.NumCraftingMats);
                    for (var i = 0; i < limit; i++)
                    {
                        if (costs[i] >= 0)
                        {
                            continue;
                        }

                        var material = smithingModel.GetCraftingMaterialItem((CraftingMaterials)i);
                        if (material == null)
                        {
                            continue;
                        }

                        var have = roster.GetItemNumber(material);
                        if (have + costs[i] < 0)
                        {
                            detail = "not enough " + (material.Name?.ToString() ?? material.StringId) +
                                " to craft a research dagger (need " + (-costs[i]) + ", have " + have + ")";
                            return false;
                        }
                    }
                }

                var preview = BuildPreviewItem(design, template, culture);
                var heroes = CompanionSmithingQueueService.GetSmithyAvailableHeroes()
                    .Where(h => h != null)
                    .OrderByDescending(SafeCraftingSkill)
                    .ToList();
                Hero hero = null;
                foreach (var candidate in heroes)
                {
                    int stamina;
                    int maxStamina;
                    if (!(SmithingStaminaReader.TryPeekStamina(candidate, out stamina, out maxStamina, out _)
                        || SmithingStaminaReader.TryReadStamina(candidate, out stamina, out maxStamina)))
                    {
                        continue;
                    }

                    if (stamina <= 10)
                    {
                        continue;
                    }

                    var energy = preview != null ? smithingModel.GetEnergyCostForSmithing(preview, candidate) : 0;
                    if (stamina < energy)
                    {
                        continue;
                    }

                    hero = candidate;
                    break;
                }

                if (hero == null)
                {
                    detail = "no smith with enough stamina to craft a research dagger";
                    return false;
                }

                var logic = CreateCraftingLogic(template, design, heroCulture(hero), name);
                if (logic == null)
                {
                    detail = "cannot create crafting logic";
                    return false;
                }

                var modifier = smithingModel.GetCraftedWeaponModifier(design, hero);
                behavior.SetCurrentItemModifier(modifier);
                var craftingState = new CraftingState();
                craftingState.InitializeLogic(logic);
                var manager = GameStateManager.Current ?? Game.Current?.GameStateManager;
                var statesField = typeof(GameStateManager).GetField("_gameStates", BindingFlags.Instance | BindingFlags.NonPublic);
                var states = statesField?.GetValue(manager) as IList;
                if (states == null)
                {
                    detail = "GameStateManager state list unavailable";
                    return false;
                }

                var openedBefore = SnapshotOpenedPieces(behavior, template);
                ItemObject crafted;
                states.Add(craftingState);
                try
                {
                    crafted = behavior.CreateCraftedWeaponInFreeBuildMode(hero, design, modifier);
                }
                catch (Exception ex)
                {
                    detail = "free-build crafting failed: " + (ex.InnerException?.Message ?? ex.Message);
                    return false;
                }
                finally
                {
                    states.Remove(craftingState);
                }

                if (crafted == null)
                {
                    detail = "free-build crafting returned no item";
                    return false;
                }

                _researchCrafted++;
                ResearchCraftedItems.Add(crafted);
                RecordNewUnlocks(behavior, template, openedBefore);
                detail = "crafted research dagger by " + SafeHeroName(hero) + " (Smithing " + SafeCraftingSkill(hero) +
                    ") pieces=" + string.Join("/", pieceNames) + " title=" + (crafted.Name?.ToString() ?? "?");
                return true;
            }
            catch (Exception ex)
            {
                detail = "research craft exception: " + (ex.InnerException?.Message ?? ex.Message);
                return false;
            }
        }

        private static bool TrySmeltResearchDagger(CraftingCampaignBehavior behavior, CraftingTemplate template, out string detail)
        {
            detail = null;
            try
            {
                var smithingModel = Campaign.Current.Models?.SmithingModel;
                var roster = MobileParty.MainParty?.ItemRoster;
                while (ResearchCraftedItems.Count > 0)
                {
                    var item = ResearchCraftedItems[0];
                    ResearchCraftedItems.RemoveAt(0);
                    if (item == null)
                    {
                        continue;
                    }

                    if (roster != null && roster.GetItemNumber(item) <= 0)
                    {
                        continue;
                    }

                    var heroes = CompanionSmithingQueueService.GetSmithyAvailableHeroes()
                        .Where(h => h != null)
                        .OrderBy(SafeCraftingSkill)
                        .ToList();
                    Hero hero = null;
                    foreach (var candidate in heroes)
                    {
                        int stamina;
                        int maxStamina;
                        if (!(SmithingStaminaReader.TryPeekStamina(candidate, out stamina, out maxStamina, out _)
                            || SmithingStaminaReader.TryReadStamina(candidate, out stamina, out maxStamina)))
                        {
                            continue;
                        }

                        if (stamina <= 10)
                        {
                            continue;
                        }

                        var energy = smithingModel != null ? smithingModel.GetEnergyCostForSmelting(item, candidate) : 0;
                        if (stamina < energy)
                        {
                            continue;
                        }

                        hero = candidate;
                        break;
                    }

                    if (hero == null)
                    {
                        ResearchCraftedItems.Insert(0, item);
                        detail = "no smith with enough stamina to smelt research daggers";
                        return false;
                    }

                    var openedBefore = SnapshotOpenedPieces(behavior, template);
                    try
                    {
                        behavior.DoSmelting(hero, new EquipmentElement(item));
                    }
                    catch (Exception ex)
                    {
                        detail = "research smelt failed: " + (ex.InnerException?.Message ?? ex.Message);
                        continue;
                    }

                    _researchSmelted++;
                    RecordNewUnlocks(behavior, template, openedBefore);
                    detail = "smelted research dagger by " + SafeHeroName(hero) + " (Smithing " + SafeCraftingSkill(hero) + ")";
                    return true;
                }

                detail = "no crafted research dagger to smelt";
                return false;
            }
            catch (Exception ex)
            {
                detail = "research smelt exception: " + (ex.InnerException?.Message ?? ex.Message);
                return false;
            }
        }

        private static int CountLockedPieces(CraftingCampaignBehavior behavior, CraftingTemplate template)
        {
            var locked = 0;
            try
            {
                foreach (var piece in template.Pieces)
                {
                    if (piece == null || !piece.IsValid || piece.IsHiddenOnDesigner)
                    {
                        continue;
                    }

                    bool opened;
                    try
                    {
                        opened = behavior.IsOpened(piece, template);
                    }
                    catch
                    {
                        opened = piece.IsGivenByDefault;
                    }

                    if (!opened)
                    {
                        locked++;
                    }
                }
            }
            catch
            {
            }

            return locked;
        }

        private static HashSet<CraftingPiece> SnapshotOpenedPieces(CraftingCampaignBehavior behavior, CraftingTemplate template)
        {
            var opened = new HashSet<CraftingPiece>();
            try
            {
                foreach (var piece in template.Pieces)
                {
                    if (piece == null || !piece.IsValid || piece.IsHiddenOnDesigner)
                    {
                        continue;
                    }

                    bool isOpened;
                    try
                    {
                        isOpened = behavior.IsOpened(piece, template);
                    }
                    catch
                    {
                        isOpened = piece.IsGivenByDefault;
                    }

                    if (isOpened)
                    {
                        opened.Add(piece);
                    }
                }
            }
            catch
            {
            }

            return opened;
        }

        private static void RecordNewUnlocks(CraftingCampaignBehavior behavior, CraftingTemplate template, HashSet<CraftingPiece> openedBefore)
        {
            try
            {
                foreach (var piece in template.Pieces)
                {
                    if (piece == null || !piece.IsValid || piece.IsHiddenOnDesigner || openedBefore.Contains(piece))
                    {
                        continue;
                    }

                    bool isOpened;
                    try
                    {
                        isOpened = behavior.IsOpened(piece, template);
                    }
                    catch
                    {
                        isOpened = false;
                    }

                    if (isOpened)
                    {
                        var name = (piece.Name?.ToString() ?? piece.StringId) + " [" + piece.StringId + ", tier " + piece.PieceTier + "]";
                        if (!ResearchUnlocked.Contains(name))
                        {
                            ResearchUnlocked.Add(name);
                            DebugLogger.Test("[TBG ORDER] dagger part unlocked: " + name, showInGame: false);
                        }
                    }
                }
            }
            catch
            {
            }
        }

        private static string JsonStringArray(IEnumerable<string> values)
        {
            var list = values == null ? new List<string>() : values.Where(v => v != null).ToList();
            return "[" + string.Join(", ", list.Select(J)) + "]";
        }

        // ------------------------------------------------------------------
        // Order discovery
        // ------------------------------------------------------------------

        private sealed class OrderRef
        {
            public Town Town { get; set; }
            public CraftingOrder Order { get; set; }
            public bool IsCustom { get; set; }
            public string TemplateId { get; set; }
            public string OwnerName { get; set; }
            public string OwnerOccupation { get; set; }
            public string TownName { get; set; }
        }

        private static OrderRef FindBestDaggerOrder(CraftingCampaignBehavior behavior, out string detail)
        {
            detail = null;
            var all = EnumerateOrders(behavior, out detail);
            // Hostile towns (faction at war with the player) have no town options; skip their
            // orders so travel and crafting never target a town the party cannot enter.
            var hostileSkipped = 0;
            all = all.Where(e =>
            {
                var hostile = HostileSettlementGuard.IsHostileToPlayer(e.Town?.Settlement);
                if (hostile)
                {
                    hostileSkipped++;
                }

                return !hostile;
            }).ToList();
            if (hostileSkipped > 0)
            {
                DebugLogger.Test("[TBG ORDER] skipped " + hostileSkipped + " dagger order(s) in hostile towns (faction at war with the player)", showInGame: false);
            }

            var questOrder = GetQuestCurrentOrder();
            if (questOrder != null)
            {
                foreach (var entry in all)
                {
                    if (entry.Order == questOrder)
                    {
                        return entry;
                    }
                }

                // The quest holds the order but the dictionary did not contain it; still use it
                // unless its town is hostile.
                var owner = questOrder.OrderOwner;
                var town = owner?.CurrentSettlement?.Town;
                if (town != null && !HostileSettlementGuard.IsHostileToPlayer(town.Settlement))
                {
                    return new OrderRef
                    {
                        Town = town,
                        Order = questOrder,
                        IsCustom = true,
                        TemplateId = ReadTemplateId(questOrder),
                        OwnerName = SafeHeroName(owner),
                        OwnerOccupation = SafeOccupation(owner),
                        TownName = SafeSettlementName(town.Settlement)
                    };
                }
            }

            return all
                .Where(e => string.Equals(e.TemplateId, DaggerTemplateId, StringComparison.OrdinalIgnoreCase))
                .OrderByDescending(e => e.IsCustom)
                .ThenBy(e => e.TownName, StringComparer.OrdinalIgnoreCase)
                .FirstOrDefault();
        }

        private static List<OrderRef> EnumerateOrders(CraftingCampaignBehavior behavior, out string detail)
        {
            detail = null;
            var list = new List<OrderRef>();
            try
            {
                var ordersByTown = GetMember(behavior, "CraftingOrders") as IEnumerable;
                if (ordersByTown == null)
                {
                    detail = "CraftingOrders not available";
                    return list;
                }

                foreach (var townEntry in ordersByTown)
                {
                    var town = GetMember(townEntry, "Key") as Town;
                    var slots = GetMember(townEntry, "Value");
                    if (town == null || slots == null)
                    {
                        continue;
                    }

                    var townOrders = new List<Tuple<CraftingOrder, bool>>();
                    var slotArray = GetMember(slots, "Slots") as IEnumerable;
                    if (slotArray != null)
                    {
                        foreach (var slotOrder in slotArray)
                        {
                            if (slotOrder is CraftingOrder order)
                            {
                                townOrders.Add(Tuple.Create(order, false));
                            }
                        }
                    }

                    var customOrders = GetMember(slots, "CustomOrders") as IEnumerable;
                    if (customOrders != null)
                    {
                        foreach (var customOrder in customOrders)
                        {
                            if (customOrder is CraftingOrder order)
                            {
                                townOrders.Add(Tuple.Create(order, true));
                            }
                        }
                    }

                    foreach (var pair in townOrders)
                    {
                        try
                        {
                            var order = pair.Item1;
                            var owner = order.OrderOwner;
                            list.Add(new OrderRef
                            {
                                Town = town,
                                Order = order,
                                IsCustom = pair.Item2,
                                TemplateId = ReadTemplateId(order),
                                OwnerName = SafeHeroName(owner),
                                OwnerOccupation = SafeOccupation(owner),
                                TownName = SafeSettlementName(town.Settlement)
                            });
                        }
                        catch
                        {
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                detail = ex.Message;
            }

            detail = detail ?? ("orders=" + list.Count);
            return list;
        }

        private static string ReadTemplateId(CraftingOrder order)
        {
            try
            {
                var template = order?.WeaponDesignTemplate?.Template
                    ?? order?.PreCraftedWeaponDesignItem?.WeaponDesign?.Template;
                return template?.StringId ?? template?.TemplateName?.ToString() ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        // ------------------------------------------------------------------
        // Quest state
        // ------------------------------------------------------------------

        private sealed class QuestInfo
        {
            public object Quest { get; set; }
            public string Title { get; set; }
            public string GiverName { get; set; }
            public int Requested { get; set; }
            public int Completed { get; set; }
            public bool Ongoing { get; set; }
            public CraftingOrder CurrentOrder { get; set; }
        }

        private static QuestInfo FindDaggerQuest()
        {
            try
            {
                var questManager = Campaign.Current?.QuestManager;
                var quests = GetMember(questManager, "Quests") as IEnumerable;
                if (quests == null)
                {
                    return null;
                }

                foreach (var quest in quests)
                {
                    if (quest == null)
                    {
                        continue;
                    }

                    var typeName = quest.GetType().FullName ?? string.Empty;
                    if (typeName.IndexOf("GangLeaderNeedsSpecialWeapons", StringComparison.OrdinalIgnoreCase) < 0)
                    {
                        continue;
                    }

                    var giver = GetMember(quest, "QuestGiver") as Hero ?? GetMember(quest, "_questGiver") as Hero;
                    return new QuestInfo
                    {
                        Quest = quest,
                        Title = (GetMember(quest, "Title") ?? GetMember(quest, "QuestTitle"))?.ToString() ?? "Special Weapon Order",
                        GiverName = SafeHeroName(giver),
                        Requested = ReadInt(GetMember(quest, "_numberOfDaggersRequested")),
                        Completed = ReadInt(GetMember(quest, "_completedCraftingOrders")),
                        Ongoing = ReadBool(GetMember(quest, "IsOngoing")),
                        CurrentOrder = GetMember(quest, "_currentCraftingOrder") as CraftingOrder
                    };
                }
            }
            catch
            {
            }

            return null;
        }

        private static CraftingOrder GetQuestCurrentOrder()
        {
            return FindDaggerQuest()?.CurrentOrder;
        }

        // ------------------------------------------------------------------
        // Travel to the order town on the native map (no teleport)
        // ------------------------------------------------------------------

        private static bool TryStartTravelToOrderTown(OrderRef target, out string detail)
        {
            detail = null;
            var settlement = target?.Town?.Settlement;
            if (settlement == null)
            {
                detail = "order town unavailable";
                return false;
            }

            if (HostileSettlementGuard.IsHostileToPlayer(settlement))
            {
                detail = "order town " + SafeSettlementName(settlement) + " is hostile (faction at war with you); no town options there";
                return false;
            }

            var party = MobileParty.MainParty;
            if (party == null)
            {
                detail = "main party unavailable";
                return false;
            }

            if (party.CurrentSettlement != null)
            {
                var steps = new List<AssistiveTravelStep>();
                SettlementLeaveHelper.TryLeaveTown(steps, out _, out _, out _);
                GameSessionState.Refresh();
            }

            if (!AutoTravelService.TryStartTravelToSettlement(settlement, CompleteDaggerOrderCommand, out detail, null))
            {
                detail = "auto=" + (detail ?? AutoTravelService.LastFailReason ?? "unknown");
                return false;
            }

            CampaignClockResumeHelper.EnsureClockRunning(CompleteDaggerOrderCommand);
            try
            {
                Campaign.Current.TimeControlMode = CampaignTimeControlMode.UnstoppableFastForward;
            }
            catch
            {
            }

            return true;
        }

        // ------------------------------------------------------------------
        // Design search + crafting + delivery
        // ------------------------------------------------------------------

        private sealed class EvalResult
        {
            public bool Ok { get; set; }
            public float Margin { get; set; }
            public float CraftedSum { get; set; }
            public float RequiredSum { get; set; }
            public bool SwingOk { get; set; }
            public bool ThrustOk { get; set; }
        }

        private sealed class DesignChoice
        {
            public WeaponDesign Design { get; set; }
            public EvalResult Eval { get; set; }
            public int[] Scales { get; set; }
            public string[] PieceIds { get; set; }
            public string[] PieceNames { get; set; }
            public string SemanticTitle { get; set; }
            public int Difficulty { get; set; }
            public int PreviewValue { get; set; }
            public int CombosTried { get; set; }
            public List<string> UnlockedPieces { get; set; } = new List<string>();
            public List<string> MissingPieces { get; set; } = new List<string>();
        }

        private static bool TryCraftAndDeliver(OrderRef target, CraftingCampaignBehavior behavior, string source, out string detail)
        {
            detail = null;
            var order = target?.Order;
            var town = target?.Town;
            var template = order?.WeaponDesignTemplate?.Template
                ?? order?.PreCraftedWeaponDesignItem?.WeaponDesign?.Template;
            if (order == null || town == null || template == null)
            {
                detail = "order or template unavailable";
                return false;
            }

            // 1) Pick the smith: highest smithing skill among party heroes who can take this order
            //    and still have stamina above the lock.
            var heroes = CompanionSmithingQueueService.GetSmithyAvailableHeroes()
                .Where(h => h != null)
                .OrderByDescending(SafeCraftingSkill)
                .ToList();
            Hero hero = null;
            var heroNotes = new List<string>();
            foreach (var candidate in heroes)
            {
                var skill = SafeCraftingSkill(candidate);
                int stamina;
                int maxStamina;
                if (!(SmithingStaminaReader.TryPeekStamina(candidate, out stamina, out maxStamina, out _)
                    || SmithingStaminaReader.TryReadStamina(candidate, out stamina, out maxStamina)))
                {
                    heroNotes.Add(SafeHeroName(candidate) + ":stamina_unknown");
                    continue;
                }

                if (stamina <= 10)
                {
                    heroNotes.Add(SafeHeroName(candidate) + ":stamina=" + stamina);
                    continue;
                }

                bool available;
                try
                {
                    available = order.IsOrderAvailableForHero(candidate);
                }
                catch
                {
                    available = true;
                }

                if (!available)
                {
                    heroNotes.Add(SafeHeroName(candidate) + ":skill=" + skill + "_too_low_for_order");
                    continue;
                }

                hero = candidate;
                break;
            }

            if (hero == null)
            {
                detail = "no smith can take the order (" + string.Join(", ", heroNotes) + ")";
                return false;
            }

            // 2) Search the best unlocked design + slider scales for the order.
            var choice = FindBestDesign(order, template, behavior, hero, out var designDetail);
            if (choice == null)
            {
                detail = designDetail ?? "no valid dagger design found";
                return false;
            }

            if (!choice.Eval.Ok)
            {
                detail = "no unlocked dagger design satisfies the client yet (best margin=" +
                    choice.Eval.Margin.ToString("0.##", CultureInfo.InvariantCulture) + "; " + designDetail + ")";
                return false;
            }

            // 3) Check materials and stamina for the chosen design.
            var smithingModel = Campaign.Current.Models?.SmithingModel;
            if (smithingModel == null)
            {
                detail = "SmithingModel unavailable";
                return false;
            }

            var costs = smithingModel.GetSmithingCostsForWeaponDesign(choice.Design);
            var roster = MobileParty.MainParty?.ItemRoster;
            if (costs != null && roster != null)
            {
                var limit = Math.Min(costs.Length, (int)CraftingMaterials.NumCraftingMats);
                for (var i = 0; i < limit; i++)
                {
                    if (costs[i] >= 0)
                    {
                        continue;
                    }

                    var material = smithingModel.GetCraftingMaterialItem((CraftingMaterials)i);
                    if (material == null)
                    {
                        continue;
                    }

                    var have = roster.GetItemNumber(material);
                    if (have + costs[i] < 0)
                    {
                        detail = "not enough " + (material.Name?.ToString() ?? material.StringId) + " (need " + (-costs[i]) + ", have " + have + ")";
                        return false;
                    }
                }
            }

            var preview = BuildPreviewItem(choice.Design, template, heroCulture(hero));
            if (preview != null)
            {
                var energy = smithingModel.GetEnergyCostForSmithing(preview, hero);
                var staminaNow = behavior.GetHeroCraftingStamina(hero);
                if (staminaNow < energy)
                {
                    detail = SafeHeroName(hero) + " has " + staminaNow + " stamina; crafting needs " + energy;
                    return false;
                }
            }

            // 4) Craft through the native crafting-order path so the item-authorship postfix,
            //    stamina, material and XP rules all run as in the vanilla smithy. The semantic
            //    metadata title is applied to the design and crafting logic BEFORE the craft
            //    finishes (the same slot the UI fills through the naming box before Done).
            var semanticTitle = string.IsNullOrWhiteSpace(choice.SemanticTitle)
                ? ForgeDesignDoctrine.BuildSemanticOrderTitle(
                    template.TemplateName?.ToString(),
                    SafeHeroName(order.OrderOwner),
                    new List<string>(),
                    choice.PieceNames ?? new string[0],
                    choice.Scales ?? new int[0])
                : choice.SemanticTitle;
            var itemName = new TextObject(semanticTitle);
            var logic = CreateCraftingLogic(template, choice.Design, heroCulture(hero), itemName);
            if (logic == null)
            {
                detail = "cannot create crafting logic";
                return false;
            }

            var modifier = smithingModel.GetCraftedWeaponModifier(choice.Design, hero);
            behavior.SetCurrentItemModifier(modifier);

            var craftingState = new CraftingState();
            craftingState.InitializeLogic(logic);
            var manager = GameStateManager.Current ?? Game.Current?.GameStateManager;
            var statesField = typeof(GameStateManager).GetField("_gameStates", BindingFlags.Instance | BindingFlags.NonPublic);
            var states = statesField?.GetValue(manager) as IList;
            if (states == null)
            {
                detail = "GameStateManager state list unavailable";
                return false;
            }

            ItemObject crafted = null;
            states.Add(craftingState);
            try
            {
                crafted = behavior.CreateCraftedWeaponInCraftingOrderMode(hero, order, choice.Design);
            }
            catch (Exception ex)
            {
                detail = "crafting failed: " + (ex.InnerException?.Message ?? ex.Message);
                return false;
            }
            finally
            {
                states.Remove(craftingState);
            }

            if (crafted == null)
            {
                detail = "crafting returned no item";
                return false;
            }

            // 5) Evaluate the client's verdict and deliver through the native CompleteOrder call.
            bool isSucceed;
            TextObject remark;
            TextObject result;
            int finalReward;
            behavior.GetOrderResult(order, crafted, out isSucceed, out remark, out result, out finalReward);
            var completedUtc = DateTime.UtcNow.ToString("o");
            var orderOwnerName = SafeHeroName(order.OrderOwner);
            var orderTitle = crafted.Name?.ToString() ?? "crafted weapon";

            behavior.CompleteOrder(town, order, crafted, hero);

            detail =
                "crafted " + orderTitle + " for " + orderOwnerName +
                "; pieces=" + string.Join("/", choice.PieceNames) +
                "; scales=" + string.Join("/", choice.Scales) +
                "; margin=" + choice.Eval.Margin.ToString("0.##", CultureInfo.InvariantCulture) +
                "; satisfied=" + isSucceed +
                "; reward=" + finalReward +
                "; smith=" + SafeHeroName(hero) + " (Smithing " + SafeCraftingSkill(hero) + ")";

            DebugLogger.Test("[TBG ORDER] complete: " + detail, showInGame: false);
            WriteReport("completed", source, new DeliveryRecord
            {
                AtUtc = completedUtc,
                Town = SafeSettlementName(town.Settlement),
                Client = orderOwnerName,
                Occupation = target.OwnerOccupation,
                IsCustom = target.IsCustom,
                Title = orderTitle,
                SemanticTitle = semanticTitle,
                Smith = SafeHeroName(hero),
                SmithLevel = SafeCraftingSkill(hero),
                Pieces = string.Join("/", choice.PieceNames),
                Scales = string.Join("/", choice.Scales),
                CraftedSum = choice.Eval.CraftedSum,
                RequiredSum = choice.Eval.RequiredSum,
                Margin = choice.Eval.Margin,
                Satisfied = isSucceed,
                ResultText = result?.ToString(),
                Remark = remark?.ToString(),
                Reward = finalReward,
                Difficulty = choice.Difficulty,
                CombosTried = choice.CombosTried
            }, detail);

            InGameNotice.Success(
                ModDisplay.CompactLine(
                    "Crafting Orders",
                    (isSucceed ? "client satisfied: " : "delivered: ") + orderTitle + " for " + orderOwnerName + " (+" + finalReward + " gold)"));
            return true;
        }

        private static BasicCultureObject heroCulture(Hero hero)
        {
            try
            {
                return Settlement.CurrentSettlement?.Culture ?? hero?.Culture ?? Hero.MainHero?.Culture;
            }
            catch
            {
                return null;
            }
        }

        private static Crafting CreateCraftingLogic(CraftingTemplate template, WeaponDesign design, BasicCultureObject culture, TextObject name)
        {
            try
            {
                var logic = new Crafting(template, culture, name);
                logic.Init();
                var flags = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
                var designProp = typeof(Crafting).GetProperty("CurrentWeaponDesign", flags);
                designProp?.SetValue(logic, design);
                var groupProp = typeof(Crafting).GetProperty("CurrentItemModifierGroup", flags);
                groupProp?.SetValue(logic, template.ItemModifierGroup);
                logic.ReIndex(true);
                return logic;
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG ORDER] CreateCraftingLogic failed: " + ex.Message, showInGame: false);
                return null;
            }
        }

        private static ItemObject BuildPreviewItem(WeaponDesign design, CraftingTemplate template, BasicCultureObject culture)
        {
            try
            {
                ItemObject item = null;
                var name = new TextObject("{=uZhHh7pm}Crafted {CURR_TEMPLATE_NAME}");
                name.SetTextVariable("CURR_TEMPLATE_NAME", template.TemplateName);
                Crafting.GenerateItem(design, name, culture, template.ItemModifierGroup, ref item, null);
                return item;
            }
            catch
            {
                return null;
            }
        }

        // Per-stat metadata chips for the semantic title: crafted value / required value for
        // every stat the client order lists (for example "SwingCut 34/28").
        private static List<string> BuildOrderStatChips(CraftingOrder order, ItemObject preview)
        {
            var chips = new List<string>();
            try
            {
                var requiredItem = order?.PreCraftedWeaponDesignItem;
                if (requiredItem != null && preview != null)
                {
                    var requiredStats = order.GetStatDataForItem(requiredItem, out _);
                    var craftedStats = order.GetStatDataForItem(preview, out _);
                    if (requiredStats != null && craftedStats != null)
                    {
                        foreach (var required in requiredStats)
                        {
                            float craftedValue = 0f;
                            foreach (var candidate in craftedStats)
                            {
                                if (candidate.Type == required.Type)
                                {
                                    craftedValue = candidate.CurValue;
                                    break;
                                }
                            }

                            chips.Add(ForgeDesignDoctrine.BuildStatChip(
                                ForgeDesignDoctrine.StatLabel(required.Type.ToString()), craftedValue, required.CurValue));
                        }
                    }
                }
            }
            catch
            {
            }

            return chips;
        }

        private static EvalResult EvaluateDesign(CraftingOrder order, CraftingTemplate template, BasicCultureObject culture, WeaponDesignElement[] elements, out ItemObject preview)
        {
            preview = null;
            try
            {
                var name = new TextObject("{=uZhHh7pm}Crafted {CURR_TEMPLATE_NAME}");
                name.SetTextVariable("CURR_TEMPLATE_NAME", template.TemplateName);
                var clones = new WeaponDesignElement[elements.Length];
                for (var i = 0; i < elements.Length; i++)
                {
                    clones[i] = elements[i]?.GetCopy() ?? WeaponDesignElement.GetInvalidPieceForType((CraftingPiece.PieceTypes)i);
                }

                var design = new WeaponDesign(template, name, clones, template.StringId + "_eval");
                preview = BuildPreviewItem(design, template, culture);
                if (preview == null)
                {
                    return new EvalResult { Ok = false, Margin = -99999f };
                }

                order.CheckForBonusesAndPenalties(preview, null, out var craftedSum, out var requiredSum, out var thrustOk, out var swingOk);
                var ok = craftedSum >= requiredSum && thrustOk && swingOk;
                return new EvalResult
                {
                    Ok = ok,
                    Margin = craftedSum - requiredSum,
                    CraftedSum = craftedSum,
                    RequiredSum = requiredSum,
                    SwingOk = swingOk,
                    ThrustOk = thrustOk
                };
            }
            catch
            {
                return new EvalResult { Ok = false, Margin = -99999f };
            }
        }

        private static float Score(EvalResult eval)
        {
            if (eval == null)
            {
                return -99999f;
            }

            return (eval.Ok ? 100000f : 0f) + eval.Margin;
        }

        private static DesignChoice FindBestDesign(CraftingOrder order, CraftingTemplate template, CraftingCampaignBehavior behavior, Hero hero, out string detail)
        {
            detail = null;
            var culture = heroCulture(hero);
            var name = new TextObject("{=uZhHh7pm}Crafted {CURR_TEMPLATE_NAME}");
            name.SetTextVariable("CURR_TEMPLATE_NAME", template.TemplateName);

            var pieceTypes = new List<CraftingPiece.PieceTypes>();
            if (template.BuildOrders != null)
            {
                foreach (var buildOrder in template.BuildOrders)
                {
                    if (!pieceTypes.Contains(buildOrder.PieceType))
                    {
                        pieceTypes.Add(buildOrder.PieceType);
                    }
                }
            }

            if (pieceTypes.Count == 0)
            {
                detail = "template has no build orders";
                return null;
            }

            var choice = new DesignChoice();
            var slotCandidates = new List<List<CraftingPiece>>();
            var slotTypeIndexes = new List<int>();
            var unlockedAll = new List<string>();
            var missingAll = new List<string>();

            foreach (var pieceType in pieceTypes)
            {
                slotTypeIndexes.Add((int)pieceType);
                var candidates = new List<CraftingPiece>();
                var unlocked = new List<CraftingPiece>();
                foreach (var piece in template.Pieces)
                {
                    if (piece == null || !piece.IsValid || piece.PieceType != pieceType || piece.IsHiddenOnDesigner)
                    {
                        continue;
                    }

                    bool isOpened;
                    try
                    {
                        isOpened = behavior.IsOpened(piece, template);
                    }
                    catch
                    {
                        isOpened = piece.IsGivenByDefault;
                    }

                    if (isOpened)
                    {
                        unlocked.Add(piece);
                    }
                    else
                    {
                        missingAll.Add(piece.Name?.ToString() ?? piece.StringId);
                    }
                }

                if (unlocked.Count == 0)
                {
                    detail = "no unlocked piece for slot " + pieceType + "; locked=" + string.Join(",", missingAll);
                    choice.MissingPieces = missingAll;
                    return null;
                }

                // Doctrine: the newest (highest-tier) part is not always the best part.
                // Operator evidence 2026-12-29: the older Faceted Oval Dagger Guard gave
                // Swing Cut Damage 34 while the newer Broad-Armed Dagger Guard gave 32.
                // Rank every unlocked piece by its stat contribution to the order (damage
                // first), keep older parts in the candidate set up to MaxPiecesPerSlot, and
                // let the bounded full combination search pick the winner. Tier only breaks ties.
                candidates = unlocked
                    .OrderByDescending(p => OrderPieceContribution(p))
                    .ThenByDescending(p => p.PieceTier)
                    .ThenBy(p => p.StringId, StringComparer.Ordinal)
                    .Take(MaxPiecesPerSlot)
                    .ToList();

                slotCandidates.Add(candidates);
                unlockedAll.AddRange(unlocked.Select(p => (p.Name?.ToString() ?? p.StringId) + "(tier " + p.PieceTier + ")"));
                choice.UnlockedPieces = unlockedAll.Distinct().ToList();
                choice.MissingPieces = missingAll.Distinct().ToList();
            }

            // Enumerate piece combinations (bounded) and evaluate each at scale 100.
            var bestElements = (WeaponDesignElement[])null;
            var bestEval = (EvalResult)null;
            var bestPieceList = (CraftingPiece[])null;
            var combosTried = 0;
            var indexes = new int[slotCandidates.Count];

            // High-value reconciliation reuse: evaluate codified most-expensive specs for
            // this template first; the normal stat search still runs and can beat them.
            var seededCandidates = HighValueSpecificationService.BuildSeedCandidates(
                template,
                behavior,
                requireOpened: true,
                maxCandidates: 3);
            foreach (var seeded in seededCandidates)
            {
                if (seeded?.Elements == null
                    || seeded.Pieces == null
                    || seeded.Pieces.Length != slotCandidates.Count
                    || seeded.Pieces.Any(piece => piece == null))
                {
                    continue;
                }

                combosTried++;
                var seedEval = EvaluateDesign(order, template, culture, seeded.Elements, out _);
                if (bestEval == null || Score(seedEval) > Score(bestEval))
                {
                    bestEval = seedEval;
                    bestElements = seeded.Elements;
                    bestPieceList = seeded.Pieces;
                }
            }

            while (combosTried < MaxCombos)
            {
                var elements = new WeaponDesignElement[4];
                for (var s = 0; s < 4; s++)
                {
                    elements[s] = WeaponDesignElement.GetInvalidPieceForType((CraftingPiece.PieceTypes)s);
                }

                var pieces = new CraftingPiece[slotCandidates.Count];
                for (var s = 0; s < slotCandidates.Count; s++)
                {
                    var piece = slotCandidates[s][indexes[s]];
                    pieces[s] = piece;
                    elements[slotTypeIndexes[s]] = WeaponDesignElement.CreateUsablePiece(piece, 100);
                }

                combosTried++;
                var eval = EvaluateDesign(order, template, culture, elements, out _);
                if (bestEval == null || Score(eval) > Score(bestEval))
                {
                    bestEval = eval;
                    bestElements = elements;
                    bestPieceList = pieces;
                }

                var inc = slotCandidates.Count - 1;
                while (inc >= 0)
                {
                    indexes[inc]++;
                    if (indexes[inc] < slotCandidates[inc].Count)
                    {
                        break;
                    }

                    indexes[inc] = 0;
                    inc--;
                }

                if (inc < 0)
                {
                    break;
                }
            }

            if (bestElements == null || bestEval == null)
            {
                detail = "design evaluation failed";
                return null;
            }

            // Tune the sliders (piece scales) with coordinate ascent inside the safe slider range.
            var scales = new int[4];
            for (var s = 0; s < 4; s++)
            {
                scales[s] = bestElements[s] != null && bestElements[s].IsValid
                    ? (bestElements[s].ScalePercentage > 0 ? bestElements[s].ScalePercentage : 100)
                    : 0;
            }

            var scaleValues = new List<int>();
            for (var p = MinScalePercent; p <= MaxScalePercent; p += ScaleStep)
            {
                scaleValues.Add(p);
            }

            if (!scaleValues.Contains(100))
            {
                scaleValues.Add(100);
            }

            for (var pass = 0; pass < 2; pass++)
            {
                var improved = false;
                foreach (var slot in slotTypeIndexes)
                {
                    var original = scales[slot];
                    var localBest = original;
                    var localScore = Score(bestEval);
                    foreach (var p in scaleValues)
                    {
                        if (p == original)
                        {
                            continue;
                        }

                        var trial = (WeaponDesignElement[])bestElements.Clone();
                        trial[slot] = WeaponDesignElement.CreateUsablePiece(bestElements[slot].CraftingPiece, p);
                        var eval = EvaluateDesign(order, template, culture, trial, out _);
                        var score = Score(eval);
                        if (score > localScore + 0.0001f)
                        {
                            localScore = score;
                            localBest = p;
                            bestEval = eval;
                            improved = true;
                        }
                    }

                    if (localBest != original)
                    {
                        scales[slot] = localBest;
                        var updated = (WeaponDesignElement[])bestElements.Clone();
                        updated[slot] = WeaponDesignElement.CreateUsablePiece(bestElements[slot].CraftingPiece, localBest);
                        bestElements = updated;
                    }
                }

                if (!improved)
                {
                    break;
                }
            }

            // Final elements with the tuned scales.
            var finalElements = new WeaponDesignElement[4];
            for (var s = 0; s < 4; s++)
            {
                var element = bestElements[s];
                if (element == null || !element.IsValid)
                {
                    finalElements[s] = WeaponDesignElement.GetInvalidPieceForType((CraftingPiece.PieceTypes)s);
                }
                else
                {
                    finalElements[s] = WeaponDesignElement.CreateUsablePiece(element.CraftingPiece, scales[s] > 0 ? scales[s] : 100);
                }
            }

            var finalEval = EvaluateDesign(order, template, culture, finalElements, out var finalPreview);
            var difficulty = 0;
            try
            {
                var probeDesign = new WeaponDesign(template, name, finalElements, template.StringId + "_order");
                difficulty = Campaign.Current.Models.SmithingModel.CalculateWeaponDesignDifficulty(probeDesign);
            }
            catch
            {
            }

            choice.Eval = finalEval;
            choice.Scales = slotTypeIndexes.Select(i => scales[i] > 0 ? scales[i] : 100).ToArray();
            choice.PieceIds = bestPieceList.Select(p => p.StringId ?? string.Empty).ToArray();
            choice.PieceNames = bestPieceList.Select(p => p.Name?.ToString() ?? p.StringId ?? string.Empty).ToArray();

            // Semantic metadata title: client, per-stat crafted/required values, pieces and
            // Size slider scales. Built BEFORE crafting, so the title exists before Done.
            choice.SemanticTitle = ForgeDesignDoctrine.BuildSemanticOrderTitle(
                template.TemplateName?.ToString(),
                SafeHeroName(order.OrderOwner),
                BuildOrderStatChips(order, finalPreview),
                choice.PieceNames,
                choice.Scales);
            var semanticName = new TextObject(choice.SemanticTitle);
            choice.Design = new WeaponDesign(template, semanticName, finalElements, template.StringId + "_order");
            choice.Difficulty = difficulty;
            choice.PreviewValue = finalPreview?.Value ?? 0;
            choice.CombosTried = combosTried;
            detail =
                "combos=" + combosTried + "; pieces=" + string.Join("/", choice.PieceIds) +
                "; scales=" + string.Join("/", choice.Scales) +
                "; margin=" + finalEval.Margin.ToString("0.##", CultureInfo.InvariantCulture) +
                "; satisfied=" + finalEval.Ok +
                "; unlocked=[" + string.Join(",", choice.UnlockedPieces) + "]" +
                "; locked=[" + string.Join(",", choice.MissingPieces) + "]";
            return choice;
        }

        // ------------------------------------------------------------------
        // Report
        // ------------------------------------------------------------------

        private sealed class DeliveryRecord
        {
            public string AtUtc { get; set; }
            public string Town { get; set; }
            public string Client { get; set; }
            public string Occupation { get; set; }
            public bool IsCustom { get; set; }
            public string Title { get; set; }
            public string SemanticTitle { get; set; }
            public string Smith { get; set; }
            public int SmithLevel { get; set; }
            public string Pieces { get; set; }
            public string Scales { get; set; }
            public float CraftedSum { get; set; }
            public float RequiredSum { get; set; }
            public float Margin { get; set; }
            public bool Satisfied { get; set; }
            public string ResultText { get; set; }
            public string Remark { get; set; }
            public int Reward { get; set; }
            public int Difficulty { get; set; }
            public int CombosTried { get; set; }
        }

        private static readonly List<DeliveryRecord> Deliveries = new List<DeliveryRecord>();

        private static void WriteReport(string mode, string source, DeliveryRecord delivery, string detail)
        {
            try
            {
                if (delivery != null)
                {
                    Deliveries.Add(delivery);
                }

                var behavior = Campaign.Current?.GetCampaignBehavior<CraftingCampaignBehavior>();
                var orders = behavior != null ? EnumerateOrders(behavior, out _) : new List<OrderRef>();
                var quest = FindDaggerQuest();

                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": \"tbg.crafting-orders/v1\",");
                sb.AppendLine("  \"generatedUtc\": " + J(DateTime.UtcNow.ToString("o")) + ",");
                sb.AppendLine("  \"mode\": " + J(mode) + ",");
                sb.AppendLine("  \"source\": " + J(source) + ",");
                sb.AppendLine("  \"detail\": " + J(detail) + ",");
                sb.AppendLine("  \"pending\": " + B(_pending) + ",");
                sb.AppendLine("  \"reportFile\": " + J(ReportFileName) + ",");
                sb.AppendLine("  \"daggerMission\": {");
                if (quest != null)
                {
                    var giver = GetMember(quest.Quest, "QuestGiver") as Hero ?? GetMember(quest.Quest, "_questGiver") as Hero;
                    sb.AppendLine("    \"active\": " + B(quest.Ongoing) + ",");
                    sb.AppendLine("    \"title\": " + J(quest.Title) + ",");
                    sb.AppendLine("    \"questGiver\": " + J(quest.GiverName) + ",");
                    sb.AppendLine("    \"questGiverTown\": " + J(SafeSettlementName(giver?.CurrentSettlement)) + ",");
                    sb.AppendLine("    \"daggersRequested\": " + quest.Requested + ",");
                    sb.AppendLine("    \"daggersCompleted\": " + quest.Completed + ",");
                    sb.AppendLine("    \"awaitingReturn\": " + B(quest.Ongoing && quest.CurrentOrder == null && quest.Completed >= quest.Requested) + ",");
                    sb.AppendLine("    \"currentOrderTemplate\": " + J(quest.CurrentOrder != null ? ReadTemplateId(quest.CurrentOrder) : null));
                }
                else
                {
                    sb.AppendLine("    \"active\": false,");
                    sb.AppendLine("    \"title\": \"Special Weapon Order\",");
                    sb.AppendLine("    \"note\": \"no gang leader special weapon order quest is active\"");
                }

                sb.AppendLine("  },");
                sb.AppendLine("  \"heroes\": [");
                var heroes = CompanionSmithingQueueService.GetSmithyAvailableHeroes()
                    .Where(h => h != null)
                    .OrderByDescending(SafeCraftingSkill)
                    .ToList();
                for (var i = 0; i < heroes.Count; i++)
                {
                    var hero = heroes[i];
                    int stamina = 0;
                    int maxStamina = 0;
                    SmithingStaminaReader.TryPeekStamina(hero, out stamina, out maxStamina, out _);
                    sb.AppendLine(
                        "    { \"name\": " + J(SafeHeroName(hero)) +
                        ", \"craftingSkill\": " + SafeCraftingSkill(hero) +
                        ", \"stamina\": " + stamina +
                        ", \"maxStamina\": " + maxStamina +
                        ", \"isMainHero\": " + B(hero == Hero.MainHero) + " }" + (i < heroes.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"orders\": [");
                for (var i = 0; i < orders.Count; i++)
                {
                    var entry = orders[i];
                    var order = entry.Order;
                    sb.AppendLine("    {");
                    sb.AppendLine("      \"town\": " + J(entry.TownName) + ",");
                    sb.AppendLine("      \"template\": " + J(entry.TemplateId) + ",");
                    sb.AppendLine("      \"owner\": " + J(entry.OwnerName) + ",");
                    sb.AppendLine("      \"occupation\": " + J(entry.OwnerOccupation) + ",");
                    sb.AppendLine("      \"isCustomQuestOrder\": " + B(entry.IsCustom) + ",");
                    sb.AppendLine("      \"difficultyLevel\": " + ReadInt(GetMember(order, "DifficultyLevel")) + ",");
                    sb.AppendLine("      \"orderDifficulty\": " + F(ReadFloat(GetMember(order, "OrderDifficulty"))) + ",");
                    sb.AppendLine("      \"baseGoldReward\": " + ReadInt(GetMember(order, "BaseGoldReward")) + ",");
                    sb.AppendLine("      \"requiredStats\": {");
                    try
                    {
                        var required = order.PreCraftedWeaponDesignItem;
                        if (required != null)
                        {
                            var stats = order.GetStatDataForItem(required, out _);
                            for (var s = 0; s < stats.Count; s++)
                            {
                                var stat = stats[s];
                                sb.AppendLine(
                                    "        " + J(stat.Type.ToString()) + ": { \"required\": " + F(stat.CurValue) + ", \"max\": " + F(stat.MaxValue) + " }" +
                                    (s < stats.Count - 1 ? "," : string.Empty));
                            }
                        }
                    }
                    catch
                    {
                    }

                    sb.AppendLine("      },");
                    sb.AppendLine("      \"referencePieces\": " + J(DescribeDesign(order.WeaponDesignTemplate)));
                    sb.AppendLine(i < orders.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"deliveries\": [");
                for (var i = 0; i < Deliveries.Count; i++)
                {
                    var d = Deliveries[i];
                    sb.AppendLine("    {");
                    sb.AppendLine("      \"atUtc\": " + J(d.AtUtc) + ",");
                    sb.AppendLine("      \"town\": " + J(d.Town) + ",");
                    sb.AppendLine("      \"client\": " + J(d.Client) + ",");
                    sb.AppendLine("      \"occupation\": " + J(d.Occupation) + ",");
                    sb.AppendLine("      \"isCustomQuestOrder\": " + B(d.IsCustom) + ",");
                    sb.AppendLine("      \"title\": " + J(d.Title) + ",");
                    sb.AppendLine("      \"semanticTitle\": " + J(d.SemanticTitle) + ",");
                    sb.AppendLine("      \"smith\": " + J(d.Smith) + ",");
                    sb.AppendLine("      \"smithLevel\": " + d.SmithLevel + ",");
                    sb.AppendLine("      \"pieces\": " + J(d.Pieces) + ",");
                    sb.AppendLine("      \"scales\": " + J(d.Scales) + ",");
                    sb.AppendLine("      \"craftedStatsSum\": " + F(d.CraftedSum) + ",");
                    sb.AppendLine("      \"requiredStatsSum\": " + F(d.RequiredSum) + ",");
                    sb.AppendLine("      \"margin\": " + F(d.Margin) + ",");
                    sb.AppendLine("      \"satisfied\": " + B(d.Satisfied) + ",");
                    sb.AppendLine("      \"resultText\": " + J(d.ResultText) + ",");
                    sb.AppendLine("      \"remark\": " + J(d.Remark) + ",");
                    sb.AppendLine("      \"rewardGold\": " + d.Reward + ",");
                    sb.AppendLine("      \"difficulty\": " + d.Difficulty + ",");
                    sb.AppendLine("      \"combosTried\": " + d.CombosTried);
                    sb.AppendLine(i < Deliveries.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"research\": {");
                sb.AppendLine("    \"template\": " + J(_researchTemplateId) + ",");
                sb.AppendLine("    \"runs\": " + _researchRuns + ",");
                sb.AppendLine("    \"crafted\": " + _researchCrafted + ",");
                sb.AppendLine("    \"smelted\": " + _researchSmelted + ",");
                sb.AppendLine("    \"unlockedParts\": " + JsonStringArray(ResearchUnlocked.Distinct()) + ",");
                sb.AppendLine("    \"satisfiableNow\": " + B(_researchSatisfiable) + ",");
                sb.AppendLine("    \"queuedDaggers\": " + ResearchCraftedItems.Count + ",");
                sb.AppendLine("    \"lastDetail\": " + J(_researchLastDetail));
                sb.AppendLine("  }");
                sb.AppendLine("}");
                File.WriteAllText(ReportPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG ORDER] report write failed: " + ex.Message, showInGame: false);
            }
        }

        private static string DescribeDesign(WeaponDesign design)
        {
            if (design == null || design.UsedPieces == null)
            {
                return string.Empty;
            }

            var parts = new List<string>();
            foreach (var element in design.UsedPieces)
            {
                if (element == null || !element.IsValid || element.CraftingPiece == null)
                {
                    continue;
                }

                parts.Add((element.CraftingPiece.Name?.ToString() ?? element.CraftingPiece.StringId) +
                    " [" + element.CraftingPiece.StringId + ", tier " + element.CraftingPiece.PieceTier + ", scale " + element.ScalePercentage + "]");
            }

            return string.Join("; ", parts);
        }

        // ------------------------------------------------------------------
        // Helpers
        // ------------------------------------------------------------------

        private static int SafeCraftingSkill(Hero hero)
        {
            try
            {
                return hero != null ? hero.GetSkillValue(DefaultSkills.Crafting) : 0;
            }
            catch
            {
                return 0;
            }
        }

        private static string SafeHeroName(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? (hero?.StringId ?? "unknown") : name;
            }
            catch
            {
                return "unknown";
            }
        }

        private static string SafeOccupation(Hero hero)
        {
            try
            {
                return hero?.Occupation.ToString() ?? "Unknown";
            }
            catch
            {
                return "Unknown";
            }
        }

        private static string SafeSettlementName(Settlement settlement)
        {
            try
            {
                return settlement?.Name?.ToString() ?? settlement?.StringId ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        private static object GetMember(object target, string name)
        {
            if (target == null || string.IsNullOrEmpty(name))
            {
                return null;
            }

            try
            {
                var type = target.GetType();
                var property = type.GetProperty(name, BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                if (property != null && property.GetIndexParameters().Length == 0)
                {
                    return property.GetValue(target);
                }

                var field = type.GetField(name, BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                return field?.GetValue(target);
            }
            catch
            {
                return null;
            }
        }

        private static int ReadInt(object value)
        {
            if (value == null)
            {
                return 0;
            }

            try
            {
                return Convert.ToInt32(value);
            }
            catch
            {
                return 0;
            }
        }

        private static float ReadFloat(object value)
        {
            if (value == null)
            {
                return 0f;
            }

            try
            {
                return Convert.ToSingle(value);
            }
            catch
            {
                return 0f;
            }
        }

        private static bool ReadBool(object value)
        {
            if (value == null)
            {
                return false;
            }

            try
            {
                return Convert.ToBoolean(value);
            }
            catch
            {
                return false;
            }
        }

        private static string J(string value)
        {
            if (value == null)
            {
                return "null";
            }

            return "\"" + value
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n") + "\"";
        }

        private static string F(float value)
        {
            if (float.IsNaN(value) || float.IsInfinity(value))
            {
                return "0";
            }

            return value.ToString("0.###", CultureInfo.InvariantCulture);
        }

        private static string B(bool value)
        {
            return value ? "true" : "false";
        }
    }
}
