using System.Collections.Generic;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Codified baseline of the most expensive weapon specifications observed in the live
    /// game authorship ledger (BlacksmithGuild_BlacksmithItemAuthorshipLog.jsonl).
    /// These entries seed every high-value reconciliation scan and give order/ladder reuse
    /// a useful starting point on a fresh save or after a reload. The live sampler replaces
    /// a seed whenever it finds a more valuable specification and stores the merged catalog
    /// in BlacksmithGuild_HighValueSpecifications.json.
    /// </summary>
    internal static class HighValueSpecificationSeedCatalog
    {
        public const string Source = "observed-live-authorship-ledger";

        private static readonly HighValueSpecificationEntry[] Seeds =
        {
            new HighValueSpecificationEntry
            {
                TemplateId = "Dagger",
                TemplateName = "Dagger",
                NativeValue = 9184,
                ObservedValue = 9184,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Bottleneck Desert Grip", "Etched Highland Dagger Guard", "Broad Skaen Blade", "Faceted Chalice Pommel" },
                Scales = new[] { 130, 100, 140, 60 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "Javelin",
                TemplateName = "Javelin",
                NativeValue = 3967,
                ObservedValue = 3967,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Oaken Javelin Shaft", "Riveted Spear Head Reinforcement", "Narrow Menavlon Head", "Riveted Spear Pommel" },
                Scales = new[] { 100, 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "Mace",
                TemplateName = "Mace",
                NativeValue = 12059,
                ObservedValue = 12059,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Angular Fine Steel Mace Handle", "Eastern Flanged Steel Mace Head", "Southern Ornamental Pommel" },
                Scales = new[] { 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "OneHandedAxe",
                TemplateName = "One Handed Axe",
                NativeValue = 9830,
                ObservedValue = 9830,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Oaken Handle With Pointy End", "Round Bitted Fine Steel Hatchet Head", "Rounded Ornamental Pommel" },
                Scales = new[] { 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "OneHandedSword",
                TemplateName = "One Handed Sword",
                NativeValue = 23939,
                ObservedValue = 23939,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Bottleneck Desert Grip", "Knobbed Bronze Guard", "Thamaskene Steel Kaskara Blade", "Southern Faceted Pommel" },
                Scales = new[] { 100, 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "Pike",
                TemplateName = "Pike",
                NativeValue = 68202,
                ObservedValue = 68202,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Extra Long Mahogany Shaft", "None", "Long Glaive Head", "None" },
                Scales = new[] { 100, 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "ThrowingAxe",
                TemplateName = "Throwing Axe",
                NativeValue = 2509,
                ObservedValue = 2509,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Hardened Short Hardwood Throwing Axe Handle", "Franziska Head" },
                Scales = new[] { 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "ThrowingKnife",
                TemplateName = "Throwing Knife",
                NativeValue = 2693,
                ObservedValue = 2693,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Bottleneck Desert Grip", "Knobbed Diamond Dagger Guard", "Throwing Knife Blade", "Three Branched Pommel" },
                Scales = new[] { 100, 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "TwoHandedAxe",
                TemplateName = "Two Handed Axe",
                NativeValue = 43358,
                ObservedValue = 43358,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Hardened Oaken Two Handed Axe Handle", "Large Northern Broad Head With Decorated Neck", "Southern Ornamental Pommel" },
                Scales = new[] { 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "TwoHandedMace",
                TemplateName = "Two Handed Mace",
                NativeValue = 26080,
                ObservedValue = 26080,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Hardened Oaken Two Handed Axe Handle", "Heavy Morning Star Head", "Southern Ornamental Pommel" },
                Scales = new[] { 100, 100, 100 }
            },
            new HighValueSpecificationEntry
            {
                TemplateId = "TwoHandedSword",
                TemplateName = "Two Handed Sword",
                NativeValue = 86059,
                ObservedValue = 86059,
                Tierf = 0f,
                Unlocked = true,
                Source = Source,
                PieceNames = new[] { "Green Leather Grip", "Cusped Southern Guard", "Thamaskene Steel Kaskara Blade", "Fian's Pommel" },
                Scales = new[] { 100, 100, 100, 100 }
            }
        };

        public static IReadOnlyList<HighValueSpecificationEntry> All => Seeds;
    }
}
