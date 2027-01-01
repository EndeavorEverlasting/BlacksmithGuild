using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.Forge;
using TaleWorlds.CampaignSystem;
using TaleWorlds.Library;

namespace BlacksmithGuild.Smithing
{
    /// <summary>
    /// Mainline entry for the generalized blacksmithing algorithm. It plans all three smithy tabs
    /// (Smelt, Forge, Refine) for the whole party, rotates workers by stamina, respects the
    /// stamina lock threshold, targets configured currencies and items, and orders available
    /// gang-leader, artisan and merchant quests. Smelt and Refine steps execute through the proven
    /// APIs; Forge steps stay planned until a proven headless craft path exists.
    /// </summary>
    public static class BlacksmithingService
    {
        public const string PlanCommand = "PlanBlacksmithingNow";
        public const string RunCommand = "RunBlacksmithingNow";
        public const string ReportFileName = "BlacksmithGuild_BlacksmithingPlan.json";

        private static readonly string ReportPath = Path.Combine(BasePath.Name, ReportFileName);

        public static string LastFailReason { get; private set; }

        public static int LastExecutedCount { get; private set; }

        // Smelt targets that failed with an engine exception (for example a game-side NullReference
        // while smelting a stacked ammo item). They are skipped so one bad item never blocks the
        // rest of the smelt queue or stops the stamina loop.
        private static readonly HashSet<string> SkippedSmeltItemIds = new HashSet<string>(StringComparer.Ordinal);

        public static bool IsSmeltTargetSkipped(string itemId)
        {
            return !string.IsNullOrEmpty(itemId) && SkippedSmeltItemIds.Contains(itemId);
        }

        public static void ClearSkippedSmeltTargets()
        {
            SkippedSmeltItemIds.Clear();
        }

        public static string ReportPathValue => Path.Combine(BasePath.Name, ReportFileName);

        public static bool PlanNow(string source = PlanCommand)
        {
            LastFailReason = null;
            try
            {
                GameSessionState.Refresh();
                var config = LoadConfig();
                var state = BlacksmithingStateBuilder.Build(config, out var detail);
                var plan = BlacksmithingAlgorithm.Plan(state);
                var report = new BlacksmithingRunReport
                {
                    GeneratedUtc = DateTime.UtcNow.ToString("o"),
                    Source = source,
                    Mode = "plan",
                    Status = state.Heroes.Count > 0 ? "Ok" : "Blocked",
                    Detail = detail,
                    ConfigFound = config.FoundFile,
                    ConfigLoadError = config.LoadError,
                    State = state,
                    Plan = plan
                };

                WriteJsonReport(report);
                DebugLogger.Test(
                    $"[TBG FORGE] plan steps={plan.Steps.Count} shouldRest={plan.ShouldRest} detail={detail}",
                    showInGame: false);
                GranularActivityService.ForgeStep("plan", $"plan steps={plan.Steps.Count} shouldRest={plan.ShouldRest} detail={detail}");
                InGameNotice.Info(
                    ModDisplay.CompactLine(
                        "Blacksmithing Plan",
                        $"steps={plan.Steps.Count} rest={plan.ShouldRest} json={ReportFileName}"));

                if (state.Heroes.Count == 0)
                {
                    LastFailReason = detail ?? "no party hero stamina available";
                    ForgeStatus.SetTest(PlanCommand, "BLOCKED", LastFailReason);
                    return false;
                }

                ForgeStatus.SetTest(PlanCommand, "PASS");
                return true;
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                DebugLogger.Test($"[TBG FORGE] {PlanCommand} failed: {ex.Message}", showInGame: false);
                ForgeStatus.SetTest(PlanCommand, "FAIL", ex.Message);
                return false;
            }
        }

        public static bool RunNow(string source = RunCommand)
        {
            LastFailReason = null;
            LastExecutedCount = 0;
            try
            {
                GameSessionState.Refresh();
                var config = LoadConfig();
                var executed = new List<BlacksmithingExecutionRecord>();
                BlacksmithingState state = null;
                BlacksmithingPlan plan = null;
                var detail = (string)null;
                var status = "Ok";
                string lastFailureDetail = null;

                for (var attempt = 0; attempt < config.Policy.MaxActionsPerRun; attempt++)
                {
                    state = BlacksmithingStateBuilder.Build(config, out detail);
                    if (state.Heroes.Count == 0)
                    {
                        status = "Blocked";
                        LastFailReason = detail ?? "no party hero stamina available";
                        break;
                    }

                    var executionPlan = BlacksmithingAlgorithm.Plan(state, executableOnly: true);
                    var next = executionPlan.Steps.FirstOrDefault(step =>
                        step.ExecutionSupported
                        && !(step.Tab == SmithingTab.Smelt && IsSmeltTargetSkipped(step.TargetItemId)));
                    if (next == null)
                    {
                        break;
                    }

                    var record = ExecuteStep(next, executed.Count + 1, source);
                    executed.Add(record);
                    if (!string.Equals(record.Result, "Executed", StringComparison.Ordinal))
                    {
                        lastFailureDetail = record.Detail ?? "smithing step failed";
                        if (next.Tab == SmithingTab.Smelt && !string.IsNullOrEmpty(next.TargetItemId))
                        {
                            // Skip the failing smelt target and continue with the rest of the queue.
                            SkippedSmeltItemIds.Add(next.TargetItemId);
                            DebugLogger.Test(
                                $"[TBG FORGE] skipped smelt target item={next.TargetItemId} target={next.Target} detail={lastFailureDetail}",
                                showInGame: false);
                            continue;
                        }

                        status = "Blocked";
                        LastFailReason = lastFailureDetail;
                        break;
                    }
                }

                if (status == "Ok" && executed.Count == 0 && lastFailureDetail != null)
                {
                    status = "Blocked";
                    LastFailReason = lastFailureDetail;
                }

                if (state == null)
                {
                    state = BlacksmithingStateBuilder.Build(config, out detail);
                }

                if (plan == null)
                {
                    plan = BlacksmithingAlgorithm.Plan(state);
                }

                LastExecutedCount = executed.Count;

                if (status == "Ok" && plan.ShouldRest)
                {
                    detail = $"{detail}; rest required: {plan.RestReason}";
                }

                var report = new BlacksmithingRunReport
                {
                    GeneratedUtc = DateTime.UtcNow.ToString("o"),
                    Source = source,
                    Mode = "run",
                    Status = status,
                    Detail = detail,
                    ConfigFound = config.FoundFile,
                    ConfigLoadError = config.LoadError,
                    State = state,
                    Plan = plan,
                    Executed = executed
                };

                WriteJsonReport(report);

                foreach (var record in executed)
                {
                    DebugLogger.Test(
                        $"[TBG FORGE] worker={record.Hero} tab={record.Tab} action={record.Action} target={record.Target} " +
                        $"stamina={record.StaminaBefore}->{record.StaminaAfter} reason={record.Reason}",
                        showInGame: false);
                }

                DebugLogger.Test(
                    $"[TBG FORGE] {RunCommand} status={status} executed={executed.Count} " +
                    $"planned={plan.Steps.Count} rest={plan.ShouldRest}",
                    showInGame: false);

                InGameNotice.Info(
                    ModDisplay.CompactLine(
                        "Blacksmithing Run",
                        $"executed={executed.Count} status={status} json={ReportFileName}"));
                var runDetail = $"executed={executed.Count} status={status} rest={plan.ShouldRest} planned={plan.Steps.Count}"
                    + (string.IsNullOrWhiteSpace(detail) ? string.Empty : " detail=" + detail);
                GranularActivityService.ForgeStep("run_done", runDetail, result: status);
                var forgedCount = executed.Count(r =>
                    string.Equals(r.Result, "Executed", StringComparison.Ordinal)
                    && string.Equals(r.Tab, "Forge", StringComparison.Ordinal));
                if (forgedCount > 0 || !string.Equals(status, "Ok", StringComparison.Ordinal))
                {
                    GranularActivityService.Notify(
                        "Blacksmithing",
                        forgedCount > 0 ? "forged" : "run_failed",
                        forgedCount > 0
                            ? "Forged " + forgedCount + " item(s) this run."
                            : "Forge run " + status + ": executed " + executed.Count + " action(s)"
                                + (plan.ShouldRest ? ", rest is required" : string.Empty) + ".",
                        "newborn",
                        status == "Ok" ? "success" : "warn");
                }

                ForgeStatus.SetTest(RunCommand, status == "Ok" ? "PASS" : "BLOCKED", LastFailReason ?? detail);
                return status == "Ok";
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                DebugLogger.Test($"[TBG FORGE] {RunCommand} failed: {ex.Message}", showInGame: false);
                ForgeStatus.SetTest(RunCommand, "FAIL", ex.Message);
                return false;
            }
        }

        private static BlacksmithingConfig LoadConfig()
        {
            return BlacksmithingConfig.Load(Path.Combine(BasePath.Name, BlacksmithingConfig.ConfigFileName));
        }

        private static BlacksmithingExecutionRecord ExecuteStep(BlacksmithingStep step, int index, string source)
        {
            var record = new BlacksmithingExecutionRecord
            {
                Order = index,
                Tab = step.Tab.ToString(),
                Action = step.Action,
                Hero = step.HeroName,
                Target = step.Target,
                Reason = step.Reason,
                StaminaAfter = -1
            };

            GranularActivityService.ForgeStep(
                "action_start",
                $"start {step.Tab} {step.Action} for {step.Target} by {step.HeroName}",
                hero: step.HeroName,
                action: step.Action,
                target: step.Target);
            var hero = FindHero(step.HeroName);
            if (hero == null)
            {
                record.Result = "Failed";
                record.Detail = $"hero {step.HeroName} not found";
                GranularActivityService.ForgeStep("action_done", record.Detail, hero: step.HeroName, action: step.Action, target: step.Target, result: record.Result);
                return record;
            }

            var config = LoadConfig();
            if (!SmithingStaminaReader.TryPeekStamina(hero, out var staminaBefore, out _, out _)
                || !config.Policy.CanSpend(staminaBefore))
            {
                record.Result = "Failed";
                record.Detail = $"stamina lock reached for {step.HeroName}";
                GranularActivityService.ForgeStep("action_done", record.Detail, hero: step.HeroName, action: step.Action, target: step.Target, result: record.Result);
                return record;
            }

            record.StaminaBefore = staminaBefore;
            var before = BlacksmithingStateBuilder.ReadCurrencies();

            if (!SmithingStaminaReader.TrySetActiveCraftingHero(hero, out var setDetail))
            {
                record.Result = "Failed";
                record.Detail = setDetail ?? "SetActiveCraftingHero failed";
                GranularActivityService.ForgeStep("action_done", record.Detail, hero: step.HeroName, action: step.Action, target: step.Target, result: record.Result, staminaBefore: staminaBefore);
                return record;
            }

            string execDetail = null;
            bool ok;
            if (step.Tab == SmithingTab.Refine)
            {
                ok = step.Formula != null && step.Formula.FormulaHandle != null
                    && SmithingRefineApi.TryInvokeRefineFormula(hero, step.Formula.FormulaHandle, 1, out execDetail);
                if (step.Formula == null || step.Formula.FormulaHandle == null)
                {
                    execDetail = "refine formula handle unavailable";
                }
            }
            else if (step.Tab == SmithingTab.Smelt)
            {
                ok = SmithingSmeltService.TrySmeltSpecificWeaponNow(hero, step.TargetItemId, source);
                execDetail = ok
                    ? (SmithingSmeltService.LastExecutionResult?.Detail ?? "smelted")
                    : (SmithingSmeltService.LastBlockedReason ?? "smelt failed");
            }
            else
            {
                record.Result = "Skipped";
                record.Detail = "forge steps require the smithy forge surface";
                GranularActivityService.ForgeStep("action_done", record.Detail, hero: step.HeroName, action: step.Action, target: step.Target, result: record.Result, staminaBefore: staminaBefore);
                return record;
            }

            if (SmithingStaminaReader.TryPeekStamina(hero, out var staminaAfter, out _, out _)
                || SmithingStaminaReader.TryReadStamina(hero, out staminaAfter, out _))
            {
                record.StaminaAfter = staminaAfter;
            }

            var after = BlacksmithingStateBuilder.ReadCurrencies();
            foreach (var pair in after)
            {
                var prior = before.ContainsKey(pair.Key) ? before[pair.Key] : 0;
                if (pair.Value != prior)
                {
                    record.Deltas[pair.Key] = pair.Value - prior;
                }
            }

            record.Result = ok ? "Executed" : "Failed";
            record.Detail = execDetail;
            var deltaSummary = record.Deltas.Count > 0
                ? " deltas=" + string.Join(",", record.Deltas.Select(p => p.Key + ":" + p.Value))
                : string.Empty;
            GranularActivityService.ForgeStep(
                "action_done",
                $"{record.Tab} {record.Action} {record.Target} result={record.Result} "
                    + $"stamina {record.StaminaBefore}->{record.StaminaAfter}"
                    + (string.IsNullOrWhiteSpace(record.Detail) ? string.Empty : " detail=" + record.Detail)
                    + deltaSummary,
                hero: step.HeroName,
                action: step.Action,
                target: step.Target,
                result: record.Result,
                staminaBefore: record.StaminaBefore,
                staminaAfter: record.StaminaAfter);
            GranularActivityService.ShowConsoleLine("Forge", record.Action, $"{record.Hero} {record.Target}: {record.Result}" + (string.IsNullOrWhiteSpace(record.Detail) ? string.Empty : " (" + record.Detail + ")"));
            return record;
        }

        private static Hero FindHero(string name)
        {
            // Match by stable object id first, then by display name, so a hero is not lost when
            // the party composition or a display name changes mid-run.
            var heroes = CompanionSmithingQueueService.GetSmithyAvailableHeroes();
            foreach (var hero in heroes)
            {
                if (hero == null)
                {
                    continue;
                }

                if (!string.IsNullOrWhiteSpace(name)
                    && (string.Equals(hero.StringId, name, StringComparison.Ordinal)
                        || string.Equals(hero.Name?.ToString(), name, StringComparison.Ordinal)))
                {
                    return hero;
                }
            }

            if (Hero.MainHero != null && !string.IsNullOrWhiteSpace(name)
                && (string.Equals(Hero.MainHero.StringId, name, StringComparison.Ordinal)
                    || string.Equals(Hero.MainHero.Name?.ToString(), name, StringComparison.Ordinal)))
            {
                return Hero.MainHero;
            }

            return null;
        }

        private static void WriteJsonReport(BlacksmithingRunReport report)
        {
            var sb = new StringBuilder();
            var plan = report.Plan ?? new BlacksmithingPlan();
            var state = report.State ?? new BlacksmithingState();
            sb.AppendLine("{");
            sb.AppendLine($"  \"generatedUtc\": {J(report.GeneratedUtc)},");
            sb.AppendLine($"  \"source\": {J(report.Source)},");
            sb.AppendLine($"  \"mode\": {J(report.Mode)},");
            sb.AppendLine($"  \"status\": {J(report.Status)},");
            sb.AppendLine($"  \"detail\": {J(report.Detail)},");
            sb.AppendLine($"  \"configFound\": {B(report.ConfigFound)},");
            sb.AppendLine($"  \"configLoadError\": {J(report.ConfigLoadError)},");
            sb.AppendLine("  \"policy\": {");
            sb.AppendLine($"    \"staminaLock\": {state.Policy.StaminaLockThreshold},");
            sb.AppendLine($"    \"refineStaminaCost\": {state.Policy.RefineStaminaCost},");
            sb.AppendLine($"    \"smeltStaminaCost\": {state.Policy.SmeltStaminaCost},");
            sb.AppendLine($"    \"forgeStaminaCost\": {state.Policy.ForgeStaminaCost},");
            sb.AppendLine($"    \"maxStepsPerRun\": {state.Policy.MaxStepsPerRun},");
            sb.AppendLine($"    \"maxActionsPerRun\": {state.Policy.MaxActionsPerRun},");
            sb.AppendLine($"    \"preferDoubleRefreshFirst\": {B(state.Policy.PreferDoubleRefreshFirst)}");
            sb.AppendLine("  },");

            sb.AppendLine("  \"heroes\": [");
            for (var i = 0; i < state.Heroes.Count; i++)
            {
                var hero = state.Heroes[i];
                sb.AppendLine("    {");
                sb.AppendLine($"      \"name\": {J(hero.Name)},");
                sb.AppendLine($"      \"isMainHero\": {B(hero.IsMainHero)},");
                sb.AppendLine($"      \"craftingSkill\": {hero.CraftingSkill},");
                sb.AppendLine($"      \"staminaKnown\": {B(hero.StaminaKnown)},");
                sb.AppendLine($"      \"stamina\": {hero.Stamina},");
                sb.AppendLine($"      \"maxStamina\": {hero.MaxStamina},");
                sb.AppendLine($"      \"doubleRefresh\": {B(hero.DoubleRefresh)}");
                sb.AppendLine(i < state.Heroes.Count - 1 ? "    }," : "    }");
            }

            sb.AppendLine("  ],");

            sb.AppendLine("  \"inventory\": {");
            var inventoryRows = state.Inventory.OrderBy(pair => pair.Key, StringComparer.OrdinalIgnoreCase).ToList();
            for (var i = 0; i < inventoryRows.Count; i++)
            {
                sb.AppendLine($"    {J(inventoryRows[i].Key)}: {inventoryRows[i].Value}{(i < inventoryRows.Count - 1 ? "," : string.Empty)}");
            }

            sb.AppendLine("  },");

            sb.AppendLine("  \"currencyTargets\": [");
            for (var i = 0; i < state.CurrencyTargets.Count; i++)
            {
                var target = state.CurrencyTargets[i];
                sb.AppendLine(
                    $"    {{ \"name\": {J(target.Name)}, \"target\": {target.TargetAmount}, \"floor\": {target.KeepFloor}, \"priority\": {target.Priority} }}{(i < state.CurrencyTargets.Count - 1 ? "," : string.Empty)}");
            }

            sb.AppendLine("  ],");

            sb.AppendLine("  \"itemTargets\": [");
            for (var i = 0; i < state.ItemTargets.Count; i++)
            {
                var target = state.ItemTargets[i];
                sb.AppendLine(
                    $"    {{ \"name\": {J(target.Name)}, \"quantity\": {target.Quantity}, \"minimumSkill\": {target.MinimumSkill} }}{(i < state.ItemTargets.Count - 1 ? "," : string.Empty)}");
            }

            sb.AppendLine("  ],");

            sb.AppendLine("  \"questOrders\": [");
            var orders = state.ForgeOptions.Where(option => option.IsQuestOrder).ToList();
            for (var i = 0; i < orders.Count; i++)
            {
                var order = orders[i];
                sb.AppendLine("    {");
                sb.AppendLine($"      \"orderId\": {J(order.OrderId)},");
                sb.AppendLine($"      \"client\": {J(order.ClientName)},");
                sb.AppendLine($"      \"occupation\": {J(order.Occupation)},");
                sb.AppendLine($"      \"item\": {J(order.ItemName)},");
                sb.AppendLine($"      \"rewardGold\": {order.RewardGold},");
                sb.AppendLine($"      \"difficulty\": {order.Difficulty},");
                sb.AppendLine($"      \"requiredSkill\": {order.RequiredSkill}");
                sb.AppendLine(i < orders.Count - 1 ? "    }," : "    }");
            }

            sb.AppendLine("  ],");

            sb.AppendLine("  \"plan\": {");
            sb.AppendLine($"    \"totalMovements\": {plan.TotalMovements},");
            sb.AppendLine($"    \"shouldRest\": {B(plan.ShouldRest)},");
            sb.AppendLine($"    \"restReason\": {J(plan.RestReason)},");
            WriteSteps(sb, plan.Steps);
            WriteForecasts(sb, plan.Forecasts);
            WriteStrings(sb, "notes", plan.Notes, trailingComma: false);
            sb.AppendLine("  },");

            sb.AppendLine("  \"executed\": [");
            for (var i = 0; i < report.Executed.Count; i++)
            {
                var record = report.Executed[i];
                sb.AppendLine("    {");
                sb.AppendLine($"      \"order\": {record.Order},");
                sb.AppendLine($"      \"tab\": {J(record.Tab)},");
                sb.AppendLine($"      \"action\": {J(record.Action)},");
                sb.AppendLine($"      \"hero\": {J(record.Hero)},");
                sb.AppendLine($"      \"target\": {J(record.Target)},");
                sb.AppendLine($"      \"reason\": {J(record.Reason)},");
                sb.AppendLine($"      \"result\": {J(record.Result)},");
                sb.AppendLine($"      \"detail\": {J(record.Detail)},");
                sb.AppendLine($"      \"staminaBefore\": {record.StaminaBefore},");
                sb.AppendLine($"      \"staminaAfter\": {record.StaminaAfter},");
                sb.AppendLine("      \"deltas\": {");
                var deltaRows = record.Deltas.OrderBy(pair => pair.Key, StringComparer.OrdinalIgnoreCase).ToList();
                for (var d = 0; d < deltaRows.Count; d++)
                {
                    sb.AppendLine($"        {J(deltaRows[d].Key)}: {deltaRows[d].Value}{(d < deltaRows.Count - 1 ? "," : string.Empty)}");
                }

                sb.AppendLine("      }");
                sb.AppendLine(i < report.Executed.Count - 1 ? "    }," : "    }");
            }

            sb.AppendLine("  ]");
            sb.AppendLine("}");

            File.WriteAllText(ReportPath, sb.ToString(), new UTF8Encoding(false));
        }

        private static void WriteSteps(StringBuilder sb, List<BlacksmithingStep> steps)
        {
            sb.AppendLine("    \"steps\": [");
            for (var i = 0; i < steps.Count; i++)
            {
                var step = steps[i];
                sb.AppendLine("      {");
                sb.AppendLine($"        \"order\": {step.Order},");
                sb.AppendLine($"        \"tab\": {J(step.Tab.ToString())},");
                sb.AppendLine($"        \"action\": {J(step.Action)},");
                sb.AppendLine($"        \"hero\": {J(step.HeroName)},");
                sb.AppendLine($"        \"target\": {J(step.Target)},");
                sb.AppendLine($"        \"reason\": {J(step.Reason)},");
                sb.AppendLine($"        \"staminaCost\": {step.StaminaCost},");
                sb.AppendLine($"        \"staminaBefore\": {step.StaminaBefore},");
                sb.AppendLine($"        \"staminaAfter\": {step.StaminaAfter},");
                sb.AppendLine($"        \"movementCapacityBefore\": {step.MovementCapacityBefore},");
                sb.AppendLine($"        \"executionSupported\": {B(step.ExecutionSupported)},");
                sb.AppendLine($"        \"occupation\": {J(step.Occupation)},");
                sb.AppendLine($"        \"client\": {J(step.ClientName)},");
                sb.AppendLine($"        \"rewardGold\": {step.RewardGold}");
                sb.AppendLine(i < steps.Count - 1 ? "      }," : "      }");
            }

            sb.AppendLine("    ],");
        }

        private static void WriteForecasts(StringBuilder sb, List<BlacksmithingHeroForecast> forecasts)
        {
            sb.AppendLine("    \"forecasts\": [");
            for (var i = 0; i < forecasts.Count; i++)
            {
                var forecast = forecasts[i];
                sb.AppendLine(
                    $"      {{ \"name\": {J(forecast.Name)}, \"staminaKnown\": {B(forecast.StaminaKnown)}, \"doubleRefresh\": {B(forecast.DoubleRefresh)}, \"staminaBefore\": {forecast.StaminaBefore}, \"staminaAfter\": {forecast.StaminaAfter}, \"movements\": {forecast.Movements}, \"lockedAtEnd\": {B(forecast.LockedAtEnd)} }}{(i < forecasts.Count - 1 ? "," : string.Empty)}");
            }

            sb.AppendLine("    ],");
        }

        private static void WriteStrings(StringBuilder sb, string name, List<string> values, bool trailingComma)
        {
            values = values ?? new List<string>();
            sb.AppendLine($"    \"{name}\": [");
            for (var i = 0; i < values.Count; i++)
            {
                sb.AppendLine($"      {J(values[i])}{(i < values.Count - 1 ? "," : string.Empty)}");
            }

            sb.AppendLine(trailingComma ? "    ]," : "    ]");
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

        private static string B(bool value)
        {
            return value ? "true" : "false";
        }

        private sealed class BlacksmithingExecutionRecord
        {
            public int Order { get; set; }
            public string Tab { get; set; }
            public string Action { get; set; }
            public string Hero { get; set; }
            public string Target { get; set; }
            public string Reason { get; set; }
            public string Result { get; set; }
            public string Detail { get; set; }
            public int StaminaBefore { get; set; }
            public int StaminaAfter { get; set; }
            public Dictionary<string, int> Deltas { get; } = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        }

        private sealed class BlacksmithingRunReport
        {
            public string GeneratedUtc { get; set; }
            public string Source { get; set; }
            public string Mode { get; set; }
            public string Status { get; set; }
            public string Detail { get; set; }
            public bool ConfigFound { get; set; }
            public string ConfigLoadError { get; set; }
            public BlacksmithingState State { get; set; }
            public BlacksmithingPlan Plan { get; set; }
            public List<BlacksmithingExecutionRecord> Executed { get; set; } = new List<BlacksmithingExecutionRecord>();
        }
    }
}
