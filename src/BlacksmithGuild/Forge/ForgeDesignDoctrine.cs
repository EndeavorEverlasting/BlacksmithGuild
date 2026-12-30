using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Game-free blacksmithing design doctrine shared by every harness, lifecycle and agent.
    /// Single entry point: Smithing.cmd (scripts/tbg/Invoke-TbgSmithing.ps1), action "doctrine".
    /// Contract: .tbg/workflows/blacksmithing-design-doctrine.contract.json
    /// Doc: docs/conventions/blacksmithing-design-doctrine.md
    ///
    /// Provenance (operator screen recordings, 2026-12-29):
    /// - "Screen Recording 2026-12-29 211413.mp4": the operator built the dagger a client asked
    ///   for, moved the Size slider and swapped pieces while reading the live stat preview and
    ///   Order Difficulty, and crafted with the newest unlocked parts to research and unlock
    ///   new parts.
    /// - "Screen Recording 2026-12-29 213448.mp4": the newest part is not always the best part.
    ///   The older Faceted Oval Dagger Guard gave Swing Cut Damage 34; the newer Broad-Armed
    ///   Dagger Guard gave 32. The same video shows the naming text box in the
    ///   "Weapon Crafted!" dialog before Done: a typed title becomes the item title.
    ///
    /// The title below is set on the design and crafting logic BEFORE the craft finishes, so
    /// the semantic metadata travels in the item title itself. BlacksmithItemAuthorshipService
    /// then appends " forged by <Hero Name> (Smithing <level>)".
    /// </summary>
    public static class ForgeDesignDoctrine
    {
        public const string ContractId = "blacksmithing-design-doctrine";
        public const string OrderTitleTag = "Order";
        public const string ResearchTitleTag = "Research";
        public const string PartsLabel = "Pieces";
        public const string SizeLabel = "Size";
        public const string FieldSeparator = " | ";
        public const string StatSeparator = "; ";

        public static string ScaleSignature(int[] scales)
        {
            if (scales == null || scales.Length == 0)
            {
                return string.Empty;
            }

            return string.Join("/", scales.Select(s => s.ToString(CultureInfo.InvariantCulture)));
        }

        public static string PartsSignature(IList<string> pieceNames)
        {
            if (pieceNames == null || pieceNames.Count == 0)
            {
                return string.Empty;
            }

            return string.Join("+", pieceNames.Select(SanitizeToken).Where(n => n.Length > 0));
        }

        public static string BuildStatChip(string label, float crafted, float required)
        {
            return SanitizeToken(label) + " " +
                crafted.ToString("0.##", CultureInfo.InvariantCulture) + "/" +
                required.ToString("0.##", CultureInfo.InvariantCulture);
        }

        public static string StatLabel(string statTypeName)
        {
            switch (statTypeName ?? string.Empty)
            {
                case "SwingDamage": return "SwingCut";
                case "ThrustDamage": return "ThrustPierce";
                case "SwingSpeed": return "SwingSpd";
                case "ThrustSpeed": return "ThrustSpd";
                case "Handling": return "Handling";
                case "WeaponReach": return "Reach";
                case "Weight": return "Weight";
                case "Accuracy": return "Accuracy";
                case "MissileDamage": return "MissileDmg";
                case "MissileSpeed": return "MissileSpd";
                case "StackAmount": return "Stack";
                default: return statTypeName ?? string.Empty;
            }
        }

        /// <summary>
        /// Semantic title for a crafted order weapon. Example:
        /// "Dagger [Order] | Client: X | SwingCut 34/28; ThrustPierce 35/35 | Pieces: Kama Blade+Faceted Oval Dagger Guard+Grip+Pommel | Size: 100/100/100/100"
        /// </summary>
        public static string BuildSemanticOrderTitle(
            string templateName,
            string clientName,
            IList<string> statChips,
            IList<string> pieceNames,
            int[] scales)
        {
            var parts = new List<string>();
            parts.Add(TitlePrefix(templateName, OrderTitleTag));

            var client = SanitizeToken(clientName);
            if (client.Length > 0)
            {
                parts.Add("Client: " + client);
            }

            if (statChips != null && statChips.Count > 0)
            {
                parts.Add(string.Join(StatSeparator, statChips.Where(c => !string.IsNullOrWhiteSpace(c))));
            }

            var pieces = PartsSignature(pieceNames);
            if (pieces.Length > 0)
            {
                parts.Add(PartsLabel + ": " + pieces);
            }

            var size = ScaleSignature(scales);
            if (size.Length > 0)
            {
                parts.Add(SizeLabel + ": " + size);
            }

            return string.Join(FieldSeparator, parts);
        }

        /// <summary>
        /// Semantic title for a craft-and-smelt research dagger. Example:
        /// "Dagger [Research] | Pieces: Kama Blade+Faceted Oval Dagger Guard+Grip+Pommel | Size: 100/100/100/100"
        /// </summary>
        public static string BuildSemanticResearchTitle(string templateName, IList<string> pieceNames, int[] scales)
        {
            var parts = new List<string>();
            parts.Add(TitlePrefix(templateName, ResearchTitleTag));

            var pieces = PartsSignature(pieceNames);
            if (pieces.Length > 0)
            {
                parts.Add(PartsLabel + ": " + pieces);
            }

            var size = ScaleSignature(scales);
            if (size.Length > 0)
            {
                parts.Add(SizeLabel + ": " + size);
            }

            return string.Join(FieldSeparator, parts);
        }

        private static string TitlePrefix(string templateName, string tag)
        {
            var name = SanitizeToken(templateName);
            if (name.Length == 0)
            {
                name = "Weapon";
            }

            return name + " [" + tag + "]";
        }

        private static string SanitizeToken(string value)
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                return string.Empty;
            }

            var sb = new StringBuilder(value.Length);
            foreach (var ch in value.Trim())
            {
                if (ch == '|' || ch == ';' || ch == '[' || ch == ']' || ch == ',' || ch == '+' || ch == '\r' || ch == '\n')
                {
                    sb.Append('/');
                }
                else if (!char.IsControl(ch))
                {
                    sb.Append(ch);
                }
            }

            return sb.ToString().Trim();
        }
    }
}
