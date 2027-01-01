# The Blacksmith Guild Codebase Map

Load only the smallest surface required by the active `.tbg` skill and workflow contract.

## Root coordination

- `AGENTS.md` — safe bootloader, universal safety, proof ladder, and lane router.
- `CLAUDE.md` — Claude adapter subordinate to `AGENTS.md`.
- `docs/AI_HARNESS_ENTRYPOINT.md` — canonical fresh-agent front door from rules through workflow selection, validation, artifacts, and handoff.
- `CODEBASE_MAP.md` — this smallest-surface navigation map.
- `.tbg/skills/manifest.json` — canonical v2 skill router, ownership, validators, artifacts, and proof ceilings.
- `.tbg/harness/manifest.json` — central path registry and harness doctrine.
- `.tbg/workflows/` — executable workflow contracts.
- `.gitignore` — generated-output, secret, save, crash-dump, and machine-local evidence boundary.
- `artifacts/latest/` — generated current-state and handoff surfaces; freshness must be proven.

## E2E and machine-readable continuation

- `.tbg/harness/e2e/profiles.json` — static, build, read-only runtime, and disposable-save profiles.
- `.tbg/workflows/end-to-end-validation.contract.json` — composed validation sequence and proof promotion rules.
- `.tbg/workflows/tbg-sprint-capsule.contract.json` — handoff compression contract.
- `.tbg/harness/consumer-handoffs.registry.json` — AgentSwitchboard and SysAdminSuite authority/readiness rules.
- `.tbg/harness/e2e-artifact-types.registry.json` — closed run artifact roles.
- `scripts/tbg/Invoke-TbgEndToEndValidation.ps1` — one-command profile runner.
- `scripts/tbg/Test-TbgEndToEndHarness.ps1` — PowerShell contract validator.
- `scripts/tbg/New-TbgSprintCapsule.ps1` — path-free machine-readable handoff generator.
- `tests/harness/test_tbg_end_to_end_harness.py` — dependency-free Linux/static contract.
- `.local/tbg-e2e-runs/` — ignored run contexts and raw harness outputs.

## One-click test spine

- `ForgeTest.cmd` — universal operator front door; double-click to run tests.
- `.tbg/workflows/one-click-test.contract.json` — one-click test workflow contract.
- `.tbg/harness/schemas/one-click-test-*.schema.json` — one-click test run context, catalog entry, profile, event, artifact registry, and result schemas.
- `.tbg/harness/test-catalog.d/**/*.test.json` — discoverable test descriptors; new tests register here without editing the CMD.
- `.tbg/harness/test-profiles.d/*.profile.json` — discoverable profiles selecting tests by tags/IDs.
- `.tbg/harness/fixtures/one-click-test/*.fixture.json` — discovery, duplicate, and cycle fixtures.
- `scripts/tbg/Invoke-TbgOneClickTest.ps1` — orchestrator: run, list, status, event emission, artifact writing.
- `scripts/tbg/Write-TbgLiveTestConsole.ps1` — live console event viewer.
- `scripts/tbg/Test-TbgOneClickTestSpine.ps1` — spine contract validator.
- `.local/tbg-one-click-tests/` — ignored run contexts and raw harness outputs.
- `artifacts/latest/one-click-test/` — latest result and report.
- `.github/workflows/one-click-test-spine.yml` — CI for PowerShell Core and Windows PowerShell 5.1.

## Character build certification

- `RunCharacterBuildCert.cmd` — capture the game's real character rules, analyze, replay, compare, publish.
- `docs/character-builds/README.md` — build files and the local agent runbook.
- `.tbg/workflows/character-build-certification.contract.json` — authority and proof boundary.
- `scripts/character-build-analysis.ps1` — offline route analysis.
- `src/BlacksmithGuild/DevTools/AutoCharacterBuild/CharacterRulesCapture.cs` — in-game capture.
- `docs/evidence/character-rules/` — captured rules and certification results.
- `scripts/test-character-build-cert.ps1` — offline flow test.

## Launcher-to-campaign event continuity

- `.tbg/workflows/launcher-to-campaign-event-continuity.contract.json` — canonical observer-overlap, launcher-handoff, in-game readiness, and campaign-cascade contract.
- `.tbg/harness/fixtures/event-continuity/launcher-to-campaign-continuity.fixture.json` — positive and blocked continuity/readiness sequences.
- `.tbg/harness/triggers.d/launcher-handoff-runtime-attach.trigger.json` — verified launcher handoff to same-run runtime attachment routing.
- `.tbg/harness/triggers.d/runtime-observer-attachment.trigger.json` — runtime attachment acknowledgement to window-observer transfer completion.
- `.tbg/harness/triggers.d/campaign-readiness-cascade.trigger.json` — stable campaign readiness notification; grants no gameplay authority.
- `scripts/tbg/Test-TbgLauncherToCampaignContinuity.ps1` — focused static validator.
- `.tbg/harness/test-catalog.d/core/launcher-to-campaign-continuity.test.json` — `ForgeTest.cmd` discovery entry.
- `docs/handoff/launcher-to-campaign-event-continuity.md` — English operator boundary and implementation handoff.
- `artifacts/latest/launcher-to-campaign-continuity/` — ignored latest validation result.

## Live runtime proof admission

- `.tbg/workflows/live-runtime-proof-admission.contract.json` — machine-owned terminal-state and proof-level contract. `live_fresh_launch` rejects `skipLaunch=true` and requires the complete fresh correlated launcher-to-behavior chain.
- `.tbg/harness/live-runtime-proof-artifacts.registry.json` — artifact roles, naming, freshness, local retention, and required-for-pass evidence.
- `.tbg/harness/fixtures/live-runtime-proof-admission.fixtures.json` — positive and negative proof-admission cases including skip-launch, ACK-only, stale evidence, broken correlation, and complete live pass.
- `scripts/tbg/Test-TbgLiveRuntimeProofAdmission.ps1` — deterministic validator/proof reducer; ignores model-supplied proof promotion.
- `.tbg/harness/test-catalog.d/core/live-runtime-proof-admission.test.json` — one-click discovery entry.
- `.tbg/skills/runtime-evidence-certification/SKILL.md` — scoped procedure for using the admission gate before runtime claims.
- `docs/operator/live-runtime-proof-admission.md` — human-readable working/broken/missing boundaries and handoff contract.
- `.githooks/pre-push` — static proof-admission + harness-completeness + whitespace gate before push.
- `.github/workflows/live-runtime-proof-admission.yml` — PowerShell Core and Windows PowerShell 5.1 CI.
- `artifacts/latest/live-runtime-proof-admission/` — ignored latest result/report generated by the validator.

## Save compatibility classification

- `.tbg/state/save-compatibility.registry.json` — canonical save role/version policy, approved alias pair, exact-match gate, and post-create observation contract.
- `.tbg/workflows/save-compatibility-classification.contract.json` — read-only catalog/gate workflow and launcher/runtime consumer boundary.
- `.tbg/harness/save-compatibility-artifacts.registry.json` — save record, result, report, event, privacy, and retention roles.
- `.tbg/harness/fixtures/save-compatibility.fixtures.json` — exact/newer/older/unknown/ambiguous/disposable-name and approved-pair cases.
- `scripts/tbg/Invoke-TbgSaveCompatibility.ps1` — read-only save catalog/target gate; parses version evidence and SHA-256 without loading or mutating a save.
- `scripts/tbg/Test-TbgSaveCompatibility.ps1` — focused validator proving classification, pair integrity, role/version separation, and unchanged fixture bytes/write timestamps.
- `.tbg/harness/test-catalog.d/core/save-compatibility.test.json` — `ForgeTest.cmd` static discovery entry.
- `ForgeSaveCompatibility.cmd` — operator entry; defaults to read-only catalog mode and forwards explicit gate arguments.
- `docs/operator/save-compatibility.md` — human-readable classification and next-lane contract.
- `.github/workflows/save-compatibility-harness.yml` — focused PS7/PS5.1, completeness, BOM, and diff CI.
- `artifacts/latest/save-compatibility/` — generated local result/report; raw `.sav` bytes are never copied into repository artifacts.

## Version-upgrade impact and sprint emission

- `.tbg/state/version-upgrade-impact.registry.json` — candidate assembly list, probe families, dynamic-binding patterns, owner routing, invalidated cert families, and remote-emission policy.
- `.tbg/workflows/version-upgrade-impact-probe.contract.json` — inventory/candidate/fixture workflow; compile/static proof ceiling and remote-write boundary.
- `.tbg/harness/version-upgrade-impact-artifacts.registry.json` and `.tbg/harness/schemas/version-upgrade-impact-result.schema.json` — result/report/source-inventory/sprint/issue artifact contract.
- `.tbg/harness/fixtures/version-upgrade-impact.fixtures.json` — baseline, missing-assembly, compile-break, dynamic-binding, and module-drift reductions.
- `scripts/tbg/Invoke-TbgVersionUpgradeImpactProbe.ps1` — candidate-root probe; verifies nine project assembly surfaces, inventories reflection/Harmony assumptions, compares module dependency versions, and runs an isolated-output Debug build.
- `scripts/tbg/Test-TbgVersionUpgradeImpactProbe.ps1` — focused deterministic validator and routing contract.
- `ForgeVersionUpgradeProbe.cmd` — operator entry for baseline inventory or candidate probing.
- `scripts/tbg/Publish-TbgVersionUpgradeSprintPacket.ps1` and `ForgeVersionUpgradePublish.cmd` — review/explicit-publish surface for the sanitized GitHub sprint issue; never used by CI/pre-push.
- `docs/operator/version-upgrade-impact.md` — human explanation of what an update invalidates and why.
- `docs/handoff/version-upgrade-sprint-emission.md` — dependency-aware handoff from findings to owner-lane sprints.
- `artifacts/latest/version-upgrade-impact/` — generated result, report, source inventory, sprint packet, and issue draft.

## Blacksmithing algorithm (Smelt, Forge, Refine)

- `docs/conventions/blacksmithing-algorithm.md` — three-tab planner, stamina lock rule, target config and command boundary.
- `src/BlacksmithGuild/Smithing/` — game-free planner (`BlacksmithingAlgorithm.cs`), policy/model (`BlacksmithingModels.cs`), targets config reader (`BlacksmithingConfig.cs`), campaign snapshot (`BlacksmithingStateBuilder.cs`), commands/runner/report (`BlacksmithingService.cs`).
- `src/BlacksmithGuild/Forge/SmithingForgeApi.cs` — Forge-tab read-only reflection for quest orders, templates, smelt yields and stamina perks.
- `docs/conventions/blacksmithing-design-doctrine.md` and `.tbg/workflows/blacksmithing-design-doctrine.contract.json` — sliders, newest-parts research, stat-based part choice and pre-Done semantic naming; read through `Smithing.cmd doctrine`. Implemented by `ForgeDesignDoctrine.cs` and `CraftingOrderService.cs`.
- `docs/conventions/blacksmithing-high-value-specifications.md`, `.tbg/workflows/blacksmithing-high-value-specifications.contract.json`, and `.tbg/workflows/blacksmithing-high-value-specifications.catalog.json` — high-volume template/piece/slider reconciliation for the most expensive specifications; read-only scan through `Smithing.cmd specs` (native `tbg.high_value_specs`). Implemented by `HighValueSpecificationService.cs` and `HighValueSpecificationSeedCatalog.cs`, reused by order and ladder design search.
- `PlanBlacksmithingNow` / `RunBlacksmithingNow` — read-only plan and bounded runner; report `BlacksmithGuild_BlacksmithingPlan.json`.

## Existing harness and state systems

- `.tbg/harness/artifact-engines.registry.json` and `.tbg/workflows/local-artifact-engine.contract.json` — deterministic artifact parsing/routing.
- `.tbg/state/` and `.tbg/workflows/state-envelope.contract.json` — state capabilities, constraints, and views.
- `.tbg/harness/window-identities.registry.json` — launcher/window identity policy.
- `docs/harness-doctrine.md`, `.tbg/harness/policies/harness-doctrine.policy.json`, and `scripts/tbg/Test-TbgHarnessDoctrine.ps1` — launcher identity freeze, process-name/PID/HWND/S1-S2 selection, multitasking-safe background actuation, post-action transition verification, launcher-to-campaign observer continuity, and runtime safety (branch verification, regent staleness, campaign map readiness from Phase1.log).
- `.tbg/state/game-compatibility.registry.json` — Bannerlord compatibility gate.
- `scripts/tbg/Test-TbgSkillRouting.ps1` — canonical skill/router validator.
- `scripts/tbg/Test-TbgHarnessCompleteness.ps1` — validates all harness components exist on disk.
- `scripts/tbg/Invoke-TbgPriorityEngine.ps1` — priority engine with branch verification, regent staleness fallback, and campaign map readiness detection.
- `docs/operator/harness-status-report.md` — consolidated operator report of repo state, gaps, and blockers.
- `docs/architecture/runtime-observer-agent-routing.md` — read-only observer capability and incident trigger routing.
- `ForgeTest.cmd`, `ForgeCascade.cmd`, `ForgeArtifactEngine.cmd`, `ForgeAgentStatus.cmd`, `ForgeRepoHygiene.cmd` — operator entrypoints.

## Product and build

- `src/BlacksmithGuild/` — gameplay/module source.
- `src/BlacksmithGuild/BlacksmithGuild.csproj` — net472 build; Release invokes install, Debug is build-only. It directly references `SandBox` plus eight `TaleWorlds.*` assemblies, so those are first-class version-upgrade probe surfaces.
- `Module/BlacksmithGuild/SubModule.xml` — module identity/version.
- `Module/BlacksmithGuild/bin/` — generated binaries; never commit.
- `forge.ps1`, `Forge.cmd`, `ForgeContinue.cmd`, `ForgeReboot.cmd`, `ForgeStop.cmd` — build/install/launch lifecycle.
- `tools/LaunchControl/` — launcher/session lifecycle UI.

## Party speed management

- `src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs` — read-only `AnalyzePartySpeed` / `ShowPartySpeedPlan` planner; uses native `MobileParty.SpeedExplained.GetLines()`, protects food and fastest mounts, and writes `BlacksmithGuild_PartySpeedPlan.json`.
- `Run-PartySpeedAdvisor.cmd` — root wrapper for the party speed plan.
- `.tbg/workflows/party-speed-management.contract.json` and `docs/conventions/party-speed-management.md` — policy, required report fields, and town-trade-first disposal rules.
- `scripts/tbg/Test-TbgPartySpeedManagement.ps1` — static feature validator.

## Runtime command and evidence seams

- `BlacksmithGuild_CommandInbox.json` — command request.
- `BlacksmithGuild_CommandAck.json` — exact command ACK.
- `BlacksmithGuild_Status.json` — status/certification summary.
- `BlacksmithGuild_RuntimeLifecycle.json` and `BlacksmithGuild_ProcessLifecycle.json` — lifecycle evidence.
- `BlacksmithGuild_Phase1.log` — canonical behavior log.
- route, map-trade, smithing, governor, and regent JSON artifacts — workflow-specific behavior proof.
- `.tbg/workflows/runtime-context-continuity.contract.json` — process ownership, correlated spans, pre/post-state, negative evidence, causality, and crash reconstruction authority.
- `.tbg/workflows/runtime-event-observation.contract.json` — normalized window/process/external/in-process events and same-run continuity specialization.
- `ForgeRuntimeObserver.cmd`, `ForgeRuntimeIncident.cmd`, and `.tbg/skills/runtime-incident-triage/SKILL.md` — observer lease/status and completed-run incident reconstruction entrypoints.
- `.tbg/harness/schemas/runtime-context-capsule.schema.json` and `scripts/tbg/Test-TbgRuntimeContextContinuity.ps1` — sanitized crash-capsule enforcement.
- `docs/evidence/runtime-context/` — bounded remote reconstruction packets; raw logs and crash dumps stay ignored/local.
- `docs/certification-doctrine.md` and `docs/dev-disposable-save.md` — live proof and save-safety authority.

## Proof-safe validation

- Version-upgrade fixtures: `pwsh -NoProfile -File scripts/tbg/Test-TbgVersionUpgradeImpactProbe.ps1`.
- Version-upgrade baseline inventory: `pwsh -NoProfile -File scripts/tbg/Invoke-TbgVersionUpgradeImpactProbe.ps1 -Mode inventory`.
- Candidate upgrade probe/build: `pwsh -NoProfile -File scripts/tbg/Invoke-TbgVersionUpgradeImpactProbe.ps1 -Mode candidate`.
- Save compatibility fixtures: `pwsh -NoProfile -File scripts/tbg/Test-TbgSaveCompatibility.ps1`.
- Save compatibility real-file read-only catalog: `pwsh -NoProfile -File scripts/tbg/Invoke-TbgSaveCompatibility.ps1 -Mode catalog`.
- Harness completeness: `pwsh -NoProfile -File scripts/tbg/Test-TbgHarnessCompleteness.ps1`.
- Live proof admission: `pwsh -NoProfile -File scripts/tbg/Test-TbgLiveRuntimeProofAdmission.ps1`.
- Static harness: `powershell -NoProfile -File scripts/tbg/Invoke-TbgEndToEndValidation.ps1 -Profile default-static`.
- Local build: use the `local-build` profile with a real game root; it invokes Debug, not Release install.
- Read-only runtime: explicit `-AllowLiveRuntime`; refreshes current artifacts without save mutation.
- Disposable-save mutation: profile exists but fails closed until a specific live workflow and disposable save are explicitly supplied.

Never infer upgrade safety from a version number or a green compile alone. Never infer save compatibility from a filename, and never infer successful load, build, install, launcher, ACK, behavior, or live-runtime proof from a lower surface. A model cannot override terminal states computed by repository validators.
