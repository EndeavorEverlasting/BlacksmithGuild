using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.MapEvents;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Party.PartyComponents;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.MapTrade
{
    /// <summary>
    /// All-inclusive kingdom trade circuit: deterministic village and town stops that keep the
    /// Smithy and the economy supplied. Villages are visited for hardwood and for food variety
    /// (each culture's food), and towns are visited for tools, jewelry, wine and oil. Owned
    /// safe towns that sit deep inside the player's kingdom receive caravans.
    ///
    /// The service is deterministic route code (Strangler): the loop asks for the next stop,
    /// travels there with the existing teleport-first travel path, buys with the native trade
    /// action chokepoint (MapTradeTradeActionReflection.TryExecuteBuy) and records everything
    /// in BlacksmithGuild_KingdomTradeCircuit.json.
    /// </summary>
    public static class KingdomTradeCircuitService
    {
        public const string RunCommand = "RunKingdomTradeCircuitNow";
        public const string DispatchCaravansCommand = "DispatchKingdomCaravansNow";
        public const string ReportFileName = "BlacksmithGuild_KingdomTradeCircuit.json";

        public const int HardwoodTarget = 12;
        public const int FoodVarietyTarget = 4;
        public const int SpecialtyTarget = 2;
        public const int CaravanCost = 15000;
        public const int DefaultCaravanCount = 1;

        private static readonly string[] SpecialtyIds = { "tools", "jewelry", "wine", "oil" };
        private static readonly string[] SpecialtyNames = { "tools", "jewelry", "wine", "oil" };

        private static readonly List<TradeCircuitStopRecord> _stops = new List<TradeCircuitStopRecord>();
        private static readonly List<CaravanDispatchRecord> _caravans = new List<CaravanDispatchRecord>();
        private static readonly HashSet<string> _visitedStops = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        // Round-robin cursor over the active needs. Hardwood is consumed into charcoal by the
        // smithing lifecycle almost every cycle, so a strict priority order would always return
        // the wood village and starve the food and specialty (tools, jewelry, wine, oil) stops.
        private static int _needCursor;

        public static string LastFailReason { get; private set; }

        public static string ReportPath => Path.Combine(BasePath.Name, ReportFileName);

        public static bool IsSpecialtyId(string id)
        {
            return !string.IsNullOrWhiteSpace(id) && SpecialtyIds.Any(s => string.Equals(s, id, StringComparison.OrdinalIgnoreCase));
        }

        /// <summary>
        /// Returns the next stop that supplies a current need: hardwood, a missing food type or
        /// a missing specialty good (tools, jewelry, wine, oil). Stops already visited in this
        /// circuit run are skipped. Falls back to a friendly town when needs are met.
        /// </summary>
        public static bool TryPickNextStop(MobileParty party, out Settlement stop, out string reason, bool includeFallback = true)
        {
            stop = null;
            reason = null;
            if (party == null)
            {
                return false;
            }

            var current = party.CurrentSettlement;
            var hardwood = CountItem(party, IsHardwood);
            var foodTypes = OwnedFoodNames(party);
            var needs = new List<KeyValuePair<Settlement, string>>();

            // 1. Wood villages for hardwood.
            if (hardwood < HardwoodTarget)
            {
                var village = NearestCandidate(party, current, s => s.IsVillage && HasItem(s, IsHardwood) && CountItem(s, IsHardwood) > 0);
                if (village != null)
                {
                    needs.Add(new KeyValuePair<Settlement, string>(village, "village hardwood (" + hardwood + "/" + HardwoodTarget + ")"));
                }
            }

            // 2. Villages for food variety.
            if (foodTypes.Count < FoodVarietyTarget)
            {
                var village = NearestCandidate(party, current, s => s.IsVillage && s.ItemRoster != null && RosterHasUnownedFood(s, party));
                if (village != null)
                {
                    needs.Add(new KeyValuePair<Settlement, string>(village, "village food (" + foodTypes.Count + "/" + FoodVarietyTarget + " types)"));
                }
            }

            // 3. Towns for tools, jewelry, wine and oil (each missing specialty is its own need).
            foreach (var id in SpecialtyIds)
            {
                var wanted = id;
                var have = CountItem(party, i => MatchesSpecialty(i, wanted));
                if (have >= SpecialtyTarget)
                {
                    continue;
                }

                var town = NearestCandidate(party, current, s => s.IsTown && HasItem(s, i => MatchesSpecialty(i, wanted)));
                if (town != null)
                {
                    needs.Add(new KeyValuePair<Settlement, string>(town, "town " + wanted + " (" + have + "/" + SpecialtyTarget + ")"));
                }
            }

            // Fair turn-taking: every active need is served in rotation, so a constant wood
            // shortage cannot block the food and town specialty stops.
            if (needs.Count > 0)
            {
                var pick = _needCursor % needs.Count;
                _needCursor = (pick + 1) % needs.Count;
                stop = needs[pick].Key;
                reason = needs[pick].Value;
                GranularActivityService.RouteStep(
                    "next_stop",
                    "next stop: " + (stop.IsVillage ? "village " : "town ") + (stop.Name?.ToString() ?? stop.StringId)
                        + " for " + reason,
                    stop.Name?.ToString() ?? stop.StringId,
                    stop.IsVillage ? "village" : "town",
                    reason);
                return true;
            }

            // 4. Fallback: nearest friendly town that has a trade good or a weapon.
            if (!includeFallback)
            {
                return false;
            }

            var fallback = NearestCandidate(party, current, s => s.IsTown && s.ItemRoster != null && s.ItemRoster.Count > 0);
            if (fallback != null)
            {
                stop = fallback;
                reason = "town trade stop";
                return true;
            }

            return false;
        }

        public static void ResetVisited()
        {
            _visitedStops.Clear();
            _needCursor = 0;
        }

        /// <summary>Settlement-level actions: buy the needed wood, food and specialty goods.</summary>
        public static bool TryHandleStop(Settlement settlement, out string detail)
        {
            detail = null;
            if (settlement == null || settlement.ItemRoster == null || MobileParty.MainParty == null)
            {
                detail = "settlement unavailable";
                return false;
            }

            if (HostileSettlementGuard.IsHostileToPlayer(settlement))
            {
                detail = "hostile settlement";
                return false;
            }

            var party = MobileParty.MainParty;
            var bought = 0;
            var record = new TradeCircuitStopRecord
            {
                AtUtc = DateTime.UtcNow.ToString("o"),
                Settlement = settlement.Name?.ToString() ?? settlement.StringId,
                Kind = settlement.IsVillage ? "Village" : "Town"
            };

            if (settlement.IsVillage)
            {
                var hardwood = CountItem(party, IsHardwood);
                if (hardwood < HardwoodTarget)
                {
                    bought += BuyFromSettlement(settlement, IsHardwood, Math.Min(8, HardwoodTarget - hardwood), "CircuitHardwood", record);
                }

                var foodTypes = OwnedFoodNames(party);
                foreach (var item in RosterItems(settlement).Where(i => i.IsFood))
                {
                    if (foodTypes.Count >= FoodVarietyTarget)
                    {
                        break;
                    }

                    var name = ItemName(item);
                    if (foodTypes.Contains(name))
                    {
                        continue;
                    }

                    if (BuyFromSettlement(settlement, i => ReferenceEquals(i, item), 1, "CircuitFood", record) > 0)
                    {
                        foodTypes.Add(name);
                        bought++;
                    }
                }
            }
            else if (settlement.IsTown)
            {
                foreach (var id in SpecialtyIds)
                {
                    var wanted = id;
                    var remaining = SpecialtyTarget - CountItem(party, i => MatchesSpecialty(i, wanted));
                    if (remaining <= 0)
                    {
                        continue;
                    }

                    bought += BuyFromSettlement(settlement, i => MatchesSpecialty(i, wanted), remaining, "CircuitSpecialty", record);
                }
            }

            record.UnitsBought = bought;
            record.Detail = bought > 0 ? "bought " + bought + " unit(s)" : "nothing needed";
            _stops.Add(record);
            _visitedStops.Add(settlement.StringId ?? record.Settlement);
            detail = record.Kind + " " + record.Settlement + ": " + record.Detail;
            var boughtList = record.Bought.Count > 0 ? " [" + string.Join(", ", record.Bought) + "]" : string.Empty;
            GranularActivityService.TradeStep(
                "circuit_stop",
                detail + boughtList,
                settlement: record.Settlement,
                classification: record.Kind);
            if (bought > 0)
            {
                GranularActivityService.Notify(
                    "Trade Circuit",
                    "stop",
                    "Visited " + record.Kind + " " + record.Settlement + ": " + record.Detail + boughtList + ".",
                    TbgNotificationStyle.DefaultIconStyle,
                    "success",
                    settlement.Position);
            }
            WriteReport("handle-stop", detail);
            DebugLogger.Test("[TBG CIRCUIT] " + detail, showInGame: false);
            return bought > 0;
        }

        /// <summary>
        /// Dispatches player-owned caravans from owned towns that are safe and deep inside the
        /// kingdom (largest distance to the nearest non-owned settlement). Towns that already
        /// host a player caravan are skipped. Each caravan costs gold from the main hero.
        /// </summary>
        public static bool DispatchCaravans(int maxCaravans, out string detail)
        {
            detail = null;
            LastFailReason = null;
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    detail = "campaign is not ready";
                    LastFailReason = detail;
                    return false;
                }

                if (GameSessionState.IsMissionActiveForTrace())
                {
                    detail = "mission active";
                    LastFailReason = detail;
                    return false;
                }

                maxCaravans = Math.Max(1, maxCaravans);
                var owned = OwnedSafeTowns();
                var existingHomes = ExistingPlayerCaravanHomes();
                var candidates = owned
                    .Where(s => !existingHomes.Contains(s.StringId ?? string.Empty))
                    .Select(s => new { Settlement = s, Depth = DistanceToNearestForeignSettlement(s) })
                    .OrderByDescending(x => x.Depth)
                    .ToList();

                if (candidates.Count == 0)
                {
                    detail = owned.Count == 0
                        ? "no owned safe town found for a caravan"
                        : "every owned safe town already hosts a player caravan";
                    LastFailReason = detail;
                    WriteReport("dispatch-caravans", detail);
                    return false;
                }

                var dispatched = 0;
                var notes = new List<string>();
                foreach (var candidate in candidates)
                {
                    if (dispatched >= maxCaravans)
                    {
                        break;
                    }

                    if (Hero.MainHero.Gold < CaravanCost)
                    {
                        notes.Add("not enough gold for another caravan");
                        break;
                    }

                    var town = candidate.Settlement;
                    var template = SafeCaravanTemplate(town);
                    if (template == null)
                    {
                        notes.Add(town.Name + ": no caravan party template");
                        continue;
                    }

                    // Caravan leader: follow the proven FriendlyClanService path. Use a real
                    // character template from the hero archetype registry (never the main
                    // hero's own character object), then set occupation, clan and relations.
                    Hero leader = null;
                    try
                    {
                        var cultureId = town.Culture?.StringId ?? string.Empty;
                        var archetypes = HeroGeneralConfigurationRegistry.GetAllArchetypes() ?? new List<HeroGeneralArchetype>();
                        var chosen = archetypes.FirstOrDefault(a => string.Equals(a.Culture, cultureId, StringComparison.OrdinalIgnoreCase))
                            ?? archetypes.FirstOrDefault();
                        var character = chosen != null ? CharacterObject.Find(chosen.TemplateId) : null;
                        if (character != null)
                        {
                            leader = HeroCreator.CreateSpecialHero(character, town, null, null, 25);
                        }

                        if (leader != null)
                        {
                            try { leader.SetNewOccupation(Occupation.Lord); } catch { }
                            try { if (Clan.PlayerClan != null) { leader.Clan = Clan.PlayerClan; } } catch { }
                            try { leader.SetHasMet(); } catch { }
                            try
                            {
                                leader.SetPersonalRelation(Hero.MainHero, 10);
                                Hero.MainHero.SetPersonalRelation(leader, 10);
                            }
                            catch
                            {
                            }
                        }
                    }
                    catch (Exception ex)
                    {
                        notes.Add(town.Name + ": leader create failed: " + ex.Message);
                    }

                    if (leader == null)
                    {
                        notes.Add(town.Name + ": caravan leader unavailable");
                        continue;
                    }

                    if (ReferenceEquals(leader.Clan, Clan.PlayerClan))
                    {
                        try { HeroAutoProvisionService.TryProvisionHero(leader, "trade-circuit-caravan-leader"); } catch { }
                    }

                    try
                    {
                        var party = CaravanPartyComponent.CreateCaravanParty(
                            Hero.MainHero,
                            town,
                            template,
                            false,
                            leader,
                            null,
                            false);
                        if (party == null)
                        {
                            notes.Add(town.Name + ": CreateCaravanParty returned null");
                            continue;
                        }

                        Hero.MainHero.ChangeHeroGold(-CaravanCost);
                        dispatched++;
                        var record = new CaravanDispatchRecord
                        {
                            AtUtc = DateTime.UtcNow.ToString("o"),
                            HomeTown = town.Name?.ToString() ?? town.StringId,
                            PartyId = party.StringId ?? string.Empty,
                            Leader = leader.Name?.ToString() ?? leader.StringId,
                            Depth = candidate.Depth,
                            Cost = CaravanCost
                        };
                        _caravans.Add(record);
                        notes.Add(town.Name + ": caravan dispatched (depth " + candidate.Depth.ToString("0", CultureInfo.InvariantCulture) + ")");
                    }
                    catch (Exception ex)
                    {
                        notes.Add(town.Name + ": caravan create failed: " + (ex.InnerException?.Message ?? ex.Message));
                    }
                }

                detail = dispatched > 0
                    ? "dispatched " + dispatched + " caravan(s): " + string.Join("; ", notes)
                    : "no caravan dispatched: " + string.Join("; ", notes);
                if (dispatched > 0)
                {
                    LastFailReason = null;
                    WriteReport("dispatch-caravans", detail);
                    DebugLogger.Test("[TBG CIRCUIT] " + detail, showInGame: false);
                    InGameNotice.Success(ModDisplay.CompactLine("Kingdom Caravans", "dispatched " + dispatched + " caravan(s)."));
                    return true;
                }

                LastFailReason = detail;
                WriteReport("dispatch-caravans", detail);
                DebugLogger.Test("[TBG CIRCUIT] " + detail, showInGame: false);
                return false;
            }
            catch (Exception ex)
            {
                detail = "caravan dispatch exception: " + (ex.InnerException?.Message ?? ex.Message);
                LastFailReason = detail;
                WriteReport("dispatch-caravans", detail);
                DebugLogger.Test("[TBG CIRCUIT] " + detail, showInGame: false);
                return false;
            }
        }

        public static bool RunNow(string source = RunCommand)
        {
            LastFailReason = null;
            try
            {
                GameSessionState.Refresh();
                var party = MobileParty.MainParty;
                if (party == null)
                {
                    LastFailReason = "main party unavailable";
                    ForgeStatus.SetTest(RunCommand, "BLOCKED", LastFailReason);
                    return false;
                }

                string detail = null;
                var changed = false;
                if (party.CurrentSettlement != null)
                {
                    changed = TryHandleStop(party.CurrentSettlement, out detail);
                    if (changed)
                    {
                        ForgeStatus.SetTest(RunCommand, "PASS", detail);
                        return true;
                    }
                }

                if (TryPickNextStop(party, out var stop, out var reason))
                {
                    detail = "next stop: " + (stop.Name?.ToString() ?? stop.StringId) + " (" + reason + ")";
                    WriteReport("run", detail);
                    ForgeStatus.SetTest(RunCommand, "PASS", detail);
                    return true;
                }

                LastFailReason = "no trade circuit stop found";
                ForgeStatus.SetTest(RunCommand, "BLOCKED", LastFailReason);
                return false;
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                ForgeStatus.SetTest(RunCommand, "FAIL", ex.Message);
                return false;
            }
        }

        public static bool DispatchCaravansCommandRun(string source = DispatchCaravansCommand)
        {
            var ok = DispatchCaravans(DefaultCaravanCount, out var detail);
            if (ok)
            {
                ForgeStatus.SetTest(DispatchCaravansCommand, "PASS", detail);
            }
            else
            {
                ForgeStatus.SetTest(DispatchCaravansCommand, "BLOCKED", LastFailReason ?? "caravan dispatch failed");
            }

            return ok;
        }

        // ------------------------------------------------------------------
        // Inventory and settlement helpers
        // ------------------------------------------------------------------

        private static List<Settlement> OwnedSafeTowns()
        {
            var list = new List<Settlement>();
            var clan = Clan.PlayerClan;
            try
            {
                foreach (var town in Town.AllTowns)
                {
                    var settlement = town?.Settlement;
                    if (settlement == null || !settlement.IsTown)
                    {
                        continue;
                    }

                    if (HostileSettlementGuard.IsHostileToPlayer(settlement)
                        || TownTargetGuard.IsBesieged(settlement)
                        || IsSettlementRaided(settlement))
                    {
                        continue;
                    }

                    var ownerClan = settlement.OwnerClan;
                    var owned = ownerClan != null && (ownerClan == clan || (clan != null && ownerClan.Kingdom != null && ownerClan.Kingdom == clan.Kingdom));
                    if (!owned)
                    {
                        continue;
                    }

                    list.Add(settlement);
                }
            }
            catch
            {
            }

            return list;
        }

        private static HashSet<string> ExistingPlayerCaravanHomes()
        {
            var homes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                foreach (var party in MobileParty.All)
                {
                    if (party == null || !party.IsCaravan || party.Owner != Hero.MainHero)
                    {
                        continue;
                    }

                    var home = party.HomeSettlement ?? party.CaravanPartyComponent?.HomeSettlement;
                    if (home != null)
                    {
                        homes.Add(home.StringId ?? home.Name?.ToString() ?? string.Empty);
                    }
                }
            }
            catch
            {
            }

            return homes;
        }

        private static float DistanceToNearestForeignSettlement(Settlement settlement)
        {
            try
            {
                var clan = Clan.PlayerClan;
                var origin = settlement.GetPosition2D;
                var best = float.MaxValue;
                foreach (var other in Settlement.All)
                {
                    if (other == null || other == settlement)
                    {
                        continue;
                    }

                    var ownerClan = other.OwnerClan;
                    var owned = ownerClan != null && (ownerClan == clan || (clan != null && ownerClan.Kingdom != null && ownerClan.Kingdom == clan.Kingdom));
                    if (owned)
                    {
                        continue;
                    }

                    var distance = origin.Distance(other.GetPosition2D);
                    if (distance < best)
                    {
                        best = distance;
                    }
                }

                return best == float.MaxValue ? 0f : best;
            }
            catch
            {
                return 0f;
            }
        }

        private static PartyTemplateObject SafeCaravanTemplate(Settlement settlement)
        {
            try
            {
                var templates = settlement?.Culture?.CaravanPartyTemplates;
                if (templates == null || templates.Count == 0)
                {
                    return null;
                }

                return templates.FirstOrDefault(t => t != null);
            }
            catch
            {
                return null;
            }
        }

        private static Settlement NearestCandidate(
            MobileParty party,
            Settlement current,
            Func<Settlement, bool> predicate)
        {
            Settlement best = null;
            var bestDistance = float.MaxValue;
            try
            {
                var origin = party.GetPosition2D;
                foreach (var settlement in Settlement.All)
                {
                    if (settlement == null || (current != null && settlement == current))
                    {
                        continue;
                    }

                    var key = settlement.StringId ?? settlement.Name?.ToString() ?? string.Empty;
                    if (_visitedStops.Contains(key))
                    {
                        continue;
                    }

                    if (HostileSettlementGuard.IsHostileToPlayer(settlement) || TownTargetGuard.IsBesieged(settlement))
                    {
                        continue;
                    }

                    // Never route the party into a village that is under an active raid or already
                    // looted: arriving there opens village_looted instead of the village menu.
                    if (IsSettlementRaided(settlement) || TownTargetGuard.IsLootedOrRaided(settlement))
                    {
                        continue;
                    }

                    if (!predicate(settlement))
                    {
                        continue;
                    }

                    var distance = origin.Distance(settlement.GetPosition2D);
                    if (distance < bestDistance)
                    {
                        bestDistance = distance;
                        best = settlement;
                    }
                }
            }
            catch
            {
            }

            return best;
        }

        private static bool IsSettlementRaided(Settlement settlement)
        {
            if (settlement == null)
            {
                return false;
            }

            if (TownTargetGuard.IsLootedOrRaided(settlement))
            {
                return true;
            }

            if (Campaign.Current == null)
            {
                return false;
            }

            try
            {
                var events = Campaign.Current.MapEventManager?.MapEvents;
                if (events == null)
                {
                    return false;
                }

                foreach (var mapEvent in events)
                {
                    if (mapEvent == null || !mapEvent.IsRaid || mapEvent.IsFinalized
                        || mapEvent.State == MapEventState.WaitingRemoval)
                    {
                        continue;
                    }

                    if (mapEvent.MapEventSettlement == settlement)
                    {
                        return true;
                    }
                }
            }
            catch
            {
            }

            return false;
        }

        private static int BuyFromSettlement(
            Settlement settlement,
            Func<ItemObject, bool> match,
            int maxQuantity,
            string classification,
            TradeCircuitStopRecord record)
        {
            var bought = 0;
            if (maxQuantity <= 0 || settlement == null)
            {
                return 0;
            }

            foreach (var item in RosterItems(settlement))
            {
                if (bought >= maxQuantity)
                {
                    break;
                }

                if (!match(item))
                {
                    continue;
                }

                while (bought < maxQuantity)
                {
                    if (!MapTradeTradeActionReflection.TryExecuteBuy(
                            settlement,
                            item,
                            1,
                            out var result,
                            out _,
                            itemClassification: classification))
                    {
                        break;
                    }

                    bought++;
                    record.Bought.Add(ItemName(item) + "@" + (result != null ? Math.Abs(result.GoldDelta) : 0));
                }

                if (bought >= maxQuantity)
                {
                    break;
                }
            }

            return bought;
        }

        private static List<ItemObject> RosterItems(Settlement settlement)
        {
            var items = new List<ItemObject>();
            try
            {
                var roster = settlement?.ItemRoster;
                if (roster == null)
                {
                    return items;
                }

                for (var i = 0; i < roster.Count; i++)
                {
                    var element = roster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item == null || element.Amount <= 0)
                    {
                        continue;
                    }

                    if (!items.Contains(item))
                    {
                        items.Add(item);
                    }
                }
            }
            catch
            {
            }

            return items;
        }

        private static bool HasItem(Settlement settlement, Func<ItemObject, bool> match)
        {
            return RosterItems(settlement).Any(match);
        }

        private static bool RosterHasUnownedFood(Settlement settlement, MobileParty party)
        {
            var owned = OwnedFoodNames(party);
            return RosterItems(settlement).Any(i => i.IsFood && !owned.Contains(ItemName(i)));
        }

        private static int CountItem(MobileParty party, Func<ItemObject, bool> match)
        {
            return CountItem(party, match, null);
        }

        private static int CountItem(Settlement settlement, Func<ItemObject, bool> match)
        {
            return CountItem(null, match, settlement);
        }

        private static int CountItem(MobileParty party, Func<ItemObject, bool> match, Settlement settlement)
        {
            var total = 0;
            try
            {
                var roster = party?.ItemRoster ?? settlement?.ItemRoster;
                if (roster == null)
                {
                    return 0;
                }

                for (var i = 0; i < roster.Count; i++)
                {
                    var element = roster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item == null || element.Amount <= 0)
                    {
                        continue;
                    }

                    if (match(item))
                    {
                        total += element.Amount;
                    }
                }
            }
            catch
            {
            }

            return total;
        }

        private static HashSet<string> OwnedFoodNames(MobileParty party)
        {
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                var roster = party?.ItemRoster;
                if (roster == null)
                {
                    return names;
                }

                for (var i = 0; i < roster.Count; i++)
                {
                    var element = roster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item != null && element.Amount > 0 && item.IsFood)
                    {
                        names.Add(ItemName(item));
                    }
                }
            }
            catch
            {
            }

            return names;
        }

        private static readonly Dictionary<string, string[]> ItemTokenAliases = new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase)
        {
            { "hardwood", new[] { "hardwood" } },
            { "tools", new[] { "tools", "tool" } },
            { "jewelry", new[] { "jewelry", "jewellery" } },
            { "wine", new[] { "wine" } },
            { "oil", new[] { "oil" } }
        };

        private static bool IsHardwood(ItemObject item)
        {
            return MatchesTradeGood(item, "hardwood");
        }

        private static bool MatchesSpecialty(ItemObject item, string id)
        {
            return MatchesTradeGood(item, id);
        }

        // Match whole trader-good tokens only: a substring match would count "boiled leather"
        // as oil or "hardwood handle" parts as hardwood.
        private static bool MatchesTradeGood(ItemObject item, string key)
        {
            if (item == null || string.IsNullOrWhiteSpace(key))
            {
                return false;
            }

            try
            {
                if (!item.IsTradeGood)
                {
                    return false;
                }
            }
            catch
            {
                return false;
            }

            if (!ItemTokenAliases.TryGetValue(key, out var aliases))
            {
                aliases = new[] { key };
            }

            var matches = new HashSet<string>(aliases, StringComparer.OrdinalIgnoreCase);
            return ItemTokens(item.StringId).Any(matches.Contains)
                || ItemTokens(item.Name?.ToString()).Any(matches.Contains);
        }

        private static IEnumerable<string> ItemTokens(string text)
        {
            if (string.IsNullOrWhiteSpace(text))
            {
                yield break;
            }

            var token = new StringBuilder();
            foreach (var c in text)
            {
                if (char.IsLetterOrDigit(c))
                {
                    token.Append(char.ToLowerInvariant(c));
                }
                else if (token.Length > 0)
                {
                    yield return token.ToString();
                    token.Clear();
                }
            }

            if (token.Length > 0)
            {
                yield return token.ToString();
            }
        }

        private static string ItemName(ItemObject item)
        {
            return item?.Name?.ToString() ?? item?.StringId ?? "?";
        }

        private static void WriteReport(string source, string detail)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": \"tbg.kingdom-trade-circuit/v1\",");
                sb.AppendLine("  \"generatedUtc\": " + J(DateTime.UtcNow.ToString("o")) + ",");
                sb.AppendLine("  \"source\": " + J(source) + ",");
                sb.AppendLine("  \"detail\": " + J(detail) + ",");
                sb.AppendLine("  \"hardwoodTarget\": " + HardwoodTarget + ",");
                sb.AppendLine("  \"foodVarietyTarget\": " + FoodVarietyTarget + ",");
                sb.AppendLine("  \"specialtyTarget\": " + SpecialtyTarget + ",");
                sb.AppendLine("  \"stops\": [");
                for (var i = 0; i < _stops.Count; i++)
                {
                    var stop = _stops[i];
                    sb.AppendLine("    { \"atUtc\": " + J(stop.AtUtc) + ", \"settlement\": " + J(stop.Settlement) +
                        ", \"kind\": " + J(stop.Kind) + ", \"unitsBought\": " + stop.UnitsBought +
                        ", \"detail\": " + J(stop.Detail) + ", \"bought\": [" +
                        string.Join(", ", stop.Bought.Select(J)) + "] }" + (i < _stops.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"caravans\": [");
                for (var i = 0; i < _caravans.Count; i++)
                {
                    var c = _caravans[i];
                    sb.AppendLine("    { \"atUtc\": " + J(c.AtUtc) + ", \"homeTown\": " + J(c.HomeTown) +
                        ", \"partyId\": " + J(c.PartyId) + ", \"leader\": " + J(c.Leader) +
                        ", \"depth\": " + c.Depth.ToString("0.##", CultureInfo.InvariantCulture) +
                        ", \"cost\": " + c.Cost + " }" + (i < _caravans.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ]");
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
                DebugLogger.Test("[TBG CIRCUIT] report write failed: " + ex.Message, showInGame: false);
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

        private sealed class TradeCircuitStopRecord
        {
            public string AtUtc { get; set; }
            public string Settlement { get; set; }
            public string Kind { get; set; }
            public int UnitsBought { get; set; }
            public string Detail { get; set; }
            public List<string> Bought { get; } = new List<string>();
        }

        private sealed class CaravanDispatchRecord
        {
            public string AtUtc { get; set; }
            public string HomeTown { get; set; }
            public string PartyId { get; set; }
            public string Leader { get; set; }
            public float Depth { get; set; }
            public int Cost { get; set; }
        }
    }
}
