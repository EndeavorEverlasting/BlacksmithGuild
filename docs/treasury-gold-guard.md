# Treasury Gold Guard

The Treasury Gold Guard is a repository feature that runs automatically in every campaign, new game, and loaded save.

## Rule

- Measure the player's denars on the first tick and keep the highest measured value as the anchor.
- When the player's denars fall at least **250,000** below the anchor and are below **1,000,000**, grant only enough denars to return to **1,000,000**.
- After the top-up, reset the anchor to **1,000,000**.
- If denars rise above the anchor, raise the anchor to the new high value.
- If denars are already at or above 1,000,000 when they fall 250,000 from a higher anchor, no grant is needed; rebase the anchor to the current value.
- Persist the anchor in campaign save data, so it survives save/load and continues across gameplay sessions.

## Where it runs

- `SubModule.OnApplicationTick` polls the guard before the dev-tools gate, so it works even when developer tools are disabled.
- `BlacksmithGuildCampaignBehavior.SyncData` saves and restores the anchor.
- `GoldDeficitGuardPolicy` contains the pure math and is covered by `scripts/verify-treasury-gold-guard-contract.ps1`.
- The action uses the same native `GiveGoldAction.ApplyBetweenCharacters` path as the trainer gold grant.

## Optional config

Create `BlacksmithGuild_GoldDeficitGuard.json` in the Bannerlord install folder to override defaults:

```json
{
  "enabled": true,
  "targetGold": 1000000,
  "deficitThreshold": 250000
}
```

If the file is absent or unreadable, the guard uses the defaults above with `enabled: true`.

## Report and log

The guard writes `BlacksmithGuild_TreasuryGoldGuard.json` in the Bannerlord install folder after the first measurement and after each top-up. It also logs `[TBG GOLD GUARD]` lines in `BlacksmithGuild_Phase1.log` and shows one short in-game notice after a top-up.

The running game only uses this source after a mod reload with the rebuilt DLL. The installed/rebuilt DLL stays in the repository module output while the current game process is open.
