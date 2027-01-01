using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.MapTrade;
using BlacksmithGuild.Smithing;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.GameState;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Deterministic named weapon price ladder lifecycle (Strangler replacement for manual
    /// blacksmithing of trade weapons). Forges one weapon for each ladder price point
    /// (3k, 5k, 10k, 20k, 30k, then +10k steps) and sets its semantic title BEFORE the
    /// craft finishes:
    ///
    ///   Guild Edge 5K | Worth 5120 | Provenance: Mod forged by &lt;Hero&gt; (Smithing &lt;level&gt;)
    ///
    /// The title embeds the ladder worth, the appraised value, the authority that made it
    /// (Human, Agent or Mod) and, through the item authorship postfix, the maker hero and
    /// their smithing level.
    /// </summary>
    public static class LadderWeaponForgeService
    {
        public const string RunCommand = "ForgeNamedLadderNow";
        public const string ReportFileName = "BlacksmithGuild_NamedWeaponLadder.json";
        public const int DefaultForgeCeiling = 100000;

        private const int MaxPiecesPerSlot = 3;
        private const int MaxTemplateCombos = 12;
        private const int MaxPreviewEvals = 60;
        private const int MaxForgePerRun = 3;
        private static readonly int[] ScaleOptions = { 100, 140, 80, 120, 60 };

        public static string LastFailReason { get; private set; }

        public static string ReportPath => Path.Combine(BasePath.Name, ReportFileName);

        public static bool TryForgeNext(string provenance, out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    detail = "campaign is not ready; load a save first";
                    return false;
                }

                if (GameSessionState.IsMissionActiveForTrace())
                {
                    detail = "mission active";
                    return false;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                var smithingModel = Campaign.Current.Models?.SmithingModel;
                if (behavior == null || smithingModel == null)
                {
                    detail = "CraftingCampaignBehavior or SmithingModel unavailable";
                    return false;
                }

                var owned = ScanOwnedTargets();
                var target = 0;
                foreach (var candidate in NamedWeaponPriceLadder.Targets(DefaultForgeCeiling))
                {
                    if (!owned.ContainsKey(candidate) || owned[candidate] <= 0)
                    {
                        target = candidate;
                        break;
                    }
                }

                if (target <= 0)
                {
                    detail = "every ladder target up to " + (DefaultForgeCeiling / 1000) + "K already has a named weapon in the party";
                    return false;
                }

                var templateIds = TemplatePriority(target);
                var culture = heroCulture(null);
                var best = FindClosestDesign(behavior, templateIds, culture, target, out var bestPreview);
                if (best == null)
                {
                    detail = "no usable ladder design was evaluated for target " + target;
                    return false;
                }

                // Materials check for the chosen design.
                var probeDesign = new WeaponDesign(best.Template, new TextObject("Ladder Probe"), best.Elements, best.Template.StringId + "_ladder_probe");
                var costs = smithingModel.GetSmithingCostsForWeaponDesign(probeDesign);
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
                                " for the " + NamedWeaponPriceLadder.WeaponName(target) + " design (need " +
                                (-costs[i]) + ", have " + have + ")";
                            return false;
                        }
                    }
                }

                // Pick the highest-skill smith who can act.
                Hero hero = null;
                var heroes = CompanionSmithingQueueService.GetSmithyAvailableHeroes()
                    .Where(h => h != null)
                    .OrderByDescending(SafeCraftingSkill)
                    .ToList();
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

                    var energy = bestPreview != null ? smithingModel.GetEnergyCostForSmithing(bestPreview, candidate) : 0;
                    if (stamina < energy)
                    {
                        continue;
                    }

                    hero = candidate;
                    break;
                }

                if (hero == null)
                {
                    detail = "no smith with enough stamina to forge " + NamedWeaponPriceLadder.WeaponName(target);
                    return false;
                }

                // Semantic title BEFORE the craft finishes (the naming slot before Done).
                // Worth is native base value; Sells is the real settlement quote in this town.
                var previewValuation = WeaponValuationService.Describe(
                    bestPreview,
                    WeaponValuationService.CurrentTown(),
                    MobileParty.MainParty);
                var appraised = previewValuation.BaseValue > 0
                    ? previewValuation.BaseValue
                    : (bestPreview != null ? SafeValue(bestPreview) : 0);
                var baseTitle = NamedWeaponPriceLadder.BuildSemanticTitle(
                    target,
                    appraised,
                    provenance,
                    SafeHeroName(hero),
                    SafeCraftingSkill(hero),
                    previewValuation.SellPrice,
                    previewValuation.SettlementName);
                var name = new TextObject(baseTitle);
                var design = new WeaponDesign(best.Template, name, best.Elements, best.Template.StringId + "_ladder");
                var logic = CreateCraftingLogic(best.Template, design, heroCulture(hero), name);
                if (logic == null)
                {
                    detail = "cannot create crafting logic for the ladder weapon";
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

                ItemObject crafted;
                states.Add(craftingState);
                try
                {
                    crafted = behavior.CreateCraftedWeaponInFreeBuildMode(hero, design, modifier);
                }
                catch (Exception ex)
                {
                    detail = "free-build ladder craft failed: " + (ex.InnerException?.Message ?? ex.Message);
                    return false;
                }
                finally
                {
                    states.Remove(craftingState);
                }

                if (crafted == null)
                {
                    detail = "free-build ladder craft returned no item";
                    return false;
                }

                var finalTitle = crafted.Name?.ToString() ?? baseTitle;
                var finalValuation = WeaponValuationService.Describe(
                    crafted,
                    WeaponValuationService.CurrentTown(),
                    MobileParty.MainParty);
                detail = "forged " + NamedWeaponPriceLadder.WeaponName(target) + " (target " + target +
                    ", appraised " + appraised + ", final " + SafeValue(crafted) +
                    ", settlementSell " + finalValuation.SellPrice +
                    (finalValuation.SettlementName != null ? " at " + finalValuation.SettlementName : string.Empty) +
                    ") title=\"" + finalTitle +
                    "\" smith=" + SafeHeroName(hero) + " (Smithing " + SafeCraftingSkill(hero) + ")" +
                    " provenance=" + NamedWeaponPriceLadder.NormalizeProvenance(provenance) +
                    " delta=" + Math.Abs(appraised - target);
                LastFailReason = null;
                WriteReport(provenance, target, detail, hero, crafted);
                DebugLogger.Test("[TBG LADDER] " + detail, showInGame: false);
                GranularActivityService.Notify(
                    "Named Ladder",
                    "forged",
                    "Forged " + NamedWeaponPriceLadder.WeaponName(target) + " (worth " + SafeValue(crafted)
                        + ", sells " + finalValuation.SellPrice
                        + (finalValuation.SettlementName != null ? " at " + finalValuation.SettlementName : string.Empty)
                        + ") by " + SafeHeroName(hero) + ".",
                    TbgNotificationStyle.DefaultIconStyle,
                    "success");
                return true;
            }
            catch (Exception ex)
            {
                detail = "ladder forge exception: " + (ex.InnerException?.Message ?? ex.Message);
                LastFailReason = detail;
                DebugLogger.Test("[TBG LADDER] " + detail, showInGame: false);
                return false;
            }
        }

        public static bool RunNow(string source = RunCommand)
        {
            LastFailReason = null;
            try
            {
                GameSessionState.Refresh();
                var provenance = (source ?? string.Empty).IndexOf("Agent", StringComparison.OrdinalIgnoreCase) >= 0
                    ? NamedWeaponPriceLadder.ProvenanceAgent
                    : NamedWeaponPriceLadder.ProvenanceMod;
                var forged = 0;
                string lastDetail = null;
                for (var i = 0; i < MaxForgePerRun; i++)
                {
                    if (!TryForgeNext(provenance, out var detail))
                    {
                        lastDetail = detail;
                        break;
                    }

                    forged++;
                    lastDetail = detail;
                }

                WriteReport(provenance, 0, lastDetail, null, null);
                if (forged > 0)
                {
                    ForgeStatus.SetTest(RunCommand, "PASS", lastDetail);
                    InGameNotice.Success(ModDisplay.CompactLine("Named Ladder", "forged " + forged + " ladder weapon(s)."));
                    return true;
                }

                LastFailReason = lastDetail ?? "no ladder weapon was forged";
                ForgeStatus.SetTest(RunCommand, "BLOCKED", LastFailReason);
                DebugLogger.Test("[TBG LADDER] blocked: " + LastFailReason, showInGame: false);
                return false;
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                ForgeStatus.SetTest(RunCommand, "FAIL", ex.Message);
                DebugLogger.Test("[TBG LADDER] run failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        // ------------------------------------------------------------------
        // Bounded design search: pick the unlocked design whose native base value is closest
        // to the ladder target. The preview item's native Value is the base value; the town
        // sell quote is lower and is recorded separately in the title and report.
        // ------------------------------------------------------------------

        private sealed class LadderDesign
        {
            public CraftingTemplate Template { get; set; }
            public WeaponDesignElement[] Elements { get; set; }
            public int Target { get; set; }
            public int Appraised { get; set; }
        }

        private static LadderDesign FindClosestDesign(
            CraftingCampaignBehavior behavior,
            List<string> templateIds,
            BasicCultureObject culture,
            int target,
            out ItemObject bestPreview)
        {
            bestPreview = null;
            LadderDesign best = null;
            var bestScore = long.MaxValue;
            var evals = 0;

            var templates = new List<CraftingTemplate>();
            try
            {
                foreach (var template in CraftingTemplate.All)
                {
                    if (template != null && templateIds.Any(id => string.Equals(id, template.StringId, StringComparison.OrdinalIgnoreCase)))
                    {
                        templates.Add(template);
                    }
                }
            }
            catch
            {
            }

            if (templates.Count == 0)
            {
                try
                {
                    templates.AddRange(CraftingTemplate.All.Take(4));
                }
                catch
                {
                }
            }

            foreach (var template in templates)
            {
                if (evals >= MaxPreviewEvals)
                {
                    break;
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

                if (pieceTypes.Count == 0)
                {
                    continue;
                }

                var slotCandidates = new List<List<CraftingPiece>>();
                var slotTypeIndexes = new List<int>();
                var templateOk = true;
                foreach (var pieceType in pieceTypes)
                {
                    var unlocked = new List<CraftingPiece>();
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

                        if (opened)
                        {
                            unlocked.Add(piece);
                        }
                    }

                    if (unlocked.Count == 0)
                    {
                        templateOk = false;
                        break;
                    }

                    slotCandidates.Add(unlocked
                        .OrderByDescending(p => p.PieceTier)
                        .ThenByDescending(PieceStatScore)
                        .Take(MaxPiecesPerSlot)
                        .ToList());
                    slotTypeIndexes.Add((int)pieceType);
                }

                if (!templateOk)
                {
                    continue;
                }

                // High-value reconciliation reuse: codified most-expensive specifications
                // seed the ladder search before the bounded local combinations.
                var seedCandidates = HighValueSpecificationService.BuildSeedCandidates(
                    template,
                    behavior,
                    requireOpened: true,
                    maxCandidates: 3);
                foreach (var seed in seedCandidates)
                {
                    if (evals >= MaxPreviewEvals || seed?.Elements == null)
                    {
                        break;
                    }

                    evals++;
                    var seedPreview = PreviewValue(template, culture, seed.Elements, out var seedPreviewItem);
                    if (seedPreview <= 0)
                    {
                        continue;
                    }

                    long seedScore = Math.Abs((long)seedPreview - target);
                    if (seedPreview < target)
                    {
                        seedScore += 1000;
                    }

                    if (seedScore < bestScore)
                    {
                        bestScore = seedScore;
                        bestPreview = seedPreviewItem;
                        best = new LadderDesign
                        {
                            Template = template,
                            Elements = HighValueSpecificationService.CloneElements(seed.Elements),
                            Target = target,
                            Appraised = seedPreview
                        };
                    }
                }

                var indexes = new int[slotCandidates.Count];
                var combos = 0;
                while (combos < MaxTemplateCombos && evals < MaxPreviewEvals)
                {
                    var elements = new WeaponDesignElement[4];
                    for (var s = 0; s < 4; s++)
                    {
                        elements[s] = WeaponDesignElement.GetInvalidPieceForType((CraftingPiece.PieceTypes)s);
                    }

                    for (var s = 0; s < slotCandidates.Count; s++)
                    {
                        elements[slotTypeIndexes[s]] = WeaponDesignElement.CreateUsablePiece(slotCandidates[s][indexes[s]], 100);
                    }

                    combos++;
                    foreach (var scale in ScaleOptions)
                    {
                        if (evals >= MaxPreviewEvals)
                        {
                            break;
                        }

                        evals++;
                        var trial = new WeaponDesignElement[4];
                        for (var s = 0; s < 4; s++)
                        {
                            if (elements[s] == null || !elements[s].IsValid)
                            {
                                trial[s] = elements[s];
                            }
                            else
                            {
                                trial[s] = WeaponDesignElement.CreateUsablePiece(elements[s].CraftingPiece, scale);
                            }
                        }

                        var preview = PreviewValue(template, culture, trial, out var previewItem);
                        if (preview <= 0)
                        {
                            continue;
                        }

                        long score = Math.Abs((long)preview - target);
                        if (preview < target)
                        {
                            // Prefer a design at or above the ladder point when differences tie.
                            score += 1000;
                        }

                        if (score < bestScore)
                        {
                            bestScore = score;
                            bestPreview = previewItem;
                            best = new LadderDesign
                            {
                                Template = template,
                                Elements = trial,
                                Target = target,
                                Appraised = preview
                            };
                        }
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
            }

            return best;
        }

        private static int PreviewValue(
            CraftingTemplate template,
            BasicCultureObject culture,
            WeaponDesignElement[] elements,
            out ItemObject preview)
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

                var design = new WeaponDesign(template, name, clones, template.StringId + "_ladder_eval");
                preview = BuildPreviewItem(design, template, culture);
                return preview != null ? SafeValue(preview) : 0;
            }
            catch
            {
                return 0;
            }
        }

        private static List<string> TemplatePriority(int target)
        {
            if (target <= 5000)
            {
                return new List<string> { "Dagger", "OneHandedSword", "Mace" };
            }

            if (target <= 10000)
            {
                return new List<string> { "OneHandedSword", "TwoHandedSword", "Mace" };
            }

            if (target <= 20000)
            {
                return new List<string> { "TwoHandedSword", "OneHandedSword", "TwoHandedAxe" };
            }

            if (target <= 30000)
            {
                return new List<string> { "TwoHandedSword", "TwoHandedPolearm", "Pike" };
            }

            return new List<string> { "TwoHandedSword", "TwoHandedAxe", "TwoHandedMace", "TwoHandedPolearm", "Pike" };
        }

        private static long PieceStatScore(CraftingPiece piece)
        {
            if (piece == null)
            {
                return 0;
            }

            return (long)piece.SwingDamageBonus + piece.ThrustDamageBonus + piece.SwingSpeedBonus +
                piece.ThrustSpeedBonus + piece.HandlingBonus + piece.AccuracyBonus;
        }

        private static Dictionary<int, int> ScanOwnedTargets()
        {
            var counts = new Dictionary<int, int>();
            try
            {
                var roster = MobileParty.MainParty?.ItemRoster;
                if (roster == null)
                {
                    return counts;
                }

                for (var i = 0; i < roster.Count; i++)
                {
                    var element = roster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item == null || element.Amount <= 0)
                    {
                        continue;
                    }

                    var target = NamedWeaponPriceLadder.ParseTargetFromTitle(item.Name?.ToString());
                    if (target <= 0)
                    {
                        continue;
                    }

                    counts[target] = (counts.ContainsKey(target) ? counts[target] : 0) + element.Amount;
                }
            }
            catch
            {
            }

            return counts;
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
                DebugLogger.Test("[TBG LADDER] CreateCraftingLogic failed: " + ex.Message, showInGame: false);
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
                return hero?.Name?.ToString() ?? hero?.StringId ?? "unknown";
            }
            catch
            {
                return "unknown";
            }
        }

        private static int SafeValue(ItemObject item)
        {
            try
            {
                return item != null ? item.Value : 0;
            }
            catch
            {
                return 0;
            }
        }

        private static void WriteReport(string provenance, int target, string detail, Hero hero, ItemObject crafted)
        {
            try
            {
                var owned = ScanOwnedTargets();
                var items = new List<string>();
                try
                {
                    var roster = MobileParty.MainParty?.ItemRoster;
                    if (roster != null)
                    {
                        for (var i = 0; i < roster.Count; i++)
                        {
                            var element = roster.GetElementCopyAtIndex(i);
                            var item = element.EquipmentElement.Item;
                            if (item == null || element.Amount <= 0)
                            {
                                continue;
                            }

                            var title = item.Name?.ToString() ?? string.Empty;
                            if (!NamedWeaponPriceLadder.IsLadderWeaponTitle(title))
                            {
                                continue;
                            }

                            var itemValuation = WeaponValuationService.Describe(
                                item,
                                WeaponValuationService.CurrentTown(),
                                MobileParty.MainParty);
                            items.Add("{ \"title\": " + J(title) + ", \"value\": " + SafeValue(item) +
                                ", \"sellPrice\": " + itemValuation.SellPrice +
                                ", \"sellSettlement\": " + J(itemValuation.SettlementName) +
                                ", \"target\": " + NamedWeaponPriceLadder.ParseTargetFromTitle(title) +
                                ", \"count\": " + element.Amount + " }");
                        }
                    }
                }
                catch
                {
                }

                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": \"tbg.named-weapon-ladder/v1\",");
                sb.AppendLine("  \"generatedUtc\": " + J(DateTime.UtcNow.ToString("o")) + ",");
                sb.AppendLine("  \"provenance\": " + J(NamedWeaponPriceLadder.NormalizeProvenance(provenance)) + ",");
                sb.AppendLine("  \"lastTarget\": " + target + ",");
                sb.AppendLine("  \"lastDetail\": " + J(detail) + ",");
                sb.AppendLine("  \"lastHero\": " + J(hero != null ? SafeHeroName(hero) : null) + ",");
                sb.AppendLine("  \"lastHeroLevel\": " + (hero != null ? SafeCraftingSkill(hero) : 0) + ",");
                sb.AppendLine("  \"lastCraftedTitle\": " + J(crafted?.Name?.ToString()) + ",");
                var craftedValuation = WeaponValuationService.Describe(
                    crafted,
                    WeaponValuationService.CurrentTown(),
                    MobileParty.MainParty);
                sb.AppendLine("  \"lastCraftedValue\": " + SafeValue(crafted) + ",");
                sb.AppendLine("  \"lastCraftedSellPrice\": " + craftedValuation.SellPrice + ",");
                sb.AppendLine("  \"lastCraftedSettlement\": " + J(craftedValuation.SettlementName) + ",");
                sb.AppendLine("  \"valuationRule\": " + J(WeaponValuationService.Rule) + ",");
                sb.AppendLine("  \"targets\": [");
                var targets = NamedWeaponPriceLadder.Targets(DefaultForgeCeiling);
                for (var i = 0; i < targets.Count; i++)
                {
                    var t = targets[i];
                    var count = owned.ContainsKey(t) ? owned[t] : 0;
                    sb.AppendLine("    { \"target\": " + t + ", \"name\": " + J(NamedWeaponPriceLadder.WeaponName(t)) +
                        ", \"owned\": " + count + " }" + (i < targets.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"items\": [" + string.Join(", ", items) + "]");
                sb.AppendLine("}");
                var dir = Path.GetDirectoryName(ReportPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                File.WriteAllText(ReportPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG LADDER] report write failed: " + ex.Message, showInGame: false);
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
    }
}
