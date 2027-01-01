# Party speed management

**Scope:** operator and agent party-speed planning for large parties with herding pressure and surplus cargo. This is repository-wide and read-only. It does not sell, discard, buy, move, add troops, or change game state.

## Command surface

Use the click wrapper `Run-PartySpeedAdvisor.cmd`, or run the inbox command directly:

```powershell
.\Run-PartySpeedAdvisor.cmd
.\forge.ps1 -Command AnalyzePartySpeed -Wait
.\forge.ps1 -Command ShowPartySpeedPlan -Wait
```

The report is `BlacksmithGuild_PartySpeedPlan.json`. The cached replay does not rescan the party.

## Policy

- **Speed first, food only.** Profit trading is not the goal and is marked `profitTradingDeprioritized: true`. Selling surplus is disposal, not a trade route.
- **Town trade first.** Sell surplus animals and goods at a settlement Trade menu before any discard. Discard only named stacks the merchant cannot buy, or when no settlement trade menu is reachable. Never click the discard-panel Take All double-arrow. See [`party-disposal-governance.md`](party-disposal-governance.md).
- **Food reserve is protected.** Keep at least the floor of 8 food items, at least 3 food types, and up to a 7-day food reserve (`FoodDemandPolicy.TargetFoodBufferDays`). Only food above that reserve is surplus. If food is low or critical, food runway is the first action.
- **Herd target is total party men.** Herding starts when inventory animals exceed total party men. The documented fallback formula is `-0.3 x (animals - men) / men`, capped at `-0.8`. Never add troops to dilute herding.
- **Fast mount reserve.** Keep the fastest mountable animals up to the healthy footman count for the **Footmen on horses** bonus. Other animals are excess and rank by type and speed for disposal, livestock and unknown first.
- **Protected items.** Quest items, unique items, and non-merchandise items stay on the keep list. They are not offered as surplus.
- **Capacity guard.** If removing animals would make the remaining safe load exceed carrying capacity, the plan keeps just enough extra animals within the herd headroom to avoid overburdening the party.

## What the plan reports

- Native `MobileParty.SpeedExplained.GetLines()` breakdown and current native speed.
- Current animals, member men, herding excess, herding penalty, planned animals, and planned herding penalty.
- Current weight, capacity, surplus weight, surplus cargo weight, planned weight, planned capacity, and projected buffer.
- Food runway and the protected food reserve.
- Scenarios: `current`, `herd_only`, `cargo_only`, and `combined_plan`, with estimated speed and speed gain.
- Prioritized `actions`: protect food runway, reduce herding and excess animals, sell surplus cargo town-first, heal wounded, reduce prisoners, consider fast mounts after cleaning the herd, and review other native speed lines.
- `disposalItems`: named surplus rows, keep quantity, surplus quantity, surplus weight, base value, priority, and the town-trade-first rule.
- `keepItems`: protected food, fastest mount reserve, and protected quest/unique items.

Speed gain is an estimate. Native herding/cargo lines are used when available; otherwise the herding formula is a fallback. The report does not claim live runtime proof until an operator applies the plan and verifies the Party Speed tooltip.

## Contract and validation

- Contract: `.tbg/workflows/party-speed-management.contract.json`.
- Validators:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/tbg/Test-TbgPartySpeedManagement.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/verify-party-disposal-governance-contract.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/verify-clickable-command-surface.ps1
```
