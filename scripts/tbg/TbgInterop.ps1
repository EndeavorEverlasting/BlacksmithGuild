# TBG interoperability policy library (pure decisions; no host side effects).
# Aligned with MoonWake interoperability contracts (operator-idle-interop, host-effect-boundary,
# desktop-window-admission, parent-objective-continuity, computer-use-affordance ontology).
# Binding a contract never fuses authority; idle presence never grants authority.

$script:TbgInteropSchema = 'tbg.operator-idle-interop/v1'
$script:TbgInteropGateSchema = 'tbg.interop-gate.decision/v1'
$script:TbgInteropIdleMs = 3000
$script:TbgInteropFreshMs = 500
$script:TbgInteropConfirmMs = 200

$script:TbgInteropYieldDispositions = @('WAIT_FOR_3000MS_IDLE', 'YIELD_OPERATOR_INPUT', 'YIELD_OR_RECHECK', 'PAUSED_WAITING_IDLE', 'YIELD_OPERATOR_IN_PROGRESS', 'YIELD_OPERATOR_DIALOGUE_ACTIVE', 'YIELD_BATTLE_MUST_COMPLETE')
$script:TbgInteropHoldDispositions = @(
    'HOLD_OPERATOR_STOP', 'HOLD_SESSION_UNAVAILABLE', 'HOLD_SESSION_CHANGED', 'HOLD_WORK_OR_AUTHORITY',
    'HOLD_STALE_OR_INVALID_PROBE', 'HOLD_SCOPE_OR_SESSION', 'HOLD_UNOBSERVED', 'HOLD_PRIOR_EPOCH_INVALID',
    'HOLD_TRUSTED_HOST_ADAPTER_REQUIRED', 'HOLD_HOST_OBSERVER_OR_LOCK_FAILURE', 'HOLD_UNVERIFIED_EFFECT',
    'HOLD_UNKNOWN_EFFECT_OR_CHECKPOINT', 'HOLD_SOURCE_UNCERTAIN', 'HOLD_INVALID_SEQUENCE',
    'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED', 'HOLD_LIFECYCLE_UNKNOWN', 'HOLD_INVALID_REQUEST',
    'HOLD_RESTART_NOT_AUTHORIZED', 'HOLD_RESTART_ENTRYPOINT_REQUIRED', 'HOLD_STOP_ENTRYPOINT_REQUIRED',
    'HOLD_FORCE_STOP_REQUIRES_EMERGENCY_AUTHORITY', 'HOLD_GAME_RUNNING', 'HOLD_LAUNCH_ENTRYPOINT_REQUIRED',
    'HOLD_TARGET_NOT_ALLOWED', 'HOLD_TARGET_MISMATCH', 'HOLD_TARGET_UNOBSERVED',
    'HOLD_GOAL_SET_DOES_NOT_AUTHORIZE_COMPUTER_USE', 'HOLD_UNCLASSIFIED_PRIMITIVE',
    'HOLD_OPERATOR_CONFIRMATION_REQUIRED', 'HOLD_OPERATOR_NOT_IDLE',
    'HOLD_RGL_CONSOLE_NOT_TBG_ROUTED', 'HOLD_RGL_OVERLAY_LEFT_OPEN', 'HOLD_RGL_OVERLAY_NOT_USER_FACING',
    'HOLD_GAME_CONTEXT_REQUIRED', 'HOLD_GAME_CONTEXT_UNKNOWN', 'HOLD_UI_AFFORDANCE_REQUIRED',
    'HOLD_UI_CONTROL_STATE_UNKNOWN', 'HOLD_UI_CONTROL_DISABLED', 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED',
    'HOLD_UNKNOWN_CONTRACT_OR_CONTEXT', 'HOLD_SAVE_NOT_VERIFIED', 'HOLD_RELOAD_SAVE_REQUIRED', 'HOLD_CLOSE_NOT_CONFIRMED', 'HOLD_OPERATOR_IN_PROGRESS',
    'HOLD_NEW_SAVE_REQUIRED', 'HOLD_SAVE_OVERWRITE_DENIED'
)

$script:TbgInteropRepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

$script:TbgInteropHardDeniedPrimitives = @(
    'CLOSE_WINDOW', 'CLOSE_GAME', 'CLOSE_LAUNCHER', 'QUIT_GAME', 'QUIT_LAUNCHER', 'QUIT_BROWSER',
    'KILL_PROCESS', 'ALT_F4', 'CLICK_EXIT', 'EXIT_GAME', 'DELETE_SAVE', 'DELETE_FILE',
    'FORCE_KILL', 'TASKKILL', 'STOP_PROCESS', 'ARCHIVE_CHAT', 'DELETE_CHAT'
)
$script:TbgInteropDesktopEffectPrimitives = @(
    'CLICK', 'DOUBLE_CLICK', 'RIGHT_CLICK', 'KEY', 'HOTKEY', 'TYPE', 'PASTE', 'MOVE', 'SCROLL', 'DRAG', 'SEND_KEYS',
    'RGL_CONSOLE_TRANSPORT'
)
$script:TbgInteropAllowedWindowProcesses = @('Bannerlord', 'TaleWorlds.MountAndBlade.Launcher', 'TaleWorlds.MountAndBlade', 'MountAndBlade')
$script:TbgInteropRegisteredLaunchEntries = @('Forge.cmd', 'ForgeContinue.cmd', 'RunCharacterBuildAttach.cmd')
$script:TbgInteropSmithingEntry = 'Smithing.cmd'
$script:TbgInteropHideoutPinEntry = 'Pin-Hideout.cmd'
$script:TbgInteropUiAffordancePrimitives = @('CLICK', 'DOUBLE_CLICK', 'RIGHT_CLICK', 'KEY', 'HOTKEY', 'TYPE', 'PASTE', 'MOVE', 'SCROLL', 'DRAG', 'SEND_KEYS')
$script:TbgInteropSafeGameActivities = @('LAUNCHER', 'LAUNCHER_DIALOG', 'MAIN_MENU', 'CHARACTER_CREATION', 'CAMPAIGN_MAP', 'PAUSE_MENU', 'SETTLEMENT_MENU', 'SAVE_DIALOG', 'EXIT_CONFIRMATION', 'IN_GAME_NOTICE')
$script:TbgInteropOperatorInProgressActivities = @('MISSION', 'BATTLE', 'TRADE', 'CRAFTING', 'INVENTORY')
$script:TbgInteropDialogueActivities = @('DIALOGUE', 'CONVERSATION')
$script:TbgInteropDialogueActionKinds = @('DIALOGUE_OPTION', 'NPC_DIALOGUE_OPTION', 'DIALOGUE_CHOICE', 'CONVERSATION_OPTION')
$script:TbgInteropLifecycleSafeActivities = @{
    'launcher-dialogs' = @('LAUNCHER_DIALOG', 'LAUNCHER', 'MAIN_MENU')
    'main-menu-new-campaign' = @('MAIN_MENU')
    'character-creation' = @('CHARACTER_CREATION')
    'campaign-map' = @('CAMPAIGN_MAP', 'PAUSE_MENU', 'SETTLEMENT_MENU')
    'tbg-computer-use' = @('CAMPAIGN_MAP', 'PAUSE_MENU', 'SETTLEMENT_MENU')
    'menus-dialogs' = @('SAVE_DIALOG', 'EXIT_CONFIRMATION', 'IN_GAME_NOTICE', 'PAUSE_MENU', 'SETTLEMENT_MENU')
}

# Lifecycle table: every TBG lifecycle consults the same gate.
$script:TbgInteropLifecycleTable = [ordered]@{
    'launcher-start' = @{ kind = 'host-entry'; ownerDoc = 'docs/conventions/execution-entry-points.md'; interop = @('host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'launcher-dialogs' = @{ kind = 'desktop'; ownerDoc = 'docs/conventions/live-game-computer-use.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'main-menu-new-campaign' = @{ kind = 'desktop'; ownerDoc = 'docs/conventions/live-game-computer-use.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'character-creation' = @{ kind = 'desktop'; ownerDoc = 'docs/conventions/live-game-computer-use.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'campaign-map' = @{ kind = 'desktop'; ownerDoc = 'docs/conventions/live-game-computer-use.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'menus-dialogs' = @{ kind = 'desktop'; ownerDoc = 'docs/conventions/live-game-computer-use.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'tbg-computer-use' = @{ kind = 'desktop'; ownerDoc = 'docs/conventions/tbg-computer-use-adapters.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'hideout-pinning' = @{ kind = 'host-entry'; ownerDoc = 'docs/conventions/hideout-discovery.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'parent-objective-continuity') }
    'session-stop' = @{ kind = 'host-entry'; ownerDoc = 'docs/conventions/execution-entry-points.md'; interop = @('host-effect-boundary', 'parent-objective-continuity') }
    'restart-reload' = @{ kind = 'host-entry'; ownerDoc = 'docs/conventions/live-game-computer-use.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'desktop-window-admission', 'parent-objective-continuity') }
    'game-screen-config' = @{ kind = 'host-entry'; ownerDoc = 'docs/in-game-surfaces.md'; interop = @('host-effect-boundary', 'parent-objective-continuity') }
    'blacksmithing-stamina' = @{ kind = 'host-entry'; ownerDoc = 'docs/conventions/blacksmithing-algorithm.md'; interop = @('operator-idle-interop', 'host-effect-boundary', 'parent-objective-continuity') }
    'upstream-contract-walk' = @{ kind = 'isolated'; ownerDoc = 'docs/conventions/moonwake-contract-adapters.md'; interop = @('host-effect-boundary', 'parent-objective-continuity') }
    'git-evidence-commit-push' = @{ kind = 'isolated'; ownerDoc = 'docs/conventions/interoperability-enforcement.md'; interop = @('host-effect-boundary', 'parent-objective-continuity') }
    'closeout-report' = @{ kind = 'closeout'; ownerDoc = 'docs/conventions/interoperability-enforcement.md'; interop = @('parent-objective-continuity') }
}

# Leftmost-display coexistence rule (all lifecycles). One helper, one placement entry, enforced
# by every launch lifecycle and by the mod at every lifecycle hook and application tick.
$script:TbgInteropLeftmostDisplayRule = [ordered]@{
    schema = 'tbg.leftmost-display-coexistence/v1'
    appliesAcrossAllLifecycles = $true
    helper = 'scripts/tbg/TbgBannerlordDisplay.ps1'
    placementEntry = 'scripts/tbg/Ensure-TbgBannerlordLeftmostScreen.ps1'
    launchLifecycles = @('Forge.cmd', 'ForgeContinue.cmd', 'ForgeReload.cmd', 'RunCharacterBuildAttach.cmd', 'scripts/launcher-frozen-context-nav.ps1')
    modService = 'src/BlacksmithGuild/DevTools/DisplayCoexistenceService.cs'
    reportFile = 'BlacksmithGuild_DisplayCoexistence.json'
    rule = 'On a multi-display computer Bannerlord lives on the leftmost display while another app or game uses the other display. Placement never activates the game when it is unfocused (SWP_NOZORDER|SWP_NOACTIVATE), never closes or relaunches the game, and is a no-op on a single display.'
}

# Primitives that affect the shared live game session and therefore require the live
# operator-idle probe at the single enforcement point (Invoke-InteropGate.cmd).
$script:TbgInteropGameSessionPrimitives = @(
    'CLICK', 'DOUBLE_CLICK', 'RIGHT_CLICK', 'KEY', 'HOTKEY', 'TYPE', 'PASTE', 'MOVE', 'SCROLL', 'DRAG', 'SEND_KEYS',
    'RGL_CONSOLE_TRANSPORT', 'SAVE_VERIFIED_CLOSE', 'AUTOMATION_SAVE_CLEAN_CLOSE', 'RELOAD_MODS', 'RESTART_GAME', 'FORGE_STOP_FORCE', 'BLACKSMITHING_LOOP',
    'HIDEOUT_PIN'
)

function Test-TbgInteropInt {
    param($Value)
    if ($null -eq $Value -or $Value -is [bool]) { return $false }
    if (-not ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [byte] -or $Value -is [uint32] -or $Value -is [uint64])) { return $false }
    return ([long]$Value -ge 0)
}

function Get-TbgInteropField {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
}

function ConvertTo-TbgInteropObservation {
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    $sessionRef = Get-TbgInteropField $InputObject 'session_ref'
    $sampledMs = Get-TbgInteropField $InputObject 'sampled_ms'
    $inputEpoch = Get-TbgInteropField $InputObject 'input_epoch'
    $idleMs = Get-TbgInteropField $InputObject 'idle_ms'
    $sessionState = Get-TbgInteropField $InputObject 'session_state'
    $operatorHold = Get-TbgInteropField $InputObject 'operator_hold'
    if ($null -eq $sessionState) { $sessionState = 'ACTIVE' }
    if ($null -eq $operatorHold) { $operatorHold = $false }
    return [pscustomobject]@{
        session_ref   = $sessionRef
        sampled_ms    = $sampledMs
        input_epoch   = $inputEpoch
        idle_ms       = $idleMs
        session_state = $sessionState
        operator_hold = $operatorHold
    }
}

function Get-TbgInteropIdleDecision {
    param(
        $Observation,
        [string]$SessionRef = '',
        $NowMs = $null,
        $PriorInputEpoch = $null,
        [string]$Scope = 'SHARED_SESSION'
    )
    $result = [ordered]@{
        schema             = $script:TbgInteropSchema
        state              = ''
        can_execute_effect = $false
        idle_threshold_ms  = $script:TbgInteropIdleMs
        source_verified    = $false
    }
    if ($Scope -eq 'ISOLATED_BACKGROUND') { $result.state = 'NOT_APPLICABLE_ISOLATED'; return $result }
    if ($Scope -ne 'SHARED_SESSION' -or [string]::IsNullOrWhiteSpace($SessionRef)) { $result.state = 'HOLD_SCOPE_OR_SESSION'; return $result }
    if (-not (Test-TbgInteropInt $NowMs) -or $null -eq $Observation) { $result.state = 'HOLD_UNOBSERVED'; return $result }
    $obs = ConvertTo-TbgInteropObservation $Observation
    if ([string]$obs.session_ref -ne $SessionRef) { $result.state = 'HOLD_SESSION_CHANGED'; return $result }
    if ([string]$obs.session_state -ne 'ACTIVE') { $result.state = 'HOLD_SESSION_UNAVAILABLE'; return $result }
    if ($obs.operator_hold -is [bool] -and $obs.operator_hold -eq $true) { $result.state = 'HOLD_OPERATOR_STOP'; return $result }
    $valid = ($obs.operator_hold -is [bool]) -and (Test-TbgInteropInt $obs.sampled_ms) -and (Test-TbgInteropInt $obs.input_epoch) -and (Test-TbgInteropInt $obs.idle_ms)
    if ($valid) {
        $age = [long]$NowMs - [long]$obs.sampled_ms
        if ($age -lt 0 -or $age -gt $script:TbgInteropFreshMs) { $valid = $false }
    }
    if (-not $valid) { $result.state = 'HOLD_STALE_OR_INVALID_PROBE'; return $result }
    if ($null -ne $PriorInputEpoch) {
        if (-not (Test-TbgInteropInt $PriorInputEpoch)) { $result.state = 'HOLD_PRIOR_EPOCH_INVALID'; return $result }
        if ([long]$PriorInputEpoch -ne [long]$obs.input_epoch) {
            $result.state = 'YIELD_OPERATOR_INPUT'
            $result.input_epoch = [long]$obs.input_epoch
            return $result
        }
    }
    if ([long]$obs.idle_ms -lt $script:TbgInteropIdleMs) {
        $result.state = 'WAIT_FOR_3000MS_IDLE'
        $result.input_epoch = [long]$obs.input_epoch
        return $result
    }
    $result.state = 'RESUME_CANDIDATE'
    $result.input_epoch = [long]$obs.input_epoch
    return $result
}

function New-TbgInteropEffectResult {
    param([string]$State, $Epoch = $null)
    return [ordered]@{
        schema             = $script:TbgInteropSchema
        state              = $State
        effect_verified    = $false
        input_epoch        = $Epoch
        idle_threshold_ms  = $script:TbgInteropIdleMs
    }
}

function Invoke-TbgInteropEffectBoundary {
    param(
        [scriptblock]$Probe,
        [string]$SessionRef = '',
        [scriptblock]$WorkCurrent,
        [scriptblock]$AuthorityCurrent,
        [scriptblock]$EnterLock,
        [scriptblock]$ExitLock,
        [scriptblock]$Effect,
        $ConfirmMs = 200,
        [scriptblock]$NowProvider,
        [scriptblock]$Sleep,
        $PriorInputEpoch = $null
    )
    try {
        if ($null -eq $Probe -or $null -eq $WorkCurrent -or $null -eq $AuthorityCurrent -or $null -eq $EnterLock -or $null -eq $ExitLock -or $null -eq $Effect -or $null -eq $NowProvider -or $null -eq $Sleep) {
            return (New-TbgInteropEffectResult 'HOLD_TRUSTED_HOST_ADAPTER_REQUIRED')
        }
        if (-not ((& $WorkCurrent) -eq $true) -or -not ((& $AuthorityCurrent) -eq $true)) {
            return (New-TbgInteropEffectResult 'HOLD_WORK_OR_AUTHORITY')
        }
        $first = & $Probe
        $firstObs = ConvertTo-TbgInteropObservation $first
        $d = Get-TbgInteropIdleDecision -Observation $first -SessionRef $SessionRef -NowMs (& $NowProvider) -PriorInputEpoch $PriorInputEpoch
        if ($d.state -ne 'RESUME_CANDIDATE') {
            $epoch = if ($d.Contains('input_epoch')) { $d.input_epoch } else { $null }
            return (New-TbgInteropEffectResult $d.state $epoch)
        }
        $null = & $Sleep ([int]$ConfirmMs)
        $null = & $EnterLock
        try {
            if (-not ((& $WorkCurrent) -eq $true) -or -not ((& $AuthorityCurrent) -eq $true)) {
                return (New-TbgInteropEffectResult 'HOLD_WORK_OR_AUTHORITY')
            }
            $second = & $Probe
            $secondObs = ConvertTo-TbgInteropObservation $second
            $d2 = Get-TbgInteropIdleDecision -Observation $second -SessionRef $SessionRef -NowMs (& $NowProvider) -PriorInputEpoch $firstObs.input_epoch
            $yieldEpoch = if ($d2.Contains('input_epoch')) { $d2.input_epoch } else { $null }
            $stable = (Test-TbgInteropInt $firstObs.sampled_ms) -and (Test-TbgInteropInt $secondObs.sampled_ms) -and (([long]$secondObs.sampled_ms - [long]$firstObs.sampled_ms) -ge [int]$ConfirmMs)
            $sameEpoch = (Test-TbgInteropInt $firstObs.input_epoch) -and (Test-TbgInteropInt $secondObs.input_epoch) -and ([long]$firstObs.input_epoch -eq [long]$secondObs.input_epoch)
            if ($d2.state -ne 'RESUME_CANDIDATE' -or -not $stable -or -not $sameEpoch) {
                return (New-TbgInteropEffectResult 'YIELD_OR_RECHECK' $yieldEpoch)
            }
            try {
                $null = & $Effect
            }
            catch {
                return (New-TbgInteropEffectResult 'UNKNOWN_EFFECT_NO_RETRY' $secondObs.input_epoch)
            }
            return (New-TbgInteropEffectResult 'EFFECT_CALLBACK_RETURNED' $secondObs.input_epoch)
        }
        finally {
            $null = & $ExitLock
        }
    }
    catch {
        return (New-TbgInteropEffectResult 'HOLD_HOST_OBSERVER_OR_LOCK_FAILURE')
    }
}

function Invoke-TbgInteropCooperativeSteps {
    param(
        [object[]]$Steps,
        [scriptblock]$Probe,
        [string]$SessionRef = '',
        [scriptblock]$WorkCurrent,
        [scriptblock]$AuthorityCurrent,
        [scriptblock]$EnterLock,
        [scriptblock]$ExitLock,
        [scriptblock]$VerifyEffect,
        [scriptblock]$PersistCheckpoint,
        [scriptblock]$NowProvider,
        [scriptblock]$Sleep,
        $PollMs = 200,
        $MaxPollsPerStep = 30,
        $PriorInputEpoch = $null,
        $StartIndex = 0
    )
    $base = [ordered]@{
        schema              = $script:TbgInteropSchema
        state               = ''
        effect_verified     = $false
        idle_threshold_ms   = $script:TbgInteropIdleMs
        completed_in_call   = 0
        next_step           = $null
    }
    $stepsValid = ($null -ne $Steps)
    if ($stepsValid) {
        foreach ($s in @($Steps)) { if ($s -isnot [scriptblock]) { $stepsValid = $false } }
    }
    $callbacksValid = ($null -ne $Probe) -and ($null -ne $WorkCurrent) -and ($null -ne $AuthorityCurrent) -and ($null -ne $EnterLock) -and ($null -ne $ExitLock) -and ($null -ne $VerifyEffect) -and ($null -ne $PersistCheckpoint) -and ($null -ne $NowProvider) -and ($null -ne $Sleep)
    $numbersValid = (Test-TbgInteropInt $PollMs) -and ([int]$PollMs -ge 50) -and ([int]$PollMs -le 1000) -and (Test-TbgInteropInt $MaxPollsPerStep) -and ([int]$MaxPollsPerStep -ge 1) -and ([int]$MaxPollsPerStep -le 1000) -and (Test-TbgInteropInt $StartIndex) -and ([int]$StartIndex -ge 0)
    if (-not $stepsValid -or -not $callbacksValid -or -not $numbersValid) {
        $base.state = 'HOLD_INVALID_SEQUENCE'
        $base.next_step = $StartIndex
        return $base
    }
    $stepCount = @($Steps).Count
    if ([int]$StartIndex -gt $stepCount) {
        $base.state = 'HOLD_INVALID_SEQUENCE'
        $base.next_step = $StartIndex
        return $base
    }
    $completed = 0
    $epoch = $PriorInputEpoch
    for ($index = [int]$StartIndex; $index -lt $stepCount; $index++) {
        $step = @($Steps)[$index]
        for ($attempt = 0; $attempt -lt [int]$MaxPollsPerStep; $attempt++) {
            $decision = Invoke-TbgInteropEffectBoundary -Probe $Probe -SessionRef $SessionRef -WorkCurrent $WorkCurrent -AuthorityCurrent $AuthorityCurrent -EnterLock $EnterLock -ExitLock $ExitLock -Effect $step -NowProvider $NowProvider -Sleep $Sleep -PriorInputEpoch $epoch
            $state = [string]$decision.state
            if ($state -eq 'EFFECT_CALLBACK_RETURNED') {
                try {
                    $decisionMap = [ordered]@{}
                    foreach ($k in $decision.Keys) { $decisionMap[$k] = $decision[$k] }
                    $null = & $PersistCheckpoint $index $decisionMap
                    $verified = & $VerifyEffect $index
                    if (-not ($verified -is [bool] -and $verified -eq $true)) {
                        $base.state = 'HOLD_UNVERIFIED_EFFECT'
                        $base.next_step = $null
                        $base.uncertain_effect_step = $index
                        $base.completed_in_call = $completed
                        return $base
                    }
                }
                catch {
                    $base.state = 'HOLD_UNKNOWN_EFFECT_OR_CHECKPOINT'
                    $base.next_step = $null
                    $base.uncertain_effect_step = $index
                    $base.completed_in_call = $completed
                    return $base
                }
                $completed++
                $epoch = $decision.input_epoch
                break
            }
            if ($script:TbgInteropYieldDispositions -contains $state -and $state -ne 'PAUSED_WAITING_IDLE') {
                if ($null -eq $decision.input_epoch) {
                    $base.state = 'HOLD_SOURCE_UNCERTAIN'
                    $base.next_step = $index
                    $base.completed_in_call = $completed
                    return $base
                }
                $epoch = $decision.input_epoch
                if ($attempt + 1 -eq [int]$MaxPollsPerStep) {
                    $base.state = 'PAUSED_WAITING_IDLE'
                    $base.next_step = $index
                    $base.input_epoch = $epoch
                    $base.completed_in_call = $completed
                    return $base
                }
                $null = & $Sleep ([int]$PollMs)
                continue
            }
            $base.state = $state
            $base.next_step = if ($state.StartsWith('UNKNOWN_EFFECT')) { $null } else { $index }
            $base.uncertain_effect_step = if ($state.StartsWith('UNKNOWN_EFFECT')) { $index } else { $null }
            $base.completed_in_call = $completed
            return $base
        }
    }
    $base.state = 'ALL_CHECKPOINTS_VERIFIED'
    $base.next_step = $stepCount
    $base.completed_in_call = $completed
    return $base
}

function Get-TbgRglConsoleTransportDecision {
    param($ConsoleRoute)
    $decision = [ordered]@{
        schema    = 'tbg.rgl-console-transport.decision/v1'
        state     = ''
        allowed   = $false
        exitCode  = 2
    }
    if ($null -eq $ConsoleRoute) { $decision.state = 'HOLD_RGL_CONSOLE_NOT_TBG_ROUTED'; return $decision }
    $startedBy = ([string](Get-TbgInteropField $ConsoleRoute 'startedBy')).Trim().ToUpperInvariant()
    if (@('TBG_CONSOLE', 'TBG_HOME', 'TBG_WRAPPER') -notcontains $startedBy) { $decision.state = 'HOLD_RGL_CONSOLE_NOT_TBG_ROUTED'; return $decision }
    if (-not ((Get-TbgInteropField $ConsoleRoute 'closeAfterCommand') -eq $true)) { $decision.state = 'HOLD_RGL_OVERLAY_LEFT_OPEN'; return $decision }
    $receiptSurface = ([string](Get-TbgInteropField $ConsoleRoute 'receiptSurface')).Trim().ToUpperInvariant()
    $rawOverlay = ((Get-TbgInteropField $ConsoleRoute 'rawRglOverlay') -eq $true)
    if ($rawOverlay -or @('TBG_CONSOLE', 'IN_GAME_FEED') -notcontains $receiptSurface) { $decision.state = 'HOLD_RGL_OVERLAY_NOT_USER_FACING'; return $decision }
    $decision.state = 'RGL_CONSOLE_TRANSPORT_POLICY_SATISFIED'
    $decision.allowed = $true
    $decision.exitCode = 0
    return $decision
}

function Get-TbgHostEffectDecision {
    param(
        [string]$Lifecycle = '',
        [string]$Primitive = '',
        [bool]$OperatorSaved = $false,
        [bool]$OperatorIdle = $false,
        [bool]$GoalIncludesRestart = $false,
        [bool]$OperatorRestartAuthorized = $false,
        [string]$EntryPoint = '',
        [bool]$EmergencyAuthority = $false,
        [bool]$OperatorConfirmed = $false,
        [bool]$GameRunning = $false,
        [bool]$NewSaveOnly = $false,
        [bool]$OverwriteExistingSave = $false,
        [bool]$BattleOrMissionActive = $false
    )
    $prim = $Primitive.Trim().ToUpperInvariant()
    $entry = $EntryPoint.Trim()
    $decision = [ordered]@{
        schema       = 'tbg.host-effect.decision/v1'
        lifecycle    = $Lifecycle
        primitive    = $prim
        entryPoint   = $entry
        classified   = $true
        state        = ''
        allowed      = $false
        exitCode     = 2
    }
    if ([string]::IsNullOrWhiteSpace($prim)) { $decision.state = 'HOLD_INVALID_REQUEST'; $decision.exitCode = 1; return $decision }
    if ($script:TbgInteropHardDeniedPrimitives -contains $prim) {
        $decision.state = 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED'
        return $decision
    }
    switch ($prim) {
        'FORGE_STOP' {
            if ($entry -ne 'ForgeStop.cmd') { $decision.state = 'HOLD_STOP_ENTRYPOINT_REQUIRED'; return $decision }
            $decision.state = 'ALLOW_OPERATOR_STOP'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'FORGE_STOP_FORCE' {
            if ($entry -ne 'ForgeStop.cmd force') { $decision.state = 'HOLD_FORCE_STOP_REQUIRES_EMERGENCY_AUTHORITY'; return $decision }
            if (-not $EmergencyAuthority) { $decision.state = 'HOLD_FORCE_STOP_REQUIRES_EMERGENCY_AUTHORITY'; return $decision }
            if (-not $OperatorIdle) { $decision.state = 'HOLD_OPERATOR_NOT_IDLE'; return $decision }
            if (-not $OperatorConfirmed) { $decision.state = 'HOLD_OPERATOR_CONFIRMATION_REQUIRED'; return $decision }
            $decision.state = 'ALLOW_OPERATOR_FORCE_STOP'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'LAUNCH_GAME' {
            if ($script:TbgInteropRegisteredLaunchEntries -notcontains $entry) { $decision.state = 'HOLD_LAUNCH_ENTRYPOINT_REQUIRED'; return $decision }
            if ($GameRunning) { $decision.state = 'HOLD_GAME_RUNNING'; return $decision }
            $decision.state = 'ALLOW_LAUNCH_ENTRYPOINT'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'SET_GAME_SCREEN' {
            # Screen/config changes are host effects on engine_config.txt. They never close the
            # game and are only allowed while no Bannerlord instance or launcher is running.
            if ($GameRunning) { $decision.state = 'HOLD_GAME_RUNNING'; return $decision }
            $decision.state = 'ALLOW_GAME_SCREEN_CONFIG'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'RESTART_GAME' {
            # No human authorization file and no goal-set gate: save-verified and 3000 ms idle
            # are the whole rule. The operator saved (or the verified save exists) and is idle.
            if (-not $OperatorIdle) { $decision.state = 'HOLD_OPERATOR_NOT_IDLE'; return $decision }
            if (-not $OperatorSaved) { $decision.state = 'HOLD_RELOAD_SAVE_REQUIRED'; return $decision }
            $restartEntries = @('ForgeStop.cmd') + $script:TbgInteropRegisteredLaunchEntries
            if ($restartEntries -notcontains $entry) { $decision.state = 'HOLD_RESTART_ENTRYPOINT_REQUIRED'; return $decision }
            $decision.state = 'ALLOW_RESTART_LOAD_LATEST_MODS'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'RELOAD_MODS' {
            if (-not $OperatorIdle) { $decision.state = 'HOLD_OPERATOR_NOT_IDLE'; return $decision }
            if (-not $OperatorSaved) { $decision.state = 'HOLD_RELOAD_SAVE_REQUIRED'; return $decision }
            $decision.state = 'ALLOW_RESTART_LOAD_LATEST_MODS'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'AUTOMATION_SAVE_CLEAN_CLOSE' {
            # ForgeReload automation save and clean close. One rule for every lifecycle: the mod
            # always creates a NEW automation-authored save (TBG_AI_AUTHORED_Reload_*) and never
            # overwrites an existing save. A battle/mission must complete: while a battle or
            # mission is active the gate yields and the close waits for the battle to end.
            if ($entry -ne 'ForgeReload.cmd') { $decision.state = 'HOLD_RESTART_ENTRYPOINT_REQUIRED'; return $decision }
            if (-not $OperatorIdle) { $decision.state = 'HOLD_OPERATOR_NOT_IDLE'; return $decision }
            if (-not $NewSaveOnly) { $decision.state = 'HOLD_NEW_SAVE_REQUIRED'; return $decision }
            if ($OverwriteExistingSave) { $decision.state = 'HOLD_SAVE_OVERWRITE_DENIED'; return $decision }
            if ($BattleOrMissionActive) { $decision.state = 'YIELD_BATTLE_MUST_COMPLETE'; $decision.exitCode = 0; $decision.battleMustComplete = $true; return $decision }
            $decision.state = 'ALLOW_AUTOMATION_SAVE_CLEAN_CLOSE'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'SAVE_VERIFIED_CLOSE' {
            # Single bounded exception to the close/exit hard-deny, available in every lifecycle
            # (restart and autonomous play). The registered ForgeReload.cmd entry may close only
            # after a verified save, with 3000 ms operator input idle and a safe game screen.
            # No human authorization file and no goal-set gate are required.
            if ($entry -ne 'ForgeReload.cmd') { $decision.state = 'HOLD_RESTART_ENTRYPOINT_REQUIRED'; return $decision }
            if (-not $OperatorIdle) { $decision.state = 'HOLD_OPERATOR_NOT_IDLE'; return $decision }
            if (-not $OperatorSaved) { $decision.state = 'HOLD_RELOAD_SAVE_REQUIRED'; return $decision }
            $decision.state = 'ALLOW_SAVE_VERIFIED_CLOSE'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'BLACKSMITHING_LOOP' {
            if ($entry -ne $script:TbgInteropSmithingEntry) { $decision.state = 'HOLD_SMITHING_ENTRYPOINT_REQUIRED'; return $decision }
            if (-not $OperatorIdle) { $decision.state = 'HOLD_OPERATOR_NOT_IDLE'; return $decision }
            $decision.state = 'ALLOW_SMITHING_ENTRYPOINT'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'HIDEOUT_PIN' {
            # Pin-only hideout command. The registered Pin-Hideout.cmd entry may pin a revealed
            # hideout after 3000 ms operator input idle. It never unpins and never closes.
            if ($entry -ne $script:TbgInteropHideoutPinEntry) { $decision.state = 'HOLD_HIDEOUT_PIN_ENTRYPOINT_REQUIRED'; return $decision }
            if (-not $OperatorIdle) { $decision.state = 'HOLD_OPERATOR_NOT_IDLE'; return $decision }
            $decision.state = 'ALLOW_HIDEOUT_PIN'; $decision.allowed = $true; $decision.exitCode = 0; return $decision
        }
        'OBSERVE' { $decision.state = 'ALLOW_READ_ONLY'; $decision.allowed = $true; $decision.exitCode = 0; return $decision }
        'READ_ONLY' { $decision.state = 'ALLOW_READ_ONLY'; $decision.allowed = $true; $decision.exitCode = 0; return $decision }
        default {
            $decision.classified = $false
            $decision.state = 'HOLD_UNCLASSIFIED_PRIMITIVE'
            return $decision
        }
    }
}

function Get-TbgWindowAdmissionDecision {
    param($Target, [string]$Primitive = '', [string]$Lifecycle = '')
    $decision = [ordered]@{
        schema       = 'tbg.desktop-window-admission.decision/v1'
        lifecycle    = $Lifecycle
        primitive    = $Primitive.ToUpperInvariant()
        state        = ''
        allowed      = $false
        exitCode     = 2
        checks       = @()
    }
    if ($null -eq $Target) { $decision.state = 'HOLD_TARGET_UNOBSERVED'; return $decision }
    $processName = [string](Get-TbgInteropField $Target 'processName')
    $foregroundPid = Get-TbgInteropField $Target 'foregroundPid'
    $intendedPid = Get-TbgInteropField $Target 'intendedPid'
    $foregroundHwnd = Get-TbgInteropField $Target 'foregroundHwnd'
    $intendedHwnd = Get-TbgInteropField $Target 'intendedHwnd'
    if ($script:TbgInteropAllowedWindowProcesses -notcontains $processName) { $decision.state = 'HOLD_TARGET_NOT_ALLOWED'; return $decision }
    $decision.checks += 'allowlisted-process'
    if (-not (Test-TbgInteropInt $foregroundPid) -or -not (Test-TbgInteropInt $intendedPid) -or ([long]$foregroundPid -ne [long]$intendedPid)) { $decision.state = 'HOLD_TARGET_MISMATCH'; return $decision }
    $decision.checks += 'pid-match'
    if ($null -ne $intendedHwnd -or $null -ne $foregroundHwnd) {
        if ($null -eq $intendedHwnd -or $null -eq $foregroundHwnd -or [string]$foregroundHwnd -ne [string]$intendedHwnd) { $decision.state = 'HOLD_TARGET_MISMATCH'; return $decision }
        $decision.checks += 'hwnd-match'
    }
    $decision.state = 'ADMISSION_TARGET_BOUND'
    $decision.allowed = $true
    $decision.exitCode = 0
    return $decision
}

function Get-TbgParentObjectiveCloseout {
    param(
        [object[]]$Lanes,
        [string]$RequestedDisposition = '',
        [bool]$CoverageComplete = $false
    )
    $result = [ordered]@{
        schema               = 'tbg.parent-objective-continuity.closeout/v1'
        requestedDisposition = $RequestedDisposition
        verdict              = ''
        continuation         = ''
        nextLane             = $null
        exitCode             = 0
        completionClaimed    = $false
        reasons              = @()
    }
    $disp = $RequestedDisposition.Trim().ToUpperInvariant()
    if ($disp -notin @('PAUSE', 'DONE')) {
        $result.verdict = 'NO_CLOSEOUT_REQUESTED'
        $result.reasons = @('requestedDisposition must be PAUSE or DONE')
        return $result
    }
    $laneList = @()
    if ($null -ne $Lanes) { $laneList = @($Lanes) }
    $eligibleStates = @('NOT_STARTED', 'RECOVERY_REQUIRED', 'ELIGIBILITY_RESEARCH')
    $unknownEffectLane = $null
    $eligibleLane = $null
    $eligibleContinuation = ''
    $verifiedCount = 0
    $unresolvedCount = 0
    foreach ($lane in $laneList) {
        $id = [string](Get-TbgInteropField $lane 'id')
        $decision = ([string](Get-TbgInteropField $lane 'decision')).ToUpperInvariant()
        $execution = ([string](Get-TbgInteropField $lane 'execution')).ToUpperInvariant()
        if ($execution -eq 'UNKNOWN_EFFECT') {
            if ($null -eq $unknownEffectLane) { $unknownEffectLane = $id }
            continue
        }
        if ($decision -eq 'AUTHORIZED' -and ($eligibleStates -contains $execution -or $execution -eq '')) {
            if ($null -eq $eligibleLane) {
                $eligibleLane = $id
                $eligibleContinuation = if ($execution -eq 'RECOVERY_REQUIRED' -or $execution -eq 'ELIGIBILITY_RESEARCH') { 'RECOVER' } else { 'CONTINUE' }
            }
            continue
        }
        if ($execution -eq 'VERIFIED_DONE') { $verifiedCount++ } else { $unresolvedCount++ }
    }
    if ($null -ne $unknownEffectLane) {
        $result.verdict = 'HOLD_RECONCILE_UNKNOWN_EFFECT'
        $result.continuation = 'RECOVER'
        $result.nextLane = $unknownEffectLane
        $result.exitCode = 2
        $result.reasons = @('unknown effect requires same-target readback before another input; never replay blindly')
        return $result
    }
    if ($null -ne $eligibleLane) {
        $result.verdict = 'REJECTED_PREMATURE_TERMINATION'
        $result.continuation = $eligibleContinuation
        $result.nextLane = $eligibleLane
        $result.exitCode = 3
        $result.reasons = @('an independently authorized eligible work lane remains; requested PAUSE/DONE is refused')
        return $result
    }
    if ($laneList.Count -gt 0 -and $verifiedCount -eq $laneList.Count -and $CoverageComplete) {
        $result.verdict = 'REQUIRES_PROVIDER_FINAL_VERIFICATION'
        $result.continuation = 'CANDIDATE_COMPLETE'
        $result.reasons = @('all lanes verified locally; independent provider verification is still required before any completion claim')
        return $result
    }
    $result.verdict = 'REQUIRES_EXTERNAL_GATE_REVIEW'
    $result.continuation = 'PARTIAL'
    $result.reasons = @('no eligible lane remains, but lanes are unresolved, coverage is incomplete, or verification is not done; closing the game or task is not completion')
    return $result
}

function Get-TbgLiveGameContextDecision {
    param($GameContext, [string]$Lifecycle = '')
    $decision = [ordered]@{
        schema   = 'tbg.live-game-context.decision/v1'
        lifecycle = $Lifecycle
        state    = ''
        allowed  = $false
        exitCode = 2
        activity = ''
        reasons  = @()
    }
    if ($null -eq $GameContext) {
        $decision.state = 'HOLD_GAME_CONTEXT_REQUIRED'
        $decision.reasons = @('desktop effects require explicit gameContext (activity and in-progress flags); never act without current game state')
        return $decision
    }
    $activity = ([string](Get-TbgInteropField $GameContext 'activity')).Trim().ToUpperInvariant()
    $decision.activity = $activity
    if ([string]::IsNullOrWhiteSpace($activity)) {
        $decision.state = 'HOLD_GAME_CONTEXT_REQUIRED'
        $decision.reasons = @('gameContext.activity is required')
        return $decision
    }
    $mission = ((Get-TbgInteropField $GameContext 'missionActive') -eq $true) -or ((Get-TbgInteropField $GameContext 'battleActive') -eq $true)
    $conversation = ((Get-TbgInteropField $GameContext 'conversationActive') -eq $true) -or ((Get-TbgInteropField $GameContext 'dialogueActive') -eq $true)
    $operatorInProgress = ((Get-TbgInteropField $GameContext 'operatorInProgress') -eq $true) -or ((Get-TbgInteropField $GameContext 'tradeActive') -eq $true) -or ((Get-TbgInteropField $GameContext 'craftingActive') -eq $true) -or ((Get-TbgInteropField $GameContext 'inventoryActive') -eq $true)
    if ($conversation -or ($script:TbgInteropDialogueActivities -contains $activity)) {
        $decision.state = 'YIELD_OPERATOR_DIALOGUE_ACTIVE'
        $decision.exitCode = 0
        $decision.reasons = @('operator dialogue or conversation is active; no input, no dialogue-option selection; wait until the conversation ends')
        return $decision
    }
    if ($mission -or $operatorInProgress -or ($script:TbgInteropOperatorInProgressActivities -contains $activity)) {
        $decision.state = 'YIELD_OPERATOR_IN_PROGRESS'
        $decision.exitCode = 0
        $decision.reasons = @('battle, mission, trade, crafting, inventory, or other operator-owned progress is active; let the operator finish; no input')
        return $decision
    }
    if ($script:TbgInteropSafeGameActivities -contains $activity) {
        if (-not [string]::IsNullOrWhiteSpace($Lifecycle)) {
            $allowedActivities = $null
            if ($script:TbgInteropLifecycleSafeActivities.ContainsKey($Lifecycle)) { $allowedActivities = $script:TbgInteropLifecycleSafeActivities[$Lifecycle] }
            if ($null -ne $allowedActivities -and ($allowedActivities -notcontains $activity)) {
                $decision.state = 'HOLD_GAME_CONTEXT_UNKNOWN'
                $decision.reasons = @("game activity '$activity' is not a safe activity for lifecycle '$Lifecycle'; hold and re-observe")
                return $decision
            }
        }
        $decision.state = 'GAME_CONTEXT_SAFE'
        $decision.allowed = $true
        $decision.exitCode = 0
        return $decision
    }
    $decision.state = 'HOLD_GAME_CONTEXT_UNKNOWN'
    $decision.reasons = @("game activity '$activity' is not a registered safe activity; hold and re-observe")
    return $decision
}

function Get-TbgUiAffordanceDecision {
    param($Ui, [string]$Primitive = '', [string]$Lifecycle = '')
    $prim = $Primitive.Trim().ToUpperInvariant()
    $decision = [ordered]@{
        schema    = 'tbg.ui-affordance.decision/v1'
        lifecycle = $Lifecycle
        primitive = $prim
        state     = ''
        allowed   = $false
        exitCode  = 2
        reasons   = @()
    }
    if ($script:TbgInteropUiAffordancePrimitives -notcontains $prim) {
        $decision.state = 'UI_AFFORDANCE_NOT_APPLICABLE'
        $decision.allowed = $true
        $decision.exitCode = 0
        return $decision
    }
    if ($null -eq $Ui) {
        $decision.state = 'HOLD_UI_AFFORDANCE_REQUIRED'
        $decision.reasons = @('activation requires a current-screen UI affordance: controlName, controlState, actionKind, observedFromCurrentScreen=true')
        return $decision
    }
    $actionKind = ([string](Get-TbgInteropField $Ui 'actionKind')).Trim().ToUpperInvariant()
    if ($script:TbgInteropDialogueActionKinds -contains $actionKind) {
        $decision.state = 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED'
        $decision.reasons = @('agent input never selects an NPC dialogue or conversation option; leave dialogue choices to the operator')
        return $decision
    }
    $controlName = ([string](Get-TbgInteropField $Ui 'controlName')).Trim()
    $controlState = ([string](Get-TbgInteropField $Ui 'controlState')).Trim().ToUpperInvariant()
    $observed = (Get-TbgInteropField $Ui 'observedFromCurrentScreen') -eq $true
    if ([string]::IsNullOrWhiteSpace($controlName) -or [string]::IsNullOrWhiteSpace($actionKind) -or -not $observed) {
        $decision.state = 'HOLD_UI_AFFORDANCE_REQUIRED'
        $decision.reasons = @('controlName, actionKind, and observedFromCurrentScreen=true are required from the current screen')
        return $decision
    }
    if (@('DISABLED', 'GRAYED', 'GRAYED_OUT', 'INACTIVE', 'BLOCKED', 'NOT_AVAILABLE') -contains $controlState) {
        $decision.state = 'HOLD_UI_CONTROL_DISABLED'
        $decision.reasons = @("control '$controlName' is disabled or grayed out; a disabled item is never actionable; do not click it or retry by another key")
        return $decision
    }
    if ($controlState -ne 'ENABLED') {
        $decision.state = 'HOLD_UI_CONTROL_STATE_UNKNOWN'
        $decision.reasons = @("control '$controlName' state '$controlState' is not explicitly enabled; re-read the screen")
        return $decision
    }
    $decision.state = 'UI_AFFORDANCE_BOUND'
    $decision.allowed = $true
    $decision.exitCode = 0
    return $decision
}

function New-TbgInteropGateDecision {
    param([string]$Lifecycle, [string]$Primitive, [string]$State, [int]$ExitCode, $Allowed = $false, [string[]]$Reasons = @(), [hashtable]$Extra = @{})
    $yield = $script:TbgInteropYieldDispositions -contains $State
    $hold = $state.StartsWith('HOLD_') -or $State -eq 'REJECTED_PREMATURE_TERMINATION'
    $decision = [ordered]@{
        schema             = $script:TbgInteropGateSchema
        lifecycle          = $Lifecycle
        primitive          = $Primitive.Trim().ToUpperInvariant()
        state              = $State
        allowed            = [bool]$Allowed
        yield              = $yield
        hold               = [bool]$hold
        exitCode           = $ExitCode
        can_execute_effect = $false
    }
    foreach ($k in $Extra.Keys) { $decision[$k] = $Extra[$k] }
    if ($Reasons.Count -gt 0) { $decision['reasons'] = @($Reasons) }
    return $decision
}

function Set-TbgInteropField {
    param($Object, [string]$Name, $Value)
    if ($null -eq $Object) { return }
    if ($Object -is [System.Collections.IDictionary]) { $Object[$Name] = $Value; return }
    $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function Test-TbgBannerlordForegroundWindow {
    # True when the foreground window belongs to Bannerlord (or its hosted launcher window).
    # False when the operator is in another app or on another screen. Null when unobserved.
    try {
        if (-not ('TbgForegroundWindowInterop' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class TbgForegroundWindowInterop
{
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
}
'@ -ErrorAction Stop | Out-Null
        }
        $hwnd = [TbgForegroundWindowInterop]::GetForegroundWindow()
        if ($hwnd -eq [IntPtr]::Zero) { return $null }
        [uint32]$fgPid = 0
        [void][TbgForegroundWindowInterop]::GetWindowThreadProcessId($hwnd, [ref]$fgPid)
        if ($fgPid -eq 0) { return $null }
        $proc = Get-Process -Id ([int]$fgPid) -ErrorAction SilentlyContinue
        if ($null -eq $proc) { return $null }
        return ($script:TbgInteropAllowedWindowProcesses -contains [string]$proc.ProcessName)
    }
    catch { return $null }
}

function Get-TbgLiveInteropProbe {
    # Single live enforcement probe: reads the real Windows operator idle time and the
    # current game activity from BlacksmithGuild_Status.json. Read-only; no side effects.
    if (-not (Get-Command Get-TbgOperatorIdleMs -ErrorAction SilentlyContinue)) {
        $guardPath = Join-Path $PSScriptRoot 'TbgSessionGuard.ps1'
        if (Test-Path -LiteralPath $guardPath) { . $guardPath }
    }
    $statusPath = $null
    try {
        $pathsScript = Join-Path $script:TbgInteropRepoRoot 'scripts/bannerlord-paths.ps1'
        if (Test-Path -LiteralPath $pathsScript) {
            . $pathsScript
            $root = Get-BannerlordRootFromRepo -RepoRoot $script:TbgInteropRepoRoot
            if ($root) {
                $statusPath = Get-StatusJsonPath -BannerlordRoot $root
                if ($statusPath -and -not (Test-Path -LiteralPath $statusPath -PathType Leaf)) {
                    $fallback = Join-Path $root 'BlacksmithGuild_Status.json'
                    if (Test-Path -LiteralPath $fallback -PathType Leaf) { $statusPath = $fallback }
                }
            }
        }
    }
    catch { $statusPath = $null }
    $idleMs = $null
    try { if (Get-Command Get-TbgOperatorIdleMs -ErrorAction SilentlyContinue) { $idleMs = Get-TbgOperatorIdleMs } } catch { $idleMs = $null }
    $activity = $null
    try {
        if (Get-Command Get-TbgLiveGameActivityFromStatus -ErrorAction SilentlyContinue) {
            $activity = Get-TbgLiveGameActivityFromStatus -StatusPath $statusPath
        }
    }
    catch { $activity = $null }
    $idleObserved = ($null -ne $idleMs)
    $idleReady = ($idleObserved -and [long]$idleMs -ge $script:TbgInteropIdleMs)
    $gameObserved = ($null -ne $activity -and $activity.observed -eq $true)
    # Cross-screen continuity: when Bannerlord is not the foreground window, the operator is
    # using another app or playing another game on another screen. The mod's in-game work
    # (command inbox, blacksmithing loop, save and reload) needs no focused control of the
    # Bannerlord window, so operator input in another app does not hold it back. Desktop input
    # primitives still need Bannerlord in the foreground (window admission) and 3000 ms idle.
    $gameFocused = $null
    try { $gameFocused = Test-TbgBannerlordForegroundWindow } catch { $gameFocused = $null }
    $operatorInputOnOtherApp = ($gameFocused -eq $false)
    $backgroundReady = ($idleReady -or $operatorInputOnOtherApp)
    # Leftmost-display coexistence: on a multi-display computer the Bannerlord window lives on
    # the leftmost display while the operator's app or game uses the other display.
    $leftmostDisplay = $null
    try {
        if (-not (Get-Command Test-TbgBannerlordOnLeftmostDisplay -ErrorAction SilentlyContinue)) {
            $displayScript = Join-Path $PSScriptRoot 'TbgBannerlordDisplay.ps1'
            if (Test-Path -LiteralPath $displayScript) { . $displayScript }
        }
        if (Get-Command Test-TbgBannerlordOnLeftmostDisplay -ErrorAction SilentlyContinue) { $leftmostDisplay = Test-TbgBannerlordOnLeftmostDisplay }
    }
    catch { $leftmostDisplay = $null }
    $leftmostRequired = if ($null -ne $leftmostDisplay) { [bool]$leftmostDisplay.required } else { $null }
    $gameOnLeftmost = if ($null -ne $leftmostDisplay) { [bool]$leftmostDisplay.onLeftmost } else { $null }
    return [pscustomobject]@{
        schema          = 'tbg.live-interop-probe/v1'
        observed        = ($idleObserved -and $gameObserved)
        idleObserved    = $idleObserved
        idleMs          = if ($idleObserved) { [long]$idleMs } else { $null }
        idleThresholdMs = $script:TbgInteropIdleMs
        operatorIdle    = $idleReady
        backgroundOperatorIdle = $backgroundReady
        rawOperatorInputIdle = $idleReady
        gameWindowFocused = $gameFocused
        operatorInputOnOtherApp = $operatorInputOnOtherApp
        leftmostDisplayRequired = $leftmostRequired
        gameWindowOnLeftmostDisplay = $gameOnLeftmost
        activity        = if ($null -ne $activity) { [string]$activity.activity } else { 'UNKNOWN' }
        gameObserved    = $gameObserved
        gameContext     = $activity
        statusPath      = $statusPath
        checkedUtc      = [DateTime]::UtcNow.ToString('o')
    }
}

function Get-TbgInteropGateDecision {
    param($Request, [switch]$LiveProbe, $LiveProbeResult = $null)
    if ($null -eq $Request) { return (New-TbgInteropGateDecision '' '' 'HOLD_INVALID_REQUEST' 1 '' @('request is missing')) }
    $schema = [string](Get-TbgInteropField $Request 'schema')
    $lifecycle = ([string](Get-TbgInteropField $Request 'lifecycle')).Trim().ToLowerInvariant()
    $primitive = ([string](Get-TbgInteropField $Request 'primitive')).Trim().ToUpperInvariant()
    if ($schema -ne 'tbg.interop-gate.request/v1' -or [string]::IsNullOrWhiteSpace($lifecycle) -or [string]::IsNullOrWhiteSpace($primitive)) {
        return (New-TbgInteropGateDecision $lifecycle $primitive 'HOLD_INVALID_REQUEST' 1 '' @('schema must be tbg.interop-gate.request/v1 and lifecycle and primitive must be non-empty'))
    }
    if (-not $script:TbgInteropLifecycleTable.Contains($lifecycle)) {
        return (New-TbgInteropGateDecision $lifecycle $primitive 'HOLD_LIFECYCLE_UNKNOWN' 2 '' @("lifecycle '$lifecycle' is not registered in the interoperability lifecycle table"))
    }
    $config = $script:TbgInteropLifecycleTable[$lifecycle]
    $goalSet = Get-TbgInteropField $Request 'goalSet'
    $saved = ((Get-TbgInteropField $goalSet 'operatorSaved') -eq $true)
    $idle = ((Get-TbgInteropField $goalSet 'operatorIdle') -eq $true)
    $restartGoal = ((Get-TbgInteropField $goalSet 'restartWithLatestMods') -eq $true)
    $entryPoint = [string](Get-TbgInteropField $Request 'entryPoint')
    $emergency = ((Get-TbgInteropField $Request 'emergencyAuthority') -eq $true)
    $operatorConfirmed = ((Get-TbgInteropField $Request 'operatorConfirmed') -eq $true)
    $gameRunning = ((Get-TbgInteropField $Request 'gameRunning') -eq $true)
    $extra = @{ lifecycleKind = [string]$config.kind; interopContracts = @($config.interop) }
    $liveProbeContext = $null

    # Single enforcement point: when -LiveProbe is set (the Invoke-InteropGate.cmd default),
    # the gate ignores caller-supplied idle and game-screen claims for game-session primitives
    # and probes the real operator input idle and the live game status itself.
    if ($LiveProbe) {
        $probe = if ($null -ne $LiveProbeResult) { $LiveProbeResult } else { Get-TbgLiveInteropProbe }
        $probeIdleMs = $null
        $probeIdleObserved = $false
        $probeGameObserved = $false
        $probeActivity = 'UNKNOWN'
        $probeGameContext = $null
        if ($null -ne $probe) {
            $idleValue = Get-TbgInteropField $probe 'idleMs'
            $probeIdleObserved = ((Get-TbgInteropField $probe 'idleObserved') -eq $true) -and ($null -ne $idleValue)
            if ($probeIdleObserved) { $probeIdleMs = [long]$idleValue }
            $probeGameObserved = ((Get-TbgInteropField $probe 'gameObserved') -eq $true)
            $probeActivity = [string](Get-TbgInteropField $probe 'activity')
            $probeGameContext = Get-TbgInteropField $probe 'gameContext'
        }
        $probeRealIdle = ($probeIdleObserved -and $probeIdleMs -ge $script:TbgInteropIdleMs)
        $probeOperatorIdle = $probeRealIdle
        $probeGameFocused = if ($null -ne $probe) { Get-TbgInteropField $probe 'gameWindowFocused' } else { $null }
        $probeInputOnOtherApp = ($probeGameFocused -eq $false)
        # Focus-priority continuity (operator first): when Bannerlord is not the foreground window,
        # the operator is clicking, typing, dictating, or playing on the other screen. That is not
        # a fight for focus with Bannerlord, so operator input on the other screen never interrupts
        # the lifecycle on Bannerlord's screen: background work, save, close, reload, restart and
        # force stop all continue. The 3000 ms real-idle gate applies only while Bannerlord is the
        # foreground window (the operator is in the game) or when the probe cannot tell.
        if ($probeInputOnOtherApp) { $probeOperatorIdle = $true }
        $extra['liveProbe'] = [ordered]@{
            enforced        = $true
            observed        = (($null -ne $probe) -and ((Get-TbgInteropField $probe 'observed') -eq $true))
            idleObserved    = $probeIdleObserved
            idleMs          = $probeIdleMs
            idleThresholdMs = $script:TbgInteropIdleMs
            operatorIdle    = $probeOperatorIdle
            operatorRealIdle = $probeRealIdle
            gameWindowFocused = $probeGameFocused
            operatorInputOnOtherApp = $probeInputOnOtherApp
            leftmostDisplayRequired = if ($null -ne $probe) { Get-TbgInteropField $probe 'leftmostDisplayRequired' } else { $null }
            gameWindowOnLeftmostDisplay = if ($null -ne $probe) { Get-TbgInteropField $probe 'gameWindowOnLeftmostDisplay' } else { $null }
            activity        = $probeActivity
            gameObserved    = $probeGameObserved
            checkedUtc      = if ($null -ne $probe) { [string](Get-TbgInteropField $probe 'checkedUtc') } else { '' }
        }
        if ($script:TbgInteropGameSessionPrimitives -contains $primitive) {
            $idle = [bool]$probeOperatorIdle
            $liveProbeContext = $probeGameContext
            if ($script:TbgInteropDesktopEffectPrimitives -contains $primitive) {
                Set-TbgInteropField $Request 'gameContext' $probeGameContext
                $reqNowMs = Get-TbgInteropField $Request 'nowMs'
                if (-not (Test-TbgInteropInt $reqNowMs)) { $reqNowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
                $sessionRef = [string](Get-TbgInteropField $Request 'sessionRef')
                $existingObs = Get-TbgInteropField $Request 'observation'
                $epoch = 1
                if ($null -ne $existingObs) {
                    $existingEpoch = Get-TbgInteropField $existingObs 'input_epoch'
                    if (Test-TbgInteropInt $existingEpoch) { $epoch = [long]$existingEpoch }
                }
                if ([string]::IsNullOrWhiteSpace($sessionRef) -and $null -ne $existingObs) {
                    $sessionRef = [string](Get-TbgInteropField $existingObs 'session_ref')
                }
                if ([string]::IsNullOrWhiteSpace($sessionRef)) { $sessionRef = 'live-session' }
                Set-TbgInteropField $Request 'sessionRef' $sessionRef
                Set-TbgInteropField $Request 'nowMs' ([long]$reqNowMs)
                $liveObservation = [pscustomobject]@{
                    session_ref   = $sessionRef
                    sampled_ms    = [long]$reqNowMs
                    input_epoch   = $epoch
                    idle_ms       = if ($null -ne $probeIdleMs) { [long]$probeIdleMs } else { 0 }
                    session_state = 'ACTIVE'
                    operator_hold = $false
                }
                Set-TbgInteropField $Request 'observation' $liveObservation
            }
        }
    }

    if ($primitive -eq 'RGL_CONSOLE_TRANSPORT') {
        $routeDecision = Get-TbgRglConsoleTransportDecision -ConsoleRoute (Get-TbgInteropField $Request 'consoleRoute')
        if (-not $routeDecision.allowed) {
            return (New-TbgInteropGateDecision $lifecycle $primitive $routeDecision.state 2 '' @("RGL console overlay policy: $($routeDecision.state)") $extra)
        }
        $extra['consoleRoute'] = 'TBG_CONSOLE_TRANSPORT_CLOSED_AFTER_COMMAND'
    }

    # Restart and save-verified close are gated by save verification, 3000 ms operator idle,
    # and safe game activity only. There is no human authorization file and no goal-set gate.
    if ($LiveProbe -and $gameRunning -and ($primitive -in @('SAVE_VERIFIED_CLOSE', 'RELOAD_MODS', 'RESTART_GAME', 'FORGE_STOP_FORCE', 'HIDEOUT_PIN'))) {
        $liveContextDecision = Get-TbgLiveGameContextDecision -GameContext $liveProbeContext -Lifecycle $lifecycle
        if ($liveContextDecision.state -ne 'GAME_CONTEXT_SAFE') {
            $contextYield = $script:TbgInteropYieldDispositions -contains $liveContextDecision.state
            $contextExit = if ($contextYield) { 0 } else { [int]$liveContextDecision.exitCode }
            return (New-TbgInteropGateDecision $lifecycle $primitive $liveContextDecision.state $contextExit $false @("live game activity: $($liveContextDecision.state)") $extra)
        }
    }
    $newSaveOnly = ((Get-TbgInteropField $Request 'newSaveOnly') -eq $true)
    $overwriteExistingSave = ((Get-TbgInteropField $Request 'overwriteExistingSave') -eq $true)
    $battleOrMission = ((Get-TbgInteropField $Request 'battleOrMissionActive') -eq $true)
    if ($primitive -eq 'AUTOMATION_SAVE_CLEAN_CLOSE' -and $LiveProbe -and $null -ne $liveProbeContext) {
        $liveActivity = ([string](Get-TbgInteropField $liveProbeContext 'activity')).Trim().ToUpperInvariant()
        $battleOrMission = $false
        if ((Get-TbgInteropField $liveProbeContext 'missionActive') -eq $true) { $battleOrMission = $true }
        if ((Get-TbgInteropField $liveProbeContext 'battleActive') -eq $true) { $battleOrMission = $true }
        if (@('MISSION', 'BATTLE') -contains $liveActivity) { $battleOrMission = $true }
    }
    $hostDecision = Get-TbgHostEffectDecision -Lifecycle $lifecycle -Primitive $primitive -OperatorSaved $saved -OperatorIdle $idle -EntryPoint $entryPoint -EmergencyAuthority $emergency -OperatorConfirmed $operatorConfirmed -GameRunning $gameRunning -NewSaveOnly $newSaveOnly -OverwriteExistingSave $overwriteExistingSave -BattleOrMissionActive $battleOrMission
    if ($hostDecision.classified) {
        $reasons = @()
        if (-not $hostDecision.allowed) {
            $reasons += "primitive $primitive is gated by the host-effect boundary ($($hostDecision.state))"
        }
        return (New-TbgInteropGateDecision $lifecycle $primitive $hostDecision.state $hostDecision.exitCode $hostDecision.allowed $reasons $extra)
    }

    if ($config.kind -eq 'closeout') {
        $lanes = Get-TbgInteropField $Request 'lanes'
        $requested = [string](Get-TbgInteropField $Request 'requestedDisposition')
        $coverage = ((Get-TbgInteropField $Request 'coverageComplete') -eq $true)
        $closeout = Get-TbgParentObjectiveCloseout -Lanes @($lanes) -RequestedDisposition $requested -CoverageComplete $coverage
        $extra['continuation'] = [string]$closeout.continuation
        $extra['nextLane'] = $closeout.nextLane
        $extra['completionClaimed'] = $false
        return (New-TbgInteropGateDecision $lifecycle $primitive $closeout.verdict $closeout.exitCode $false @($closeout.reasons) $extra)
    }

    if ($config.kind -eq 'isolated') {
        if ($primitive -in @('CONTRACT_WALK', 'UPSTREAM_CONTRACT_WALK', 'GIT_COMMIT', 'GIT_PUSH', 'READ', 'READ_ONLY', 'OBSERVE', 'VALIDATE')) {
            return (New-TbgInteropGateDecision $lifecycle $primitive 'ALLOW_ISOLATED_BACKGROUND' 0 $true @('isolated background work has no shared-session desktop contention') $extra)
        }
        return (New-TbgInteropGateDecision $lifecycle $primitive 'HOLD_UNCLASSIFIED_PRIMITIVE' 2 '' @("primitive $primitive is not allowed in isolated lifecycle $lifecycle") $extra)
    }

    if ($config.kind -eq 'desktop') {
        if ($primitive -in @('READ', 'READ_ONLY', 'OBSERVE', 'SCREENSHOT_OBSERVE')) {
            return (New-TbgInteropGateDecision $lifecycle $primitive 'ALLOW_READ_ONLY' 0 $true @('read-only observation changes no desktop state') $extra)
        }
        if ($script:TbgInteropDesktopEffectPrimitives -notcontains $primitive) {
            return (New-TbgInteropGateDecision $lifecycle $primitive 'HOLD_UNCLASSIFIED_PRIMITIVE' 2 '' @("primitive $primitive is not a known desktop effect primitive") $extra)
        }
        if (-not ((Get-TbgInteropField $goalSet 'authorizesComputerUse') -eq $true)) {
            return (New-TbgInteropGateDecision $lifecycle $primitive 'HOLD_GOAL_SET_DOES_NOT_AUTHORIZE_COMPUTER_USE' 2 '' @('the active goal set must authorize computer use in this lifecycle') $extra)
        }
        if ($primitive -ne 'RGL_CONSOLE_TRANSPORT') {
            $gameContextDecision = Get-TbgLiveGameContextDecision -GameContext (Get-TbgInteropField $Request 'gameContext') -Lifecycle $lifecycle
            if ($gameContextDecision.state -ne 'GAME_CONTEXT_SAFE') {
                $contextYield = $script:TbgInteropYieldDispositions -contains $gameContextDecision.state
                $contextExit = if ($contextYield) { 0 } else { [int]$gameContextDecision.exitCode }
                $extra['gameContext'] = [string]$gameContextDecision.activity
                return (New-TbgInteropGateDecision $lifecycle $primitive $gameContextDecision.state $contextExit $false @($gameContextDecision.reasons) $extra)
            }
            $extra['gameContext'] = 'GAME_CONTEXT_SAFE'
            $uiDecision = Get-TbgUiAffordanceDecision -Ui (Get-TbgInteropField $Request 'ui') -Primitive $primitive -Lifecycle $lifecycle
            if (-not $uiDecision.allowed) {
                return (New-TbgInteropGateDecision $lifecycle $primitive $uiDecision.state 2 '' @($uiDecision.reasons) $extra)
            }
            $extra['uiAffordance'] = [string]$uiDecision.state
        }
        $targetDecision = Get-TbgWindowAdmissionDecision -Target (Get-TbgInteropField $Request 'target') -Primitive $primitive -Lifecycle $lifecycle
        if (-not $targetDecision.allowed) {
            return (New-TbgInteropGateDecision $lifecycle $primitive $targetDecision.state 2 '' @("window admission: $($targetDecision.state)") $extra)
        }
        $extra['admission'] = 'HOST_ADAPTER_OWNS_ONE_BOUNDED_EFFECT'
        $scope = [string](Get-TbgInteropField $Request 'scope')
        if ([string]::IsNullOrWhiteSpace($scope)) { $scope = 'SHARED_SESSION' }
        $idleDecision = Get-TbgInteropIdleDecision -Observation (Get-TbgInteropField $Request 'observation') -SessionRef ([string](Get-TbgInteropField $Request 'sessionRef')) -NowMs (Get-TbgInteropField $Request 'nowMs') -PriorInputEpoch (Get-TbgInteropField $Request 'priorInputEpoch') -Scope $scope
        if ($idleDecision.Contains('input_epoch')) { $extra['input_epoch'] = $idleDecision.input_epoch }
        $state = [string]$idleDecision.state
        if ($state -eq 'RESUME_CANDIDATE') {
            $extra['admission'] = 'RESUME_CANDIDATE_ONE_BOUNDED_EFFECT_AFTER_DOUBLE_CHECK'
            return (New-TbgInteropGateDecision $lifecycle $primitive $state 0 $false @('operator idle and target bound; host adapter still owns the single bounded effect with a 200 ms double check and lock') $extra)
        }
        if ($script:TbgInteropYieldDispositions -contains $state) {
            return (New-TbgInteropGateDecision $lifecycle $primitive $state 0 $false @('yield checkpoint: operator activity or idle wait; no effect, re-poll') $extra)
        }
        return (New-TbgInteropGateDecision $lifecycle $primitive $state 2 $false @("operator-idle interop: $state") $extra)
    }

    # host-entry lifecycles without a classified host primitive
    if ($primitive -in @('READ', 'READ_ONLY', 'OBSERVE', 'VALIDATE')) {
        return (New-TbgInteropGateDecision $lifecycle $primitive 'ALLOW_ENTRYPOINT_OBSERVATION' 0 $true @('read-only check') $extra)
    }
    return (New-TbgInteropGateDecision $lifecycle $primitive 'HOLD_UNCLASSIFIED_PRIMITIVE' 2 '' @("primitive $primitive is not classified for host-entry lifecycle $lifecycle") $extra)
}
