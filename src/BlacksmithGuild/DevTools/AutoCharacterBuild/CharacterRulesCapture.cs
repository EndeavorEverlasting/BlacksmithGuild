using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterCreationContent;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.Extensions;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    /// <summary>
    /// Records the character rules the running game actually uses: option rewards, which options each
    /// family unlocks, skill ceilings, and perks. Analysis reads this file, so nothing is remembered or guessed.
    /// </summary>
    public static class CharacterRulesCapture
    {
        public const string RulesFileName = "BlacksmithGuild_CharacterRules.json";
        public const string ObservedFileName = "BlacksmithGuild_CharacterObserved.json";
        private const int CeilingScanMax = 330;

        private static readonly List<KeyValuePair<string, string>> Selections = new List<KeyValuePair<string, string>>();
        private static readonly List<KeyValuePair<string, List<string>>> Visits = new List<KeyValuePair<string, List<string>>>();

        public static void ResetSession()
        {
            Selections.Clear();
            Visits.Clear();
        }

        public static void RecordVisit(string menuId, IEnumerable<object> options)
        {
            if (Visits.Any(visit => visit.Key == menuId))
            {
                return;
            }

            Visits.Add(new KeyValuePair<string, List<string>>(
                menuId,
                options.OfType<NarrativeMenuOption>().Select(option => option.StringId).ToList()));
        }

        public static void RecordSelection(string menuId, string optionId)
        {
            Selections.RemoveAll(entry => entry.Key == menuId);
            Selections.Add(new KeyValuePair<string, string>(menuId, optionId));
        }

        /// <summary>
        /// Called once per creation session. With attach=true the player has already made picks,
        /// so the family probe is skipped; the menus, rewards, ceilings and perks are the same.
        /// </summary>
        public static void CaptureRules(object managerObject, bool attach = false)
        {
            var errors = new List<string>();
            var root = NewHeader("tbg.character-rules.v1");
            try
            {
                var manager = managerObject as CharacterCreationManager;
                if (manager == null)
                {
                    errors.Add("character creation manager has an unexpected type");
                }
                else
                {
                    root["culture"] = manager.CharacterCreationContent.SelectedCulture?.StringId;
                    root["baseline"] = DescribeHero(Hero.MainHero);
                    root["model"] = DescribeModel();
                    root["skills"] = DescribeSkills(errors);
                    root["perks"] = DescribePerks();
                    root["menus"] = manager.NarrativeMenus.Select(menu => (object)DescribeMenu(menu, errors)).ToList();
                    if (attach)
                    {
                        root["attach"] = true;
                        root["capturedAtMenu"] = manager.CurrentMenu?.StringId;
                        root["families"] = new List<object>();
                    }
                    else
                    {
                        root["families"] = ProbeFamilies(manager, errors);
                    }
                }
            }
            catch (Exception ex)
            {
                errors.Add($"capture failed: {ex.GetType().Name}: {ex.Message}");
            }

            root["errors"] = errors.Cast<object>().ToList();
            root["complete"] = errors.Count == 0;
            Write(RulesFileName, root);
        }

        /// <summary>Records the finished character, so predictions can be compared with the real result.</summary>
        public static void CaptureObserved(Hero hero)
        {
            if (hero == null || Selections.Count == 0)
            {
                return;
            }

            try
            {
                var root = NewHeader("tbg.character-observed.v1");
                root["mode"] = CharacterBuildVariantConfigService.ActiveConfig?.Mode ?? "none";
                root["candidateId"] = CharacterBuildVariantConfigService.ActiveConfig?.CandidateId;
                root["culture"] = hero.Culture?.StringId;
                root["hero"] = DescribeHero(hero);
                root["route"] = Selections
                    .Select(entry => (object)new Dictionary<string, object> { ["menuId"] = entry.Key, ["optionId"] = entry.Value })
                    .ToList();
                root["visits"] = Visits
                    .Select(entry => (object)new Dictionary<string, object>
                    {
                        ["menuId"] = entry.Key,
                        ["offered"] = entry.Value.Cast<object>().ToList()
                    })
                    .ToList();
                Write(ObservedFileName, root);
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG CHARACTER] observed capture failed: {ex.Message}", showInGame: false);
            }
        }

        private static Dictionary<string, object> NewHeader(string schema)
        {
            return new Dictionary<string, object>
            {
                ["schema"] = schema,
                ["capturedUtc"] = DateTime.UtcNow.ToString("o"),
                ["gameVersion"] = ApplicationVersion.FromParametersFile().ToString(),
                ["moduleVersionId"] = typeof(CharacterRulesCapture).Assembly.ManifestModule.ModuleVersionId.ToString()
            };
        }

        private static Dictionary<string, object> DescribeHero(Hero hero)
        {
            var developer = hero.HeroDeveloper;
            return new Dictionary<string, object>
            {
                ["level"] = hero.Level,
                ["attributes"] = Attributes.All.ToDictionary(a => a.StringId, a => (object)hero.GetAttributeValue(a)),
                ["focus"] = Skills.All.ToDictionary(s => s.StringId, s => (object)developer.GetFocus(s)),
                ["skills"] = Skills.All.ToDictionary(s => s.StringId, s => (object)hero.GetSkillValue(s)),
                ["unspentFocus"] = developer.UnspentFocusPoints,
                ["unspentAttributes"] = developer.UnspentAttributePoints
            };
        }

        private static Dictionary<string, object> DescribeModel()
        {
            var model = Campaign.Current.Models.CharacterDevelopmentModel;
            return new Dictionary<string, object>
            {
                ["type"] = model.GetType().FullName,
                ["maxAttribute"] = model.MaxAttribute,
                ["maxFocusPerSkill"] = model.MaxFocusPerSkill,
                ["focusPointsPerLevel"] = model.FocusPointsPerLevel,
                ["levelsPerAttributePoint"] = model.LevelsPerAttributePoint
            };
        }

        private static List<object> DescribeSkills(List<string> errors)
        {
            var model = Campaign.Current.Models.CharacterDevelopmentModel;
            var result = new List<object>();
            foreach (var skill in Skills.All)
            {
                // ceilings[attribute][focus]: the skill level at which the game's learning rate reaches zero.
                var ceilings = new List<object>();
                for (var attribute = 0; attribute <= model.MaxAttribute; attribute++)
                {
                    var owner = new PropertyOwner<CharacterAttribute>();
                    foreach (var governing in skill.Attributes)
                    {
                        owner.SetPropertyValue(governing, attribute);
                    }

                    var row = new List<object>();
                    for (var focus = 0; focus <= model.MaxFocusPerSkill; focus++)
                    {
                        row.Add(FindCeiling(model, owner, focus, skill));
                    }

                    ceilings.Add(row);
                }

                if (skill.Attributes.Length == 0)
                {
                    errors.Add($"skill has no governing attribute: {skill.StringId}");
                }

                result.Add(new Dictionary<string, object>
                {
                    ["id"] = skill.StringId,
                    ["name"] = skill.Name?.ToString(),
                    ["attributes"] = skill.Attributes.Select(a => (object)a.StringId).ToList(),
                    ["ceilings"] = ceilings
                });
            }

            return result;
        }

        private static int FindCeiling(
            TaleWorlds.CampaignSystem.ComponentInterfaces.CharacterDevelopmentModel model,
            PropertyOwner<CharacterAttribute> owner,
            int focus,
            SkillObject skill)
        {
            for (var level = 0; level < CeilingScanMax; level++)
            {
                if (model.CalculateLearningRate(owner, focus, level, skill).ResultNumber <= 0f)
                {
                    return level;
                }
            }

            return CeilingScanMax;
        }

        private static List<object> DescribePerks()
        {
            return PerkObject.All
                .Where(perk => perk.Skill != null && !perk.IsTrash)
                .OrderBy(perk => perk.Skill.StringId)
                .ThenBy(perk => perk.RequiredSkillValue)
                .Select(perk => (object)new Dictionary<string, object>
                {
                    ["id"] = perk.StringId,
                    ["name"] = perk.Name?.ToString(),
                    ["skill"] = perk.Skill.StringId,
                    ["requiredSkill"] = (int)perk.RequiredSkillValue,
                    ["alternative"] = perk.AlternativePerk?.StringId,
                    ["primary"] = perk.PrimaryDescription?.ToString(),
                    ["secondary"] = perk.SecondaryDescription?.ToString()
                })
                .ToList();
        }

        private static Dictionary<string, object> DescribeMenu(NarrativeMenu menu, List<string> errors)
        {
            return new Dictionary<string, object>
            {
                ["id"] = menu.StringId,
                ["inputMenuId"] = menu.InputMenuId,
                ["outputMenuId"] = menu.OutputMenuId,
                ["title"] = menu.Title?.ToString(),
                ["options"] = menu.CharacterCreationMenuOptions
                    .Select(option => (object)DescribeOption(option, errors))
                    .ToList()
            };
        }

        private static Dictionary<string, object> DescribeOption(NarrativeMenuOption option, List<string> errors)
        {
            var args = ReadArgs(option, errors);
            return new Dictionary<string, object>
            {
                ["id"] = option.StringId,
                ["text"] = option.Text?.ToString(),
                ["skills"] = (args.AffectedSkills ?? new MBList<SkillObject>()).Select(s => (object)s.StringId).ToList(),
                ["skillLevels"] = args.SkillLevelToAdd,
                ["focus"] = args.FocusToAdd,
                ["attribute"] = args.EffectedAttribute?.StringId,
                ["attributeLevels"] = args.AttributeLevelToAdd,
                ["unspentFocus"] = args.UnspentFocusToAdd,
                ["unspentAttributes"] = args.UnspentAttributeToAdd,
                ["renown"] = args.RenownToAdd,
                ["gold"] = args.GoldToAdd,
                ["effectText"] = args.PositiveEffectText?.ToString()
            };
        }

        /// <summary>
        /// The game fills an option's Args only when that option is used, which is why the earlier catalog saw zeros.
        /// Filling a separate Args object reads the same rewards without touching the option.
        /// </summary>
        private static NarrativeMenuOptionArgs ReadArgs(NarrativeMenuOption option, List<string> errors)
        {
            var args = new NarrativeMenuOptionArgs();
            var getter = typeof(NarrativeMenuOption)
                .GetField("_getNarrativeMenuOptionArgs", BindingFlags.Instance | BindingFlags.NonPublic)
                ?.GetValue(option) as GetNarrativeMenuOptionArgsDelegate;
            if (getter == null)
            {
                errors.Add($"reward source unavailable: {option.StringId}");
                return args;
            }

            getter(args);
            return args;
        }

        /// <summary>
        /// Selects each family in turn, as a player clicking through them would, and asks the game which later
        /// options it unlocks. The selection is cleared afterwards. Effects apply only when creation finishes.
        /// </summary>
        private static List<object> ProbeFamilies(CharacterCreationManager manager, List<string> errors)
        {
            var result = new List<object>();
            var familyMenu = manager.CurrentMenu;
            if (familyMenu == null || manager.SelectedOptions.Count != 0)
            {
                errors.Add("family probe needs the first menu with nothing selected");
                return result;
            }

            var laterMenus = manager.NarrativeMenus.Where(menu => menu != familyMenu).ToList();
            foreach (var family in manager.GetSuitableNarrativeMenuOptions().ToList())
            {
                try
                {
                    manager.OnNarrativeMenuOptionSelected(family);
                    result.Add(new Dictionary<string, object>
                    {
                        ["optionId"] = family.StringId,
                        ["occupation"] = manager.CharacterCreationContent.SelectedParentOccupation,
                        ["offered"] = laterMenus.ToDictionary(
                            menu => menu.StringId,
                            menu => (object)menu.CharacterCreationMenuOptions
                                .Where(option => option.OnCondition(manager))
                                .Select(option => (object)option.StringId)
                                .ToList())
                    });
                }
                catch (Exception ex)
                {
                    errors.Add($"family probe failed for {family.StringId}: {ex.Message}");
                }
                finally
                {
                    manager.SelectedOptions.Remove(familyMenu);
                }
            }

            return result;
        }

        private static void Write(string fileName, Dictionary<string, object> root)
        {
            try
            {
                var sb = new StringBuilder();
                AppendJson(sb, root);
                var path = Path.Combine(BasePath.Name, fileName);
                var temporary = path + ".tmp";
                File.WriteAllText(temporary, sb.ToString(), new UTF8Encoding(false));
                if (File.Exists(path))
                {
                    File.Delete(path);
                }

                File.Move(temporary, path);
                GuildLog.Info($"[TBG CHARACTER] wrote {fileName}", showInGame: false);
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG CHARACTER] could not write {fileName}: {ex.Message}", showInGame: false);
            }
        }

        internal static void AppendJson(StringBuilder sb, object value)
        {
            switch (value)
            {
                case null:
                    sb.Append("null");
                    break;
                case bool flag:
                    sb.Append(flag ? "true" : "false");
                    break;
                case int number:
                    sb.Append(number);
                    break;
                case Dictionary<string, object> map:
                    sb.Append('{');
                    var firstEntry = true;
                    foreach (var entry in map)
                    {
                        sb.Append(firstEntry ? "" : ",");
                        firstEntry = false;
                        AppendString(sb, entry.Key);
                        sb.Append(':');
                        AppendJson(sb, entry.Value);
                    }

                    sb.Append('}');
                    break;
                case List<object> list:
                    sb.Append('[');
                    for (var i = 0; i < list.Count; i++)
                    {
                        sb.Append(i == 0 ? "" : ",");
                        AppendJson(sb, list[i]);
                    }

                    sb.Append(']');
                    break;
                default:
                    AppendString(sb, value.ToString());
                    break;
            }
        }

        private static void AppendString(StringBuilder sb, string value)
        {
            sb.Append('"');
            foreach (var c in value)
            {
                if (c == '"' || c == '\\')
                {
                    sb.Append('\\').Append(c);
                }
                else if (c < ' ')
                {
                    sb.Append("\\u").Append(((int)c).ToString("x4"));
                }
                else
                {
                    sb.Append(c);
                }
            }

            sb.Append('"');
        }
    }
}
