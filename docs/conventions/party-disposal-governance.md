# Party inventory and herd disposal governance

**Scope:** every lifecycle that can dispose of party items, cargo, or animals: manual operator assistance, live game computer use, campaign runtime governor/regent and route council, horse/food/trade advisories, scripts, trainer/console helpers, and future automated trade flows. This is standing repository governance, not a one-sprint rule.

## Rule

1. **Town trade first.** Before discarding surplus party items or animals, open the settlement **Trade** menu, preferably with a town. Sell everything the merchant can buy first, so disposal earns denars. Do not discard saleable surplus while a town merchant with gold is reachable.
2. **Sell first, discard only the remainder.** If the merchant runs out of gold or cannot buy an item, sell what the merchant can afford, then discard only what is still needed to make the party functional again.
3. **Discard fallback.** Use the inventory **Discard** tray only when no settlement/trade menu is reachable, or after the town merchant cannot buy the remaining surplus. Discard only named unwanted stacks; never mass-discard cargo that can be sold elsewhere.
4. **Never click the discard-panel Take All double-arrow.** Move specific unwanted items one stack at a time. Keep an explicit keep-list (fastest/highest-value reserve mounts, target herd size) and verify counts before confirming **Done**.
5. **Herd target before discard.** Herding starts when inventory animals exceed total party men. The penalty is `-0.3 x (animals - men) / men`, capped at `-0.8`. To remove herding without shrinking the party, reduce inventory animals to at most the party men count, and keep the fastest reserve mounts needed for the **Footmen on horses** bonus. Do not add troops to dilute herding: that lowers Base speed and does not remove the cap.
6. **Evidence.** Record merchant gold before and after, denars received, keep-list counts, discarded counts, and the resulting Party Speed tooltip (Herding and Cargo lines absent or zero, total speed). If trade was unavailable, record why the discard fallback was required.
7. **Speed plan before disposal.** Run `Run-PartySpeedAdvisor.cmd` or `AnalyzePartySpeed` before a speed cleanup. It produces the read-only food reserve, fastest mount keep-list, named disposal rows, town-trade-first action order, and estimated speed gain in `BlacksmithGuild_PartySpeedPlan.json`. See [`party-speed-management.md`](party-speed-management.md).

## Decision table

| Situation | Action |
|---|---|
| Town or settlement trade menu reachable and merchant has gold | Open **Trade**, sell unwanted surplus first; track keep-list counts. |
| Merchant gold runs out with surplus remaining | Take the sale, leave trade, discard only the unbuyable remainder needed for party function. |
| No settlement/trade menu reachable | Discard only the named unwanted surplus needed for party function; never Take All. |
| Surplus contains fastest reserve mounts | Keep up to the herd allowance (for example 90 animals for 93 men, leaving headroom); sell/discard slower or excess animals first. |
| Herding still shown in Party Speed tooltip | Reduce inventory animals further; check total men and keep-list; do not add troops. |

## Live runbook (summary)

1. Enter the town, open **Trade**, and inspect merchant gold and the party's unwanted stacks.
2. Sell unwanted surplus within merchant gold; use per-unit clicks for high-value stacks the merchant cannot fully buy, and full-stack transfer only when it fits merchant gold.
3. Preserve the keep-list exactly (counts matter). Confirm the party speed tooltip has no Herding line.
4. If trade is unavailable or incomplete, open inventory and move only the named unwanted stacks to **Discard**; never use the top-left Take All double-arrow.
5. Confirm **Done**, then verify Party Speed, party count, and carrying capacity. Record evidence.

## Validation

`scripts/verify-party-disposal-governance-contract.ps1` asserts this document, the `AGENTS.md` governance contract, the live computer-use convention, the `HerdLedgerService` sell posture, and the party speed plan carry the town-trade-first rule and discard fallback.
