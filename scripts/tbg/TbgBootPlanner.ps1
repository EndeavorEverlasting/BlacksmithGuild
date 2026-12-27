# TBG deterministic boot lifecycle planner (Strangler target for launcher/boot click decisions).
# Pure decision table: given one observed boot state it returns the exact next coded action.
# It never clicks, launches, or stops anything; desktop clicks are only returned as a candidate
# that must still pass the interoperability gate (Get-TbgInteropGateDecision).

$script:TbgBootStateSchema = 'tbg.boot-state/v1'
$script:TbgBootDecisionSchema = 'tbg.boot-plan.decision/v1'
$script:TbgBootRuleVersion = '1.0.0'
$script:TbgBootLoadWaitMs = 6000
$script:TbgBootDefaultMaxAttempts = 2
$script:TbgBootLaunchIntents = @('play', 'continue')
$script:TbgBootRuleCatalog = @(
    @{ ruleId = 'TBG-BOOT-00'; title = 'INVALID_STATE'; outcome = 'HOLD'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-01'; title = 'GAME_ALREADY_RUNNING'; outcome = 'HOLD'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-02'; title = 'COMPAT_GATE_BLOCKED'; outcome = 'HOLD'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-03'; title = 'MOD_NOT_SELECTED'; outcome = 'HOLD'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-04'; title = 'CRASH_REPORTER_DIALOG'; outcome = 'EXECUTE_PRIMITIVE'; primitive = 'CLICK_CRASH_REPORTER_NO'; lifecycle = 'launcher-dialogs' },
    @{ ruleId = 'TBG-BOOT-05'; title = 'SAFE_MODE_DIALOG'; outcome = 'EXECUTE_PRIMITIVE'; primitive = 'CLICK_SAFE_MODE_NO'; lifecycle = 'launcher-dialogs' },
    @{ ruleId = 'TBG-BOOT-06'; title = 'MODULE_MISMATCH_DIALOG'; outcome = 'EXECUTE_PRIMITIVE'; primitive = 'CLICK_MODULE_MISMATCH_YES'; lifecycle = 'launcher-dialogs' },
    @{ ruleId = 'TBG-BOOT-07'; title = 'CAUTION_DIALOG'; outcome = 'EXECUTE_PRIMITIVE'; primitive = 'CLICK_CAUTION_CONFIRM'; lifecycle = 'launcher-dialogs' },
    @{ ruleId = 'TBG-BOOT-08'; title = 'ATTACH_NEW_CAMPAIGN_DEFAULT_START'; outcome = 'EXECUTE_PRIMITIVE'; primitive = 'CLICK_NEW_CAMPAIGN_DEFAULT_START'; lifecycle = 'main-menu-new-campaign' },
    @{ ruleId = 'TBG-BOOT-09'; title = 'GAME_SPAWNED_HANDOFF'; outcome = 'WAIT'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-10'; title = 'OPERATOR_MANUAL_LAUNCH'; outcome = 'WAIT'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-11'; title = 'WAIT_LAUNCHER_WINDOW'; outcome = 'WAIT'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-12'; title = 'WAIT_LAUNCHER_LOAD'; outcome = 'WAIT'; primitive = 'NONE'; lifecycle = '' },
    @{ ruleId = 'TBG-BOOT-13'; title = 'CLICK_LAUNCHER_CONTINUE'; outcome = 'EXECUTE_PRIMITIVE'; primitive = 'CLICK_LAUNCHER_CONTINUE'; lifecycle = 'launcher-dialogs' },
    @{ ruleId = 'TBG-BOOT-14'; title = 'CLICK_LAUNCHER_PLAY'; outcome = 'EXECUTE_PRIMITIVE'; primitive = 'CLICK_LAUNCHER_PLAY'; lifecycle = 'launcher-dialogs' },
    @{ ruleId = 'TBG-BOOT-15'; title = 'CLICK_UNVERIFIED_HOLD'; outcome = 'HOLD'; primitive = 'NONE'; lifecycle = '' }
)

function Get-TbgBootField {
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

function Get-TbgBootRule {
    param([string]$RuleId)
    foreach ($rule in $script:TbgBootRuleCatalog) { if ($rule.ruleId -eq $RuleId) { return $rule } }
    return $null
}

function Get-TbgBootRuleCatalog { return @($script:TbgBootRuleCatalog) }

function Get-TbgBootLifecycleForPrimitive {
    param([string]$Primitive)
    foreach ($rule in $script:TbgBootRuleCatalog) { if ($rule.primitive -eq $Primitive -and $rule.lifecycle) { return $rule.lifecycle } }
    return 'launcher-dialogs'
}

function Resolve-TbgBootRule {
    param($State)
    if ($null -eq $State) { return @{ ruleId = 'TBG-BOOT-00'; reason = 'boot state is missing'; outcome = 'HOLD'; planState = 'HOLD_INVALID_STATE'; exitCode = 1; lifecycle = ''; primitive = 'NONE' } }
    $schema = [string](Get-TbgBootField $State 'schema')
    $mode = ([string](Get-TbgBootField $State 'mode')).Trim().ToLowerInvariant()
    if ($schema -ne $script:TbgBootStateSchema) { return @{ ruleId = 'TBG-BOOT-00'; reason = 'schema must be tbg.boot-state/v1'; outcome = 'HOLD'; planState = 'HOLD_INVALID_STATE'; exitCode = 1; lifecycle = ''; primitive = 'NONE' } }
    if ($mode -notin @('play', 'continue', 'attach')) { return @{ ruleId = 'TBG-BOOT-00'; reason = 'mode must be play, continue, or attach'; outcome = 'HOLD'; planState = 'HOLD_INVALID_STATE'; exitCode = 1; lifecycle = ''; primitive = 'NONE' } }

    $preflight = Get-TbgBootField $State 'preflight'
    $launch = Get-TbgBootField $State 'launch'
    $dialogs = Get-TbgBootField $State 'dialogs'
    $game = Get-TbgBootField $State 'game'
    $gameRunning = ((Get-TbgBootField $preflight 'gameOrLauncherRunning') -eq $true)
    $compatBlocked = ((Get-TbgBootField $preflight 'compatBlocked') -eq $true)
    $modSelected = ((Get-TbgBootField $preflight 'modSelected') -eq $true)
    $manualLaunch = ((Get-TbgBootField $preflight 'manualLaunch') -eq $true)
    $targetBound = ((Get-TbgBootField $launch 'targetBound') -eq $true)
    $elapsed = 0
    if ($null -ne (Get-TbgBootField $launch 'loadWaitElapsedMs')) { $elapsed = [long](Get-TbgBootField $launch 'loadWaitElapsedMs') }
    $attempts = 0
    if ($null -ne (Get-TbgBootField $launch 'attempts')) { $attempts = [int](Get-TbgBootField $launch 'attempts') }
    $maxAttempts = $script:TbgBootDefaultMaxAttempts
    if ($null -ne (Get-TbgBootField $launch 'maxAttempts')) { $maxAttempts = [int](Get-TbgBootField $launch 'maxAttempts') }
    $spawned = ((Get-TbgBootField $game 'spawned') -eq $true)
    $phase1Ready = ((Get-TbgBootField $game 'phase1Ready') -eq $true)
    $crashReporter = ((Get-TbgBootField $dialogs 'crashReporter') -eq $true)
    $safeMode = ((Get-TbgBootField $dialogs 'safeMode') -eq $true)
    $moduleMismatch = ((Get-TbgBootField $dialogs 'moduleMismatch') -eq $true)
    $caution = ((Get-TbgBootField $dialogs 'caution') -eq $true)
    $newCampaignStart = ((Get-TbgBootField $dialogs 'newCampaignDefaultStart') -eq $true)

    if ($mode -ne 'attach' -and $gameRunning) {
        return @{ ruleId = 'TBG-BOOT-01'; reason = 'a Bannerlord game or launcher process is already running; one Bannerlord at a time (stop via ForgeStop.cmd)'; outcome = 'HOLD'; planState = 'BLOCKED_GAME_RUNNING'; exitCode = 2; lifecycle = ''; primitive = 'NONE' }
    }
    if ($compatBlocked -and -not $manualLaunch) {
        return @{ ruleId = 'TBG-BOOT-02'; reason = 'compatibility gate reports BLOCKED_GAME_BUILD_UNVALIDATED; do not click Play (operator manual-launch mode or validated build required)'; outcome = 'HOLD'; planState = 'BLOCKED_GAME_BUILD_UNVALIDATED'; exitCode = 2; lifecycle = ''; primitive = 'NONE' }
    }
    if (-not $modSelected) {
        return @{ ruleId = 'TBG-BOOT-03'; reason = 'BlacksmithGuild is not selected in LauncherData.xml; the Mods checkbox is operator authority, never clicked'; outcome = 'HOLD'; planState = 'BLOCKED_MOD_NOT_ENABLED'; exitCode = 2; lifecycle = ''; primitive = 'NONE' }
    }
    if ($crashReporter) {
        return @{ ruleId = 'TBG-BOOT-04'; reason = 'crash reporter dialog visible; click No'; outcome = 'EXECUTE_PRIMITIVE'; planState = 'EXECUTE_PRIMITIVE'; exitCode = 0; lifecycle = 'launcher-dialogs'; primitive = 'CLICK_CRASH_REPORTER_NO' }
    }
    if ($safeMode) {
        return @{ ruleId = 'TBG-BOOT-05'; reason = 'Safe Mode dialog visible; decline Safe Mode (No / Alt+N) to keep the full mod load'; outcome = 'EXECUTE_PRIMITIVE'; planState = 'EXECUTE_PRIMITIVE'; exitCode = 0; lifecycle = 'launcher-dialogs'; primitive = 'CLICK_SAFE_MODE_NO' }
    }
    if ($moduleMismatch) {
        return @{ ruleId = 'TBG-BOOT-06'; reason = 'Module Mismatch dialog visible; click Yes'; outcome = 'EXECUTE_PRIMITIVE'; planState = 'EXECUTE_PRIMITIVE'; exitCode = 0; lifecycle = 'launcher-dialogs'; primitive = 'CLICK_MODULE_MISMATCH_YES' }
    }
    if ($caution) {
        return @{ ruleId = 'TBG-BOOT-07'; reason = 'CAUTION dialog visible; click Confirm'; outcome = 'EXECUTE_PRIMITIVE'; planState = 'EXECUTE_PRIMITIVE'; exitCode = 0; lifecycle = 'launcher-dialogs'; primitive = 'CLICK_CAUTION_CONFIRM' }
    }
    if ($mode -eq 'attach' -and $newCampaignStart) {
        return @{ ruleId = 'TBG-BOOT-08'; reason = 'attach mode New Campaign start dialog visible; click Default Start'; outcome = 'EXECUTE_PRIMITIVE'; planState = 'EXECUTE_PRIMITIVE'; exitCode = 0; lifecycle = 'main-menu-new-campaign'; primitive = 'CLICK_NEW_CAMPAIGN_DEFAULT_START' }
    }
    if ($spawned) {
        $planState = if ($phase1Ready) { 'READY_HOTKEYS' } else { 'WAITING_FOR_PHASE1_READY' }
        return @{ ruleId = 'TBG-BOOT-09'; reason = 'game spawned; stop launcher clicks and hand off to mod readiness artifacts'; outcome = 'WAIT'; planState = $planState; exitCode = 0; lifecycle = ''; primitive = 'NONE' }
    }
    if ($manualLaunch) {
        return @{ ruleId = 'TBG-BOOT-10'; reason = 'operator manual-launch mode; automation does not click Play/CONTINUE'; outcome = 'WAIT'; planState = 'OPERATOR_PLAY_CLICK_REQUIRED'; exitCode = 0; lifecycle = ''; primitive = 'NONE' }
    }
    if (-not $targetBound) {
        return @{ ruleId = 'TBG-BOOT-11'; reason = 'launcher window target not bound yet; wait for observed launcher window (never guess a window)'; outcome = 'WAIT'; planState = 'WAIT_LAUNCHER_WINDOW'; exitCode = 0; lifecycle = ''; primitive = 'NONE' }
    }
    if ($elapsed -lt $script:TbgBootLoadWaitMs) {
        return @{ ruleId = 'TBG-BOOT-12'; reason = 'launcher bound but load wait not elapsed; wait for UI ready'; outcome = 'WAIT'; planState = 'WAIT_LAUNCHER_LOAD'; exitCode = 0; lifecycle = ''; primitive = 'NONE' }
    }
    if ($attempts -lt $maxAttempts) {
        if ($mode -eq 'continue') {
            return @{ ruleId = 'TBG-BOOT-13'; reason = 'launcher ready; execute bounded CONTINUE click and verify game spawn'; outcome = 'EXECUTE_PRIMITIVE'; planState = 'EXECUTE_PRIMITIVE'; exitCode = 0; lifecycle = 'launcher-dialogs'; primitive = 'CLICK_LAUNCHER_CONTINUE' }
        }
        return @{ ruleId = 'TBG-BOOT-14'; reason = 'launcher ready; execute bounded PLAY click and verify game spawn'; outcome = 'EXECUTE_PRIMITIVE'; planState = 'EXECUTE_PRIMITIVE'; exitCode = 0; lifecycle = 'launcher-dialogs'; primitive = 'CLICK_LAUNCHER_PLAY' }
    }
    return @{ ruleId = 'TBG-BOOT-15'; reason = 'bounded click attempts exhausted without game spawn; hold for operator action (no heuristic reselection)'; outcome = 'HOLD'; planState = 'CLICK_UNVERIFIED_HOLD'; exitCode = 2; lifecycle = ''; primitive = 'NONE' }
}

function Get-TbgBootPlanDecision {
    param($State)
    $resolved = Resolve-TbgBootRule -State $State
    $rule = Get-TbgBootRule $resolved.ruleId
    $primitive = [string]$resolved.primitive
    $lifecycle = [string]$resolved.lifecycle
    $outcome = [string]$resolved.outcome
    $planState = [string]$resolved.planState
    $exitCode = [int]$resolved.exitCode
    $allowed = ($outcome -eq 'WAIT')
    $holding = ($outcome -eq 'HOLD')
    $yield = $false
    $interopGate = $null
    $interopState = 'NOT_APPLICABLE'
    $isDesktopClick = ($outcome -eq 'EXECUTE_PRIMITIVE' -and $primitive -ne 'NONE')

    if ($isDesktopClick) {
        $goalSet = Get-TbgBootField $State 'goalSet'
        $interop = Get-TbgBootField $State 'interop'
        $request = [ordered]@{
            schema          = 'tbg.interop-gate.request/v1'
            lifecycle       = $lifecycle
            primitive       = 'CLICK'
            goalSet         = $goalSet
            target          = Get-TbgBootField $State 'target'
            sessionRef      = if ($null -ne $interop) { [string](Get-TbgBootField $interop 'sessionRef') } else { '' }
            nowMs           = if ($null -ne $interop) { Get-TbgBootField $interop 'nowMs' } else { $null }
            priorInputEpoch = if ($null -ne $interop) { Get-TbgBootField $interop 'priorInputEpoch' } else { $null }
            observation     = if ($null -ne $interop) { Get-TbgBootField $interop 'observation' } else { $null }
            scope           = if ($null -ne $interop -and [string](Get-TbgBootField $interop 'scope')) { [string](Get-TbgBootField $interop 'scope') } else { 'SHARED_SESSION' }
        }
        # Launcher boot decisions are made against the observed boot state, not a running campaign.
        # The launcher is the current desktop context; no campaign activity is in progress.
        $bootGame = Get-TbgBootField $State 'game'
        $bootSpawned = ($null -ne $bootGame) -and ((Get-TbgBootField $bootGame 'spawned') -eq $true)
        $request['gameContext'] = [ordered]@{
            activity           = $(if ($bootSpawned) { 'MAIN_MENU' } else { 'LAUNCHER_DIALOG' })
            missionActive      = $false
            battleActive       = $false
            conversationActive = $false
            dialogueActive     = $false
            tradeActive        = $false
            craftingActive     = $false
            inventoryActive    = $false
            operatorInProgress = $false
        }
        # The observed boot state selects one visible enabled control; the host adapter still owns the click.
        $controlName = switch ($primitive) {
            'CLICK_CRASH_REPORTER_NO' { 'Crash reporter No' }
            'CLICK_SAFE_MODE_NO' { 'Safe Mode No' }
            'CLICK_MODULE_MISMATCH_YES' { 'Module Mismatch Yes' }
            'CLICK_CAUTION_CONFIRM' { 'CAUTION Confirm' }
            'CLICK_NEW_CAMPAIGN_DEFAULT_START' { 'Default Start' }
            'CLICK_LAUNCHER_CONTINUE' { 'CONTINUE' }
            'CLICK_LAUNCHER_PLAY' { 'PLAY' }
            default { $primitive }
        }
        $request['ui'] = [ordered]@{
            controlName               = $controlName
            controlState              = 'ENABLED'
            actionKind                = 'BUTTON'
            observedFromCurrentScreen = $true
        }
        $interopGate = Get-TbgInteropGateDecision -Request $request
        $interopState = [string](Get-TbgBootField $interopGate 'state')
        if ($interopState -eq 'RESUME_CANDIDATE') {
            $allowed = $false
            $planState = 'EXECUTE_PRIMITIVE'
            $exitCode = 0
        }
        elseif ($interopState -in @('ALLOW_READ_ONLY')) {
            $allowed = $true
            $planState = 'EXECUTE_PRIMITIVE'
            $exitCode = 0
        }
        elseif ([int](Get-TbgBootField $interopGate 'exitCode') -eq 0) {
            # yield checkpoint: operator activity or idle wait; keep the candidate primitive for re-poll
            $allowed = $false
            $yield = $true
            $outcome = 'WAIT'
            $planState = $interopState
            $exitCode = 0
        }
        else {
            $allowed = $false
            $holding = $true
            $outcome = 'HOLD'
            $planState = $interopState
            $exitCode = 2
        }
    }

    $shadowParity = 'NOT_RUN'
    $observed = ''
    if ($null -ne $State) { $observed = [string](Get-TbgBootField $State 'shadowObservedPrimitive') }
    if (-not [string]::IsNullOrWhiteSpace($observed)) {
        $shadowParity = if ($observed -eq $primitive -and $outcome -ne 'HOLD') { 'MATCH' } elseif ($observed -eq $primitive) { 'MATCH' } else { 'MISMATCH' }
    }

    $inputDigest = ''
    $observedStateDigest = ''
    $parentRef = 'tbg-local-session'
    $baseline = 'MANUAL_AGENT'
    if ($null -ne $State) {
        try { $inputDigest = Get-TbgSha256Hex (Get-TbgCanonicalJson $State) } catch { $inputDigest = '' }
        $observedStateDigest = $inputDigest
        if ([string](Get-TbgBootField $State 'parentRef')) { $parentRef = [string](Get-TbgBootField $State 'parentRef') }
        if ([string](Get-TbgBootField $State 'baseline')) { $baseline = [string](Get-TbgBootField $State 'baseline') }
    }
    $effect = if ($isDesktopClick) { 'ONE_BOUNDED_CLICK_CANDIDATE_NOT_EXECUTED' } else { 'NO_EFFECT_DECISION_ONLY' }
    $provenanceSeed = [ordered]@{
        parentRef           = $parentRef
        lifecycle           = $(if ($lifecycle) { $lifecycle } else { 'launcher-start' })
        stage               = 'boot-decision'
        ruleId              = [string]$resolved.ruleId
        ruleVersion         = $script:TbgBootRuleVersion
        inputDigest         = $inputDigest
        observedStateDigest = $observedStateDigest
        decision            = $planState
        actorAuthority      = 'DETERMINISTIC_CODE'
        baseline            = $baseline
        shadowParity        = $shadowParity
        effect              = $effect
        readbackStatus      = 'NOT_OBSERVED'
        proofCeiling        = 'SOURCE_LEVEL_POLICY_NOT_LIVE_HOST_CERTIFICATION'
        evidenceRefs        = @([string]$resolved.ruleId)
    }

    return [ordered]@{
        schema                 = $script:TbgBootDecisionSchema
        mode                   = if ($null -ne $State) { [string](Get-TbgBootField $State 'mode') } else { '' }
        state                  = $planState
        outcome                = $outcome
        ruleId                 = [string]$resolved.ruleId
        ruleVersion            = $script:TbgBootRuleVersion
        ruleTitle              = if ($null -ne $rule) { [string]$rule.title } else { '' }
        primitive              = if ($isDesktopClick -and -not $yield -and -not $holding) { $primitive } elseif ($isDesktopClick -or $outcome -eq 'WAIT' -or $holding) { 'NONE' } else { $primitive }
        primitiveCandidate     = $primitive
        lifecycle              = $lifecycle
        allowed                = $allowed
        yield                  = $yield
        hold                   = $holding
        reason                 = [string]$resolved.reason
        interopState           = $interopState
        interopGate            = $interopGate
        shadowParity           = $shadowParity
        inputDigest            = $inputDigest
        provenance             = $provenanceSeed
        exitCode               = $exitCode
    }
}
