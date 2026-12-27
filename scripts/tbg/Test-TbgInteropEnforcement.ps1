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

foreach ($f in @('docs/conventions/interoperability-enforcement.md', '.tbg/workflows/interoperability-enforcement.contract.json', '.tbg/workflows/operator-idle-interop.contract.json', '.tbg/workflows/host-effect-boundary.contract.json', '.tbg/workflows/desktop-window-admission.contract.json', '.tbg/workflows/parent-objective-continuity.contract.json', 'scripts/tbg/TbgInterop.ps1', 'scripts/tbg/Invoke-TbgInteropGate.ps1', 'Invoke-InteropGate.cmd', 'scripts/tbg/Test-TbgInteropEnforcement.ps1', '.tbg/skills/interoperability-enforcement/SKILL.md', '.github/workflows/interoperability-enforcement.yml')) {
    Assert-True "file present $f" (Test-Path -LiteralPath (Join-Path $RepoRoot $f) -PathType Leaf)
}
Require-Match 'doc covers all lifecycles' $doc 'all lifecycles'
Require-Match 'doc names the 3000 ms idle threshold' $doc '3000 ms'
Require-Match 'doc names 500 ms probe freshness' $doc '500 ms'
Require-Match 'doc names 200 ms double check' $doc '200 ms'
Require-Match 'doc names hard-deny disposition' $doc 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED'
Require-Match 'doc names restart hold state' $doc 'HOLD_RESTART_NOT_AUTHORIZED'
Require-Match 'doc names restart gate saved clause' $doc 'operator has saved'
Require-Match 'doc names premature termination refusal' $doc 'REJECTED_PREMATURE_TERMINATION'
Require-Match 'doc names unknown-effect no-retry' $doc 'UNKNOWN_EFFECT_NO_RETRY'
Require-Match 'doc names RESUME_CANDIDATE' $doc 'RESUME_CANDIDATE'
Require-Match 'doc names the gate command' $doc 'Invoke-InteropGate\.cmd'
Require-Match 'doc names ForgeStop stop path' $doc 'ForgeStop\.cmd'
Require-Match 'doc states close primitives are hard-denied' $doc 'hard-denied'
Require-Match 'doc bans RGL overlay as user-facing surface' $doc 'RGL console is an internal transport only'
Require-Match 'doc requires RGL close after every command' $doc 'closes it completely'
Require-Match 'doc routes receipts to TBG console or in-game feed' $doc 'TBG console.*in-game feed'
Require-Match 'doc names RGL transport primitive' $doc 'RGL_CONSOLE_TRANSPORT'
Require-Match 'doc names RGL holds' $doc 'HOLD_RGL_OVERLAY_LEFT_OPEN'
if ($null -ne $skillText) {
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
    Assert-True 'master contract session guard' ([string]$master.sessionGuard.path -eq 'scripts/tbg/TbgSessionGuard.ps1')
    Assert-True 'master contract forbids automated game termination' ($master.sessionGuard.automatedGameTerminationAllowed -eq $false -and $master.globalInvariants.automationNeverClosesRunningGame -eq $true)
    Assert-True 'master contract AI save prefix' ([string]$master.sessionGuard.aiAuthoredSavePrefix -eq 'TBG_AI_AUTHORED_' -and [string]$master.globalInvariants.aiAuthoredSavePrefix -eq 'TBG_AI_AUTHORED_')
    Assert-True 'master contract save-before-close invariant' ($master.globalInvariants.saveBeforeClose -eq $true)
    Assert-True 'master contract operator idle threshold' ([int]$master.sessionGuard.operatorIdleThresholdMs -eq 3000)
    Assert-True 'master contract declares read-only MoonWake upstream' ([string]$master.upstreamStandard.repository -eq 'EndeavorEverlasting/Moonwake' -and $master.upstreamStandard.readOnly -eq $true)
    Assert-True 'master contract binds at least six upstream interop contracts' (@($master.upstreamStandard.contracts).Count -ge 6)
    Assert-True 'master contract binds four local interop contracts' (@($master.interopContracts).Count -eq 4)
    Assert-True 'master contract ontology reuses idle signal term' (@($master.upstreamStandard.ontology.terms | ForEach-Object { $_.id }) -contains 'desktop-idle-signal')
    Assert-True 'master contract binding does not fuse authority' ([string]$master.upstreamStandard.rule -match 'never fuses')
    $lifecycleIds = @($master.lifecycleEnforcement | ForEach-Object { [string]$_.id })
    $expectedLifecycles = @('launcher-start', 'launcher-dialogs', 'main-menu-new-campaign', 'character-creation', 'campaign-map', 'menus-dialogs', 'session-stop', 'restart-reload', 'upstream-contract-walk', 'git-evidence-commit-push', 'closeout-report')
    $missing = @($expectedLifecycles | Where-Object { $lifecycleIds -notcontains $_ })
    Assert-True 'master contract lists all lifecycles' ($missing.Count -eq 0) ($missing -join ',')
    $allHaveInterop = @($master.lifecycleEnforcement | Where-Object { @($_.requiredInterop).Count -eq 0 }).Count -eq 0
    Assert-True 'every lifecycle requires interop' $allHaveInterop
    $registryIds = @($script:TbgInteropLifecycleTable.Keys)
    $registryMissing = @($expectedLifecycles | Where-Object { $registryIds -notcontains $_ })
    Assert-True 'policy lifecycle table matches master contract' ($registryMissing.Count -eq 0 -and $registryIds.Count -eq $expectedLifecycles.Count)
    foreach ($inv in @('idlePresenceNeverGrantsAuthority', 'closeDestructiveHardDeniedEveryLifecycle', 'gateNeverExecutesEffect', 'unknownEffectNoBlindRetry', 'closeGameIsNeverCompletion', 'yieldIsCheckpointNotFailure', 'holdNeverSidestepped', 'bindingDoesNotFuseAuthority', 'automationNeverClosesRunningGame', 'saveBeforeClose', 'rglConsoleInternalTransportOnly', 'rglOverlayNeverUserFacing', 'rglConsoleClosedAfterEveryCommand')) {
        Assert-True "master invariant $inv" ($master.globalInvariants.$inv -eq $true)
    }
    Assert-True 'master contract yields declared' (@($master.yieldDispositions) -contains 'WAIT_FOR_3000MS_IDLE')
    Assert-True 'master contract holds declared' (@($master.holdDispositions) -contains 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED')
    Assert-True 'master contract holds RGL overlay violations' (@($master.holdDispositions) -contains 'HOLD_RGL_CONSOLE_NOT_TBG_ROUTED' -and @($master.holdDispositions) -contains 'HOLD_RGL_OVERLAY_LEFT_OPEN' -and @($master.holdDispositions) -contains 'HOLD_RGL_OVERLAY_NOT_USER_FACING')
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
}
if ($null -ne $hostContract) {
    Assert-True 'host effect contract schema' ([string]$hostContract.schema -eq 'tbg.host-effect-boundary/v1')
    $hard = @($hostContract.hardDeniedPrimitives)
    $requiredHard = @('CLOSE_WINDOW', 'CLOSE_GAME', 'QUIT_GAME', 'KILL_PROCESS', 'ALT_F4', 'CLICK_EXIT', 'DELETE_SAVE')
    Assert-True 'host effect contract hard-denies close and destructive primitives' (@($requiredHard | Where-Object { $hard -notcontains $_ }).Count -eq 0)
    Assert-True 'host effect contract close semantics' ([string]$hostContract.closingSemantics -match 'never means closing')
    Assert-True 'host effect contract restart rule' ([string]$hostContract.restartRule -match 'HOLD_RESTART_NOT_AUTHORIZED')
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
Require-Match 'AGENTS names no-automation-kill rule' $agents 'Automation never closes or kills a running Bannerlord/launcher'
Require-Match 'AGENTS names AI-authored save prefix' $agents 'TBG_AI_AUTHORED_'
Require-Match 'live-game doc names no-automation-kill rule' $liveDoc 'BLOCKED_GAME_RUNNING'
Require-Match 'live-game doc names AI-authored save prefix' $liveDoc 'TBG_AI_AUTHORED_'
Require-Match 'execution entry doc names no-automation-kill rule' $entryDoc 'BLOCKED_GAME_RUNNING'
Require-Match 'execution entry doc names AI-authored save prefix' $entryDoc 'TBG_AI_AUTHORED_'
Require-Match 'interop doc names AI-authored save prefix' $doc 'TBG_AI_AUTHORED_'
Require-Match 'skill names AI-authored save prefix' $skillText 'TBG_AI_AUTHORED_'
Require-Match 'pre-push hook runs interop validator' $prePush 'Test-TbgInteropEnforcement\.ps1'
Require-Match 'interop workflow runs interop validator' (Get-Text '.github/workflows/interoperability-enforcement.yml') 'Test-TbgInteropEnforcement\.ps1'

$expectedFunctions = @('Get-TbgInteropIdleDecision', 'Invoke-TbgInteropEffectBoundary', 'Invoke-TbgInteropCooperativeSteps', 'Get-TbgRglConsoleTransportDecision', 'Get-TbgHostEffectDecision', 'Get-TbgWindowAdmissionDecision', 'Get-TbgParentObjectiveCloseout', 'Get-TbgInteropGateDecision')
foreach ($fn in $expectedFunctions) { Assert-True "policy function $fn" ($null -ne (Get-Command $fn -ErrorAction SilentlyContinue)) }
foreach ($fn in @('Get-TbgOperatorIdleMs', 'Get-TbgOperatorIdleReadiness', 'Assert-TbgOperatorIdleForGameEffect', 'Get-TbgGameSessionProcesses', 'Assert-TbgNoRunningGameForAutomation', 'Test-TbgAiAuthoredSaveName', 'New-TbgAiAuthoredSaveName', 'Assert-TbgAiAuthoredSaveName')) {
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
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $true -GoalIncludesRestart $false -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: restart denied when goal set lacks restart' $d 'HOLD_RESTART_NOT_AUTHORIZED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $false -OperatorIdle $true -GoalIncludesRestart $true -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: restart denied when operator has not saved' $d 'HOLD_RESTART_NOT_AUTHORIZED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $false -GoalIncludesRestart $true -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: restart denied when operator is not idle' $d 'HOLD_RESTART_NOT_AUTHORIZED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $true -GoalIncludesRestart $true -EntryPoint 'ForgeStop.cmd'
Assert-State 'host effect: restart allowed when saved idle goal and ForgeStop entry' $d 'ALLOW_RESTART_LOAD_LATEST_MODS' 0
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RESTART_GAME' -OperatorSaved $true -OperatorIdle $true -GoalIncludesRestart $true -EntryPoint 'computer-use-click'
Assert-State 'host effect: restart outside registered restart entries denied' $d 'HOLD_RESTART_ENTRYPOINT_REQUIRED' 2
$d = Get-TbgHostEffectDecision -Lifecycle 'restart-reload' -Primitive 'RELOAD_MODS' -OperatorSaved $false -OperatorIdle $true -GoalIncludesRestart $true
Assert-State 'host effect: reload mods obeys the same gate' $d 'HOLD_RESTART_NOT_AUTHORIZED' 2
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
function New-DesktopRequest {
    param([string]$Lifecycle = 'character-creation', [string]$Primitive = 'CLICK', [bool]$Authorizes = $true, [int]$Idle = 3200, [int]$Epoch = 7, [int]$Prior = 7, [int]$Now = 1000, [int]$Sampled = 900)
    return [pscustomobject]@{
        schema    = 'tbg.interop-gate.request/v1'
        lifecycle = $Lifecycle
        primitive = $Primitive
        goalSet   = [pscustomobject]@{ authorizesComputerUse = $Authorizes; operatorSaved = $false; operatorIdle = $false; restartWithLatestMods = $false }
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
$req = New-DesktopRequest
$req.target = $null
$d = Get-TbgInteropGateDecision $req
Assert-State 'gate: desktop effect without target identity holds' $d 'HOLD_TARGET_UNOBSERVED' 2
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'RESTART_GAME'; entryPoint = 'ForgeStop.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $false; operatorIdle = $false; restartWithLatestMods = $false } })
Assert-State 'gate: restart lifecycle holds without saved idle goal' $d 'HOLD_RESTART_NOT_AUTHORIZED' 2
$d = Get-TbgInteropGateDecision ([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'restart-reload'; primitive = 'RESTART_GAME'; entryPoint = 'ForgeStop.cmd'; goalSet = [pscustomobject]@{ operatorSaved = $true; operatorIdle = $true; restartWithLatestMods = $true } })
Assert-State 'gate: restart lifecycle allows saved idle goal through ForgeStop' $d 'ALLOW_RESTART_LOAD_LATEST_MODS' 0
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
    param([string]$Json)
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $pwshPath
    foreach ($a in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $gateScript)) { $psi.ArgumentList.Add($a) }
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
$cli = Invoke-GateCli ((New-DesktopRequest) | ConvertTo-Json -Depth 6)
Assert-True 'cli: desktop RESUME_CANDIDATE exits 0 with JSON state' ($cli.ExitCode -eq 0 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'RESUME_CANDIDATE')
$cli = Invoke-GateCli (([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'campaign-map'; primitive = 'CLOSE_WINDOW' }) | ConvertTo-Json -Depth 4)
Assert-True 'cli: hard-denied close exits 2 with HOLD_DESTRUCTIVE_PRIMITIVE_DENIED' ($cli.ExitCode -eq 2 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED')
$cli = Invoke-GateCli (([pscustomobject]@{ schema = 'tbg.interop-gate.request/v1'; lifecycle = 'closeout-report'; primitive = 'CLOSEOUT'; requestedDisposition = 'DONE'; coverageComplete = $false; lanes = @([pscustomobject]@{ id = 'lane-1'; decision = 'AUTHORIZED'; execution = 'NOT_STARTED' }) }) | ConvertTo-Json -Depth 5)
Assert-True 'cli: premature closeout exits 3 with REJECTED_PREMATURE_TERMINATION' ($cli.ExitCode -eq 3 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'REJECTED_PREMATURE_TERMINATION')
$cli = Invoke-GateCli '{not json'
Assert-True 'cli: malformed request exits 1 with HOLD_INVALID_REQUEST' ($cli.ExitCode -eq 1 -and $null -ne $cli.Json -and [string]$cli.Json.state -eq 'HOLD_INVALID_REQUEST')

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
