using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace BlacksmithGuild.Smithing
{
    /// <summary>
    /// Deterministic, game-free planner for the three Blacksmithing tabs (Smelt, Forge, Refine)
    /// and for party stamina rotation. It does not touch the game; callers supply a snapshot
    /// and execute only the steps they support.
    ///
    /// Stamina rule: a hero can act while stamina is at or above the lock threshold (default 10).
    /// Below the lock threshold the hero cannot spend stamina and must rest. The planner counts
    /// how many actions each hero can still make above the lock, assigns the action to a hero
    /// that can pay for it, and stops when no hero can act so the party can rest.
    /// </summary>
    public static class BlacksmithingAlgorithm
    {
        public static BlacksmithingPlan Plan(BlacksmithingState state, bool executableOnly = false)
        {
            var plan = new BlacksmithingPlan();
            if (state == null)
            {
                plan.Notes.Add("state was null");
                return plan;
            }

            var policy = state.Policy ?? new BlacksmithingPolicy();
            var inventory = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            if (state.Inventory != null)
            {
                foreach (var pair in state.Inventory)
                {
                    AddAmount(inventory, pair.Key, pair.Value);
                }
            }

            var heroes = new List<WorkingHero>();
            if (state.Heroes != null)
            {
                foreach (var hero in state.Heroes)
                {
                    if (hero == null || !hero.StaminaKnown)
                    {
                        continue;
                    }

                    heroes.Add(new WorkingHero
                    {
                        State = hero,
                        Stamina = hero.Stamina
                    });
                }
            }

            plan.Notes.Add(
                $"staminaLock={policy.StaminaLockThreshold}; knownHeroes={heroes.Count}; " +
                $"questPriority={(policy.PreferredQuestOccupations == null ? string.Empty : string.Join(",", policy.PreferredQuestOccupations))}");

            if (heroes.Count == 0)
            {
                plan.ShouldRest = true;
                plan.RestReason = "no party hero has readable smithing stamina";
                BuildForecasts(state.Heroes, plan);
                return plan;
            }

            var doubleRefresh = heroes.Where(h => h.State.DoubleRefresh).Select(h => h.State.Name).ToList();
            if (doubleRefresh.Count > 0)
            {
                plan.Notes.Add($"doubleRefreshHeroes={string.Join(",", doubleRefresh)}");
            }

            var smeltRemaining = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            if (state.SmeltOptions != null)
            {
                foreach (var option in state.SmeltOptions)
                {
                    if (option != null && !string.IsNullOrEmpty(option.WeaponItemId))
                    {
                        smeltRemaining[option.WeaponItemId] = Math.Max(0, option.Amount);
                    }
                }
            }

            var forgeCounts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var forgedOrders = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var stepNumber = 0;

            while (stepNumber < policy.MaxStepsPerRun)
            {
                var candidate = FindNextCandidate(
                    state,
                    policy,
                    inventory,
                    smeltRemaining,
                    forgeCounts,
                    forgedOrders,
                    heroes,
                    executableOnly);

                if (candidate == null)
                {
                    break;
                }

                var worker = SelectWorker(heroes, policy, candidate.StaminaCost, candidate.GruntWork, candidate.RequiredSkill);
                if (worker == null)
                {
                    break;
                }

                var staminaBefore = worker.Stamina;
                var capacity = policy.MovementCapacity(staminaBefore, candidate.StaminaCost);
                worker.Stamina = Math.Max(0, worker.Stamina - candidate.StaminaCost);
                worker.Movements++;

                ApplyEffect(candidate, inventory, smeltRemaining, forgeCounts, forgedOrders);

                stepNumber++;
                plan.Steps.Add(new BlacksmithingStep
                {
                    Order = stepNumber,
                    Tab = candidate.Tab,
                    Action = candidate.Action,
                    HeroName = worker.State.Name,
                    Target = candidate.Target,
                    TargetItemId = candidate.TargetItemId,
                    Reason = candidate.Reason,
                    StaminaCost = candidate.StaminaCost,
                    StaminaBefore = staminaBefore,
                    StaminaAfter = worker.Stamina,
                    MovementCapacityBefore = capacity,
                    ExecutionSupported = candidate.Tab != SmithingTab.Forge,
                    Occupation = candidate.Occupation,
                    ClientName = candidate.ClientName,
                    RewardGold = candidate.RewardGold,
                    Formula = candidate.Formula
                });
            }

            plan.TotalMovements = plan.Steps.Count;
            BuildForecasts(state.Heroes, plan);
            foreach (var hero in heroes)
            {
                var forecast = plan.Forecasts.FirstOrDefault(f => f.StaminaKnown && string.Equals(f.Name, hero.State.Name, StringComparison.Ordinal));
                if (forecast != null)
                {
                    forecast.StaminaAfter = hero.Stamina;
                    forecast.Movements = hero.Movements;
                    forecast.LockedAtEnd = !policy.CanSpend(hero.Stamina);
                }
            }

            var anyCanSpend = heroes.Any(h => policy.CanSpend(h.Stamina));
            if (!anyCanSpend)
            {
                plan.ShouldRest = true;
                plan.RestReason = $"every known smith is below the stamina lock ({policy.StaminaLockThreshold})";
            }

            var locked = heroes.Where(h => !policy.CanSpend(h.Stamina)).Select(h => h.State.Name).ToList();
            if (locked.Count > 0)
            {
                plan.Notes.Add($"lockedForRest={string.Join(",", locked)}");
            }

            if (plan.Steps.Any(s => s.Tab == SmithingTab.Forge))
            {
                plan.Notes.Add("forge steps are planned only; no proven headless forge execution path is wired yet");
            }

            return plan;
        }

        private static Candidate FindNextCandidate(
            BlacksmithingState state,
            BlacksmithingPolicy policy,
            Dictionary<string, int> inventory,
            Dictionary<string, int> smeltRemaining,
            Dictionary<string, int> forgeCounts,
            HashSet<string> forgedOrders,
            List<WorkingHero> heroes,
            bool executableOnly)
        {
            // Returns the highest-priority candidate that has materials and a hero who can pay its cost.
            var candidates = BuildCandidates(state, policy, inventory, smeltRemaining, forgeCounts, forgedOrders, executableOnly);
            foreach (var candidate in candidates)
            {
                if (SelectWorker(heroes, policy, candidate.StaminaCost, candidate.GruntWork, candidate.RequiredSkill) != null)
                {
                    return candidate;
                }
            }

            return null;
        }

        private static IEnumerable<Candidate> BuildCandidates(
            BlacksmithingState state,
            BlacksmithingPolicy policy,
            Dictionary<string, int> inventory,
            Dictionary<string, int> smeltRemaining,
            Dictionary<string, int> forgeCounts,
            HashSet<string> forgedOrders,
            bool executableOnly)
        {
            // 1) Available quest orders for gang leaders, artisans and merchants.
            // Forge steps have no proven headless execution path yet, so an execution plan
            // (executableOnly) skips them instead of letting them fill the step budget and
            // starve the executable Refine and Smelt steps.
            if (!executableOnly && state.ForgeOptions != null)
            {
                var orders = state.ForgeOptions
                    .Where(o => o != null && o.IsQuestOrder)
                    .Where(o => string.IsNullOrEmpty(o.OrderId) || !forgedOrders.Contains(o.OrderId))
                    .Where(o => MaterialsAvailable(o.Materials, inventory, state))
                    .OrderBy(o => OccupationRank(policy, o.Occupation))
                    .ThenByDescending(o => o.RewardGold)
                    .ThenBy(o => o.Difficulty)
                    .ToList();

                foreach (var order in orders)
                {
                    var cost = order.StaminaCost > 0 ? order.StaminaCost : policy.ForgeStaminaCost;
                    yield return new Candidate
                    {
                        Tab = SmithingTab.Forge,
                        Action = "ForgeOrder",
                        Target = order.ItemName ?? order.TemplateId ?? "order",
                        TargetItemId = order.TemplateId,
                        Reason = $"quest order from {order.ClientName ?? "client"} ({order.Occupation ?? "unknown"}), reward={order.RewardGold}",
                        StaminaCost = cost,
                        GruntWork = false,
                        RequiredSkill = order.RequiredSkill,
                        Occupation = order.Occupation,
                        ClientName = order.ClientName,
                        RewardGold = order.RewardGold,
                        Forge = order
                    };
                }
            }

            // 2) Targeted currencies that are below their target amount.
            if (state.CurrencyTargets != null)
            {
                var shortfalls = state.CurrencyTargets
                    .Where(t => t != null && t.TargetAmount > GetTargetHave(inventory, t))
                    .OrderBy(t => t.Priority)
                    .ThenByDescending(t => t.TargetAmount - GetTargetHave(inventory, t))
                    .ToList();

                foreach (var target in shortfalls)
                {
                    foreach (var candidate in BuildCurrencyProducers(state, policy, inventory, smeltRemaining, target))
                    {
                        yield return candidate;
                    }
                }
            }

            // 3) Targeted items to forge.
            if (!executableOnly && state.ItemTargets != null && state.ForgeOptions != null)
            {
                var itemTargets = state.ItemTargets
                    .Where(t => t != null && t.Quantity > 0)
                    .OrderBy(t => t.Priority)
                    .ToList();

                foreach (var target in itemTargets)
                {
                    var token = NormalizeKey(target.Match ?? target.Name);
                    var options = state.ForgeOptions
                        .Where(o => o != null && !o.IsQuestOrder)
                        .Where(o => Matches(o.ItemName, token) || Matches(o.TemplateId, token))
                        .Where(o => MaterialsAvailable(o.Materials, inventory, state))
                        .OrderBy(o => o.RequiredSkill)
                        .ToList();

                    foreach (var option in options)
                    {
                        var key = ForgeKey(option);
                        var produced = forgeCounts.ContainsKey(key) ? forgeCounts[key] : 0;
                        if (produced >= target.Quantity)
                        {
                            break;
                        }

                        var cost = option.StaminaCost > 0 ? option.StaminaCost : policy.ForgeStaminaCost;
                        yield return new Candidate
                        {
                            Tab = SmithingTab.Forge,
                            Action = "ForgeTarget",
                            Target = option.ItemName ?? target.Name,
                            TargetItemId = option.TemplateId,
                            Reason = $"targeted item {target.Name} ({produced}/{target.Quantity}); skill gate {Math.Max(target.MinimumSkill, option.RequiredSkill)}",
                            StaminaCost = cost,
                            GruntWork = false,
                            RequiredSkill = Math.Max(target.MinimumSkill, option.RequiredSkill),
                            Forge = option
                        };
                    }
                }
            }

            // 4) Currency floors that must stay above the reserve.
            foreach (var target in BuildFloorTargets(state, policy))
            {
                if (GetTargetHave(inventory, target) >= target.KeepFloor)
                {
                    continue;
                }

                var floorTarget = new SmithingCurrencyTarget
                {
                    Name = target.Name,
                    Match = target.Match,
                    TargetAmount = target.KeepFloor,
                    KeepFloor = target.KeepFloor,
                    Priority = target.Priority
                };
                foreach (var candidate in BuildCurrencyProducers(state, policy, inventory, smeltRemaining, floorTarget))
                {
                    yield return candidate;
                }
            }

            // 4b) Grunt work: refine hardwood into charcoal whenever hardwood remains above its
            //     keep floor. The candidate repeats until the wood or the grunt stamina runs out,
            //     which is the automatic multi-click refinement for low-skill smiths.
            if (policy.RefineHardwoodToCharcoal && state.RefineFormulas != null)
            {
                SmithingRefineFormulaInfo charcoalFormula = null;
                foreach (var formula in state.RefineFormulas)
                {
                    if (formula == null)
                    {
                        continue;
                    }

                    var outToken = NormalizeKey(formula.Output);
                    var inToken = NormalizeKey(formula.Input1);
                    if (outToken == "charcoal" && (inToken == "hardwood" || inToken == "wood"))
                    {
                        charcoalFormula = formula;
                        break;
                    }
                }

                if (charcoalFormula != null && FormulaInputsAvailable(charcoalFormula, inventory, state))
                {
                    yield return new Candidate
                    {
                        Tab = SmithingTab.Refine,
                        Action = "RefineCharcoal",
                        Target = charcoalFormula.DisplayName,
                        Reason = "grunt work: refine hardwood into charcoal with low-skill smiths while hardwood stays above its floor; " + DescribeFormula(charcoalFormula),
                        StaminaCost = policy.RefineStaminaCost,
                        GruntWork = true,
                        Formula = charcoalFormula
                    };
                }
            }

            // 5) Unlock parts and maximize materials: smelt the most expensive loot weapon first.
            //    Value and tier are the best available proxy for the crafting levels and material
            //    yield a weapon gives when smelted, so the highest-value weapon is spent first.
            if (state.SmeltOptions != null)
            {
                var smelt = state.SmeltOptions
                    .Where(o => o != null && GetRemaining(smeltRemaining, o) > 0)
                    .OrderByDescending(o => o.Value)
                    .ThenByDescending(o => o.Tier)
                    .ThenBy(o => o.WeaponName)
                    .ToList();

                foreach (var option in smelt)
                {
                    var cost = option.StaminaCost > 0 ? option.StaminaCost : policy.SmeltStaminaCost;
                    yield return new Candidate
                    {
                        Tab = SmithingTab.Smelt,
                        Action = "SmeltWeapon",
                        Target = option.WeaponName,
                        TargetItemId = option.WeaponItemId,
                        Reason = "smelt the highest-value loot weapon first to unlock the most parts and materials (value=" + option.Value + ", tier=" + option.Tier + ")",
                        StaminaCost = cost,
                        GruntWork = true,
                        Smelt = option
                    };
                }
            }

        }

        private static IEnumerable<Candidate> BuildCurrencyProducers(
            BlacksmithingState state,
            BlacksmithingPolicy policy,
            Dictionary<string, int> inventory,
            Dictionary<string, int> smeltRemaining,
            SmithingCurrencyTarget target)
        {
            var token = NormalizeKey(target.Match ?? target.Name);

            if (state.RefineFormulas != null)
            {
                foreach (var formula in state.RefineFormulas)
                {
                    if (formula == null || !Matches(formula.Output, token))
                    {
                        continue;
                    }

                    if (!FormulaInputsAvailable(formula, inventory, state))
                    {
                        continue;
                    }

                    yield return new Candidate
                    {
                        Tab = SmithingTab.Refine,
                        Action = "Refine",
                        Target = formula.DisplayName,
                        Reason = $"target currency {target.Name} below target ({GetTargetHave(inventory, target)}/{target.TargetAmount}); {DescribeFormula(formula)}",
                        StaminaCost = policy.RefineStaminaCost,
                        GruntWork = true,
                        Formula = formula
                    };
                }
            }

            if (state.SmeltOptions != null)
            {
                foreach (var option in state.SmeltOptions)
                {
                    if (option == null || GetRemaining(smeltRemaining, option) <= 0)
                    {
                        continue;
                    }

                    if (option.Yields == null || !option.Yields.Any(y => Matches(y.Key, token) && y.Value > 0))
                    {
                        continue;
                    }

                    var cost = option.StaminaCost > 0 ? option.StaminaCost : policy.SmeltStaminaCost;
                    yield return new Candidate
                    {
                        Tab = SmithingTab.Smelt,
                        Action = "SmeltWeapon",
                        Target = option.WeaponName,
                        TargetItemId = option.WeaponItemId,
                        Reason = $"target currency {target.Name} below target ({GetTargetHave(inventory, target)}/{target.TargetAmount}); smelt yields it",
                        StaminaCost = cost,
                        GruntWork = true,
                        Smelt = option
                    };
                }
            }
        }

        private static IEnumerable<SmithingCurrencyTarget> BuildFloorTargets(BlacksmithingState state, BlacksmithingPolicy policy)
        {
            if (state.CurrencyTargets != null)
            {
                foreach (var target in state.CurrencyTargets)
                {
                    if (target != null && target.KeepFloor > 0)
                    {
                        yield return target;
                    }
                }
            }

            yield return new SmithingCurrencyTarget
            {
                Name = "Charcoal",
                Match = "charcoal",
                TargetAmount = policy.CharcoalFloor,
                KeepFloor = policy.CharcoalFloor,
                Priority = 10
            };
            yield return new SmithingCurrencyTarget
            {
                Name = "Hardwood",
                Match = "hardwood",
                TargetAmount = policy.HardwoodFloor,
                KeepFloor = policy.HardwoodFloor,
                Priority = 20
            };
        }

        private static WorkingHero SelectWorker(
            List<WorkingHero> heroes,
            BlacksmithingPolicy policy,
            int staminaCost,
            bool gruntWork,
            int requiredSkill)
        {
            var eligible = heroes
                .Where(h => policy.MovementCapacity(h.Stamina, staminaCost) > 0)
                .ToList();

            if (eligible.Count == 0)
            {
                return null;
            }

            if (gruntWork)
            {
                var grunts = eligible
                    .OrderBy(h => h.State.CraftingSkill)
                    .ThenBy(h => policy.PreferDoubleRefreshFirst ? (h.State.DoubleRefresh ? 0 : 1) : 0)
                    .ThenBy(h => StrandedStamina(h.Stamina, staminaCost, policy))
                    .ThenByDescending(h => policy.MovementCapacity(h.Stamina, staminaCost))
                    .ToList();
                return grunts[0];
            }

            var crafters = eligible
                .Where(h => requiredSkill <= 0 || h.State.CraftingSkill >= requiredSkill)
                .OrderByDescending(h => h.State.CraftingSkill)
                .ThenBy(h => policy.PreferDoubleRefreshFirst ? (h.State.DoubleRefresh ? 0 : 1) : 0)
                .ThenBy(h => StrandedStamina(h.Stamina, staminaCost, policy))
                .ThenByDescending(h => policy.MovementCapacity(h.Stamina, staminaCost))
                .ToList();

            return crafters.Count > 0 ? crafters[0] : null;
        }

        private static int StrandedStamina(int stamina, int cost, BlacksmithingPolicy policy)
        {
            var capacity = policy.MovementCapacity(stamina, cost);
            return stamina - (capacity * cost);
        }

        private static void ApplyEffect(
            Candidate candidate,
            Dictionary<string, int> inventory,
            Dictionary<string, int> smeltRemaining,
            Dictionary<string, int> forgeCounts,
            HashSet<string> forgedOrders)
        {
            if (candidate.Tab == SmithingTab.Refine && candidate.Formula != null)
            {
                var formula = candidate.Formula;
                Consume(inventory, formula.Input1, formula.Input1Count);
                if (!string.IsNullOrEmpty(formula.Input2) && formula.Input2Count > 0)
                {
                    Consume(inventory, formula.Input2, formula.Input2Count);
                }

                AddAmount(inventory, formula.Output, Math.Max(1, formula.OutputCount));
                return;
            }

            if (candidate.Tab == SmithingTab.Smelt && candidate.Smelt != null)
            {
                var id = candidate.Smelt.WeaponItemId;
                if (!string.IsNullOrEmpty(id) && smeltRemaining.ContainsKey(id))
                {
                    smeltRemaining[id] = Math.Max(0, smeltRemaining[id] - 1);
                }

                if (candidate.Smelt.Yields != null)
                {
                    foreach (var yield in candidate.Smelt.Yields)
                    {
                        AddAmount(inventory, yield.Key, yield.Value);
                    }
                }

                return;
            }

            if (candidate.Tab == SmithingTab.Forge && candidate.Forge != null)
            {
                foreach (var material in candidate.Forge.Materials)
                {
                    Consume(inventory, material.Key, material.Value);
                }

                var key = ForgeKey(candidate.Forge);
                forgeCounts[key] = (forgeCounts.ContainsKey(key) ? forgeCounts[key] : 0) + 1;
                if (!string.IsNullOrEmpty(candidate.Forge.OrderId))
                {
                    forgedOrders.Add(candidate.Forge.OrderId);
                }
            }
        }

        private static bool MaterialsAvailable(
            Dictionary<string, int> materials,
            Dictionary<string, int> inventory,
            BlacksmithingState state)
        {
            if (materials == null || materials.Count == 0)
            {
                return true;
            }

            foreach (var need in materials)
            {
                if (!CanConsume(inventory, need.Key, need.Value, state))
                {
                    return false;
                }
            }

            return true;
        }

        private static bool FormulaInputsAvailable(
            SmithingRefineFormulaInfo formula,
            Dictionary<string, int> inventory,
            BlacksmithingState state)
        {
            if (formula == null || string.IsNullOrEmpty(formula.Input1))
            {
                return false;
            }

            if (!CanConsume(inventory, formula.Input1, Math.Max(1, formula.Input1Count), state))
            {
                return false;
            }

            if (!string.IsNullOrEmpty(formula.Input2) && formula.Input2Count > 0
                && !CanConsume(inventory, formula.Input2, formula.Input2Count, state))
            {
                return false;
            }

            return true;
        }

        private static bool CanConsume(
            Dictionary<string, int> inventory,
            string name,
            int count,
            BlacksmithingState state)
        {
            if (count <= 0)
            {
                return true;
            }

            var have = FindAmount(inventory, name);
            var floor = FloorFor(name, state);
            return have - floor >= count;
        }

        private static int FloorFor(string name, BlacksmithingState state)
        {
            var token = NormalizeKey(name);
            if (state.CurrencyTargets != null)
            {
                foreach (var target in state.CurrencyTargets)
                {
                    if (target == null)
                    {
                        continue;
                    }

                    if (Matches(target.Name, token) || Matches(target.Match, token))
                    {
                        return Math.Max(0, target.KeepFloor);
                    }
                }
            }

            var policy = state.Policy ?? new BlacksmithingPolicy();
            if (Matches("charcoal", token))
            {
                return Math.Max(0, policy.CharcoalFloor);
            }

            if (Matches("hardwood", token) || Matches("wood", token))
            {
                return Math.Max(0, policy.HardwoodFloor);
            }

            return 0;
        }

        private static int OccupationRank(BlacksmithingPolicy policy, string occupation)
        {
            var list = policy.PreferredQuestOccupations;
            if (list == null || list.Count == 0 || string.IsNullOrEmpty(occupation))
            {
                return 99;
            }

            for (var i = 0; i < list.Count; i++)
            {
                if (string.Equals(list[i], occupation, StringComparison.OrdinalIgnoreCase))
                {
                    return i;
                }
            }

            return 99;
        }

        private static int GetTargetHave(Dictionary<string, int> inventory, SmithingCurrencyTarget target)
        {
            if (target == null)
            {
                return 0;
            }

            var byName = FindAmount(inventory, target.Name);
            if (byName > 0)
            {
                return byName;
            }

            return string.IsNullOrEmpty(target.Match) ? 0 : FindAmount(inventory, target.Match);
        }

        private static int GetRemaining(Dictionary<string, int> smeltRemaining, SmithingSmeltOption option)
        {
            if (option == null)
            {
                return 0;
            }

            if (!string.IsNullOrEmpty(option.WeaponItemId) && smeltRemaining.ContainsKey(option.WeaponItemId))
            {
                return smeltRemaining[option.WeaponItemId];
            }

            return option.Amount;
        }

        private static string ForgeKey(SmithingForgeOption option)
        {
            return NormalizeKey(option.OrderId ?? option.TemplateId ?? option.ItemName);
        }

        private static string DescribeFormula(SmithingRefineFormulaInfo formula)
        {
            var left = formula.Input2Count > 0 && !string.IsNullOrEmpty(formula.Input2)
                ? $"{formula.Input1Count} {formula.Input1} + {formula.Input2Count} {formula.Input2}"
                : $"{formula.Input1Count} {formula.Input1}";
            return $"{left} -> {formula.OutputCount} {formula.Output}";
        }

        private static void BuildForecasts(List<SmithingHeroState> heroes, BlacksmithingPlan plan)
        {
            plan.Forecasts.Clear();
            if (heroes == null)
            {
                return;
            }

            foreach (var hero in heroes)
            {
                if (hero == null)
                {
                    continue;
                }

                plan.Forecasts.Add(new BlacksmithingHeroForecast
                {
                    Name = hero.Name,
                    IsMainHero = hero.IsMainHero,
                    CraftingSkill = hero.CraftingSkill,
                    StaminaKnown = hero.StaminaKnown,
                    DoubleRefresh = hero.DoubleRefresh,
                    StaminaBefore = hero.Stamina,
                    StaminaAfter = hero.Stamina,
                    LockedAtEnd = hero.StaminaKnown && !(hero.Stamina >= 10)
                });
            }
        }

        private static string NormalizeKey(string value)
        {
            if (string.IsNullOrEmpty(value))
            {
                return string.Empty;
            }

            var sb = new StringBuilder(value.Length);
            foreach (var c in value)
            {
                if (char.IsLetterOrDigit(c))
                {
                    sb.Append(char.ToLowerInvariant(c));
                }
            }

            return sb.ToString();
        }

        private static bool Matches(string candidate, string normalizedToken)
        {
            if (string.IsNullOrEmpty(normalizedToken))
            {
                return false;
            }

            var normalized = NormalizeKey(candidate);
            if (normalized.Length == 0)
            {
                return false;
            }

            return normalized.IndexOf(normalizedToken, StringComparison.OrdinalIgnoreCase) >= 0
                || normalizedToken.IndexOf(normalized, StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private static int FindAmount(Dictionary<string, int> inventory, string name)
        {
            var token = NormalizeKey(name);
            if (token.Length == 0)
            {
                return 0;
            }

            if (inventory.TryGetValue(token, out var exact))
            {
                return exact;
            }

            var total = 0;
            foreach (var pair in inventory)
            {
                if (pair.Key.IndexOf(token, StringComparison.OrdinalIgnoreCase) >= 0
                    || token.IndexOf(pair.Key, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    total += pair.Value;
                }
            }

            return total;
        }

        private static string ResolveKey(Dictionary<string, int> inventory, string name)
        {
            var token = NormalizeKey(name);
            if (inventory.ContainsKey(token))
            {
                return token;
            }

            foreach (var pair in inventory)
            {
                if (MatchedKey(pair.Key, token))
                {
                    return pair.Key;
                }
            }

            if (token == "wood" || token == "hardwood")
            {
                foreach (var pair in inventory)
                {
                    if (pair.Key.IndexOf("hardwood", StringComparison.OrdinalIgnoreCase) >= 0
                        || pair.Key.IndexOf("wood", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        return pair.Key;
                    }
                }
            }

            return token;
        }

        private static bool MatchedKey(string key, string token)
        {
            if (string.IsNullOrEmpty(key) || string.IsNullOrEmpty(token))
            {
                return false;
            }

            return key.IndexOf(token, StringComparison.OrdinalIgnoreCase) >= 0
                || token.IndexOf(key, StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private static void AddAmount(Dictionary<string, int> inventory, string name, int amount)
        {
            var token = NormalizeKey(name);
            if (token.Length == 0 || amount == 0)
            {
                return;
            }

            inventory[token] = (inventory.ContainsKey(token) ? inventory[token] : 0) + amount;
        }

        private static void Consume(Dictionary<string, int> inventory, string name, int count)
        {
            if (count <= 0 || string.IsNullOrEmpty(name))
            {
                return;
            }

            var key = ResolveKey(inventory, name);
            var have = inventory.ContainsKey(key) ? inventory[key] : 0;
            inventory[key] = Math.Max(0, have - count);
        }

        private sealed class WorkingHero
        {
            public SmithingHeroState State { get; set; }
            public int Stamina { get; set; }
            public int Movements { get; set; }
        }

        private sealed class Candidate
        {
            public SmithingTab Tab { get; set; }
            public string Action { get; set; }
            public string Target { get; set; }
            public string TargetItemId { get; set; }
            public string Reason { get; set; }
            public int StaminaCost { get; set; }
            public bool GruntWork { get; set; }
            public int RequiredSkill { get; set; }
            public string Occupation { get; set; }
            public string ClientName { get; set; }
            public int RewardGold { get; set; }
            public SmithingRefineFormulaInfo Formula { get; set; }
            public SmithingSmeltOption Smelt { get; set; }
            public SmithingForgeOption Forge { get; set; }
        }
    }
}
