#!/usr/bin/env pwsh
# Validator for TBG interoperability enforcement.
# Static contract checks + pure policy truth tables + synthetic host callbacks + gate CLI fixtures.
# Read-only: never clicks, closes, launches, or mutates a game, launcher, save, or MoonWake checkout.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$OutputPath = 'artifacts/latest/interoperability/interoperability-enforcement.result.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
if (-not [IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath = Join-Path $RepoRoot $OutputPath
}
. (Join-Path $PSScriptRoot 'TbgInterop.ps1')
. (Join-Path $PSScriptRoot 'TbgSessionGuard.ps1')
. (Join-Path $PSScriptRoot 'TbgOperatorApprovedClose.ps1')
. (Join-Path $PSScriptRoot 'TbgReloadSaveEvidence.ps1')

$failures = [System.Collections.Generic.List[string]]::new()
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }
function Get-Text([string]$RelativePath) {
    $path = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Add-Failure "missing file $RelativePath"; return $null }
    return Get-Content -LiteralPath $path -Raw
}
function Get-JsonFile([string]$RelativePath) {
    $raw = Get-Text $RelativePath
    if ($null -eq $raw) { return $null }
    try { return $raw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure "invalid JSON $RelativePath"; return $null }
}
function Require-Match([string]$Label, [AllowNull()][string]$Text, [string]$Pattern) {
    if ($null -eq $Text) { return }
    if ($Text -match $Pattern) { Add-Pass $Label } else { Add-Failure "$Label missing $Pattern" }
}
function Assert-True([string]$Label, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { Add-Pass $Label } else { Add-Failure "$Label $Detail" }
}
function Assert-State([string]$Label, $Result, [string]$ExpectedState, [int]$ExpectedExit = -1) {
    $state = ''
    $code = -1
    if ($Result -is [System.Collections.IDictionary]) {
        if ($Result.Contains('state')) { $state = [string]$Result['state'] }
        elseif ($Result.Contains('verdict')) { $state = [string]$Result['verdict'] }
        if ($Result.Contains('exitCode')) { $code = [int]$Result['exitCode'] }
    }
    else {
        $state = [string]$Result.state
        if ($null -ne $Result.PSObject.Properties['exitCode']) { $code = [int]$Result.exitCode }
    }
    $ok = ($state -eq $ExpectedState) -and ($ExpectedExit -lt 0 -or $code -eq $ExpectedExit)
    Assert-True $Label $ok "expected $ExpectedState/$ExpectedExit got $state/$code"
}
function New-Obs([string]$Ref = 'console-1', [int]$Sampled = 1000, [int]$Epoch = 5, [int]$Idle = 3000, [string]$State = 'ACTIVE', [bool]$Hold = $false) {
    return [pscustomobject]@{ session_ref = $Ref; sampled_ms = $Sampled; input_epoch = $Epoch; idle_ms = $Idle; session_state = $State; operator_hold = $Hold }
}

# ---------------- Static contract checks ----------------
$doc = Get-Text 'docs/conventions/interoperability-enforcement.md'
$skillText = Get-Text '.tbg/skills/interoperability-enforcement/SKILL.md'
$master = Get-JsonFile '.tbg/workflows/interoperability-enforcement.contract.json'
$idleContract = Get-JsonFile '.tbg/workflows/operator-idle-interop.contract.json'
$hostContract = Get-JsonFile '.tbg/workflows/host-effect-boundary.contract.json'
$windowContract = Get-JsonFile '.tbg/workflows/desktop-window-admission.contract.json'
$closeoutContract = Get-JsonFile '.tbg/workflows/parent-objective-continuity.contract.json'
$liveContract = Get-JsonFile '.tbg/workflows/live-game-computer-use.contract.json'

foreach ($f in @('docs/conventions/interoperability-enforcement.md', '.tbg/workflows/interoperability-enforcement.contract.json', '.tbg/workflows/live-game-computer-use.contract.json', '.tbg/workflows/operator-idle-interop.contract.json', '.tbg/workflows/host-effect-boundary.contract.json', '.tbg/workflows/desktop-window-admission.contract.json', '.tbg/workflows/parent-objective-continuity.contract.json', 'scripts/tbg/TbgInterop.ps1', 'scripts/tbg/TbgSessionGuard.ps1', 'scripts/tbg/Invoke-TbgInteropGate.ps1', 'Invoke-InteropGate.cmd', 'scripts/tbg/Test-TbgInteropEnforcement.ps1', '.tbg/skills/interoperability-enforcement/SKILL.md', '.github/workflows/interoperability-enforcement.yml', 'scripts/tbg/TbgOperatorApprovedClose.ps1', 'scripts/forge-reload.ps1')) {
    Assert-True "file present $f" (Test-Path -LiteralPath (Join-Path $RepoRoot $f) -PathType Leaf)
}
Require-Match 'doc covers all lifecycles' $doc 'all lifecycles'
Require-Match 'doc names launch authority' $doc 'Launch authority \(agent chooses the game\)'
Require-Match 'doc states agent may choose and launch Bannerlord itself' $doc 'may choose and launch Bannerlord itself'
Require-Match 'doc states a different game on the host does not block launch' $doc 'does not set `GameRunning`'
Require-Match 'doc names cross-screen continuity' $doc 'Cross-screen and cross-app continuity'
Require-Match 'doc states agents and repo lifecycles continue across apps' $doc 'agents and repo lifecycles continue'
Require-Match 'doc states other-app activity is not a Bannerlord session' $doc 'not a Bannerlord session'
Require-Match 'doc names the 3000 ms idle threshold' $doc '3000 ms'
Require-Match 'doc names 500 ms probe freshness' $doc '500 ms'
Require-Match 'doc names 200 ms double check' $doc '200 ms'
Require-Match 'doc names hard-deny disposition' $doc 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED'
Require-Match 'doc names save-verified close hold states' $doc 'HOLD_OPERATOR_NOT_IDLE'
Require-Match 'doc names the resume pointer' $doc 'BlacksmithGuild_ResumeSave\.json'
Require-Match 'doc states a stale status file is unknown' $doc 'stale status file is unknown'
if ($doc -match 'TBG_AI_AUTHORED_Reload_') { Add-Failure 'doc still describes the mod auto-save close fallback' } else { Add-Pass 'doc retires the mod auto-save close fallback' }
if ($doc -match 'Authorize-TbgRestart|operator restart authorization') { Add-Failure 'doc still requires human restart authorization' } else { Add-Pass 'doc retires human restart authorization' }
Require-Match 'doc names restart gate verified-save clause' $doc 'verified save on disk'
Require-Match 'doc names premature termination refusal' $doc 'REJECTED_PREMATURE_TERMINATION'
Require-Match 'doc names unknown-effect no-retry' $doc 'UNKNOWN_EFFECT_NO_RETRY'
Require-Match 'doc names RESUME_CANDIDATE' $doc 'RESUME_CANDIDATE'
Require-Match 'doc names the gate command' $doc 'Invoke-InteropGate\.cmd'
Require-Match 'doc names ForgeStop stop path' $doc 'ForgeStop\.cmd'
    Require-Match 'doc states close primitives are hard-denied' $doc 'hard-denied'
Require-Match 'doc states no human authorization file and no goal-set gate' $doc 'no human authorization file and no goal-set gate'
Require-Match 'doc bans RGL overlay as user-facing surface' $doc 'RGL console is an internal transport only'
Require-Match 'doc requires RGL close after every command' $doc 'closes it completely'
Require-Match 'doc routes receipts to TBG console or in-game feed' $doc 'TBG console.*in-game feed'
Require-Match 'doc names RGL transport primitive' $doc 'RGL_CONSOLE_TRANSPORT'
Require-Match 'doc names RGL holds' $doc 'HOLD_RGL_OVERLAY_LEFT_OPEN'
Require-Match 'doc yields during operator in-progress game activity' $doc 'YIELD_OPERATOR_IN_PROGRESS'
Require-Match 'doc yields during dialogue' $doc 'YIELD_OPERATOR_DIALOGUE_ACTIVE'
Require-Match 'doc holds missing or unknown game context' $doc 'HOLD_GAME_CONTEXT_REQUIRED'
Require-Match 'doc forbids clicking disabled controls' $doc 'HOLD_UI_CONTROL_DISABLED'
Require-Match 'doc forbids NPC dialogue option selection' $doc 'Never choose NPC dialogue options'
Require-Match 'doc prefers visible Leave and bottom-left ellipsis affordances' $doc 'bottom-left ellipsis'
Require-Match 'doc records the battle-dialogue disabled-control incident' $doc 'Sorry, I can'
if ($null -ne $skillText) {
    Require-Match 'skill yields during battle and dialogue' $skillText 'YIELD_OPERATOR_IN_PROGRESS'
    Require-Match 'skill forbids disabled controls and dialogue options' $skillText 'HOLD_UI_CONTROL_DISABLED'
    Require-Match 'skill requires current screen status read' $skillText 'Get-TbgLiveGameActivityFromStatus'
    foreach ($section in @('## Use when', '## Do not use when', '## Read first', '## Owned scope', '## Forbidden scope', '## Done gate')) {
        if ($skillText -match [regex]::Escape($section)) { Add-Pass "skill has $section" } else { Add-Failure "skill has $section" }
    }
    Require-Match 'skill names the gate command' $skillText 'Invoke-InteropGate\.cmd'
}

if ($null -ne $master) {
    Assert-True 'master contract schema' ([string]$master.schema -eq 'tbg.interoperability-enforcement.contract.v1')
    Assert-True 'master contract operator entry' ([string]$master.operatorEntry -eq 'Invoke-InteropGate.cmd')
    Assert-True 'master contract policy library' ([string]$master.policyLibrary -eq 'scripts/tbg/TbgInterop.ps1')
    Assert-True 'master contract gate script' ([string]$master.gateScript -eq 'scripts/tbg/Invoke-TbgInteropGate.ps1')
    Assert-True 'master contract single point of enforcement is live probe' ($master.singlePointOfEnforcement.liveProbe -eq $true -and [string]$master.singlePointOfEnforcement.syntheticOptOut -eq '-UseSuppliedObservation' -and $master.singlePointOfEnforcement.overridesCallerIdleClaims -eq $true)
    Assert-True 'master contract session guard' ([string]$master.sessionGuard.path -eq 'scripts/tbg/TbgSessionGuard.ps1')
    Assert-True 'master contract forbids automated game termination' ($master.sessionGuard.automatedGameTerminationAllowed -eq $false -and $master.sessionGuard.saveVerifiedCloseAllowed -eq $true)
    Assert-True 'master contract allows only save-verified close' ($master.globalInvariants.automationNeverClosesRunningGame -eq $false -and $master.globalInvariants.automatedCloseRequiresVerifiedSave -eq $true -and [string]$master.globalInvariants.saveVerifiedClosePrimitive -eq 'SAVE_VERIFIED_CLOSE' -and [string]$master.globalInvariants.saveVerifiedCloseEntry -eq 'ForgeReload.cmd')
    Assert-True 'master contract AI save prefix' ([string]$master.sessionGuard.aiAuthoredSavePrefix -eq 'TBG_AI_AUTHORED_' -and [string]$master.globalInvariants.aiAuthoredSavePrefix -eq 'TBG_AI_AUTHORED_')
    Assert-True 'master contract save-before-close invariant' ($master.globalInvariants.saveBeforeClose -eq $true)
    Assert-True 'master contract operator idle threshold' ([int]$master.sessionGuard.operatorIdleThresholdMs -eq 3000)
    $smithingWrongEntry = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'blacksmithing-stamina'; primitive = 'BLACKSMITHING_LOOP'; entryPoint = 'forge.ps1'; goalSet = [pscustomobject]@{ operatorIdle = $true } })
    Assert-True 'smithing loop requires Smithing.cmd entry point' ([string]$smithingWrongEntry.state -eq 'HOLD_SMITHING_ENTRYPOINT_REQUIRED' -and [int]$smithingWrongEntry.exitCode -eq 2)
    $smithingNotIdle = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'blacksmithing-stamina'; primitive = 'BLACKSMITHING_LOOP'; entryPoint = 'Smithing.cmd'; goalSet = [pscustomobject]@{ operatorIdle = $false } })
    Assert-True 'smithing loop holds when operator not idle' ([string]$smithingNotIdle.state -eq 'HOLD_OPERATOR_NOT_IDLE' -and [int]$smithingNotIdle.exitCode -eq 2)
    $hideoutWrongEntry = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'hideout-pinning'; primitive = 'HIDEOUT_PIN'; entryPoint = 'Teleport-Tbg.cmd'; goalSet = [pscustomobject]@{ operatorIdle = $true } })
    Assert-True 'hideout pin requires Pin-Hideout.cmd entry point' ([string]$hideoutWrongEntry.state -eq 'HOLD_HIDEOUT_PIN_ENTRYPOINT_REQUIRED' -and [int]$hideoutWrongEntry.exitCode -eq 2)
    $hideoutNotIdle = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'hideout-pinning'; primitive = 'HIDEOUT_PIN'; entryPoint = 'Pin-Hideout.cmd'; goalSet = [pscustomobject]@{ operatorIdle = $false } })
    Assert-True 'hideout pin holds when operator not idle' ([string]$hideoutNotIdle.state -eq 'HOLD_OPERATOR_NOT_IDLE' -and [int]$hideoutNotIdle.exitCode -eq 2)
    $hideoutAllowed = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'hideout-pinning'; primitive = 'HIDEOUT_PIN'; entryPoint = 'Pin-Hideout.cmd'; goalSet = [pscustomobject]@{ operatorIdle = $true } })
    Assert-True 'hideout pin allows the registered Pin-Hideout.cmd entry when idle' ([string]$hideoutAllowed.state -eq 'ALLOW_HIDEOUT_PIN' -and [int]$hideoutAllowed.exitCode -eq 0 -and $hideoutAllowed.allowed -eq $true)
    Assert-True 'master contract declares read-only MoonWake upstream' ([string]$master.upstreamStandard.repository -eq 'EndeavorEverlasting/Moonwake' -and $master.upstreamStandard.readOnly -eq $true)
    Assert-True 'master contract binds at least six upstream interop contracts' (@($master.upstreamStandard.contracts).Count -ge 6)
    Assert-True 'master contract binds four local interop contracts' (@($master.interopContracts).Count -eq 4)
    Assert-True 'master contract ontology reuses idle signal term' (@($master.upstreamStandard.ontology.terms | ForEach-Object { $_.id }) -contains 'desktop-idle-signal')
    Assert-True 'master contract binding does not fuse authority' ([string]$master.upstreamStandard.rule -match 'never fuses')
    $lifecycleIds = @($master.lifecycleEnforcement | ForEach-Object { [string]$_.id })
    $expectedLifecycles = @('launcher-start', 'launcher-dialogs', 'main-menu-new-campaign', 'character-creation', 'campaign-map', 'menus-dialogs', 'tbg-computer-use', 'hideout-pinning', 'session-stop', 'restart-reload', 'game-screen-config', 'blacksmithing-stamina', 'upstream-contract-walk', 'git-evidence-commit-push', 'closeout-report')
    $smithingLifecycle = @($master.lifecycleEnforcement | Where-Object { [string]$_.id -eq 'blacksmithing-stamina' })
    Assert-True 'master contract binds single smithing lifecycle to Smithing.cmd' ($smithingLifecycle.Count -eq 1 -and [string]$smithingLifecycle[0].entryPoint -eq 'Smithing.cmd' -and [string]$smithingLifecycle[0].contract -eq '.tbg/workflows/blacksmithing-stamina.contract.json')
    Assert-True 'master contract declares single smithing entry point invariant' ([string]$master.globalInvariants.singleSmithingEntryPoint -match 'Smithing\.cmd' -and [string]$master.globalInvariants.singleSmithingEntryPoint -match 'single entry point')
    Assert-True 'master contract holds non-smithing-entrypoint calls' (@($master.holdDispositions) -contains 'HOLD_SMITHING_ENTRYPOINT_REQUIRED')
    $missing = @($expectedLifecycles | Where-Object { $lifecycleIds -notcontains $_ })
    Assert-True 'master contract lists all lifecycles' ($missing.Count -eq 0) ($missing -join ',')
    $allHaveInterop = @($master.lifecycleEnforcement | Where-Object { @($_.requiredInterop).Count -eq 0 }).Count -eq 0
    Assert-True 'every lifecycle requires interop' $allHaveInterop
    $registryIds = @($script:TbgInteropLifecycleTable.Keys)
    $registryMissing = @($expectedLifecycles | Where-Object { $registryIds -notcontains $_ })
    Assert-True 'policy lifecycle table matches master contract' ($registryMissing.Count -eq 0 -and $registryIds.Count -eq $expectedLifecycles.Count)
    foreach ($inv in @('idlePresenceNeverGrantsAuthority', 'closeDestructiveHardDeniedEveryLifecycle', 'gateNeverExecutesEffect', 'unknownEffectNoBlindRetry', 'closeGameIsNeverCompletion', 'yieldIsCheckpointNotFailure', 'holdNeverSidestepped', 'bindingDoesNotFuseAuthority', 'automatedCloseRequiresVerifiedSave', 'saveBeforeClose', 'saveVerifiedCloseAllowed', 'rglConsoleInternalTransportOnly', 'rglOverlayNeverUserFacing', 'rglConsoleClosedAfterEveryCommand', 'operatorInProgressYields', 'battleOrDialogueNeverReceivesInput', 'disabledUiControlsNeverClicked', 'currentScreenAffordanceRequired', 'npcDialogueNeverSelectedByAgent', 'missingGameContextHolds')) {
        Assert-True "master invariant $inv" ($master.globalInvariants.$inv -eq $true)
    }
    Assert-True 'master contract declares cross-screen continuity' ([string]$master.globalInvariants.crossScreenContinuity -match 'not a Bannerlord session')
Assert-True 'master contract yields declared' (@($master.yieldDispositions) -contains 'WAIT_FOR_3000MS_IDLE')
    Assert-True 'master contract holds declared' (@($master.holdDispositions) -contains 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED')
    Assert-True 'master contract holds RGL overlay violations' (@($master.holdDispositions) -contains 'HOLD_RGL_CONSOLE_NOT_TBG_ROUTED' -and @($master.holdDispositions) -contains 'HOLD_RGL_OVERLAY_LEFT_OPEN' -and @($master.holdDispositions) -contains 'HOLD_RGL_OVERLAY_NOT_USER_FACING')
    Assert-True 'master contract yields for operator in-progress battle and dialogue' (@($master.yieldDispositions) -contains 'YIELD_OPERATOR_IN_PROGRESS' -and @($master.yieldDispositions) -contains 'YIELD_OPERATOR_DIALOGUE_ACTIVE')
    Assert-True 'master contract holds missing context, disabled controls, dialogue options' (@($master.holdDispositions) -contains 'HOLD_GAME_CONTEXT_REQUIRED' -and @($master.holdDispositions) -contains 'HOLD_GAME_CONTEXT_UNKNOWN' -and @($master.holdDispositions) -contains 'HOLD_UI_AFFORDANCE_REQUIRED' -and @($master.holdDispositions) -contains 'HOLD_UI_CONTROL_STATE_UNKNOWN' -and @($master.holdDispositions) -contains 'HOLD_UI_CONTROL_DISABLED' -and @($master.holdDispositions) -contains 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED')
    $lgp = $master.liveGameContextPolicy
    Assert-True 'master contract liveGameContextPolicy schema and enforcement' ([string]$lgp.schema -eq 'tbg.live-game-context-policy/v1' -and $lgp.requiredForDesktopEffects -eq $true -and $lgp.requiredForRglTransport -eq $false)
    Assert-True 'master contract liveGameContextPolicy lists in-progress and dialogue activities' (@($lgp.operatorInProgressActivities) -contains 'MISSION' -and @($lgp.operatorInProgressActivities) -contains 'TRADE' -and @($lgp.operatorInProgressActivities) -contains 'CRAFTING' -and @($lgp.operatorInProgressActivities) -contains 'INVENTORY' -and @($lgp.dialogueActivities) -contains 'DIALOGUE')
    Assert-True 'master contract liveGameContextPolicy keeps rule for battle finish and no dialogue options' ([string]$lgp.rule -match 'finish the battle' -and [string]$lgp.rule -match 'never select NPC dialogue options')
    Assert-True 'master contract liveGameContextPolicy has per-lifecycle safe activities' ([string]$lgp.lifecycleSafeActivities.'campaign-map' -ne '' -and @($lgp.lifecycleSafeActivities.'campaign-map') -contains 'CAMPAIGN_MAP' -and @($lgp.lifecycleSafeActivities.'character-creation') -contains 'CHARACTER_CREATION')
    $uap = $master.uiAffordancePolicy
    Assert-True 'master contract uiAffordancePolicy schema' ([string]$uap.schema -eq 'tbg.ui-affordance-policy/v1')
    Assert-True 'master contract uiAffordancePolicy requires current-screen enabled control' (@($uap.requiredFields) -contains 'controlName' -and @($uap.requiredFields) -contains 'controlState' -and @($uap.requiredFields) -contains 'actionKind' -and @($uap.requiredFields) -contains 'observedFromCurrentScreen' -and [string]$uap.enabledState -eq 'enabled')
    Assert-True 'master contract uiAffordancePolicy rejects disabled/grayed controls' (@($uap.disabledStates) -contains 'disabled' -and @($uap.disabledStates) -contains 'grayed_out' -and [string]$uap.holdStates.disabled -eq 'HOLD_UI_CONTROL_DISABLED')
    Assert-True 'master contract uiAffordancePolicy rejects dialogue options' (@($uap.dialogueActionKinds) -contains 'DIALOGUE_OPTION' -and @($uap.dialogueActionKinds) -contains 'NPC_DIALOGUE_OPTION' -and [string]$uap.holdStates.dialogueOption -eq 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED')
    Assert-True 'master contract uiAffordancePolicy names visible Leave and ellipsis affordances' ([string]$uap.rule -match 'Leave' -and [string]$uap.rule -match 'ellipsis')
    $cop = $master.consoleOverlayPolicy
    Assert-True 'master contract consoleOverlayPolicy schema' ([string]$cop.schema -eq 'tbg.console-overlay-policy/v1')
    Assert-True 'master contract RGL internal transport only' ($cop.rglConsoleIsInternalTransportOnly -eq $true -and $cop.rglOverlayNeverUserFacing -eq $true -and $cop.rglOverlayMustCloseAfterEveryCommand -eq $true -and $cop.rglOverlayCloseIncludesErrors -eq $true -and $cop.noKeepOpenOrPinOption -eq $true)
    Assert-True 'master contract RGL hidden by default and only explicit opt-in shows it' ($cop.rglDefaultVisible -eq $false -and $cop.rglVisibleOnlyByExplicitOptIn -eq $true -and $cop.explicitVisibleOptIn -eq '-ShowConsole' -and [string]$cop.defaultTransport -eq 'HIDDEN_MOD_BACKEND' -and [string]$cop.hiddenBackendCommand -eq 'RunNativeConsoleCommands' -and $cop.hiddenBackendUsesRglToggle -eq $false)
    Assert-True 'master contract RGL starts from TBG console paths' (@($cop.mustStartFrom) -contains 'TBG_CONSOLE' -and @($cop.mustStartFrom) -contains 'TBG_HOME' -and @($cop.mustStartFrom) -contains 'TBG_WRAPPER')
    Assert-True 'master contract RGL user-facing receipts' (@($cop.userFacingReceiptSurfaces) -contains 'TBG_CONSOLE' -and @($cop.userFacingReceiptSurfaces) -contains 'IN_GAME_FEED' -and @($cop.forbiddenReceiptSurfaces) -contains 'RGL_OVERLAY')
    Assert-True 'master contract RGL transport primitive' ([string]$cop.primitive -eq 'RGL_CONSOLE_TRANSPORT')
}
if ($null -ne $idleContract) {
    Assert-True 'idle contract schema' ([string]$idleContract.schema -eq 'tbg.operator-idle-interop/v1')
    Assert-True 'idle contract threshold 3000' ([int]$idleContract.thresholds.continuous_idle_ms -eq 3000)
    Assert-True 'idle contract freshness 500' ([int]$idleContract.thresholds.probe_freshness_ms -eq 500)
    Assert-True 'idle contract double check 200' ([int]$idleContract.thresholds.double_check_ms -eq 200)
    Assert-True 'idle contract shared and isolated scopes' ($null -ne $idleContract.scopes.SHARED_SESSION -and $null -ne $idleContract.scopes.ISOLATED_BACKGROUND)
    Assert-True 'idle contract presence never authority' ($idleContract.invariants.operator_presence_not_authorization -eq $true)
    Assert-True 'idle contract no blind retry' ($idleContract.invariants.unknown_effect_no_blind_retry -eq $true)
    Assert-True 'idle contract no raw input capture' ($idleContract.invariants.no_capture_raw_input -eq $true)
    Assert-True 'idle contract upstream equivalence' ([string]$idleContract.upstreamEquivalent.schema -eq 'moonwake.operator-idle-interop/v1')
    Assert-True 'idle contract yields for in-progress game activity and dialogue' (@($idleContract.yieldDispositions) -contains 'YIELD_OPERATOR_IN_PROGRESS' -and @($idleContract.yieldDispositions) -contains 'YIELD_OPERATOR_DIALOGUE_ACTIVE')
    Assert-True 'idle contract invariants cover in-progress, dialogue, and disabled controls' ($idleContract.invariants.operator_in_progress_game_activity_yields -eq $true -and $idleContract.invariants.dialogue_never_accepts_agent_input -eq $true -and $idleContract.invariants.disabled_ui_controls_never_clicked -eq $true)
}
if ($null -ne $hostContract) {
    Assert-True 'host effect contract schema' ([string]$hostContract.schema -eq 'tbg.host-effect-boundary/v1')
    $hard = @($hostContract.hardDeniedPrimitives)
    $requiredHard = @('CLOSE_WINDOW', 'CLOSE_GAME', 'QUIT_GAME', 'KILL_PROCESS', 'ALT_F4', 'CLICK_EXIT', 'DELETE_SAVE')
    Assert-True 'host effect contract hard-denies close and destructive primitives' (@($requiredHard | Where-Object { $hard -notcontains $_ }).Count -eq 0)
    Assert-True 'host effect contract close semantics' ([string]$hostContract.closingSemantics -match 'never means closing')
    Assert-True 'host effect contract restart rule' ([string]$hostContract.restartRule -match 'HOLD_OPERATOR_NOT_IDLE' -and [string]$hostContract.restartRule -match 'no goal-set gate')
    Assert-True 'host effect contract save-verified close rule' ([string]$hostContract.saveVerifiedCloseRule -match 'AUTOMATION_SAVE_CLEAN_CLOSE' -and [string]$hostContract.saveVerifiedCloseRule -match 'battle or mission must complete' -and [string]$hostContract.saveVerifiedCloseRule -match 'never overwrites an existing save' -and [string]$hostContract.saveVerifiedCloseRule -match 'PrepareReloadCloseNow' -and [string]$hostContract.saveVerifiedCloseRule -match 'no human authorization file')
    Assert-True 'host effect contract stop entry' ([string]$hostContract.stopEntryPoint -eq 'ForgeStop.cmd')
    Assert-True 'host effect contract force stop human-only' ([string]$hostContract.forceStopRule -match 'human-only' -and [string]$hostContract.forceStopRule -match 'typed confirmation' -and [string]$hostContract.forceStopRule -match '3000 ms')
    Assert-True 'host effect contract save-before-close and AI prefix' ([string]$hostContract.saveBeforeCloseRule -match 'TBG_AI_AUTHORED_' -and [string]$hostContract.saveBeforeCloseRule -match 'save')
    Assert-True 'host effect contract launch entries' (@($hostContract.registeredLaunchEntries) -contains 'Forge.cmd' -and @($hostContract.registeredLaunchEntries) -contains 'ForgeContinue.cmd')
}
if ($null -ne $windowContract) {
    Assert-True 'window admission contract schema' ([string]$windowContract.schema -eq 'tbg.desktop-window-admission.contract/v1')
    Assert-True 'window admission per primitive' ($windowContract.admission.perPrimitive -eq $true -and $windowContract.admission.recheckAfterEveryStep -eq $true)
    $allow = @($windowContract.allowedWindowProcesses)
    Assert-True 'window admission allowlists Bannerlord and launcher' (($allow -contains 'Bannerlord') -and ($allow -contains 'TaleWorlds.MountAndBlade.Launcher'))
    Assert-True 'window admission hard-denies close primitives' (@($windowContract.hardDeniedPrimitives) -contains 'CLOSE_WINDOW' -and @($windowContract.hardDeniedPrimitives) -contains 'QUIT_GAME')
    Assert-True 'window admission closing semantics' ([string]$windowContract.closingSemantics -match 'never means closing')
    $reqText = @($windowContract.admission.requirements) -join ' '
    Assert-True 'window admission requires safe gameContext and enabled current-screen UI' ($reqText -match 'gameContext' -and $reqText -match 'controlState=enabled' -and $reqText -match 'dialogue')
    $ga = $windowContract.admission.gameplayAndAffordanceAdmission
    Assert-True 'window admission binds gameplay and affordance helpers' (@($ga.gameContextHelpers) -contains 'Get-TbgLiveGameContextDecision' -and [string]$ga.uiAffordanceHelper -eq 'Get-TbgUiAffordanceDecision')
    Assert-True 'window admission lists in-progress yields and disabled UI holds' (@($ga.operatorInProgressYields) -contains 'YIELD_OPERATOR_IN_PROGRESS' -and @($ga.uiAffordanceHolds) -contains 'HOLD_UI_CONTROL_DISABLED')
}
if ($null -ne $liveContract) {
    Assert-True 'live contract has operatorInProgressPolicy' ([string]$liveContract.operatorInProgressPolicy.schema -eq 'tbg.live-game-operator-progress-policy/v1')
    Assert-True 'live contract yields in battle and dialogue' (@($liveContract.operatorInProgressPolicy.yieldStates) -contains 'YIELD_OPERATOR_IN_PROGRESS' -and @($liveContract.operatorInProgressPolicy.yieldStates) -contains 'YIELD_OPERATOR_DIALOGUE_ACTIVE')
    Assert-True 'live contract battle rule lets operator finish' ([string]$liveContract.operatorInProgressPolicy.battleRule -match 'finish' -and [string]$liveContract.operatorInProgressPolicy.battleRule -match 'Re-observe')
    Assert-True 'live contract dialogue rule forbids selecting options and disabled Save And Exit' ([string]$liveContract.operatorInProgressPolicy.dialogueRule -match 'Never choose an NPC dialogue option' -and [string]$liveContract.operatorInProgressPolicy.dialogueRule -match 'Save And Exit')
    Assert-True 'live contract uiAffordancePolicy forbids disabled and dialogue options' ([string]$liveContract.uiAffordancePolicy.schema -eq 'tbg.live-game-ui-affordance-policy/v1' -and @($liveContract.uiAffordancePolicy.holdStates) -contains 'HOLD_UI_CONTROL_DISABLED' -and @($liveContract.uiAffordancePolicy.holdStates) -contains 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED')
    Assert-True 'live contract still forbids in-progress input, dialogue options, disabled clicks' (@($liveContract.computerUse.stillForbidden) -match 'battle' -and @($liveContract.computerUse.stillForbidden) -match 'NPC dialogue option' -and @($liveContract.computerUse.stillForbidden) -match 'grayed-out')
    Assert-True 'live contract interoperability lists new yields and holds' (@($liveContract.interoperabilityEnforcement.yieldStates) -contains 'YIELD_OPERATOR_IN_PROGRESS' -and @($liveContract.interoperabilityEnforcement.holdStates) -contains 'HOLD_UI_CONTROL_DISABLED')
    $livePreconditionIds = @($liveContract.restartGate.preconditions | ForEach-Object { [string]$_.id })
    Assert-True 'live contract restart gate preconditions are idle, safe screen, verified save' (($livePreconditionIds -join ',') -eq 'operator-idle,safe-game-screen,save-verified')
    Assert-True 'live contract drops human authorization file and goal-set gate' ($liveContract.restartGate.noHumanAuthorizationFile -eq $true -and $liveContract.restartGate.noGoalSetGate -eq $true -and $liveContract.saveVerifiedClose.requiresAuthorizationFile -eq $false -and $liveContract.saveVerifiedClose.goalSetGate -eq $false)
    $liveClosePre = (@($liveContract.saveVerifiedClose.preconditions) -join ' ')
    Assert-True 'live contract automation save close requires battle completion and a new automation-authored save' ($liveClosePre -match 'battle/mission must complete' -and $liveClosePre -match 'NEW automation-authored save' -and $liveClosePre -match 'YIELD_BATTLE_MUST_COMPLETE' -and $liveClosePre -match 'never overwrites')
    $liveCloseMethods = (@($liveContract.saveVerifiedClose.closeMethods) -join ' ')
    Assert-True 'live contract automation save close uses the mod clean engine quit' ($liveCloseMethods -match 'Utilities\.QuitGame' -and $liveCloseMethods -match 'TBG_AI_AUTHORED_Reload_')
    Assert-True 'live contract save-verified close is not restricted to one lifecycle' ([string]$liveContract.saveVerifiedClose.lifecycles -eq 'all')
}
if ($null -ne $closeoutContract) {
    Assert-True 'closeout contract schema' ([string]$closeoutContract.schema -eq 'tbg.parent-objective-continuity/v1')
    Assert-True 'closeout contract rejection status' ([string]$closeoutContract.closeout.rejectionStatus -eq 'REJECTED_PREMATURE_TERMINATION')
    Assert-True 'closeout contract rejection exit 3' ([int]$closeoutContract.closeout.rejectionExitCode -eq 3)
    Assert-True 'closeout contract unknown effect status' ([string]$closeoutContract.closeout.unknownEffectStatus -eq 'HOLD_RECONCILE_UNKNOWN_EFFECT')
    Assert-True 'closeout contract closing game never completion' ([string]$closeoutContract.closeout.invariant -match 'Closing the game is never completion')
    Assert-True 'closeout contract decision and execution states' (@($closeoutContract.decisionStates).Count -ge 4 -and @($closeoutContract.executionStates).Count -ge 6)
}

# Integration of the gate into lifecycle docs, contracts, hooks and governance
$agents = Get-Text 'AGENTS.md'
$liveDoc = Get-Text 'docs/conventions/live-game-computer-use.md'
$liveContractRaw = Get-Text '.tbg/workflows/live-game-computer-use.contract.json'
$entryDoc = Get-Text 'docs/conventions/execution-entry-points.md'
$entryContractRaw = Get-Text '.tbg/workflows/execution-entry-points.contract.json'
$moonDoc = Get-Text 'docs/conventions/moonwake-contract-adapters.md'
$prePush = Get-Text '.githooks/pre-push'
Require-Match 'AGENTS routes interoperability enforcement' $agents 'interoperability-enforcement\.md'
Require-Match 'AGENTS names the interop gate entry' $agents 'Invoke-InteropGate\.cmd'
Require-Match 'live-game doc references interop enforcement' $liveDoc 'interoperability-enforcement\.md'
Require-Match 'live-game doc names hard-deny disposition' $liveDoc 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED'
Require-Match 'live-game doc names gate command' $liveDoc 'Invoke-InteropGate\.cmd'
Require-Match 'live-game contract references interop master contract' $liveContractRaw 'interoperability-enforcement\.contract\.json'
Require-Match 'execution entry points doc references interop enforcement' $entryDoc 'interoperability-enforcement\.md'
Require-Match 'execution entry points contract references interop master contract' $entryContractRaw 'interoperability-enforcement\.contract\.json'
Require-Match 'MoonWake adapter doc references interop enforcement' $moonDoc 'interoperability-enforcement\.md'
Require-Match 'AGENTS names save-verified close rule' $agents 'SAVE_VERIFIED_CLOSE'
Require-Match 'AGENTS names the 3000 ms idle verified-save rule' $agents 'operator is idle for 3000 ms'
Require-Match 'AGENTS names the resume pointer' $agents 'BlacksmithGuild_ResumeSave\.json'
Require-Match 'AGENTS states a stale status file is unknown' $agents 'stale status file is unknown'
if ($agents -match 'TBG_AI_AUTHORED_Reload_') { Add-Failure 'AGENTS still describes the mod auto-save close fallback' } else { Add-Pass 'AGENTS retires the mod auto-save close fallback' }
if ($null -ne $agents -and $agents -match 'Authorize-TbgRestart') { Add-Failure 'AGENTS still requires human restart authorization' } else { Add-Pass 'AGENTS retires human restart authorization' }
Require-Match 'AGENTS names no-automation-kill rule' $agents 'hard-denied'
Require-Match 'AGENTS states agents and repo lifecycles continue across apps' $agents 'agents and repo lifecycles continue'
Require-Match 'doc names save-verified close exception' $doc 'SAVE_VERIFIED_CLOSE'
Require-Match 'live-game doc names save-verified close exception' $liveDoc 'SAVE_VERIFIED_CLOSE'
Require-Match 'live-game doc names ForgeReload entry' $liveDoc 'ForgeReload\.cmd'
Require-Match 'AGENTS names AI-authored save prefix' $agents 'TBG_AI_AUTHORED_'
Require-Match 'live-game doc names no-automation-kill rule' $liveDoc 'BLOCKED_GAME_RUNNING'
Require-Match 'live-game doc names AI-authored save prefix' $liveDoc 'TBG_AI_AUTHORED_'
Require-Match 'execution entry doc names no-automation-kill rule' $entryDoc 'BLOCKED_GAME_RUNNING'
Require-Match 'execution entry doc names AI-authored save prefix' $entryDoc 'TBG_AI_AUTHORED_'
Require-Match 'interop doc names AI-authored save prefix' $doc 'TBG_AI_AUTHORED_'
Require-Match 'skill names AI-authored save prefix' $skillText 'TBG_AI_AUTHORED_'
Require-Match 'pre-push hook runs interop validator' $prePush 'Test-TbgInteropEnforcement\.ps1'
Require-Match 'interop workflow runs interop validator' (Get-Text '.github/workflows/interoperability-enforcement.yml') 'Test-TbgInteropEnforcement\.ps1'

$expectedFunctions = @('Get-TbgInteropIdleDecision', 'Invoke-TbgInteropEffectBoundary', 'Invoke-TbgInteropCooperativeSteps', 'Get-TbgRglConsoleTransportDecision', 'Get-TbgHostEffectDecision', 'Get-TbgWindowAdmissionDecision', 'Get-TbgLiveGameContextDecision', 'Get-TbgUiAffordanceDecision', 'Get-TbgParentObjectiveCloseout', 'Get-TbgInteropGateDecision')
foreach ($fn in $expectedFunctions) { Assert-True "policy function $fn" ($null -ne (Get-Command $fn -ErrorAction SilentlyContinue)) }
foreach ($fn in @('Get-TbgOperatorIdleMs', 'Get-TbgOperatorIdleReadiness', 'Assert-TbgOperatorIdleForGameEffect', 'Get-TbgGameSessionProcesses', 'Assert-TbgNoRunningGameForAutomation', 'Test-TbgAiAuthoredSaveName', 'New-TbgAiAuthoredSaveName', 'Assert-TbgAiAuthoredSaveName', 'Get-TbgLiveGameActivityFromStatus')) {
    Assert-True "session guard function $fn" ($null -ne (Get-Command $fn -ErrorAction SilentlyContinue))
}
Assert-True 'AI save name prefixes plain base' ((New-TbgAiAuthoredSaveName -BaseName 'DevStart') -eq 'TBG_AI_AUTHORED_DevStart')
Assert-True 'AI save name is idempotent' ((New-TbgAiAuthoredSaveName -BaseName 'TBG_AI_AUTHORED_DevStart') -eq 'TBG_AI_AUTHORED_DevStart')
Assert-True 'human save is not AI-authored' (-not (Test-TbgAiAuthoredSaveName -SaveName 'MyHumanSave'))
$authorshipBlocked = $false
try { Assert-TbgAiAuthoredSaveName -SaveName 'MyHumanSave' | Out-Null } catch { $authorshipBlocked = $_.Exception.Message -match 'BLOCKED_SAVE_AUTHORSHIP' }
Assert-True 'assert rejects unprefixed AI save name' $authorshipBlocked
$assistRunnerSource = Get-Text 'scripts/run-autonomous-assist-session.ps1'
Require-Match 'assist runner waits for 3000 ms operator idle before game effects' $assistRunnerSource 'Get-TbgOperatorIdleReadiness'
Require-Match 'assist runner uses 3000 ms idle threshold' $assistRunnerSource '3000'
$guardSource = Get-Text 'scripts/tbg/TbgSessionGuard.ps1'
Require-Match 'guard defines AI save prefix' $guardSource "TBG_AI_AUTHORED_"
Require-Match 'guard defines 3000 ms threshold' $guardSource '3000'
Require-Match 'guard fails closed on running game' $guardSource 'BLOCKED_GAME_RUNNING'
$preflightSource = Get-Text 'scripts/process-lifecycle-authority.ps1'
Require-Match 'preflight fails closed on running game' $preflightSource 'BLOCKED_GAME_RUNNING'
Assert-True 'preflight never terminates game processes' ($preflightSource -notmatch 'Stop-Process|CloseMainWindow|\.Kill\(')
$nativeConsoleSource = Get-Text 'scripts/tbg/TbgNativeConsole.cs'
$nativeBackendSource = Get-Text 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs'
$nativeTransportHelper = Get-Text 'scripts/tbg/TbgNativeConsoleTransport.ps1'
$heroPointsSource = Get-Text 'scripts/tbg/Invoke-TbgHeroPoints.ps1'
$trainerLeversSource = Get-Text 'scripts/tbg/Invoke-TbgTrainer.ps1'
$tbgHomeHtmlSource = Get-Text 'scripts/tbg/TbgHome.html'
$tbgHomeServerSource = Get-Text 'scripts/tbg/Start-TbgHome.ps1'
$tbgHomeStoreSource = Get-Text 'scripts/tbg/TbgHomeStore.ps1'
Assert-True 'native console helper forbids keep-open receipt mode' ($nativeConsoleSource -notmatch 'keepConsoleOpen' -and $nativeConsoleSource -match 'internal transport only' -and $nativeConsoleSource -match 'finally' -and $nativeConsoleSource -match 'ToggleConsole\(\);') ''
Assert-True 'hidden native console backend uses game command dispatcher without RGL' ($nativeBackendSource -match 'CommandLineFunctionality\.CallFunction' -and $nativeBackendSource -match 'RunNativeConsoleCommands' -and $nativeBackendSource -notmatch 'ToggleConsole|SendInput|Process' -and $nativeBackendSource -match 'AllowedCommands') ''
Assert-True 'default console transport helper never opens or focuses RGL' ($nativeTransportHelper -match 'RunNativeConsoleCommands' -and $nativeTransportHelper -notmatch 'TbgTrainerConsole|ToggleConsole|SendCommands|SendInput|FocusGame') ''
Assert-True 'hidden backend helper reports old mod or timeout as reload needed' ($nativeTransportHelper -match 'Reload needed' -and $nativeTransportHelper.Contains('Timeout waiting for command') -and $nativeTransportHelper.Contains('ack result:\s*Unknown') -and $nativeTransportHelper.Contains('console_surface_blocked')) ''
Assert-True 'hero wrapper defaults to hidden backend and only forces RGL under -ShowConsole' ($heroPointsSource -notmatch 'keepConsoleOpen' -and $heroPointsSource -match 'Send-TbgNativeConsoleBackend' -and $heroPointsSource -match '\[switch\]\$ShowConsole' -and $heroPointsSource -match '(?s)if \(\$ShowConsole\) \{.*?SendCommands\(\[string\[\]\]\$commands\.ToArray\(\), \$restoreFocus' -and $heroPointsSource -match 'RGL console overlay was closed') ''
Assert-True 'trainer wrapper defaults to hidden backend and only forces RGL under -ShowConsole' ($trainerLeversSource -notmatch 'keepConsoleOpen' -and $trainerLeversSource -match 'Send-TbgNativeConsoleBackend' -and $trainerLeversSource -match '\[switch\]\$ShowConsole' -and $trainerLeversSource -match '(?s)if \(\$ShowConsole\) \{.*?SendCommands\(\[string\[\]\]\$commands\.ToArray\(\), \$restoreFocus' -and $trainerLeversSource -match 'RGL console overlay was closed') ''
Assert-True 'TBG Home removes pin-open RGL receipt option' ($tbgHomeHtmlSource -notmatch 'pinNativeConsoleReceipt' -and $tbgHomeHtmlSource -notmatch 'Pin the native console open' -and $tbgHomeHtmlSource -match 'internal transport only' -and $tbgHomeHtmlSource -match 'TBG console') ''
Assert-True 'TBG Home server/store do not pin RGL open' ($tbgHomeServerSource -notmatch 'pinNativeConsoleReceipt' -and $tbgHomeStoreSource -notmatch 'pinNativeConsoleReceipt') ''
$forgeStopSource = Get-Text 'scripts/forge-stop.ps1'
Require-Match 'forge-stop has human typed confirmation' $forgeStopSource 'FORCE KILL BANNERLORD - I CONFIRMED SAVE OR LOSS'
Require-Match 'forge-stop requires 3000 ms idle' $forgeStopSource '3000'
Require-Match 'forge-stop fails closed without interactive console' $forgeStopSource 'HOLD_OPERATOR_CONFIRMATION_REQUIRED'
foreach ($killFreeScript in @('scripts/launcher-auto-nav.ps1', 'scripts/run-f7-autonomous-loop.ps1', 'scripts/run-f7-gate-continue.ps1', 'scripts/run-f7-hook-mask-bisect.ps1', 'scripts/run-live-assistive-cert.ps1')) {
    $scriptText = Get-Text $killFreeScript
    if ($null -ne $scriptText) {
        Assert-True "$killFreeScript never kills game process" ($scriptText -notmatch 'Stop-Process|CloseMainWindow|taskkill')
        Assert-True "$killFreeScript has no-running-game gate" ($scriptText -match 'Assert-TbgNoRunningGameForAutomation|BLOCKED_GAME_RUNNING')
    }
}

# ---------------- Operator-idle policy truth table ----------------
Assert-State 'idle: exact 3000 ms boundary yields RESUME_CANDIDATE' (Get-TbgInteropIdleDecision -Observation (New-Obs -Idle 3000) -SessionRef 'console-1' -NowMs 1000 -PriorInputEpoch 5) 'RESUME_CANDIDATE'
$resumeSample = Get-TbgInteropIdleDecision -Observation (New-Obs -Idle 3000) -SessionRef 'console-1' -NowMs 1000 -PriorInputEpoch 5
Assert-True 'idle: RESUME_CANDIDATE never grants effect authority' ($resumeSample.can_execute_effect -eq $false -and $resumeSample.source_verified -eq $false -and [int]$resumeSample.idle_threshold_ms -eq 3000)
Assert-State 'idle: 2999 ms waits' (Get-TbgInteropIdleDecision -Observation (New-Obs -Idle 2999) -SessionRef 'console-1' -NowMs 1000) 'WAIT_FOR_3000MS_IDLE'
Assert-State 'idle: changed input epoch yields even when idle is long' (Get-TbgInteropIdleDecision -Observation (New-Obs -Idle 9000 -Epoch 6) -SessionRef 'console-1' -NowMs 1000 -PriorInputEpoch 5) 'YIELD_OPERATOR_INPUT'
Assert-State 'idle: locked session holds' (Get-TbgInteropIdleDecision -Observation (New-Obs -State 'LOCKED') -SessionRef 'console-1' -NowMs 1000) 'HOLD_SESSION_UNAVAILABLE'
Assert-State 'idle: logged out session holds' (Get-TbgInteropIdleDecision -Observation (New-Obs -State 'LOGGED_OUT') -SessionRef 'console-1' -NowMs 1000) 'HOLD_SESSION_UNAVAILABLE'
Assert-State 'idle: operator stop holds' (Get-TbgInteropIdleDecision -Observation (New-Obs -Hold $true) -SessionRef 'console-1' -NowMs 1000) 'HOLD_OPERATOR_STOP'
Assert-State 'idle: changed session holds' (Get-TbgInteropIdleDecision -Observation (New-Obs -Ref 'console-2') -SessionRef 'console-1' -NowMs 1000) 'HOLD_SESSION_CHANGED'
Assert-State 'idle: stale 501 ms probe holds' (Get-TbgInteropIdleDecision -Observation (New-Obs -Sampled 1000) -SessionRef 'console-1' -NowMs 1501) 'HOLD_STALE_OR_INVALID_PROBE'
Assert-State 'idle: future sample holds' (Get-TbgInteropIdleDecision -Observation (New-Obs -Sampled 1000) -SessionRef 'console-1' -NowMs 999) 'HOLD_STALE_OR_INVALID_PROBE'
Assert-State 'idle: negative idle holds' (Get-TbgInteropIdleDecision -Observation (New-Obs -Idle -5) -SessionRef 'console-1' -NowMs 1000) 'HOLD_STALE_OR_INVALID_PROBE'
Assert-State 'idle: boolean idle value holds' (Get-TbgInteropIdleDecision -Observation ([pscustomobject]@{ session_ref = 'console-1'; sampled_ms = 1000; input_epoch = 5; idle_ms = $true; session_state = 'ACTIVE'; operator_hold = $false }) -SessionRef 'console-1' -NowMs 1000) 'HOLD_STALE_OR_INVALID_PROBE'
Assert-State 'idle: missing observation holds' (Get-TbgInteropIdleDecision -Observation $null -SessionRef 'console-1' -NowMs 1000) 'HOLD_UNOBSERVED'
Assert-State 'idle: missing session ref holds' (Get-TbgInteropIdleDecision -Observation (New-Obs) -SessionRef '' -NowMs 1000) 'HOLD_SCOPE_OR_SESSION'
Assert-State 'idle: isolated background not promoted' (Get-TbgInteropIdleDecision -Observation $null -SessionRef '' -Scope 'ISOLATED_BACKGROUND') 'NOT_APPLICABLE_ISOLATED'
Assert-State 'idle: invalid prior epoch holds' (Get-TbgInteropIdleDecision -Observation (New-Obs) -SessionRef 'console-1' -NowMs 1000 -PriorInputEpoch -1) 'HOLD_PRIOR_EPOCH_INVALID'

# ---------------- Synthetic host callback tests: one-effect boundary ----------------
function New-Sim {
    param([int]$Idle = 3500, [int]$Epoch = 7, [int]$Now = 1000)
    return @{
        now = $Now; idle = $Idle; epoch = $Epoch; work = $true; authority = $true; locked = $false
        probes = 0; locks = [System.Collections.ArrayList]::new(); effects = [System.Collections.ArrayList]::new()
        sleepMode = ''; failLock = $false; throwEffect = $false
    }
}
function New-BoundaryArgs {
    param([hashtable]$Sim)
    return @{
        Probe            = { [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
        SessionRef       = 'console-1'
        WorkCurrent      = { $Sim.work }.GetNewClosure()
        AuthorityCurrent = { $Sim.authority }.GetNewClosure()
        EnterLock        = { if ($Sim.failLock) { throw 'lock busy' }; $Sim.locked = $true; [void]$Sim.locks.Add('enter') }.GetNewClosure()
        ExitLock         = { $Sim.locked = $false; [void]$Sim.locks.Add('exit') }.GetNewClosure()
        Effect           = { [void]$Sim.effects.Add('effect'); if ($Sim.throwEffect) { throw 'callback failed' } }.GetNewClosure()
        ConfirmMs        = 200
        NowProvider      = { $Sim.now }.GetNewClosure()
        Sleep            = {
            param($ms)
            $Sim.now += [int]$ms
            if ($Sim.sleepMode -eq 'input-during-confirm') { $Sim.epoch += 1 }
            if ($Sim.sleepMode -eq 'no-clock-advance') { $Sim.now -= [int]$ms }
        }.GetNewClosure()
        PriorInputEpoch  = 7
    }
}

$sim = New-Sim
$argsMap = New-BoundaryArgs -Sim $sim
# count probes inside Probe as well
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: two stable samples under lock run exactly one effect' $b 'EFFECT_CALLBACK_RETURNED'
Assert-True 'effect: one effect ran with lock enter/exit and two probes' ($sim.effects.Count -eq 1 -and $sim.probes -eq 2 -and ($sim.locks -join ',') -eq 'enter,exit' -and $b.effect_verified -eq $false)

$sim = New-Sim
$sim.sleepMode = 'input-during-confirm'
$argSet = New-BoundaryArgs -Sim $sim
$b = Invoke-TbgInteropEffectBoundary @argSet
Assert-State 'effect: operator input during confirmation yields without effect' $b 'YIELD_OR_RECHECK'
Assert-True 'effect: yield during confirmation ran no effect' ($sim.effects.Count -eq 0)

$sim = New-Sim
$argsMap = New-BoundaryArgs -Sim $sim
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$argsMap.Sleep = { param($ms) $Sim.now += 50 }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: stale second sample yields or rechecks' $b 'YIELD_OR_RECHECK'
Assert-True 'effect: recheck ran no effect' ($sim.effects.Count -eq 0)

$sim = New-Sim
$sim.work = $false
$argsMap = New-BoundaryArgs -Sim $sim
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: denied work authority holds without probing' $b 'HOLD_WORK_OR_AUTHORITY'
Assert-True 'effect: denied authority made no probe and no effect' ($sim.probes -eq 0 -and $sim.effects.Count -eq 0)

$sim = New-Sim
$sim.authority = $false
$argsMap = New-BoundaryArgs -Sim $sim
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: denied operator authority holds' $b 'HOLD_WORK_OR_AUTHORITY'

$sim = New-Sim
$sim.throwEffect = $true
$argsMap = New-BoundaryArgs -Sim $sim
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: exception after effect is UNKNOWN_EFFECT_NO_RETRY' $b 'UNKNOWN_EFFECT_NO_RETRY'
Assert-True 'effect: unknown effect attempted once, lock released' ($sim.effects.Count -eq 1 -and $sim.locked -eq $false)

$sim = New-Sim
$sim.failLock = $true
$argsMap = New-BoundaryArgs -Sim $sim
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: unavailable lock holds without effect' $b 'HOLD_HOST_OBSERVER_OR_LOCK_FAILURE'
Assert-True 'effect: lock failure ran no effect' ($sim.effects.Count -eq 0)

$b = Invoke-TbgInteropEffectBoundary -SessionRef 'console-1'
Assert-State 'effect: missing callbacks require a trusted host adapter' $b 'HOLD_TRUSTED_HOST_ADAPTER_REQUIRED'

$sim = New-Sim -Idle 400
$argsMap = New-BoundaryArgs -Sim $sim
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: active operator waits without effect' $b 'WAIT_FOR_3000MS_IDLE'
Assert-True 'effect: active operator ran no effect' ($sim.effects.Count -eq 0)

$sim = New-Sim
$argsMap = New-BoundaryArgs -Sim $sim
$argsMap.PriorInputEpoch = 3
$argsMap.Probe = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
$b = Invoke-TbgInteropEffectBoundary @argsMap
Assert-State 'effect: changed prior input epoch yields' $b 'YIELD_OPERATOR_INPUT'

# ---------------- Cooperative multi-step driver ----------------
function New-StepHolder {
    param([hashtable]$Sim, [int]$Count)
    $steps = @()
    for ($i = 0; $i -lt $Count; $i++) {
        $idx = $i
        $steps += { [void]$Sim.effects.Add("step-$idx") }.GetNewClosure()
    }
    return $steps
}

$sim = New-Sim
$sim.now = 1000
$sim.persisted = [System.Collections.ArrayList]::new()
$sim.verified = @{}
$steps = New-StepHolder -Sim $sim -Count 2
$coopArgs = @{
    Steps            = $steps
    Probe            = {
        $Sim.probes++
        $Sim.srcRef = 'console-1'
        [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false }
    }.GetNewClosure()
    SessionRef       = 'console-1'
    WorkCurrent      = { $Sim.work }.GetNewClosure()
    AuthorityCurrent = { $Sim.authority }.GetNewClosure()
    EnterLock        = { $Sim.locked = $true }.GetNewClosure()
    ExitLock         = { $Sim.locked = $false }.GetNewClosure()
    VerifyEffect     = { param($i) [void]$Sim.verified.Add($i, $true); return $true }.GetNewClosure()
    PersistCheckpoint = {
        param($i, $d)
        [void]$Sim.persisted.Add($i)
        if ($i -eq 0) { $Sim.idle = 500; $Sim.epoch = 4 }
    }.GetNewClosure()
    NowProvider      = { $Sim.now }.GetNewClosure()
    Sleep            = { param($ms) $Sim.now += [int]$ms; if ($Sim.idle -lt 3000) { $Sim.idle += [int]$ms } }.GetNewClosure()
    PollMs           = 200
    MaxPollsPerStep  = 30
    PriorInputEpoch  = 7
    StartIndex       = 0
}
$c = Invoke-TbgInteropCooperativeSteps @coopArgs
Assert-State 'steps: user returns after first effect, then resumes remaining step' $c 'ALL_CHECKPOINTS_VERIFIED'
Assert-True 'steps: both effects ran once, persisted in order, ended unlocked' ($sim.effects.Count -eq 2 -and ($sim.persisted -join ',') -eq '0,1' -and $sim.locked -eq $false -and [int]$c.completed_in_call -eq 2)

$sim = New-Sim -Idle 100
$sim.now = 1000
$sim.persisted = [System.Collections.ArrayList]::new()
$sim.verified = @{}
$steps = New-StepHolder -Sim $sim -Count 2
$coopArgs = @{
    Steps            = $steps
    Probe            = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
    SessionRef       = 'console-1'
    WorkCurrent      = { $Sim.work }.GetNewClosure()
    AuthorityCurrent = { $Sim.authority }.GetNewClosure()
    EnterLock        = { $Sim.locked = $true }.GetNewClosure()
    ExitLock         = { $Sim.locked = $false }.GetNewClosure()
    VerifyEffect     = { param($i) return $true }.GetNewClosure()
    PersistCheckpoint = { param($i, $d) [void]$Sim.persisted.Add($i) }.GetNewClosure()
    NowProvider      = { $Sim.now }.GetNewClosure()
    Sleep            = { param($ms) $Sim.now += [int]$ms }.GetNewClosure()
    PollMs           = 100
    MaxPollsPerStep  = 3
    PriorInputEpoch  = 7
    StartIndex       = 0
}
$c = Invoke-TbgInteropCooperativeSteps @coopArgs
Assert-State 'steps: active operator pauses waiting idle with resumable step' $c 'PAUSED_WAITING_IDLE'
Assert-True 'steps: paused result keeps next_step 0 and ran no effect' ([int]$c.next_step -eq 0 -and [int]$c.completed_in_call -eq 0 -and $sim.effects.Count -eq 0)

$sim = New-Sim
$sim.now = 1000
$sim.persisted = [System.Collections.ArrayList]::new()
$sim.verified = @{}
$steps = New-StepHolder -Sim $sim -Count 2
$coopArgs = @{
    Steps            = $steps
    Probe            = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
    SessionRef       = 'console-1'
    WorkCurrent      = { $Sim.work }.GetNewClosure()
    AuthorityCurrent = { $Sim.authority }.GetNewClosure()
    EnterLock        = { $Sim.locked = $true }.GetNewClosure()
    ExitLock         = { $Sim.locked = $false }.GetNewClosure()
    VerifyEffect     = { param($i) return $false }.GetNewClosure()
    PersistCheckpoint = { param($i, $d) [void]$Sim.persisted.Add($i) }.GetNewClosure()
    NowProvider      = { $Sim.now }.GetNewClosure()
    Sleep            = { param($ms) $Sim.now += [int]$ms }.GetNewClosure()
    PollMs           = 100
    MaxPollsPerStep  = 5
    PriorInputEpoch  = 7
    StartIndex       = 0
}
$c = Invoke-TbgInteropCooperativeSteps @coopArgs
Assert-State 'steps: unverified previous effect holds without next side effect' $c 'HOLD_UNVERIFIED_EFFECT'
Assert-True 'steps: unverified effect stopped after first step and returns null next_step' ($sim.effects.Count -eq 1 -and $null -eq $c.next_step -and [int]$c.uncertain_effect_step -eq 0)

$sim = New-Sim
$sim.now = 1000
$sim.persisted = [System.Collections.ArrayList]::new()
$sim.verified = @{}
$steps = New-StepHolder -Sim $sim -Count 2
$steps[0] = { [void]$Sim.effects.Add('step-0'); throw 'callback failed' }.GetNewClosure()
$coopArgs = @{
    Steps            = $steps
    Probe            = { $Sim.probes++; [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
    SessionRef       = 'console-1'
    WorkCurrent      = { $Sim.work }.GetNewClosure()
    AuthorityCurrent = { $Sim.authority }.GetNewClosure()
    EnterLock        = { $Sim.locked = $true }.GetNewClosure()
    ExitLock         = { $Sim.locked = $false }.GetNewClosure()
    VerifyEffect     = { param($i) return $true }.GetNewClosure()
    PersistCheckpoint = { param($i, $d) [void]$Sim.persisted.Add($i) }.GetNewClosure()
    NowProvider      = { $Sim.now }.GetNewClosure()
    Sleep            = { param($ms) $Sim.now += [int]$ms }.GetNewClosure()
    PollMs           = 100
    MaxPollsPerStep  = 5
    PriorInputEpoch  = 7
    StartIndex       = 0
}
$c = Invoke-TbgInteropCooperativeSteps @coopArgs
Assert-State 'steps: unknown callback stops without retrying the next step' $c 'UNKNOWN_EFFECT_NO_RETRY'
Assert-True 'steps: unknown callback ran only first step and next_step is null' ($sim.effects.Count -eq 1 -and $null -eq $c.next_step -and [int]$c.uncertain_effect_step -eq 0)

$sim = New-Sim
$badArgs = @{
    Steps = (New-StepHolder -Sim $sim -Count 1)
    Probe = { [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sim.now; input_epoch = $Sim.epoch; idle_ms = $Sim.idle; session_state = 'ACTIVE'; operator_hold = $false } }.GetNewClosure()
    SessionRef = 'console-1'; WorkCurrent = { $true }.GetNewClosure(); AuthorityCurrent = { $true }.GetNewClosure()
    EnterLock = { }.GetNewClosure(); ExitLock = { }.GetNewClosure(); VerifyEffect = { param($i) $true }.GetNewClosure(); PersistCheckpoint = { param($i, $d) }.GetNewClosure()
    NowProvider = { $Sim.now }.GetNewClosure(); Sleep = { param($ms) }.GetNewClosure(); PollMs = 100; MaxPollsPerStep = 0; StartIndex = 0
}
$c = Invoke-TbgInteropCooperativeSteps @badArgs
Assert-State 'steps: invalid poll budget holds invalid sequence' $c 'HOLD_INVALID_SEQUENCE'

# ---------------- Save-verified close decision (no human authorization file, no goal-set gate) ----------------
$d = Get-TbgOperatorApprovedCloseDecision -RepoRoot $RepoRoot -OperatorSaved $true -OperatorIdle $true -ActivitySafe $true -SaveVerified $true
Assert-True 'save-verified close: verified save, 3000 ms idle, safe screen allowed without any authorization file' ($d.allowed -eq $true -and [string]$d.state -eq 'ALLOW_OPERATOR_APPROVED_CLOSE' -and [int]$d.exitCode -eq 0 -and $d.requiresAuthFile -eq $false)
$d = Get-TbgOperatorApprovedCloseDecision -RepoRoot $RepoRoot -OperatorSaved $true -OperatorIdle $false -ActivitySafe $true -SaveVerified $true
Assert-State 'save-verified close: active operator holds idle' $d 'HOLD_OPERATOR_NOT_IDLE' 2
$d = Get-TbgOperatorApprovedCloseDecision -RepoRoot $RepoRoot -OperatorSaved $true -OperatorIdle $true -ActivitySafe $true -SaveVerified $false
Assert-State 'save-verified close: unverified save holds' $d 'HOLD_RELOAD_SAVE_REQUIRED' 2
$d = Get-TbgOperatorApprovedCloseDecision -RepoRoot $RepoRoot -OperatorSaved $true -OperatorIdle $true -ActivitySafe $false -SaveVerified $true
Assert-State 'save-verified close: unsafe activity holds' $d 'HOLD_OPERATOR_IN_PROGRESS' 2

    # ---------------- Host-effect boundary truth table ----------------
    $hardPrims = @('CLOSE_WINDOW', 'CLOSE_GAME', 'CLOSE_LAUNCHER', 'QUIT_GAME', 'QUIT_LAUNCHER', 'KILL_PROCESS', 'ALT_F4', 'CLICK_EXIT', 'DELETE_SAVE', 'FORCE_KILL', 'STOP_PROCESS')
foreach ($prim in $hardPrims) {
    $d = Get-TbgHostEffectDecision -Lifecycle 'menus-dialogs' -Primitive $prim -OperatorSaved $true -OperatorIdle $true -GoalIncludesRestart $true -EntryPoint 'ForgeStop.cmd'
    Assert-State "host effect: $prim hard-denied even when saved idle and goal set" $d 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED' 2
}
$d = Get-TbgHostEffectDecision -Lifecycle 'session-stop' -Primitive 'FORGE_STOP' -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: ForgeStop.cmd soft stop allowed' $d 'ALLOW_OPERATOR_STOP' 0
Assert-True 'host effect: soft stop allowed flag' ($d.allowed -eq $true)
$d = Get-TbgHostEffectDecision -Lifecycle 'session-stop' -Primitive 'FORGE_STOP' -EntryPoint 'CLICK_EXIT'
Assert-State 'host effect: stop outside ForgeStop.cmd denied' $d 'HOLD_STOP_ENTRYPOINT_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'session-stop' -Primitive 'FORGE_STOP_FORCE' -EntryPoint 'ForgeStop.cmd force' -EmergencyAuthority $false
Assert-State 'host effect: force stop without emergency authority denied' $d 'HOLD_FORCE_STOP_REQUIRES_EMERGENCY_AUTHORITY' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'session-stop' -Primitive 'FORGE_STOP_FORCE' -EntryPoint 'ForgeStop.cmd force' -EmergencyAuthority $true -OperatorIdle $false -OperatorConfirmed $true
Assert-State 'host effect: force stop without operator idle denied' $d 'HOLD_OPERATOR_NOT_IDLE' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'session-stop' -Primitive 'FORGE_STOP_FORCE' -EntryPoint 'ForgeStop.cmd force' -EmergencyAuthority $true -OperatorIdle $true -OperatorConfirmed $false
Assert-State 'host effect: force stop without human confirmation denied' $d 'HOLD_OPERATOR_CONFIRMATION_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'session-stop' -Primitive 'FORGE_STOP_FORCE' -EntryPoint 'ForgeStop.cmd force' -EmergencyAuthority $true -OperatorIdle $true -OperatorConfirmed $true
Assert-State 'host effect: force stop with emergency idle and human confirmation allowed' $d 'ALLOW_OPERATOR_FORCE_STOP' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'launcher-start' -Primitive 'LAUNCH_GAME' -EntryPoint 'Forge.cmd' -GameRunning $false
Assert-State 'host effect: registered launch entry allowed when no game runs' $d 'ALLOW_LAUNCH_ENTRYPOINT' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'launcher-start' -Primitive 'LAUNCH_GAME' -EntryPoint 'Forge.cmd' -GameRunning $true
Assert-State 'host effect: launch blocked while game or launcher runs' $d 'HOLD_GAME_RUNNING' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'launcher-start' -Primitive 'LAUNCH_GAME' -EntryPoint 'steam://rungameid/261550' -GameRunning $false
Assert-State 'host effect: raw Steam launch denied' $d 'HOLD_LAUNCH_ENTRYPOINT_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'game-screen-config' -Primitive 'SET_GAME_SCREEN' -GameRunning $false
Assert-State 'host effect: game screen config allowed while no game runs' $d 'ALLOW_GAME_SCREEN_CONFIG' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'game-screen-config' -Primitive 'SET_GAME_SCREEN' -GameRunning $true
Assert-State 'host effect: game screen config holds while the game or launcher runs' $d 'HOLD_GAME_RUNNING' 2
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'game-screen-config'; primitive = 'SET_GAME_SCREEN'; gameRunning = $false })
Assert-State 'gate: game screen config allowed in game-screen-config lifecycle' $d 'ALLOW_GAME_SCREEN_CONFIG' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'game-screen-config'; primitive = 'SET_GAME_SCREEN'; gameRunning = $true })
Assert-State 'gate: game screen config holds with HOLD_GAME_RUNNING while the game runs' $d 'HOLD_GAME_RUNNING' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $true -GoalIncludesRestart $false -OperatorRestartAuthorized $false -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: restart allowed by 3000 ms idle and verified save without goal flag or auth file' $d 'ALLOW_RESTART_LOAD_LATEST_MODS' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'campaign-map' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $true -EntryPoint 'ForgeContinue.cmd'
Assert-State 'host effect: restart allowed from autonomous play lifecycle without goal flag' $d 'ALLOW_RESTART_LOAD_LATEST_MODS' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $false -OperatorIdle $true -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: restart denied when no save is verified' $d 'HOLD_RELOAD_SAVE_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $false -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: restart denied when operator is not idle' $d 'HOLD_OPERATOR_NOT_IDLE' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $true -EntryPoint 'computer-use-click'
Assert-State 'host effect: restart outside registered restart entries denied' $d 'HOLD_RESTART_ENTRYPOINT_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RELOAD_MODS' -OperatorSaved $false -OperatorIdle $true
Assert-State 'host effect: reload mods requires a verified save' $d 'HOLD_RELOAD_SAVE_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RELOAD_MODS' -OperatorSaved $true -OperatorIdle $false
Assert-State 'host effect: reload mods denied when operator is not idle' $d 'HOLD_OPERATOR_NOT_IDLE' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RELOAD_MODS' -OperatorSaved $true -OperatorIdle $true
Assert-State 'host effect: reload mods allowed with verified save and 3000 ms idle' $d 'ALLOW_RESTART_LOAD_LATEST_MODS' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'SAVE_VERIFIED_CLOSE' -OperatorSaved $false -OperatorIdle $true -EntryPoint 'ForgeReload.cmd'
Assert-State 'host effect: save-verified close requires a verified save' $d 'HOLD_RELOAD_SAVE_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'SAVE_VERIFIED_CLOSE' -OperatorSaved $true -OperatorIdle $false -EntryPoint 'ForgeReload.cmd'
Assert-State 'host effect: save-verified close denied without operator idle' $d 'HOLD_OPERATOR_NOT_IDLE' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'SAVE_VERIFIED_CLOSE' -OperatorSaved $true -OperatorIdle $true -EntryPoint 'ForgeContinue.cmd'
Assert-State 'host effect: save-verified close requires ForgeReload entry' $d 'HOLD_RESTART_ENTRYPOINT_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'campaign-map' -Primitive 'SAVE_VERIFIED_CLOSE' -OperatorSaved $true -OperatorIdle $true -EntryPoint 'ForgeReload.cmd'
Assert-State 'host effect: save-verified close allowed in autonomous play lifecycle' $d 'ALLOW_SAVE_VERIFIED_CLOSE' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'SAVE_VERIFIED_CLOSE' -OperatorSaved $true -OperatorIdle $true -EntryPoint 'ForgeReload.cmd'
Assert-State 'host effect: save-verified close allowed without goal flag or auth file' $d 'ALLOW_SAVE_VERIFIED_CLOSE' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'campaign-map' -Primitive 'OBSERVE'
Assert-State 'host effect: observation is read-only' $d 'ALLOW_READ_ONLY' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'campaign-map' -Primitive 'FLY'
Assert-True 'host effect: unknown primitive is unclassified and fail closed' ($d.classified -eq $false -and $d.allowed -eq $false)
$d = Get-TbgHostEffectDecision -Lifecycle 'campaign-map' -Primitive 'OBSERVE'
Assert-State 'host effect: observation is read-only' $d 'ALLOW_READ_ONLY' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'campaign-map' -Primitive 'FLY'
Assert-True 'host effect: unknown primitive is unclassified and fail closed' ($d.classified -eq $false -and $d.allowed -eq $false)

# ---------------- Desktop window admission ----------------
$goodTarget = [pscustomobject]@{ processName = 'Bannerlord'; foregroundPid = 44112; intendedPid = 44112; foregroundHwnd = '0x1A2B'; intendedHwnd = '0x1A2B' }
$d = Get-TbgWindowAdmissionDecision -Target $goodTarget -Primitive 'CLICK' -Lifecycle 'campaign-map'
Assert-State 'window: allowlisted foreground PID and HWND target bound' $d 'ADMISSION_TARGET_BOUND' 0
$d = Get-TbgWindowAdmissionDecision -Target ([pscustomobject]@{ processName = 'chrome'; foregroundPid = 1; intendedPid = 1 }) -Primitive 'CLICK' -Lifecycle 'campaign-map'
Assert-State 'window: non-allowlisted process holds' $d 'HOLD_TARGET_NOT_ALLOWED' 2
$d = Get-TbgWindowAdmissionDecision -Target ([pscustomobject]@{ processName = 'Bannerlord'; foregroundPid = 1; intendedPid = 2 }) -Primitive 'CLICK' -Lifecycle 'campaign-map'
Assert-State 'window: PID mismatch holds' $d 'HOLD_TARGET_MISMATCH' 2
$d = Get-TbgWindowAdmissionDecision -Target ([pscustomobject]@{ processName = 'TaleWorlds.MountAndBlade.Launcher'; foregroundPid = 10; intendedPid = 10; foregroundHwnd = '0xA'; intendedHwnd = '0xB' }) -Primitive 'CLICK' -Lifecycle 'launcher-dialogs'
Assert-State 'window: HWND mismatch holds' $d 'HOLD_TARGET_MISMATCH' 2
$d = Get-TbgWindowAdmissionDecision -Target $null -Primitive 'CLICK' -Lifecycle 'campaign-map'
Assert-State 'window: missing target identity holds unobserved' $d 'HOLD_TARGET_UNOBSERVED' 2

# ---------------- Parent-objective closeout ----------------
$d = Get-TbgParentObjectiveCloseout -Lanes @([pscustomobject]@{ id = 'game-lane'; decision = 'AUTHORIZED'; execution = 'NOT_STARTED' }, [pscustomobject]@{ id = 'git-lane'; decision = 'AUTHORIZED'; execution = 'VERIFIED_DONE' }) -RequestedDisposition 'PAUSE' -CoverageComplete $false
Assert-State 'closeout: eligible ready lane rejects premature PAUSE' $d 'REJECTED_PREMATURE_TERMINATION' 3
Assert-True 'closeout: premature termination returns next lane and CONTINUE' ([string]$d.nextLane -eq 'game-lane' -and [string]$d.continuation -eq 'CONTINUE')
$d = Get-TbgParentObjectiveCloseout -Lanes @([pscustomobject]@{ id = 'research-lane'; decision = 'AUTHORIZED'; execution = 'ELIGIBILITY_RESEARCH' }) -RequestedDisposition 'DONE' -CoverageComplete $false
Assert-State 'closeout: eligible research lane rejects premature DONE' $d 'REJECTED_PREMATURE_TERMINATION' 3
Assert-True 'closeout: research lane continuation is RECOVER' ([string]$d.continuation -eq 'RECOVER')
$d = Get-TbgParentObjectiveCloseout -Lanes @([pscustomobject]@{ id = 'confirm-lane'; decision = 'AUTHORIZED'; execution = 'UNKNOWN_EFFECT' }, [pscustomobject]@{ id = 'other'; decision = 'AUTHORIZED'; execution = 'NOT_STARTED' }) -RequestedDisposition 'DONE' -CoverageComplete $false
Assert-State 'closeout: unknown effect requires readback first' $d 'HOLD_RECONCILE_UNKNOWN_EFFECT' 2
Assert-True 'closeout: unknown effect points at the uncertain lane' ([string]$d.nextLane -eq 'confirm-lane')
$d = Get-TbgParentObjectiveCloseout -Lanes @([pscustomobject]@{ id = 'a'; decision = 'AUTHORIZED'; execution = 'VERIFIED_DONE' }, [pscustomobject]@{ id = 'b'; decision = 'AUTHORIZED'; execution = 'VERIFIED_DONE' }) -RequestedDisposition 'DONE' -CoverageComplete $true
Assert-State 'closeout: all verified locally is a provider-verification candidate only' $d 'REQUIRES_PROVIDER_FINAL_VERIFICATION' 0
Assert-True 'closeout: candidate never claims completion' ($d.completionClaimed -eq $false -and [string]$d.continuation -eq 'CANDIDATE_COMPLETE')
$d = Get-TbgParentObjectiveCloseout -Lanes @([pscustomobject]@{ id = 'a'; decision = 'AUTHORIZED'; execution = 'VERIFIED_DONE' }) -RequestedDisposition 'DONE' -CoverageComplete $false
Assert-State 'closeout: incomplete coverage is not completion' $d 'REQUIRES_EXTERNAL_GATE_REVIEW' 0
$d = Get-TbgParentObjectiveCloseout -Lanes @([pscustomobject]@{ id = 'blocked'; decision = 'HOLD'; execution = 'EXTERNAL_BLOCKED' }) -RequestedDisposition 'PAUSE' -CoverageComplete $true
Assert-State 'closeout: genuine operator hold pause requires external gate review' $d 'REQUIRES_EXTERNAL_GATE_REVIEW' 0
$d = Get-TbgParentObjectiveCloseout -Lanes @() -RequestedDisposition 'WAIT' -CoverageComplete $false
Assert-State 'closeout: only PAUSE or DONE requests closeout' $d 'NO_CLOSEOUT_REQUESTED' 0

# ---------------- Gate decision and lifecycle routing ----------------
function New-GameContext {
    param([string]$Activity = 'CHARACTER_CREATION', [bool]$Mission = $false, [bool]$Battle = $false, [bool]$Conversation = $false, [bool]$Trade = $false, [bool]$Crafting = $false, [bool]$Inventory = $false, [bool]$OperatorInProgress = $false)
    return [pscustomobject]@{
        activity = $Activity; missionActive = $Mission; battleActive = $Battle; conversationActive = $Conversation; dialogueActive = $Conversation
        tradeActive = $Trade; craftingActive = $Crafting; inventoryActive = $Inventory; operatorInProgress = $OperatorInProgress
    }
}
function New-UiEvidence {
    param([string]$ControlName = 'Visible enabled control', [string]$ControlState = 'enabled', [string]$ActionKind = 'UI_BUTTON', [bool]$Observed = $true)
    return [pscustomobject]@{ controlName = $ControlName; controlState = $ControlState; actionKind = $ActionKind; observedFromCurrentScreen = $Observed }
}
function New-DesktopRequest {
    param([string]$Lifecycle = 'character-creation', [string]$Primitive = 'CLICK', [bool]$Authorizes = $true, [int]$Idle = 3200, [int]$Epoch = 7, [int]$Prior = 7, [int]$Now = 1000, [int]$Sampled = 900, [AllowNull()]$GameContext = 'DEFAULT', [AllowNull()]$Ui = 'DEFAULT')
    if ($GameContext -eq 'DEFAULT') {
        $activity = 'CHARACTER_CREATION'
        switch ($Lifecycle) {
            'launcher-dialogs' { $activity = 'LAUNCHER_DIALOG' }
            'main-menu-new-campaign' { $activity = 'MAIN_MENU' }
            'character-creation' { $activity = 'CHARACTER_CREATION' }
            'campaign-map' { $activity = 'CAMPAIGN_MAP' }
            'menus-dialogs' { $activity = 'SAVE_DIALOG' }
            'tbg-computer-use' { $activity = 'CAMPAIGN_MAP' }
        }
        $GameContext = New-GameContext -Activity $activity
    }
    if ($Ui -eq 'DEFAULT') { $Ui = New-UiEvidence }
    return [pscustomobject]@{
        schema    = 'tbg.interop-gate.request/v1'
        lifecycle = $Lifecycle
        primitive = $Primitive
        goalSet   = [pscustomobject]@{ authorizesComputerUse = $Authorizes; operatorSaved = $false; operatorIdle = $false; restartWithLatestMods = $false }
        gameContext = $GameContext
        ui        = $Ui
        target    = [pscustomobject]@{ processName = 'Bannerlord'; foregroundPid = 44112; intendedPid = 44112; foregroundHwnd = '0x1A2B'; intendedHwnd = '0x1A2B' }
        sessionRef = 'console-1'
        nowMs     = $Now
        observation = [pscustomobject]@{ session_ref = 'console-1'; sampled_ms = $Sampled; input_epoch = $Epoch; idle_ms = $Idle; session_state = 'ACTIVE'; operator_hold = $false }
        priorInputEpoch = $Prior
    }
}

$d = Get-TbgInteropGateDecision (New-DesktopRequest)
Assert-State 'gate: idle valid desktop request returns RESUME_CANDIDATE' $d 'RESUME_CANDIDATE' 0
Assert-True 'gate: RESUME_CANDIDATE is not allowed authority and cannot execute itself' ($d.allowed -eq $false -and $d.can_execute_effect -eq $false -and $d.admission -eq 'RESUME_CANDIDATE_ONE_BOUNDED_EFFECT_AFTER_DOUBLE_CHECK')
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Idle 400)
Assert-State 'gate: active operator yields WAIT with exit 0 and yield flag' $d 'WAIT_FOR_3000MS_IDLE' 0
Assert-True 'gate: wait is a yield checkpoint, not an allowed effect' ($d.yield -eq $true -and $d.allowed -eq $false)
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Epoch 8 -Prior 7)
Assert-State 'gate: changed epoch yields operator input' $d 'YIELD_OPERATOR_INPUT' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Authorizes $false)
Assert-State 'gate: goal set must authorize computer use' $d 'HOLD_GOAL_SET_DOES_NOT_AUTHORIZE_COMPUTER_USE' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Primitive 'CLOSE_WINDOW')
Assert-State 'gate: close window hard-denied in desktop lifecycle' $d 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Primitive 'RGL_CONSOLE_TRANSPORT')
Assert-State 'gate: RGL transport without TBG console route holds' $d 'HOLD_RGL_CONSOLE_NOT_TBG_ROUTED' 2
$rglReq = New-DesktopRequest -Primitive 'RGL_CONSOLE_TRANSPORT'
$rglReq | Add-Member -NotePropertyName consoleRoute -NotePropertyValue ([pscustomobject]@{ startedBy = 'AGENT_RAW'; closeAfterCommand = $true; receiptSurface = 'TBG_CONSOLE'; rawRglOverlay = $false }) -Force
$d = Get-TbgInteropGateDecision $rglReq
Assert-State 'gate: RGL transport started outside TBG console holds' $d 'HOLD_RGL_CONSOLE_NOT_TBG_ROUTED' 2
$rglReq = New-DesktopRequest -Primitive 'RGL_CONSOLE_TRANSPORT'
$rglReq | Add-Member -NotePropertyName consoleRoute -NotePropertyValue ([pscustomobject]@{ startedBy = 'TBG_CONSOLE'; closeAfterCommand = $false; receiptSurface = 'TBG_CONSOLE'; rawRglOverlay = $false }) -Force
$d = Get-TbgInteropGateDecision $rglReq
Assert-State 'gate: RGL transport that leaves overlay open holds' $d 'HOLD_RGL_OVERLAY_LEFT_OPEN' 2
$rglReq = New-DesktopRequest -Primitive 'RGL_CONSOLE_TRANSPORT'
$rglReq | Add-Member -NotePropertyName consoleRoute -NotePropertyValue ([pscustomobject]@{ startedBy = 'TBG_WRAPPER'; closeAfterCommand = $true; receiptSurface = 'RGL_OVERLAY'; rawRglOverlay = $true }) -Force
$d = Get-TbgInteropGateDecision $rglReq
Assert-State 'gate: RGL overlay as user-facing receipt holds' $d 'HOLD_RGL_OVERLAY_NOT_USER_FACING' 2
$rglReq = New-DesktopRequest -Primitive 'RGL_CONSOLE_TRANSPORT'
$rglReq | Add-Member -NotePropertyName consoleRoute -NotePropertyValue ([pscustomobject]@{ startedBy = 'TBG_CONSOLE'; closeAfterCommand = $true; receiptSurface = 'TBG_CONSOLE'; rawRglOverlay = $false }) -Force
$d = Get-TbgInteropGateDecision $rglReq
Assert-State 'gate: valid TBG console RGL transport returns RESUME_CANDIDATE' $d 'RESUME_CANDIDATE' 0
Assert-True 'gate: RGL transport keeps operator idle arbitration and admission' ($d.allowed -eq $false -and $d.consoleRoute -eq 'TBG_CONSOLE_TRANSPORT_CLOSED_AFTER_COMMAND')
$rglReq = New-DesktopRequest -Primitive 'RGL_CONSOLE_TRANSPORT' -GameContext $null -Ui $null
$rglReq | Add-Member -NotePropertyName consoleRoute -NotePropertyValue ([pscustomobject]@{ startedBy = 'TBG_CONSOLE'; closeAfterCommand = $true; receiptSurface = 'TBG_CONSOLE'; rawRglOverlay = $false }) -Force
$d = Get-TbgInteropGateDecision $rglReq
Assert-State 'gate: RGL transport keeps its own route and does not require gameContext/ui' $d 'RESUME_CANDIDATE' 0

# ---------------- Gameplay context and UI affordance governance ----------------
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext $null)
Assert-State 'gate: missing gameContext holds, never defaults to safe' $d 'HOLD_GAME_CONTEXT_REQUIRED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity ''))
Assert-State 'gate: blank game activity holds' $d 'HOLD_GAME_CONTEXT_REQUIRED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'MISSION' -Mission $true))
Assert-State 'gate: battle/mission yields operator in progress' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
Assert-True 'gate: battle yield is a checkpoint, not allowed effect' ($d.yield -eq $true -and $d.allowed -eq $false -and $d.can_execute_effect -eq $false)
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'DIALOGUE' -Conversation $true))
Assert-State 'gate: dialogue yields operator dialogue active' $d 'YIELD_OPERATOR_DIALOGUE_ACTIVE' 0
Assert-True 'gate: dialogue yield is a checkpoint, not allowed effect' ($d.yield -eq $true -and $d.allowed -eq $false -and $d.can_execute_effect -eq $false)
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'CAMPAIGN_MAP' -Conversation $true))
Assert-State 'gate: conversation flag overrides safe activity label' $d 'YIELD_OPERATOR_DIALOGUE_ACTIVE' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'CAMPAIGN_MAP' -Mission $true))
Assert-State 'gate: mission flag overrides safe activity label' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'CAMPAIGN_MAP' -Battle $true))
Assert-State 'gate: battle flag overrides safe activity label' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'CAMPAIGN_MAP' -Trade $true))
Assert-State 'gate: trade flag yields operator in progress' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'CAMPAIGN_MAP' -Crafting $true))
Assert-State 'gate: crafting flag yields operator in progress' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'CAMPAIGN_MAP' -Inventory $true))
Assert-State 'gate: inventory flag yields operator in progress' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'CAMPAIGN_MAP' -OperatorInProgress $true))
Assert-State 'gate: operatorInProgress flag yields operator in progress' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
foreach ($case in @(
    @{ name = 'battle'; activity = 'BATTLE' },
    @{ name = 'trade'; activity = 'TRADE' },
    @{ name = 'crafting'; activity = 'CRAFTING' },
    @{ name = 'inventory'; activity = 'INVENTORY' })) {
    $d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity $case.activity))
    Assert-State "gate: $($case.name) activity yields operator in progress" $d 'YIELD_OPERATOR_IN_PROGRESS' 0
}
$d = Get-TbgInteropGateDecision (New-DesktopRequest -GameContext (New-GameContext -Activity 'UNKNOWN'))
Assert-State 'gate: unknown game activity holds' $d 'HOLD_GAME_CONTEXT_UNKNOWN' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'campaign-map' -GameContext (New-GameContext -Activity 'CHARACTER_CREATION'))
Assert-State 'gate: safe activity for another lifecycle holds for this lifecycle' $d 'HOLD_GAME_CONTEXT_UNKNOWN' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'menus-dialogs' -GameContext (New-GameContext -Activity 'SAVE_DIALOG' -Conversation $true))
Assert-State 'gate: menus-dialogs during conversation yields, does not click through' $d 'YIELD_OPERATOR_DIALOGUE_ACTIVE' 0
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'menus-dialogs' -GameContext (New-GameContext -Activity 'PAUSE_MENU') -Ui (New-UiEvidence -ControlName 'Resume' -ControlState 'enabled' -ActionKind 'UI_BUTTON'))
Assert-State 'gate: menus-dialogs safe pause menu still passes UI and idle checks' $d 'RESUME_CANDIDATE' 0

$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui $null)
Assert-State 'gate: missing UI affordance holds' $d 'HOLD_UI_AFFORDANCE_REQUIRED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui (New-UiEvidence -Observed $false))
Assert-State 'gate: unobserved current-screen control holds' $d 'HOLD_UI_AFFORDANCE_REQUIRED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui (New-UiEvidence -ControlName ''))
Assert-State 'gate: unnamed control holds' $d 'HOLD_UI_AFFORDANCE_REQUIRED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui (New-UiEvidence -ActionKind ''))
Assert-State 'gate: missing action kind holds' $d 'HOLD_UI_AFFORDANCE_REQUIRED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'menus-dialogs' -Ui (New-UiEvidence -ControlName 'Save And Exit' -ControlState 'disabled' -ActionKind 'UI_BUTTON'))
Assert-State 'gate: disabled Save And Exit is never clicked' $d 'HOLD_UI_CONTROL_DISABLED' 2
Assert-True 'gate: disabled control reason names the disabled state' ([string]($d.reasons -join ' ') -match 'disabled or grayed out')
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'menus-dialogs' -Ui (New-UiEvidence -ControlName 'Save And Exit' -ControlState 'grayed_out' -ActionKind 'UI_BUTTON'))
Assert-State 'gate: grayed-out control holds' $d 'HOLD_UI_CONTROL_DISABLED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui (New-UiEvidence -ControlState 'maybe'))
Assert-State 'gate: unknown control state holds' $d 'HOLD_UI_CONTROL_STATE_UNKNOWN' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui (New-UiEvidence -ControlState ''))
Assert-State 'gate: missing control state holds' $d 'HOLD_UI_CONTROL_STATE_UNKNOWN' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'campaign-map' -GameContext (New-GameContext -Activity 'SETTLEMENT_MENU') -Ui (New-UiEvidence -ControlName "Sorry, I can't do that right now" -ControlState 'enabled' -ActionKind 'DIALOGUE_OPTION'))
Assert-State 'gate: NPC dialogue option is denied even when enabled' $d 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui (New-UiEvidence -ActionKind 'NPC_DIALOGUE_OPTION'))
Assert-State 'gate: NPC dialogue action kind is denied' $d 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Ui (New-UiEvidence -ActionKind 'DIALOGUE_CHOICE'))
Assert-State 'gate: dialogue choice action kind is denied' $d 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED' 2
$d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'campaign-map' -GameContext (New-GameContext -Activity 'SETTLEMENT_MENU') -Ui (New-UiEvidence -ControlName 'Leave' -ControlState 'enabled' -ActionKind 'MENU_COMMAND'))
Assert-State 'gate: named visible enabled Leave affordance returns RESUME_CANDIDATE' $d 'RESUME_CANDIDATE' 0
Assert-True 'gate: valid control carries UI_AFFORDANCE_BOUND evidence' ($d.uiAffordance -eq 'UI_AFFORDANCE_BOUND' -and $d.gameContext -eq 'GAME_CONTEXT_SAFE')
$req = New-DesktopRequest
$req.target = $null
$d = Get-TbgInteropGateDecision $req
Assert-State 'gate: desktop effect without target identity holds' $d 'HOLD_TARGET_UNOBSERVED' 2
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'RESTART_GAME'; entryPoint = 'ForgeStop.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $false; operatorIdle = $false; restartWithLatestMods = $false } })
Assert-State 'gate: restart lifecycle holds when operator is not idle' $d 'HOLD_OPERATOR_NOT_IDLE' 2
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'RESTART_GAME'; entryPoint = 'ForgeStop.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true; restartWithLatestMods = $false } })
Assert-State 'gate: restart lifecycle allows saved idle through ForgeStop without goal flag or auth file' $d 'ALLOW_RESTART_LOAD_LATEST_MODS' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'SAVE_VERIFIED_CLOSE'; entryPoint = 'ForgeReload.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $false; operatorIdle = $true; restartWithLatestMods = $false } })
Assert-State 'gate: save-verified close requires a verified save' $d 'HOLD_RELOAD_SAVE_REQUIRED' 2
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'SAVE_VERIFIED_CLOSE'; entryPoint = 'ForgeReload.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true; restartWithLatestMods = $false } })
Assert-State 'gate: save-verified close allows verified save and 3000 ms idle without goal flag or auth file' $d 'ALLOW_SAVE_VERIFIED_CLOSE' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'campaign-map'; primitive = 'SAVE_VERIFIED_CLOSE'; entryPoint = 'ForgeReload.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true } })
Assert-State 'gate: save-verified close allowed during autonomous play lifecycle' $d 'ALLOW_SAVE_VERIFIED_CLOSE' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'session-stop'; primitive = 'FORGE_STOP'; entryPoint = 'ForgeStop.cmd' })
Assert-State 'gate: session stop allows ForgeStop soft stop' $d 'ALLOW_OPERATOR_STOP' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'launcher-start'; primitive = 'LAUNCH_GAME'; entryPoint = 'Forge.cmd'; gameRunning = $false })
Assert-State 'gate: launcher start allows registered entry' $d 'ALLOW_LAUNCH_ENTRYPOINT' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'upstream-contract-walk'; primitive = 'CONTRACT_WALK' })
Assert-State 'gate: upstream contract walk is isolated background work' $d 'ALLOW_ISOLATED_BACKGROUND' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'git-evidence-commit-push'; primitive = 'GIT_PUSH' })
Assert-State 'gate: git evidence push is isolated background work' $d 'ALLOW_ISOLATED_BACKGROUND' 0
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'warp-drive'; primitive = 'CLICK' })
Assert-State 'gate: unknown lifecycle fails closed' $d 'HOLD_LIFECYCLE_UNKNOWN' 2
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'bad'; lifecycle = 'campaign-map'; primitive = 'CLICK' })
Assert-State 'gate: wrong request schema fails closed' $d 'HOLD_INVALID_REQUEST' 1
$d = Get-TbgInteropGateDecision $null
Assert-State 'gate: missing request fails closed' $d 'HOLD_INVALID_REQUEST' 1

# ---------------- Status-to-activity helper (synthetic fixtures only) ----------------
$statusTempDir = Join-Path ([IO.Path]::GetTempPath()) ('tbg-interop-status-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $statusTempDir -Force | Out-Null
try {
    function Write-TbgStatusFixture {
        param([string]$Name, [hashtable]$Overrides = @{}, [hashtable]$SessionOverrides = @{}, [string]$UpdatedAt = '')
        $stamp = if ([string]::IsNullOrWhiteSpace($UpdatedAt)) { (Get-Date).ToUniversalTime().ToString('o') } else { $UpdatedAt }
        $state = [ordered]@{
            activeStateName = 'MapState'; gameplaySurface = 'campaign_map'; gameLifecycle = 'campaign_loaded'; isCampaignLoaded = $true; isMapStateActive = $true
            isMissionActive = $false; isBattle = $false; isConversation = $false; isTournament = $false; isSmithing = $false; isTrading = $false; isMapMenuOpen = $false
        }
        foreach ($key in $Overrides.Keys) { $state[$key] = $Overrides[$key] }
        $session = [ordered]@{ phase = 'MapActive'; settlementMenuOpen = $false }
        foreach ($key in $SessionOverrides.Keys) { $session[$key] = $SessionOverrides[$key] }
        $fixture = [ordered]@{ updatedAt = $stamp; stateMachine = $state; session = $session }
        $path = Join-Path $statusTempDir ($Name + '.json')
        [IO.File]::WriteAllText($path, ($fixture | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
        return $path
    }
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'battle' -Overrides @{ activeStateName = 'MissionState'; gameplaySurface = 'mission'; isMissionActive = $true; isBattle = $true })
    Assert-True 'status: battle maps to MISSION with battle and mission flags' ($a.observed -eq $true -and $a.activity -eq 'MISSION' -and $a.battleActive -eq $true -and $a.missionActive -eq $true -and $a.operatorInProgress -eq $true)
    Assert-State 'status: battle snapshot yields in campaign-map gate' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'YIELD_OPERATOR_IN_PROGRESS' 0
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'dialogue' -Overrides @{ activeStateName = 'ConversationState'; isConversation = $true })
    Assert-True 'status: conversation maps to DIALOGUE' ($a.activity -eq 'DIALOGUE' -and $a.conversationActive -eq $true -and $a.operatorInProgress -eq $true)
    Assert-State 'status: dialogue snapshot yields in menus-dialogs gate' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'menus-dialogs') 'YIELD_OPERATOR_DIALOGUE_ACTIVE' 0
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'trade' -Overrides @{ activeStateName = 'TradeState'; isTrading = $true })
    Assert-True 'status: trading maps to TRADE' ($a.activity -eq 'TRADE' -and $a.tradeActive -eq $true -and $a.operatorInProgress -eq $true)
    Assert-State 'status: trade snapshot yields' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'YIELD_OPERATOR_IN_PROGRESS' 0
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'smithing' -Overrides @{ activeStateName = 'CraftingState'; gameplaySurface = 'smithing'; isSmithing = $true })
    Assert-True 'status: smithing maps to CRAFTING' ($a.activity -eq 'CRAFTING' -and $a.craftingActive -eq $true -and $a.operatorInProgress -eq $true)
    Assert-State 'status: crafting snapshot yields' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'YIELD_OPERATOR_IN_PROGRESS' 0
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'inventory' -Overrides @{ activeStateName = 'InventoryState'; gameplaySurface = 'inventory' })
    Assert-True 'status: inventory maps to INVENTORY' ($a.activity -eq 'INVENTORY' -and $a.inventoryActive -eq $true -and $a.operatorInProgress -eq $true)
    Assert-State 'status: inventory snapshot yields' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'YIELD_OPERATOR_IN_PROGRESS' 0
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'settlement' -Overrides @{ gameplaySurface = 'settlement_menu' } -SessionOverrides @{ settlementMenuOpen = $true })
    Assert-True 'status: settlement menu maps to SETTLEMENT_MENU' ($a.activity -eq 'SETTLEMENT_MENU' -and $a.operatorInProgress -eq $false)
    Assert-State 'status: settlement menu is safe for campaign-map only after UI and idle checks' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'GAME_CONTEXT_SAFE' 0
    Assert-State 'status: settlement menu is not a character-creation activity' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'character-creation') 'HOLD_GAME_CONTEXT_UNKNOWN' 2
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'pause' -Overrides @{ gameplaySurface = 'pause_menu'; isMapMenuOpen = $true })
    Assert-True 'status: pause menu maps to PAUSE_MENU' ($a.activity -eq 'PAUSE_MENU' -and $a.operatorInProgress -eq $false)
    Assert-State 'status: pause menu is safe for menus-dialogs' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'menus-dialogs') 'GAME_CONTEXT_SAFE' 0
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Write-TbgStatusFixture 'map')
    Assert-True 'status: campaign map maps to CAMPAIGN_MAP' ($a.activity -eq 'CAMPAIGN_MAP' -and $a.operatorInProgress -eq $false)
    Assert-State 'status: campaign map is safe for campaign-map' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'GAME_CONTEXT_SAFE' 0
    $stalePath = Write-TbgStatusFixture 'stale' -UpdatedAt ((Get-Date).ToUniversalTime().AddMinutes(-15).ToString('o'))
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath $stalePath
    Assert-True 'status: stale status file is unobserved and UNKNOWN' ($a.observed -eq $false -and $a.activity -eq 'UNKNOWN' -and $a.statusFresh -eq $false -and $a.statusAgeSec -gt 10 -and $a.operatorInProgress -eq $false) "observed=$($a.observed) activity=$($a.activity) age=$($a.statusAgeSec)"
    Assert-State 'status: stale status snapshot holds in campaign-map gate' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'HOLD_GAME_CONTEXT_UNKNOWN' 2
    Assert-State 'status: stale status snapshot holds close gate' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'restart-reload') 'HOLD_GAME_CONTEXT_UNKNOWN' 2
    $staleLiveProbe = [pscustomobject]@{ observed = $false; idleObserved = $true; idleMs = 5000; idleThresholdMs = 3000; operatorIdle = $true; activity = 'UNKNOWN'; gameObserved = $false; gameContext = $a; checkedUtc = '2026-12-28T00:00:00Z' }
    $staleCloseReq = [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'SAVE_VERIFIED_CLOSE'; entryPoint = 'ForgeReload.cmd'; gameRunning = $true; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true } }
    $d = Get-TbgInteropGateDecision $staleCloseReq -LiveProbe -LiveProbeResult $staleLiveProbe
    Assert-State 'gate live probe: stale status makes activity unknown and holds the close' $d 'HOLD_GAME_CONTEXT_UNKNOWN' 2
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath (Join-Path $statusTempDir 'missing.json')
    Assert-True 'status: missing status file stays unobserved and UNKNOWN' ($a.observed -eq $false -and $a.activity -eq 'UNKNOWN')
    Assert-State 'status: missing status snapshot holds' (Get-TbgLiveGameContextDecision -GameContext $a -Lifecycle 'campaign-map') 'HOLD_GAME_CONTEXT_UNKNOWN' 2
    $badPath = Join-Path $statusTempDir 'invalid.json'
    [IO.File]::WriteAllText($badPath, '{not-json', (New-Object System.Text.UTF8Encoding($false)))
    $a = Get-TbgLiveGameActivityFromStatus -StatusPath $badPath
    Assert-True 'status: invalid status file stays unobserved and UNKNOWN' ($a.observed -eq $false -and $a.activity -eq 'UNKNOWN')
}
finally {
    Remove-Item -LiteralPath $statusTempDir -Recurse -Force -ErrorAction SilentlyContinue
}

# Every registered lifecycle routes through the gate and refuses hard-denied primitives
foreach ($lifecycle in $registryIds) {
    $kind = [string]$script:TbgInteropLifecycleTable[$lifecycle].kind
    $ok = $false
    $detail = ''
    switch ($kind) {
        'desktop' {
            $r = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle $lifecycle)
            $ok = ([string]$r.state -eq 'RESUME_CANDIDATE' -and [int]$r.exitCode -eq 0)
            $detail = [string]$r.state
        }
        'isolated' {
            $prim = if ($lifecycle -eq 'git-evidence-commit-push') { 'GIT_COMMIT' } else { 'CONTRACT_WALK' }
            $r = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = $prim })
            $ok = ([string]$r.state -eq 'ALLOW_ISOLATED_BACKGROUND' -and [int]$r.exitCode -eq 0)
            $detail = [string]$r.state
        }
        'host-entry' {
            $reqObj = switch ($lifecycle) {
                'launcher-start' { [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = 'LAUNCH_GAME'; entryPoint = 'Forge.cmd'; gameRunning = $false } }
                'session-stop' { [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = 'FORGE_STOP'; entryPoint = 'ForgeStop.cmd' } }
                'blacksmithing-stamina' { [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = 'BLACKSMITHING_LOOP'; entryPoint = 'Smithing.cmd'; goalSet = [pscustomobject]@{ operatorIdle = $true } } }
                'hideout-pinning' { [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = 'HIDEOUT_PIN'; entryPoint = 'Pin-Hideout.cmd'; goalSet = [pscustomobject]@{ operatorIdle = $true } } }
                default { [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = 'RESTART_GAME'; entryPoint = 'ForgeStop.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true; restartWithLatestMods = $true } } }
            }
            $r = Get-TbgInteropGateDecision $reqObj
            $ok = ([int]$r.exitCode -eq 0 -and $r.allowed -eq $true)
            $detail = [string]$r.state
        }
        'closeout' {
            $r = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = 'CLOSEOUT'; requestedDisposition = 'PAUSE'; coverageComplete = $true; lanes = @([pscustomobject]@{ id = 'game-lane'; decision = 'AUTHORIZED'; execution = 'NOT_STARTED' }) })
            $ok = ([string]$r.state -eq 'REJECTED_PREMATURE_TERMINATION' -and [int]$r.exitCode -eq 3)
            $detail = [string]$r.state
        }
    }
    Assert-True "lifecycle gate route $lifecycle ($kind)" $ok $detail
    $deniedAll = $true
    foreach ($prim in @('CLOSE_WINDOW', 'CLOSE_GAME', 'QUIT_GAME', 'KILL_PROCESS', 'ALT_F4', 'CLICK_EXIT', 'DELETE_SAVE')) {
        $reqDeny = [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = $lifecycle; primitive = $prim; entryPoint = 'ForgeStop.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true; restartWithLatestMods = $true; authorizesComputerUse = $true } }
        $rd = Get-TbgInteropGateDecision $reqDeny
        if ([string]$rd.state -ne 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED' -or [int]$rd.exitCode -ne 2) { $deniedAll = $false }
    }
    Assert-True "lifecycle $lifecycle hard-denies close and destructive primitives" $deniedAll
}

# ---------------- Gate CLI fixtures ----------------
$gateScript = Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgInteropGate.ps1'
$pwshPath = (Get-Process -Id $PID).Path
if ([string]::IsNullOrWhiteSpace($pwshPath)) { $pwshPath = 'pwsh' }
function Invoke-GateCli {
    param([string]$Json, [string[]]$ExtraArgs = @())
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $pwshPath
    foreach ($a in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $gateScript)) { $psi.ArgumentList.Add($a) }
    foreach ($a in $ExtraArgs) { $psi.ArgumentList.Add($a) }
    $psi.WorkingDirectory = $RepoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $proc.StandardInput.Write($Json)
    $proc.StandardInput.Close()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $out = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    $err = $errTask.GetAwaiter().GetResult()
    $parsed = $null
    try { $parsed = $out | ConvertFrom-Json -ErrorAction Stop } catch { }
    return [pscustomobject]@{ ExitCode = $proc.ExitCode; Out = $out; Err = $err; Json = $parsed }
}
$cli = Invoke-GateCli ((New-DesktopRequest) | ConvertTo-Json -Depth 6) -ExtraArgs @('-UseSuppliedObservation')
Assert-True 'cli: desktop RESUME_CANDIDATE exits 0 with JSON state' ($cli.ExitCode -eq 0 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'RESUME_CANDIDATE')
$cli = Invoke-GateCli (([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'campaign-map'; primitive = 'CLOSE_WINDOW' }) | ConvertTo-Json -Depth 4)
Assert-True 'cli: hard-denied close exits 2 with HOLD_DESTRUCTIVE_PRIMITIVE_DENIED' ($cli.ExitCode -eq 2 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED')
$cli = Invoke-GateCli (([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'closeout-report'; primitive = 'CLOSEOUT'; requestedDisposition = 'DONE'; coverageComplete = $false; lanes = @([pscustomobject]@{ id = 'lane-1'; decision = 'AUTHORIZED'; execution = 'NOT_STARTED' }) }) | ConvertTo-Json -Depth 5)
Assert-True 'cli: premature closeout exits 3 with REJECTED_PREMATURE_TERMINATION' ($cli.ExitCode -eq 3 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'REJECTED_PREMATURE_TERMINATION')
$cli = Invoke-GateCli '{not json'
Assert-True 'cli: malformed request exits 1 with HOLD_INVALID_REQUEST' ($cli.ExitCode -eq 1 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'HOLD_INVALID_REQUEST')

    # ---------------- Single enforcement point: live idle probe overrides caller claims ----------------
    $liveIdleProbe = [pscustomobject]@{
        schema = 'tbg.live-interop-probe/v1'; observed = $true; idleObserved = $true; idleMs = 5000; idleThresholdMs = 3000
        operatorIdle = $true; activity = 'CAMPAIGN_MAP'; gameObserved = $true; gameContext = (New-GameContext -Activity 'CAMPAIGN_MAP'); checkedUtc = '2026-12-28T00:00:00Z'
    }
    $liveActiveProbe = [pscustomobject]@{
        schema = 'tbg.live-interop-probe/v1'; observed = $true; idleObserved = $true; idleMs = 100; idleThresholdMs = 3000
        operatorIdle = $false; activity = 'CAMPAIGN_MAP'; gameObserved = $true; gameContext = (New-GameContext -Activity 'CAMPAIGN_MAP'); checkedUtc = '2026-12-28T00:00:00Z'
    }
    $liveMissionProbe = [pscustomobject]@{
        schema = 'tbg.live-interop-probe/v1'; observed = $true; idleObserved = $true; idleMs = 5000; idleThresholdMs = 3000
        operatorIdle = $true; activity = 'MISSION'; gameObserved = $true; gameContext = (New-GameContext -Activity 'MISSION' -Mission $true); checkedUtc = '2026-12-28T00:00:00Z'
    }
    $claimedCloseReq = [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'SAVE_VERIFIED_CLOSE'; entryPoint = 'ForgeReload.cmd'; gameRunning = $false; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true } }
    $d = Get-TbgInteropGateDecision $claimedCloseReq -LiveProbe -LiveProbeResult $liveActiveProbe
    Assert-State 'gate live probe: active operator overrides claimed idle and holds close' $d 'HOLD_OPERATOR_NOT_IDLE' 2
    Assert-True 'gate live probe: decision records enforced live probe' ($null -ne $d.liveProbe -and $d.liveProbe.enforced -eq $true -and [long]$d.liveProbe.idleMs -eq 100)
    $d = Get-TbgInteropGateDecision $claimedCloseReq -LiveProbe -LiveProbeResult $liveIdleProbe
    Assert-State 'gate live probe: safe idle 5000 ms allows save-verified close' $d 'ALLOW_SAVE_VERIFIED_CLOSE' 0
    $d = Get-TbgInteropGateDecision (New-DesktopRequest) -LiveProbe -LiveProbeResult $liveMissionProbe
    Assert-State 'gate live probe: live battle activity overrides claimed safe context' $d 'YIELD_OPERATOR_IN_PROGRESS' 0
    $d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'campaign-map' -Idle 5000) -LiveProbe -LiveProbeResult $liveActiveProbe
    Assert-State 'gate live probe: active operator overrides claimed observation idle' $d 'WAIT_FOR_3000MS_IDLE' 0
    Require-Match 'gate CLI defaults to live probe' (Get-Text 'scripts/tbg/Invoke-TbgInteropGate.ps1') 'LiveProbe:\(-not \$UseSuppliedObservation\)'
    Require-Match 'gate CLI keeps synthetic opt-out' (Get-Text 'scripts/tbg/Invoke-TbgInteropGate.ps1') 'UseSuppliedObservation'
    Require-Match 'ForgeReload gate uses live probe' (Get-Text 'scripts/forge-reload.ps1') 'Get-TbgInteropGateDecision \$gateRequest -LiveProbe'
    Require-Match 'ForgeReload close checks the interop gate SAVE_VERIFIED_CLOSE decision' (Get-Text 'scripts/forge-reload.ps1') 'Get-ForgeReloadCloseGateDecision'
    $reloadGateSource = Get-Text 'scripts/forge-reload.ps1'
    Assert-True 'ForgeReload asks the mod for a new automation-authored save and clean close' ($reloadGateSource -match 'PrepareReloadCloseNow' -and $reloadGateSource -match 'TBG_AI_AUTHORED_Reload_') ''
    Require-Match 'ForgeReload gates the automation close through the centralized interop gate' $reloadGateSource "primitive              = 'AUTOMATION_SAVE_CLEAN_CLOSE'"
    Assert-True 'ForgeReload automation close requires a new save and never overwrites' ($reloadGateSource -match 'newSaveOnly\s*=\s*\$true' -and $reloadGateSource -match 'overwriteExistingSave\s*=\s*\$false') ''
    Require-Match 'ForgeReload waits for a battle to complete' $reloadGateSource 'YIELD_BATTLE_MUST_COMPLETE'
    $resumeWriteIndex = $reloadGateSource.IndexOf('Write-ResumeSavePointer -SaveFile', [StringComparison]::Ordinal)
    $continueIndex = $reloadGateSource.IndexOf('ForgeReload: running ForgeContinue.cmd', [StringComparison]::Ordinal)
    Assert-True 'ForgeReload writes the resume pointer before the relaunch' ($resumeWriteIndex -ge 0 -and $continueIndex -gt $resumeWriteIndex) "resume=$resumeWriteIndex continue=$continueIndex"
    Require-Match 'ForgeReload resume pointer file name' $reloadGateSource 'BlacksmithGuild_ResumeSave\.json'
    Require-Match 'display config writes go through the interop gate' (Get-Text 'scripts/tbg/TbgDisplaySettings.ps1') 'SET_GAME_SCREEN'
    Require-Match 'display config removes the separate game-running bypass message path' (Get-Text 'scripts/tbg/TbgDisplaySettings.ps1') 'Get-TbgInteropGateDecision'
    Require-Match 'launcher start checks the interop gate LAUNCH_GAME decision' (Get-Text 'scripts/open-bannerlord-launcher.ps1') "primitive   = 'LAUNCH_GAME'"
    Require-Match 'AGENTS names the single enforcement point' (Get-Text 'AGENTS.md') 'Single enforcement point'
    Require-Match 'doc describes the live idle probe' (Get-Text 'docs/conventions/interoperability-enforcement.md') 'Get-TbgLiveInteropProbe'
    $liveOtherAppProbe = [pscustomobject]@{
        schema = 'tbg.live-interop-probe/v1'; observed = $true; idleObserved = $true; idleMs = 100; idleThresholdMs = 3000
        operatorIdle = $true; rawOperatorInputIdle = $false; gameWindowFocused = $false; operatorInputOnOtherApp = $true; activity = 'CAMPAIGN_MAP'; gameObserved = $true; gameContext = (New-GameContext -Activity 'CAMPAIGN_MAP'); checkedUtc = '2026-12-31T00:00:00Z'
    }
    $loopReq = [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'blacksmithing-stamina'; primitive = 'BLACKSMITHING_LOOP'; entryPoint = 'Smithing.cmd'; goalSet = [pscustomobject]@{ operatorIdle = $false } }
    $d = Get-TbgInteropGateDecision $loopReq -LiveProbe -LiveProbeResult $liveOtherAppProbe
    Assert-True 'gate live probe: input in another app does not hold back background mod work' ($d.liveProbe.operatorInputOnOtherApp -eq $true -and $d.liveProbe.gameWindowFocused -eq $false -and $d.liveProbe.operatorIdle -eq $true -and [string]$d.state -eq 'ALLOW_SMITHING_ENTRYPOINT') ("state=$($d.state)")
    $d = Get-TbgInteropGateDecision $claimedCloseReq -LiveProbe -LiveProbeResult $liveOtherAppProbe
    Assert-True 'gate live probe: input on the other screen never interrupts save-verified close on screen 2' ([string]$d.state -eq 'ALLOW_SAVE_VERIFIED_CLOSE' -and $d.liveProbe.operatorRealIdle -eq $false -and $d.liveProbe.operatorInputOnOtherApp -eq $true) ("state=$($d.state)")
    $focusedActiveProbe = [pscustomobject]@{
        schema = 'tbg.live-interop-probe/v1'; observed = $true; idleObserved = $true; idleMs = 100; idleThresholdMs = 3000
        operatorIdle = $false; rawOperatorInputIdle = $false; gameWindowFocused = $true; operatorInputOnOtherApp = $false; activity = 'CAMPAIGN_MAP'; gameObserved = $true; gameContext = (New-GameContext -Activity 'CAMPAIGN_MAP'); checkedUtc = '2026-12-31T00:00:00Z'
    }
    $d = Get-TbgInteropGateDecision $claimedCloseReq -LiveProbe -LiveProbeResult $focusedActiveProbe
    Assert-True 'gate live probe: operator active in foreground Bannerlord holds save-verified close' ([string]$d.state -eq 'HOLD_OPERATOR_NOT_IDLE' -and $d.liveProbe.gameWindowFocused -eq $true) ("state=$($d.state)")
    $d = Get-TbgInteropGateDecision $loopReq -LiveProbe -LiveProbeResult $focusedActiveProbe
    Assert-True 'gate live probe: operator active in foreground Bannerlord holds blacksmithing loop' ([string]$d.state -eq 'HOLD_OPERATOR_NOT_IDLE') ("state=$($d.state)")
    $autoCloseReq = [pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'AUTOMATION_SAVE_CLEAN_CLOSE'; entryPoint = 'ForgeReload.cmd'; gameRunning = $true; newSaveOnly = $true; overwriteExistingSave = $false; battleOrMissionActive = $false; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $false } }
    $d = Get-TbgInteropGateDecision $autoCloseReq -LiveProbe -LiveProbeResult $liveOtherAppProbe
    Assert-True 'gate live probe: input on the other screen never interrupts automation save, close and relaunch on screen 2' ([string]$d.state -eq 'ALLOW_AUTOMATION_SAVE_CLEAN_CLOSE' -and $d.liveProbe.operatorInputOnOtherApp -eq $true) ("state=$($d.state)")
    $d = Get-TbgInteropGateDecision $autoCloseReq -LiveProbe -LiveProbeResult $liveIdleProbe
    Assert-True 'gate live probe: real 3000 ms idle allows automation save and close' ([string]$d.state -eq 'ALLOW_AUTOMATION_SAVE_CLEAN_CLOSE' -and $d.liveProbe.operatorRealIdle -eq $true) ("state=$($d.state)")
    $d = Get-TbgInteropGateDecision (New-DesktopRequest -Lifecycle 'campaign-map' -Idle 5000) -LiveProbe -LiveProbeResult $liveOtherAppProbe
    Assert-True 'gate live probe: desktop input still needs Bannerlord in the foreground' ($d.allowed -ne $true) ("state=$($d.state)")
    Require-Match 'gate applies unfocused continuity to every game-session primitive including close and reload' (Get-Text 'scripts/tbg/TbgInterop.ps1') 'if \(\$probeInputOnOtherApp\) \{ \$probeOperatorIdle = \$true \}'
    Assert-True 'gate no longer restricts unfocused continuity to background primitives' ((Get-Text 'scripts/tbg/TbgInterop.ps1') -notmatch 'probeRealIdlePrimitives') ''
    Require-Match 'automation save close holds when operator is active in the game' (Get-Text 'scripts/tbg/TbgInterop.ps1') 'AUTOMATION_SAVE_CLEAN_CLOSE'
    Require-Match 'doc states operator input on the other screen never interrupts screen 2' (Get-Text 'docs/conventions/interoperability-enforcement.md') 'operator may click, type, dictate, or play on the other screen without interrupting'
    Require-Match 'doc states focus priority is operator first' (Get-Text 'docs/conventions/interoperability-enforcement.md') 'Focus priority \(operator first\)'
    Require-Match 'contract states operator input on the other screen never interrupts screen 2' (Get-Text '.tbg/workflows/interoperability-enforcement.contract.json') 'operator input on the other screen \(click, type, dictate, play another game\) never interrupts'
    Require-Match 'contract states focus priority is operator first' (Get-Text '.tbg/workflows/interoperability-enforcement.contract.json') '"focusPriority": \{'
    Require-Match 'agents states operator input on the other screen never interrupts screen 2' (Get-Text 'AGENTS.md') 'Operator input on the other screen \(click, type, dictate, play another game\) never interrupts'
    Require-Match 'agents states focus priority is operator first' (Get-Text 'AGENTS.md') 'Focus priority is operator first'
    Require-Match 'live probe detects Bannerlord foreground window' (Get-Text 'scripts/tbg/TbgInterop.ps1') 'Test-TbgBannerlordForegroundWindow'
    Require-Match 'live probe records other-app operator input' (Get-Text 'scripts/tbg/TbgInterop.ps1') 'operatorInputOnOtherApp'
    Require-Match 'doc describes background work without focused control' (Get-Text 'docs/conventions/interoperability-enforcement.md') 'gameWindowFocused=false'
    Require-Match 'contract states background work without focused control' (Get-Text '.tbg/workflows/interoperability-enforcement.contract.json') 'without focused control of the screen'
    Require-Match 'agents contract states background mod work while Bannerlord is unfocused' (Get-Text 'AGENTS.md') 'background mod work \(command inbox, blacksmithing loop, automation save and reload\)'

    # ---------------- Leftmost-display coexistence (all lifecycles, governance 2026-12-31) ----------------
    $leftmostProbe = [pscustomobject]@{
        schema = 'tbg.live-interop-probe/v1'; observed = $true; idleObserved = $true; idleMs = 100; idleThresholdMs = 3000
        operatorIdle = $true; rawOperatorInputIdle = $false; gameWindowFocused = $false; operatorInputOnOtherApp = $true; leftmostDisplayRequired = $true; gameWindowOnLeftmostDisplay = $true; activity = 'CAMPAIGN_MAP'; gameObserved = $true; gameContext = (New-GameContext -Activity 'CAMPAIGN_MAP'); checkedUtc = '2026-12-31T00:00:00Z'
    }
    $d = Get-TbgInteropGateDecision $loopReq -LiveProbe -LiveProbeResult $leftmostProbe
    Assert-True 'gate live probe: records leftmost-display coexistence evidence' ($d.liveProbe.leftmostDisplayRequired -eq $true -and $d.liveProbe.gameWindowOnLeftmostDisplay -eq $true -and [string]$d.state -eq 'ALLOW_SMITHING_ENTRYPOINT') ("state=$($d.state)")
    Require-Match 'leftmost-display helper defines the placement function' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') 'function Set-TbgBannerlordWindowOnLeftmostScreen'
    Require-Match 'leftmost-display helper never activates the game' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') 'SWP_NOZORDER=0x4, SWP_NOACTIVATE=0x10'
    Require-Match 'leftmost-display placement entry exists' (Get-Text 'scripts/tbg/Ensure-TbgBannerlordLeftmostScreen.ps1') 'Set-TbgBannerlordWindowOnLeftmostScreen'
    Require-Match 'launcher lifecycle places Bannerlord on the leftmost display' (Get-Text 'scripts/launcher-frozen-context-nav.ps1') 'Set-TbgBannerlordWindowOnLeftmostScreen -RestoreOperatorFocus'
    Require-Match 'ForgeReload lifecycle places Bannerlord on the leftmost display' $reloadGateSource 'Ensure-TbgBannerlordLeftmostScreen'
    Require-Match 'ForgeReload records the leftmost-display step' $reloadGateSource "Name 'leftmost-display'"
    Require-Match 'RunCharacterBuildAttach lifecycle places Bannerlord on the leftmost display' (Get-Text 'scripts/run-character-build-attach.ps1') 'Set-TbgBannerlordWindowOnLeftmostScreen'
    Require-Match 'mod service enforces leftmost display on lifecycle hooks' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'public static void OnLifecycle'
    Require-Match 'mod moves window without activating when unfocused' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'SwpNoZOrder \| SwpNoActivate \| SwpShowWindow'
    Require-Match 'mod loads display coexistence service' (Get-Text 'src/BlacksmithGuild/SubModule.cs') 'DisplayCoexistenceService\.OnModuleLoad\(\)'
    Require-Match 'mod polls display coexistence service' (Get-Text 'src/BlacksmithGuild/SubModule.cs') 'DisplayCoexistenceService\.Poll\(\)'
    Require-Match 'focus continuity runs display coexistence on every lifecycle hook' (Get-Text 'src/BlacksmithGuild/DevTools/FocusContinuityService.cs') 'DisplayCoexistenceService\.OnLifecycle\(phase\)'
    Require-Match 'status exposes displayCoexistence block' (Get-Text 'src/BlacksmithGuild/ForgeStatus.cs') 'DisplayCoexistenceService\.BuildStatusJsonBlock\(\)'
    Require-Match 'live probe reports leftmost-display state' (Get-Text 'scripts/tbg/TbgInterop.ps1') 'Test-TbgBannerlordOnLeftmostDisplay'
    Require-Match 'gate live probe carries leftmost-display fields' (Get-Text 'scripts/tbg/TbgInterop.ps1') 'gameWindowOnLeftmostDisplay = if \(\$null -ne \$probe\)'
    Require-Match 'AGENTS records leftmost-display governance across all lifecycles' (Get-Text 'AGENTS.md') 'Leftmost-display coexistence \(all lifecycles\)'
    Require-Match 'doc records leftmost-display governance' (Get-Text 'docs/conventions/interoperability-enforcement.md') 'Leftmost-display coexistence \(all lifecycles, governance\)'
    Require-Match 'contract records leftmost-display governance' (Get-Text '.tbg/workflows/interoperability-enforcement.contract.json') '"leftmostDisplayCoexistence": \{'
    Require-Match 'entry-point doc records leftmost placement on launch and reload' (Get-Text 'docs/conventions/execution-entry-points.md') 'placed on the leftmost display'
    if (-not (Get-Command Set-TbgBannerlordWindowOnLeftmostScreen -ErrorAction SilentlyContinue)) { . (Join-Path $RepoRoot 'scripts/tbg/TbgBannerlordDisplay.ps1') }
    $topology = Get-TbgDisplayTopology
    Assert-True 'leftmost helper: leftmost display is the minimum-left monitor' ($topology.monitorCount -ge 1 -and $null -ne $topology.leftmost -and (@($topology.monitors | Where-Object { $_.left -lt $topology.leftmost.left }).Count -eq 0)) ("count=$($topology.monitorCount)")
    Assert-True 'leftmost helper: rect on the leftmost display is accepted' (Test-TbgRectCenterInMonitor -Rect ([pscustomobject]@{ left = -1920; top = 0; right = 0; bottom = 1080 }) -Monitor ([pscustomobject]@{ left = -1920; top = 0; right = 0; bottom = 1080 })) ''
    Assert-True 'leftmost helper: rect on the right display is rejected' (-not (Test-TbgRectCenterInMonitor -Rect ([pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1080 }) -Monitor ([pscustomobject]@{ left = -1920; top = 0; right = 0; bottom = 1080 }))) ''

    # Synthetic proof: the target screen depends on another fullscreen app being present
    # (fake topology only; no real window, display change, or game state is touched)
    $synthTopology = [pscustomobject]@{
        monitorCount = 2
        hasMultipleDisplays = $true
        leftmost = [pscustomobject]@{ left = -1920; top = 0; right = 0; bottom = 1080; primary = $false }
        primary = [pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1080; primary = $true }
    }
    $synthFree = Resolve-TbgBannerlordTargetDisplay -Topology $synthTopology -OtherApp $null
    Assert-True 'synthetic: with no other fullscreen app the target is the main display' ($synthFree.required -eq $false -and $synthFree.target.left -eq 0) ("required=$($synthFree.required) left=$($synthFree.target.left)")
    $synthBusy = Resolve-TbgBannerlordTargetDisplay -Topology $synthTopology -OtherApp ([pscustomobject]@{ processName = 'ts4'; title = 'The Sims 4' })
    Assert-True 'synthetic: with another fullscreen app the target is the leftmost display' ($synthBusy.required -eq $true -and $synthBusy.target.left -eq -1920) ("required=$($synthBusy.required) left=$($synthBusy.target.left)")
    $synthMainRect = [pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1080 }
    $synthLeftRect = [pscustomobject]@{ left = -1920; top = 0; right = 0; bottom = 1080 }
    $synthMainState = Get-TbgBannerlordDisplayState -Rect $synthMainRect -Topology $synthTopology -Target $synthFree.target
    Assert-True 'synthetic: game on the main screen is not reported as onLeftmostDisplay' ($synthMainState.onLeftmostDisplay -eq $false -and $synthMainState.onTargetDisplay -eq $true) ("onLeftmost=$($synthMainState.onLeftmostDisplay) onTarget=$($synthMainState.onTargetDisplay)")
    $synthLeftState = Get-TbgBannerlordDisplayState -Rect $synthLeftRect -Topology $synthTopology -Target $synthBusy.target
    Assert-True 'synthetic: game on the leftmost screen is reported as onLeftmostDisplay' ($synthLeftState.onLeftmostDisplay -eq $true -and $synthLeftState.onTargetDisplay -eq $true) ("onLeftmost=$($synthLeftState.onLeftmostDisplay) onTarget=$($synthLeftState.onTargetDisplay)")
    $synthWrongState = Get-TbgBannerlordDisplayState -Rect $synthLeftRect -Topology $synthTopology -Target $synthFree.target
    Assert-True 'synthetic: game on the leftmost screen is not on the main target' ($synthWrongState.onLeftmostDisplay -eq $true -and $synthWrongState.onTargetDisplay -eq $false) ("onLeftmost=$($synthWrongState.onLeftmostDisplay) onTarget=$($synthWrongState.onTargetDisplay)")
    Require-Match 'helper reports onLeftmost from the leftmost display, not the target' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') 'onLeftmost = \[bool\]\$state\.onLeftmostDisplay'
    Require-Match 'mod reports onLeftmost from the leftmost display, not the target' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') '_onLeftmost = CenterInMonitor\(before, leftmost\)'
    Require-Match 'mod ignores the automation cursor overlay as another game' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'IsAutomationOverlayWindow'
    Require-Match 'mod ignores click-through overlays as another game' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'WsExTransparent = 0x00000020'
    Require-Match 'mod ignores never-activated overlays as another game' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'WsExNoActivate = 0x08000000'
    Require-Match 'leftmost helper ignores never-activated overlays as another game' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') '\$exStyle -band 0x08000000'
    Require-Match 'mod requires true fullscreen coverage of the other display' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'FullscreenCoveragePercent = 98'
    Require-Match 'leftmost helper requires true fullscreen coverage of the other display' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') 'MinCoveragePercent = 98'
    # Synthetic proof of the fullscreen coverage rule: a normal maximized window leaves the
    # taskbar exposed and must not count; a true fullscreen window must count.
    $primaryMonitor = [pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1080 }
    $synthFullscreen = [pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1080 }
    $synthMaximizedChat = [pscustomobject]@{ left = -8; top = -8; right = 1928; bottom = 1040 }
    $synthMaximizedTaskbar = [pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1032 }
    Assert-True 'synthetic: true fullscreen window fills the monitor' (Test-TbgWindowFillsMonitor -Rect $synthFullscreen -Monitor $primaryMonitor) ''
    Assert-True 'synthetic: maximized chat window is not a fullscreen game or meeting' (-not (Test-TbgWindowFillsMonitor -Rect $synthMaximizedChat -Monitor $primaryMonitor)) ''
    Assert-True 'synthetic: maximized window with taskbar is not a fullscreen game or meeting' (-not (Test-TbgWindowFillsMonitor -Rect $synthMaximizedTaskbar -Monitor $primaryMonitor)) ''
    Assert-True 'synthetic: fullscreen on the leftmost monitor fills that monitor' (Test-TbgWindowFillsMonitor -Rect $synthLeftRect -Monitor $synthTopology.leftmost) ''
    # The busy display is the Windows primary display only. With three displays (left,
    # middle, right) the middle display is primary; a fullscreen app on the far right
    # must not push Bannerlord to the least desirable leftmost display.
    $busyTwo = @(Get-TbgCoexistenceBusyMonitors -Topology $synthTopology)
    Assert-True 'synthetic: two displays: busy display is the primary (right/main) monitor' ($busyTwo.Count -eq 1 -and $busyTwo[0].left -eq 0) ("count=$($busyTwo.Count)")
    $synthThreeTopology = [pscustomobject]@{
        monitorCount = 3
        hasMultipleDisplays = $true
        leftmost = [pscustomobject]@{ left = -1920; top = 0; right = 0; bottom = 1080; primary = $false }
        primary = [pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1080; primary = $true }
        monitors = @(
            [pscustomobject]@{ left = -1920; top = 0; right = 0; bottom = 1080; primary = $false },
            [pscustomobject]@{ left = 0; top = 0; right = 1920; bottom = 1080; primary = $true },
            [pscustomobject]@{ left = 1920; top = 0; right = 3840; bottom = 1080; primary = $false }
        )
    }
    $busyThree = @(Get-TbgCoexistenceBusyMonitors -Topology $synthThreeTopology)
    Assert-True 'synthetic: three displays: busy display is the primary middle monitor only' ($busyThree.Count -eq 1 -and $busyThree[0].left -eq 0) ("count=$($busyThree.Count)")
    Assert-True 'synthetic: three displays: far-right monitor is not a busy display' (@($busyThree | Where-Object { $_.left -eq 1920 }).Count -eq 0) ''
    Assert-True 'synthetic: three displays: leftmost monitor is never a busy display' (@($busyThree | Where-Object { $_.left -eq -1920 }).Count -eq 0) ''
    $synthThreeFree = Resolve-TbgBannerlordTargetDisplay -Topology $synthThreeTopology -OtherApp $null
    Assert-True 'synthetic: three displays: with the primary free the target is the primary middle display' ($synthThreeFree.required -eq $false -and $synthThreeFree.target.left -eq 0) ''
    $synthThreeBusy = Resolve-TbgBannerlordTargetDisplay -Topology $synthThreeTopology -OtherApp ([pscustomobject]@{ processName = 'ts4'; title = 'The Sims 4' })
    Assert-True 'synthetic: three displays: with the primary filled the target is the least desirable leftmost display' ($synthThreeBusy.required -eq $true -and $synthThreeBusy.target.left -eq -1920) ''
    Require-Match 'leftmost helper selects the primary display as the busy display' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') 'function Get-TbgCoexistenceBusyMonitors'
    Require-Match 'mod selects the primary display as the busy display' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'if \(hasPrimary && primaryDiffersFromLeftmost\)'
    Require-Match 'leftmost helper ignores the automation cursor overlay as another game' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') 'Cua\.AgentCursorOverlay'
    Require-Match 'leftmost helper ignores click-through overlays as another game' (Get-Text 'scripts/tbg/TbgBannerlordDisplay.ps1') '\$exStyle -band 0x20'
    Require-Match 'doc states the automation cursor overlay is not another game' (Get-Text 'docs/conventions/interoperability-enforcement.md') 'automation cursor overlay is \*\*not\*\* another game or app'
    Require-Match 'mod tracks the target display separately' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') '_onTarget = CenterInMonitor\(after, target\)'
    Require-Match 'mod status exposes onTargetDisplay' (Get-Text 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs') 'onTargetDisplay'

    # ---------------- Regression guards: no human authorization file, save-verified close only ----------------
    $reloadSource = Get-Text 'scripts/forge-reload.ps1'
    Require-Match 'ForgeReload uses the centralized automation save close gate' $reloadSource "primitive              = 'AUTOMATION_SAVE_CLEAN_CLOSE'"
    Require-Match 'ForgeReload holds when no verified save exists' $reloadSource 'HOLD_RELOAD_SAVE_REQUIRED'
    Require-Match 'ForgeReload uses the mod auto-save command' $reloadSource 'PrepareReloadCloseNow'
    Require-Match 'ForgeReload closes only on a new automation-authored save' $reloadSource 'TBG_AI_AUTHORED_Reload_'
    Assert-True 'ForgeReload never overwrites an existing save' ($reloadSource -match 'overwriteExistingSave\s*=\s*\$false' -and $reloadSource -match 'newSaveOnly\s*=\s*\$true') ''
    Assert-True 'ForgeReload has no human authorization file' ($reloadSource -notmatch 'Test-TbgOperatorRestartAuthorization|Authorize-TbgRestart|operator-restart-authorization')
    Assert-True 'human restart authorization files are retired' (-not (Test-Path -LiteralPath (Join-Path $RepoRoot 'Authorize-TbgRestart.cmd')) -and -not (Test-Path -LiteralPath (Join-Path $RepoRoot 'scripts/tbg/TbgRestartAuthorization.ps1')) -and -not (Test-Path -LiteralPath (Join-Path $RepoRoot 'scripts/tbg/Authorize-TbgRestart.ps1')))
    $gateSource = Get-Text 'scripts/tbg/TbgInterop.ps1'
    Assert-True 'gate has no human restart authorization file' ($gateSource -notmatch 'Test-TbgOperatorRestartAuthorization|TbgRestartAuthorization')
    Assert-True 'gate no longer gates restart on GoalIncludesRestart' ($gateSource -notmatch 'if \(-not \(\$GoalIncludesRestart')

    # ---------------- Regression guards: fresh-save close coalescence (2026-12-29 incident) ----------------
    $reloadFreshSource = Get-Text 'scripts/forge-reload.ps1'
    $evidenceLibSource = Get-Text 'scripts/tbg/TbgReloadSaveEvidence.ps1'
    Require-Match 'ForgeReload loads the shared reload-save evidence library' $reloadFreshSource 'TbgReloadSaveEvidence\.ps1'
    Require-Match 'ForgeReload uses the fresh-only operator save lookup' $reloadFreshSource 'Get-TbgFreshSaveFile'
    Require-Match 'ForgeReload waits for the operator save with a deadline' $reloadFreshSource 'OperatorSaveWaitSec'
    Assert-True 'ForgeReload no longer requests a mod auto-save artifact' ($reloadFreshSource -notmatch 'Send-PrepareReloadCloseNow') ''
    Require-Match 'ForgeReload verifies the automation save with the shared evidence check' $reloadFreshSource 'Test-TbgReloadSaveEvidence'
    Require-Match 'ForgeReload requires an automation-authored reload save name' $reloadFreshSource 'TBG_AI_AUTHORED_Reload_'
    Assert-True 'ForgeReload never returns a non-fresh save candidate' ($reloadFreshSource -notmatch '-Fresh \$false' -and $reloadFreshSource -notmatch '\$all\[0\]') ''
    Assert-True 'ForgeReload never falls back to the newest save on disk' ($reloadFreshSource -notmatch 'return \(Get-SaveFileInfo -File \$all') ''
    Assert-True 'ForgeReload close policy requires a fresh save and forbids stale fallback' ($reloadFreshSource -match 'freshSaveRequired = \$true' -and $reloadFreshSource -match 'staleSaveFallbackAllowed = \$false') ''
    $masterFresh = Get-JsonFile '.tbg/workflows/interoperability-enforcement.contract.json'
    Assert-True 'contract defines fresh-save close coalescence' ($null -ne $masterFresh -and $null -ne $masterFresh.PSObject.Properties['freshSaveCloseCoalescence'] -and $masterFresh.freshSaveCloseCoalescence.freshSaveRequired -eq $true -and $masterFresh.freshSaveCloseCoalescence.staleSaveFallbackAllowed -eq $false -and $masterFresh.freshSaveCloseCoalescence.staleArtifactReuseAllowed -eq $false -and $masterFresh.freshSaveCloseCoalescence.artifactMustMatchRequest -eq $true -and $masterFresh.freshSaveCloseCoalescence.saveSha256MustMatch -eq $true -and $masterFresh.freshSaveCloseCoalescence.conditionRecheckAtClose -eq $true) ''
    Require-Match 'doc states fresh-save close coalescence' (Get-Text 'docs/conventions/interoperability-enforcement.md') 'Fresh-save close coalescence'
    Assert-True 'reload evidence library carries every rejection reason' ($evidenceLibSource -match 'save_predates_close_request' -and $evidenceLibSource -match 'artifact_stale_from_earlier_request' -and $evidenceLibSource -match 'artifact_requested_utc_missing' -and $evidenceLibSource -match 'save_sha_mismatch' -and $evidenceLibSource -match 'save_bytes_mismatch' -and $evidenceLibSource -match 'save_timestamp_mismatch') ''

    # Synthetic proof of the shared evidence decision (temp files only; no game, save, or PID touched)
    $evidenceDir = Join-Path ([IO.Path]::GetTempPath()) ('tbg-reload-evidence-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Force -Path $evidenceDir | Out-Null
        $save1 = Join-Path $evidenceDir 'TBG_AI_AUTHORED_Reload_synth.sav'
        [IO.File]::WriteAllText($save1, 'synthetic-save-payload')
        $hash1 = (Get-FileHash -LiteralPath $save1 -Algorithm SHA256).Hash.ToLowerInvariant()
        $saveItem = Get-Item -LiteralPath $save1
        $written1 = $saveItem.LastWriteTimeUtc
        $requestStart = [datetime]::UtcNow.AddSeconds(-5)
        $freshNowIso = [datetime]::UtcNow.ToString('o')
        $fresh1 = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $true -ArtifactRequestedUtc $freshNowIso -ArtifactSaveLastWriteUtc ($written1.ToString('o')) -ArtifactSaveBytes ([long]$saveItem.Length) -ArtifactSaveSha256 $hash1 -RequestStartUtc $requestStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: fresh save for this request is accepted' ($fresh1.ok -eq $true) $fresh1.reason
        $futureStart = [datetime]::UtcNow.AddSeconds(10)
        $staleSave = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $true -ArtifactRequestedUtc ($futureStart.ToString('o')) -ArtifactSaveLastWriteUtc ($written1.ToString('o')) -ArtifactSaveBytes ([long]$saveItem.Length) -ArtifactSaveSha256 $hash1 -RequestStartUtc $futureStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: save older than the close request is rejected' ($staleSave.ok -eq $false -and $staleSave.reason -eq 'save_predates_close_request') $staleSave.reason
        $staleArtifact = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $true -ArtifactRequestedUtc ([datetime]::UtcNow.AddMinutes(-10).ToString('o')) -ArtifactSaveLastWriteUtc ($written1.ToString('o')) -ArtifactSaveBytes ([long]$saveItem.Length) -ArtifactSaveSha256 $hash1 -RequestStartUtc $requestStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: reload artifact requested by an earlier request is rejected' ($staleArtifact.ok -eq $false -and $staleArtifact.reason -eq 'artifact_stale_from_earlier_request') $staleArtifact.reason
        $noRequest = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $true -ArtifactRequestedUtc $null -ArtifactSaveLastWriteUtc ($written1.ToString('o')) -ArtifactSaveBytes ([long]$saveItem.Length) -ArtifactSaveSha256 $hash1 -RequestStartUtc $requestStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: artifact without requestedUtc is rejected' ($noRequest.ok -eq $false -and $noRequest.reason -eq 'artifact_requested_utc_missing') $noRequest.reason
        $badSha = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $true -ArtifactRequestedUtc $freshNowIso -ArtifactSaveLastWriteUtc ($written1.ToString('o')) -ArtifactSaveBytes ([long]$saveItem.Length) -ArtifactSaveSha256 ('0' * 64) -RequestStartUtc $requestStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: save sha256 mismatch is rejected' ($badSha.ok -eq $false -and $badSha.reason -eq 'save_sha_mismatch') $badSha.reason
        $badBytes = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $true -ArtifactRequestedUtc $freshNowIso -ArtifactSaveLastWriteUtc ($written1.ToString('o')) -ArtifactSaveBytes 12345 -ArtifactSaveSha256 $hash1 -RequestStartUtc $requestStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: save byte count mismatch is rejected' ($badBytes.ok -eq $false -and $badBytes.reason -eq 'save_bytes_mismatch') $badBytes.reason
        $badTime = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $true -ArtifactRequestedUtc $freshNowIso -ArtifactSaveLastWriteUtc ([datetime]::UtcNow.AddMinutes(-30).ToString('o')) -ArtifactSaveBytes ([long]$saveItem.Length) -ArtifactSaveSha256 $hash1 -RequestStartUtc $requestStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: artifact timestamp mismatch is rejected' ($badTime.ok -eq $false -and $badTime.reason -eq 'save_timestamp_mismatch') $badTime.reason
        $notVerified = Test-TbgReloadSaveEvidence -SaveFilePath $save1 -ArtifactVerified $false -ArtifactRequestedUtc $freshNowIso -ArtifactSaveLastWriteUtc ($written1.ToString('o')) -ArtifactSaveBytes ([long]$saveItem.Length) -ArtifactSaveSha256 $hash1 -RequestStartUtc $requestStart -NowUtc ([datetime]::UtcNow)
        Assert-True 'evidence: unverified artifact is rejected' ($notVerified.ok -eq $false -and $notVerified.reason -eq 'artifact_not_verified') $notVerified.reason
        $freshLookup = Get-TbgFreshSaveFile -SavesRoot $evidenceDir -ThresholdUtc ([datetime]::UtcNow.AddMinutes(-1)) -NowUtc ([datetime]::UtcNow)
        Assert-True 'fresh lookup returns a save written inside the window' ($null -ne $freshLookup -and $freshLookup.FullName -eq $saveItem.FullName) ''
        $staleLookup = Get-TbgFreshSaveFile -SavesRoot $evidenceDir -ThresholdUtc ([datetime]::UtcNow.AddSeconds(60)) -NowUtc ([datetime]::UtcNow)
        Assert-True 'fresh lookup never returns a stale save' ($null -eq $staleLookup) ''
    }
    finally {
        Remove-Item -LiteralPath $evidenceDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # Repo-wide close/quit boundary: only ForgeReload.cmd -> forge-reload.ps1 (through the gate), its
    # close library, and the human-only forge-stop force path may close Bannerlord. Lifecycle entry
    # scripts must not close, quit or kill a process outside that boundary.
    $closeScanAllowlist = @(
        'scripts/forge-reload.ps1',
        'scripts/tbg/TbgReloadSaveEvidence.ps1',
        'scripts/tbg/TbgOperatorApprovedClose.ps1',
        'scripts/forge-stop.ps1',
        'scripts/tbg/TbgSessionGuard.ps1'
    )
    $lifecycleEntryFiles = @()
    $lifecycleEntryFiles += @(Get-ChildItem -LiteralPath $RepoRoot -Filter '*.cmd' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $lifecycleEntryFiles += @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'scripts/tbg') -Filter 'Invoke-*.ps1' -File -ErrorAction SilentlyContinue | ForEach-Object { 'scripts/tbg/' + $_.Name })
    $closeViolations = @()
    foreach ($rel in ($lifecycleEntryFiles | Sort-Object -Unique)) {
        if ($closeScanAllowlist -contains $rel) { continue }
        $path = Join-Path $RepoRoot $rel
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $text = Get-Content -LiteralPath $path -Raw -Encoding UTF8
        $bad = ($text -match 'Close-TbgOperatorApprovedGameWindow|CloseMainWindow\s*\(') -or
            ($text -match '(?s)(Stop-Process|taskkill|Utilities\.QuitGame).{0,200}(Bannerlord|TaleWorlds\.MountAndBlade)') -or
            ($text -match '(?s)(Bannerlord|TaleWorlds\.MountAndBlade).{0,200}(Stop-Process|taskkill|Utilities\.QuitGame)')
        if ($bad) { $closeViolations += $rel }
    }
    Assert-True 'no lifecycle entry point closes or kills Bannerlord outside the save-verified close boundary' ($closeViolations.Count -eq 0) ("violations: " + ($closeViolations -join ', '))
    $workflowContracts = @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot '.tbg/workflows') -Filter '*.contract.json' -File -ErrorAction SilentlyContinue)
    $ungatedEntries = @()
    foreach ($wf in $workflowContracts) {
        $wtxt = Get-Content -LiteralPath $wf.FullName -Raw -Encoding UTF8
        if ($wtxt -match 'Utilities\.QuitGame|CloseMainWindow') {
            if ($wtxt -notmatch 'SAVE_VERIFIED_CLOSE' -or $wtxt -notmatch 'ForgeReload\.cmd') { $ungatedEntries += $wf.Name }
        }
    }
    Assert-True 'no workflow contract grants its own close/quit effect outside SAVE_VERIFIED_CLOSE' ($ungatedEntries.Count -eq 0) ("review: " + ($ungatedEntries -join ', '))

$result = [ordered]@{
    schema     = 'tbg.interoperability-enforcement.result.v1'
    verdict    = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
    pass       = $passes
    failures   = @($failures)
    lifecycles = @($registryIds)
    policy     = 'scripts/tbg/TbgInterop.ps1'
    gate       = 'scripts/tbg/Invoke-TbgInteropGate.ps1'
    proofCeiling = 'SOURCE_LEVEL_POLICY_AND_SYNTHETIC_HOST_CALLBACK_NOT_NATIVE_WINDOWS_HUMAN_INPUT'
    checkedUtc = (Get-Date).ToUniversalTime().ToString('o')
}
$dir = Split-Path -Parent $OutputPath
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[IO.File]::WriteAllText($OutputPath, (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("{0} ({1} passed, {2} failed)" -f $result.verdict, $passes, $failures.Count)
if ($failures.Count -gt 0) { exit 1 }
exit 0
