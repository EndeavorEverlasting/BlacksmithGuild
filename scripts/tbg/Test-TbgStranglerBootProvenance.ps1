#!/usr/bin/env pwsh
# Validator for TBG Strangler governance, lifecycle provenance ledger, and deterministic boot lifecycle planner.
# Static + policy + CLI fixtures only: never touches the live game, launcher, or user desktop.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:Checks = [System.Collections.Generic.List[object]]::new()

function Add-Check {
    param([string]$Name, [bool]$Passed, [string]$Detail = '')
    $script:Checks.Add([pscustomobject]@{ name = $Name; passed = $Passed; detail = $Detail }) | Out-Null
}
function Get-F {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) { if ($Object.Contains($Name)) { return $Object[$Name] } return $null }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
}
function Resolve-RepoPath([string]$Relative) {
    $p = $Relative
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $RepoRoot $p }
    return $p
}
function Read-Text([string]$Relative) {
    $p = Resolve-RepoPath $Relative
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    return (Get-Content -LiteralPath $p -Raw -Encoding UTF8)
}
function Test-Contains([string]$Text, [string]$Needle) {
    if ($null -eq $Text) { return $false }
    return ($Text.IndexOf($Needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
}
function Invoke-ChildPwsh {
    param([string]$ScriptRelative, [string]$StdinText = '', [string[]]$CliArgs = @())
    $scriptPath = Resolve-RepoPath $ScriptRelative
    $stdout = ''
    if ([string]::IsNullOrEmpty($StdinText)) {
        $stdout = & pwsh -NoProfile -ExecutionPolicy Bypass -File $scriptPath @CliArgs
    }
    else {
        $stdout = $StdinText | & pwsh -NoProfile -ExecutionPolicy Bypass -File $scriptPath @CliArgs
    }
    $code = $LASTEXITCODE
    $raw = ($stdout | Out-String).Trim()
    $parsed = $null
    try { $parsed = $raw | ConvertFrom-Json -ErrorAction Stop } catch { }
    return [pscustomobject]@{ Code = $code; Raw = $raw; Json = $parsed }
}

$workDir = Resolve-RepoPath 'artifacts/latest/strangler-governance/_selftest'
if (Test-Path -LiteralPath $workDir) { Remove-Item -LiteralPath $workDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $workDir | Out-Null

# ---------- Static: files, docs, contracts ----------
$requiredFiles = @(
    'docs/conventions/workflow-strangler.md',
    'docs/conventions/lifecycle-provenance.md',
    'docs/conventions/boot-lifecycle.md',
    '.tbg/workflows/workflow-strangler.contract.json',
    '.tbg/workflows/lifecycle-provenance.contract.json',
    '.tbg/workflows/boot-lifecycle.contract.json',
    '.tbg/skills/workflow-strangler/SKILL.md',
    '.tbg/skills/boot-lifecycle/SKILL.md',
    'scripts/tbg/TbgLifecycleProvenance.ps1',
    'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1',
    'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1',
    'scripts/tbg/TbgBootPlanner.ps1',
    'scripts/tbg/Invoke-TbgBootPlan.ps1',
    'scripts/tbg/Test-TbgStranglerBootProvenance.ps1',
    'Invoke-WorkflowStrangler.cmd',
    'Invoke-LifecycleProvenance.cmd',
    'Invoke-TbgBootPlan.cmd',
    '.github/workflows/strangler-boot-governance.yml'
)
foreach ($rel in $requiredFiles) {
    Add-Check "file exists: $rel" (Test-Path -LiteralPath (Resolve-RepoPath $rel) -PathType Leaf)
}

$stranglerDoc = Read-Text 'docs/conventions/workflow-strangler.md'
$provenanceDoc = Read-Text 'docs/conventions/lifecycle-provenance.md'
$bootDoc = Read-Text 'docs/conventions/boot-lifecycle.md'
foreach ($needle in @('OBSERVED', 'NO_OPPORTUNITY', 'CUTOVER_APPROVED', 'SHADOW_PARITY', 'DETERMINISTIC_CODE', 'OPERATOR_AUTHORITY', 'STRANGLER_ANNOTATION_MISSING', 'artifacts/strangler/events.jsonl')) {
    Add-Check "strangler doc mentions '$needle'" (Test-Contains $stranglerDoc $needle)
}
foreach ($needle in @('recordDigest', 'prevRecordDigest', 'GENESIS', 'DETERMINISTIC_CODE', 'artifacts/provenance/lifecycle-provenance.jsonl', 'forbidden', 'raw')) {
    Add-Check "provenance doc mentions '$needle'" (Test-Contains $provenanceDoc $needle)
}
$bootPrimitives = @('CLICK_CRASH_REPORTER_NO', 'CLICK_SAFE_MODE_NO', 'CLICK_MODULE_MISMATCH_YES', 'CLICK_CAUTION_CONFIRM', 'CLICK_NEW_CAMPAIGN_DEFAULT_START', 'CLICK_LAUNCHER_CONTINUE', 'CLICK_LAUNCHER_PLAY')
foreach ($needle in ($bootPrimitives + @('Invoke-TbgBootPlan.cmd', 'RESUME_CANDIDATE', 'shadowObservedPrimitive', 'BLOCKED_GAME_RUNNING', 'BLOCKED_GAME_BUILD_UNVALIDATED', 'BLOCKED_MOD_NOT_ENABLED', 'CLICK_UNVERIFIED_HOLD'))) {
    Add-Check "boot doc mentions '$needle'" (Test-Contains $bootDoc $needle)
}
for ($n = 0; $n -le 15; $n++) {
    $rid = ('TBG-BOOT-{0:d2}' -f $n)
    Add-Check "boot doc defines rule $rid" (Test-Contains $bootDoc $rid)
}

$stranglerContract = $null
$provenanceContract = $null
$bootContract = $null
try { $stranglerContract = (Read-Text '.tbg/workflows/workflow-strangler.contract.json') | ConvertFrom-Json -ErrorAction Stop } catch { }
try { $provenanceContract = (Read-Text '.tbg/workflows/lifecycle-provenance.contract.json') | ConvertFrom-Json -ErrorAction Stop } catch { }
try { $bootContract = (Read-Text '.tbg/workflows/boot-lifecycle.contract.json') | ConvertFrom-Json -ErrorAction Stop } catch { }
Add-Check 'strangler contract parses' ($null -ne $stranglerContract)
Add-Check 'provenance contract parses' ($null -ne $provenanceContract)
Add-Check 'boot contract parses' ($null -ne $bootContract)
Add-Check 'strangler contract schema' ((Get-F $stranglerContract 'schema') -eq 'tbg.workflow-strangler-governance/v1')
Add-Check 'strangler contract upstream MoonWake equivalent' (((Get-F (Get-F $stranglerContract 'upstreamEquivalent') 'schema') -eq 'moonwake.workflow-strangler-governance/v1') -and ((Get-F (Get-F $stranglerContract 'upstreamEquivalent') 'readOnly') -eq $true))
Add-Check 'strangler contract mandatory annotation kinds' (@(Get-F $stranglerContract 'mandatoryAnnotation').Count -eq 2)
Add-Check 'strangler contract judgment classes' ((@(Get-F $stranglerContract 'judgmentClasses') -join ',') -eq 'DETERMINISTIC_CODE,EVIDENCE_ACQUISITION,QUALIFIED_DECISION_MODEL,OPERATOR_AUTHORITY')
Add-Check 'strangler contract maturity stages' ((@(Get-F $stranglerContract 'maturityStages') -join ',') -eq 'OBSERVED,CODED,TESTED,SHADOW_PARITY,HOST_CERTIFIED,CUTOVER_APPROVED')
Add-Check 'strangler contract sprint close refusal exit 3' ((Get-F (Get-F $stranglerContract 'sprintCloseGuard') 'refusalExitCode') -eq 3)
Add-Check 'strangler contract unknown token is not zero' ((Get-F (Get-F $stranglerContract 'tokenEconomics') 'unknownIsNotZero') -eq $true)
Add-Check 'provenance contract schema' ((Get-F $provenanceContract 'schema') -eq 'tbg.lifecycle-provenance/v1')
Add-Check 'provenance contract actor authorities' ((@(Get-F $provenanceContract 'actorAuthorities') -join ',') -eq 'DETERMINISTIC_CODE,QUALIFIED_DECISION_MODEL,OPERATOR_AUTHORITY,AGENT_ATTESTED')
Add-Check 'provenance contract chain genesis' ((Get-F (Get-F $provenanceContract 'digest') 'genesis') -eq 'GENESIS')
Add-Check 'provenance contract private ledger under artifacts' ((Get-F $provenanceContract 'privateLedger') -like 'artifacts/*')
Add-Check 'boot contract schema' ((Get-F $bootContract 'schema') -eq 'tbg.boot-lifecycle/v1')
Add-Check 'boot contract is wired into live dispatch' ((Get-F $bootContract 'wiredIntoLiveDispatch') -eq $true)
Add-Check 'boot contract declares 2000 ms deterministic dialog response SLA' ((Get-F $bootContract 'dialogResponseSlaMs') -eq 2000)
$frozenNavText = Read-Text 'scripts/launcher-frozen-context-nav.ps1'
Add-Check 'frozen nav sources deterministic dialog host' (Test-Contains $frozenNavText 'TbgLauncherDialogs.ps1')
Add-Check 'frozen nav defines dialog sweep' (Test-Contains $frozenNavText 'function Invoke-FrozenLauncherDialogSweep')
Add-Check 'frozen nav logs dialog responses with rule id' (Test-Contains $frozenNavText 'LAUNCH_STATE=dialog_response ruleId={0}')
Add-Check 'frozen nav enforces 2000 ms dialog SLA' (Test-Contains $frozenNavText '$script:FrozenDialogSlaMs = 2000')
$plannerText = Read-Text 'scripts/tbg/TbgBootPlanner.ps1'
Add-Check 'planner reads observed game context from boot state' (Test-Contains $plannerText "Get-TbgBootField `$observed 'gameContext'")
Add-Check 'planner reads observed UI evidence from boot state' (Test-Contains $plannerText "Get-TbgBootField `$observed 'ui'")
Add-Check 'planner does not hardcode a safe activity' (-not (Test-Contains $plannerText 'activity           ='))
Add-Check 'planner does not hardcode an enabled control' (-not (Test-Contains $plannerText "controlState              = 'ENABLED'"))
Add-Check 'planner does not hardcode observedFromCurrentScreen' (-not (Test-Contains $plannerText 'observedFromCurrentScreen = $true'))
Add-Check 'dialog host maps all four launcher dialogs to boot rules' ((Test-Contains (Read-Text 'scripts/tbg/TbgLauncherDialogs.ps1') 'TBG-BOOT-04') -and (Test-Contains (Read-Text 'scripts/tbg/TbgLauncherDialogs.ps1') 'TBG-BOOT-07'))
$contractRules = @(Get-F $bootContract 'rules')
Add-Check 'boot contract has 16 rules' ($contractRules.Count -eq 16)
$contractRuleIds = @($contractRules | ForEach-Object { [string]$_.ruleId })
$contractPrimitives = @($contractRules | ForEach-Object { [string]$_.primitive })
$expectedRuleIds = @(0..15 | ForEach-Object { 'TBG-BOOT-{0:d2}' -f $_ })
Add-Check 'boot contract rule ids match TBG-BOOT-00..15' ((@($contractRuleIds | Sort-Object) -join ',') -eq (@($expectedRuleIds | Sort-Object) -join ','))
foreach ($prim in $bootPrimitives) { Add-Check "boot contract declares primitive $prim" ($contractPrimitives -contains $prim) }

$agentsText = Read-Text 'AGENTS.md'
$agentsLines = @($agentsText -split "`n").Count
Add-Check 'AGENTS.md references boot lifecycle doc' (Test-Contains $agentsText 'docs/conventions/boot-lifecycle.md')
Add-Check 'AGENTS.md references strangler doc' (Test-Contains $agentsText 'docs/conventions/workflow-strangler.md')
Add-Check 'AGENTS.md references provenance doc' (Test-Contains $agentsText 'docs/conventions/lifecycle-provenance.md')
Add-Check 'AGENTS.md references boot plan CLI' (Test-Contains $agentsText 'Invoke-TbgBootPlan.cmd')
Add-Check 'AGENTS.md line budget <= 110 lines' ($agentsLines -le 110) "lines=$agentsLines"
$prePush = Read-Text '.githooks/pre-push'
Add-Check 'pre-push runs Test-TbgStranglerBootProvenance' (Test-Contains $prePush 'Test-TbgStranglerBootProvenance.ps1')
$workflowYml = Read-Text '.github/workflows/strangler-boot-governance.yml'
Add-Check 'CI workflow runs validator' (Test-Contains $workflowYml 'Test-TbgStranglerBootProvenance.ps1')
Add-Check 'CI workflow runs skill routing' (Test-Contains $workflowYml 'Test-TbgSkillRouting.ps1')
$manifest = $null
try { $manifest = (Read-Text '.tbg/skills/manifest.json') | ConvertFrom-Json -ErrorAction Stop } catch { }
$manifestIds = @()
if ($null -ne $manifest) { $manifestIds = @($manifest.skills | ForEach-Object { [string]$_.id }) }
Add-Check 'manifest registers workflow-strangler skill' ($manifestIds -contains 'workflow-strangler')
Add-Check 'manifest registers boot-lifecycle skill' ($manifestIds -contains 'boot-lifecycle')
$skillDirs = @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot '.tbg/skills') -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') -PathType Leaf })
Add-Check 'manifest matches repo skill directories' ($manifestIds.Count -eq $skillDirs.Count -and $manifestIds.Count -ge 21) "manifest=$($manifestIds.Count) dirs=$($skillDirs.Count)"
$stranglerSkill = Read-Text '.tbg/skills/workflow-strangler/SKILL.md'
$bootSkill = Read-Text '.tbg/skills/boot-lifecycle/SKILL.md'
foreach ($section in @('## Use when', '## Do not use when', '## Read first', '## Owned scope', '## Forbidden scope', '## Done gate')) {
    Add-Check "workflow-strangler skill section '$section'" (Test-Contains $stranglerSkill $section)
    Add-Check "boot-lifecycle skill section '$section'" (Test-Contains $bootSkill $section)
}

# ---------- In-process: boot planner library ----------
. (Join-Path $PSScriptRoot 'TbgInterop.ps1')
. (Join-Path $PSScriptRoot 'TbgLifecycleProvenance.ps1')
. (Join-Path $PSScriptRoot 'TbgBootPlanner.ps1')

$catalog = @(Get-TbgBootRuleCatalog)
Add-Check 'library rule catalog has 16 rules' ($catalog.Count -eq 16)
$catalogIds = @($catalog | ForEach-Object { [string]$_.ruleId })
Add-Check 'library catalog rule ids match contract' ((@($catalogIds | Sort-Object) -join ',') -eq (@($contractRuleIds | Sort-Object) -join ','))
$hardDenied = @($script:TbgInteropHardDeniedPrimitives)
$forbiddenPrimitiveHits = @()
foreach ($rule in $catalog) {
    $prim = [string]$rule.primitive
    if ($hardDenied -contains $prim) { $forbiddenPrimitiveHits += $prim }
    if ($prim -match 'CLOSE|QUIT|KILL|STOP|ALT_F4|FORCE') { $forbiddenPrimitiveHits += $prim }
}
Add-Check 'no catalog primitive is destructive or hard-denied' ($forbiddenPrimitiveHits.Count -eq 0) ("hits=" + ($forbiddenPrimitiveHits -join ','))

function New-BootState {
    param(
        [string]$Mode = 'play', [bool]$Running = $false, [bool]$Compat = $false, [bool]$ModSelected = $true, [bool]$Manual = $false,
        [bool]$TargetBound = $true, [long]$Elapsed = 7000, [int]$Attempts = 0, [int]$MaxAttempts = 2,
        [bool]$Crash = $false, [bool]$Safe = $false, [bool]$Mismatch = $false, [bool]$Caution = $false, [bool]$NewCampaign = $false,
        [bool]$Spawned = $false, [bool]$Phase1 = $false,
        [bool]$Authorizes = $true, [bool]$Saved = $false, [bool]$Idle = $false, [bool]$Restart = $false,
        [long]$Now = 1000, [long]$Sampled = 900, [long]$ObsIdle = 3200, [long]$Epoch = 7, [long]$Prior = 7,
        [string]$TargetProc = 'Bannerlord', [int]$FgPid = 44112, [int]$IntPid = 44112, [string]$FgHwnd = '0x1A2B', [string]$IntHwnd = '0x1A2B',
        [string]$Shadow = '', [string]$Schema = 'tbg.boot-state/v1',
        [bool]$NoObserved = $false, [bool]$OmitObservedUi = $false, [string]$ObservedActivity = '', [string]$ObservedControlState = 'ENABLED',
        [bool]$ObservedFromScreen = $true, [bool]$ObservedDialogue = $false, [bool]$ObservedBattle = $false
    )
    $activity = $ObservedActivity
    if ([string]::IsNullOrWhiteSpace($activity)) {
        $activity = if ($Spawned) { 'MAIN_MENU' } elseif ($Crash -or $Safe -or $Mismatch -or $Caution) { 'LAUNCHER_DIALOG' } else { 'LAUNCHER' }
    }
    $controlName = if ($Crash) { 'Crash reporter No' } elseif ($Safe) { 'Safe Mode No' } elseif ($Mismatch) { 'Module Mismatch Yes' } elseif ($Caution) { 'CAUTION Confirm' } elseif ($NewCampaign) { 'Default Start' } elseif ($Mode -eq 'continue') { 'CONTINUE' } else { 'PLAY' }
    $observed = $null
    if (-not $NoObserved) {
        $observed = [ordered]@{
            gameContext = [ordered]@{
                activity           = $activity
                missionActive      = $ObservedBattle
                battleActive       = $ObservedBattle
                conversationActive = $ObservedDialogue
                dialogueActive     = $ObservedDialogue
                tradeActive        = $false
                craftingActive     = $false
                inventoryActive    = $false
                operatorInProgress = $false
            }
        }
        if (-not $OmitObservedUi) {
            $observed['ui'] = [ordered]@{ controlName = $controlName; controlState = $ObservedControlState; actionKind = 'BUTTON'; observedFromCurrentScreen = $ObservedFromScreen }
        }
    }
    $state = [ordered]@{
        schema      = $Schema
        mode        = $Mode
        parentRef   = 'strangler-boot-selftest'
        preflight   = [ordered]@{ gameOrLauncherRunning = $Running; compatBlocked = $Compat; modSelected = $ModSelected; manualLaunch = $Manual }
        launch      = [ordered]@{ targetBound = $TargetBound; loadWaitElapsedMs = $Elapsed; attempts = $Attempts; maxAttempts = $MaxAttempts }
        dialogs     = [ordered]@{ crashReporter = $Crash; safeMode = $Safe; moduleMismatch = $Mismatch; caution = $Caution; newCampaignDefaultStart = $NewCampaign }
        game        = [ordered]@{ spawned = $Spawned; phase1Ready = $Phase1 }
        goalSet     = [ordered]@{ authorizesComputerUse = $Authorizes; operatorSaved = $Saved; operatorIdle = $Idle; restartWithLatestMods = $Restart }
        target      = [ordered]@{ processName = $TargetProc; foregroundPid = $FgPid; intendedPid = $IntPid; foregroundHwnd = $FgHwnd; intendedHwnd = $IntHwnd }
        interop     = [ordered]@{
            sessionRef      = 'console-1'
            nowMs           = $Now
            priorInputEpoch = $Prior
            scope           = 'SHARED_SESSION'
            observation     = [ordered]@{ session_ref = 'console-1'; sampled_ms = $Sampled; input_epoch = $Epoch; idle_ms = $ObsIdle; session_state = 'ACTIVE'; operator_hold = $false }
        }
        shadowObservedPrimitive = $Shadow
    }
    if ($null -ne $observed) { $state['observed'] = $observed }
    return $state
}
function Convert-StateToObject($State) {
    return ($State | ConvertTo-Json -Depth 10 | ConvertFrom-Json)
}
function Test-Plan {
    param(
        [string]$Name, $State,
        [string]$ExpState, [string]$ExpRule, [string]$ExpPrimitive, [string]$ExpInterop, [int]$ExpExit,
        [Nullable[bool]]$ExpAllowed = $null, [Nullable[bool]]$ExpYield = $null, [Nullable[bool]]$ExpHold = $null, [string]$ExpCandidate = ''
    )
    $obj = Convert-StateToObject $State
    $d = Get-TbgBootPlanDecision -State $obj
    $ok = ($d.state -eq $ExpState) -and ($d.ruleId -eq $ExpRule) -and ($d.primitive -eq $ExpPrimitive) -and ($d.interopState -eq $ExpInterop) -and ([int]$d.exitCode -eq $ExpExit)
    if ($null -ne $ExpAllowed) { $ok = $ok -and ($d.allowed -eq [bool]$ExpAllowed) }
    if ($null -ne $ExpYield) { $ok = $ok -and ($d.yield -eq [bool]$ExpYield) }
    if ($null -ne $ExpHold) { $ok = $ok -and ($d.hold -eq [bool]$ExpHold) }
    if ($ExpCandidate) { $ok = $ok -and ($d.primitiveCandidate -eq $ExpCandidate) }
    $detail = "state=$($d.state) rule=$($d.ruleId) prim=$($d.primitive) cand=$($d.primitiveCandidate) interop=$($d.interopState) exit=$($d.exitCode) allowed=$($d.allowed) yield=$($d.yield) hold=$($d.hold)"
    Add-Check "plan: $Name" $ok $detail
    return $d
}

[void](Test-Plan 'game already running holds' (New-BootState -Running $true) 'BLOCKED_GAME_RUNNING' 'TBG-BOOT-01' 'NONE' 'NOT_APPLICABLE' 2 -ExpAllowed $false -ExpHold $true)
[void](Test-Plan 'compat blocked without manual launch holds' (New-BootState -Compat $true) 'BLOCKED_GAME_BUILD_UNVALIDATED' 'TBG-BOOT-02' 'NONE' 'NOT_APPLICABLE' 2 -ExpHold $true)
[void](Test-Plan 'compat blocked with operator manual launch waits' (New-BootState -Compat $true -Manual $true) 'OPERATOR_PLAY_CLICK_REQUIRED' 'TBG-BOOT-10' 'NONE' 'NOT_APPLICABLE' 0 -ExpAllowed $true -ExpHold $false)
[void](Test-Plan 'mod not selected holds' (New-BootState -ModSelected $false) 'BLOCKED_MOD_NOT_ENABLED' 'TBG-BOOT-03' 'NONE' 'NOT_APPLICABLE' 2 -ExpHold $true)
[void](Test-Plan 'crash reporter clicks No' (New-BootState -Crash $true) 'EXECUTE_PRIMITIVE' 'TBG-BOOT-04' 'CLICK_CRASH_REPORTER_NO' 'RESUME_CANDIDATE' 0 -ExpAllowed $false -ExpHold $false)
[void](Test-Plan 'safe mode declines' (New-BootState -Safe $true) 'EXECUTE_PRIMITIVE' 'TBG-BOOT-05' 'CLICK_SAFE_MODE_NO' 'RESUME_CANDIDATE' 0 -ExpAllowed $false)
[void](Test-Plan 'module mismatch clicks Yes' (New-BootState -Mismatch $true) 'EXECUTE_PRIMITIVE' 'TBG-BOOT-06' 'CLICK_MODULE_MISMATCH_YES' 'RESUME_CANDIDATE' 0)
[void](Test-Plan 'caution clicks Confirm' (New-BootState -Caution $true) 'EXECUTE_PRIMITIVE' 'TBG-BOOT-07' 'CLICK_CAUTION_CONFIRM' 'RESUME_CANDIDATE' 0)
[void](Test-Plan 'safe mode precedence over caution' (New-BootState -Safe $true -Caution $true) 'EXECUTE_PRIMITIVE' 'TBG-BOOT-05' 'CLICK_SAFE_MODE_NO' 'RESUME_CANDIDATE' 0)
$attachDlg = Test-Plan 'attach default start clicks Default Start' (New-BootState -Mode 'attach' -Running $true -Spawned $true -NewCampaign $true) 'EXECUTE_PRIMITIVE' 'TBG-BOOT-08' 'CLICK_NEW_CAMPAIGN_DEFAULT_START' 'RESUME_CANDIDATE' 0 -ExpAllowed $false
Add-Check 'attach default start uses main-menu-new-campaign lifecycle' ($attachDlg.lifecycle -eq 'main-menu-new-campaign')
Add-Check 'attach default start beats spawned handoff' ($attachDlg.ruleId -eq 'TBG-BOOT-08')
[void](Test-Plan 'attach mode tolerates running game' (New-BootState -Mode 'attach' -Running $true -Spawned $true) 'WAITING_FOR_PHASE1_READY' 'TBG-BOOT-09' 'NONE' 'NOT_APPLICABLE' 0 -ExpAllowed $true -ExpHold $false)
[void](Test-Plan 'spawned waits for phase1 ready' (New-BootState -Spawned $true) 'WAITING_FOR_PHASE1_READY' 'TBG-BOOT-09' 'NONE' 'NOT_APPLICABLE' 0 -ExpAllowed $true)
[void](Test-Plan 'spawned with phase1 ready is ready' (New-BootState -Spawned $true -Phase1 $true) 'READY_HOTKEYS' 'TBG-BOOT-09' 'NONE' 'NOT_APPLICABLE' 0 -ExpAllowed $true)
[void](Test-Plan 'manual launch without compat block waits for operator' (New-BootState -Manual $true) 'OPERATOR_PLAY_CLICK_REQUIRED' 'TBG-BOOT-10' 'NONE' 'NOT_APPLICABLE' 0)
[void](Test-Plan 'unbound launcher window waits' (New-BootState -TargetBound $false) 'WAIT_LAUNCHER_WINDOW' 'TBG-BOOT-11' 'NONE' 'NOT_APPLICABLE' 0)
[void](Test-Plan 'launcher load wait pending waits' (New-BootState -Elapsed 500) 'WAIT_LAUNCHER_LOAD' 'TBG-BOOT-12' 'NONE' 'NOT_APPLICABLE' 0)
[void](Test-Plan 'play clicks PLAY' (New-BootState -Mode 'play') 'EXECUTE_PRIMITIVE' 'TBG-BOOT-14' 'CLICK_LAUNCHER_PLAY' 'RESUME_CANDIDATE' 0 -ExpAllowed $false -ExpHold $false)
[void](Test-Plan 'continue clicks CONTINUE' (New-BootState -Mode 'continue') 'EXECUTE_PRIMITIVE' 'TBG-BOOT-13' 'CLICK_LAUNCHER_CONTINUE' 'RESUME_CANDIDATE' 0)
[void](Test-Plan 'attempts exhausted holds for operator' (New-BootState -Attempts 2 -MaxAttempts 2) 'CLICK_UNVERIFIED_HOLD' 'TBG-BOOT-15' 'NONE' 'NOT_APPLICABLE' 2 -ExpHold $true -ExpAllowed $false)
[void](Test-Plan 'operator not idle yields without effect' (New-BootState -ObsIdle 500) 'WAIT_FOR_3000MS_IDLE' 'TBG-BOOT-14' 'NONE' 'WAIT_FOR_3000MS_IDLE' 0 -ExpAllowed $false -ExpYield $true -ExpCandidate 'CLICK_LAUNCHER_PLAY')
[void](Test-Plan 'operator input epoch change yields' (New-BootState -Epoch 8 -Prior 7) 'YIELD_OPERATOR_INPUT' 'TBG-BOOT-14' 'NONE' 'YIELD_OPERATOR_INPUT' 0 -ExpAllowed $false -ExpYield $true -ExpCandidate 'CLICK_LAUNCHER_PLAY')
[void](Test-Plan 'goal set without computer use holds' (New-BootState -Safe $true -Authorizes $false) 'HOLD_GOAL_SET_DOES_NOT_AUTHORIZE_COMPUTER_USE' 'TBG-BOOT-05' 'NONE' 'HOLD_GOAL_SET_DOES_NOT_AUTHORIZE_COMPUTER_USE' 2 -ExpHold $true)
[void](Test-Plan 'target pid mismatch holds' (New-BootState -Safe $true -FgPid 1 -IntPid 2) 'HOLD_TARGET_MISMATCH' 'TBG-BOOT-05' 'NONE' 'HOLD_TARGET_MISMATCH' 2 -ExpHold $true)
[void](Test-Plan 'stale observation holds' (New-BootState -Safe $true -Now 100000 -Sampled 900) 'HOLD_STALE_OR_INVALID_PROBE' 'TBG-BOOT-05' 'NONE' 'HOLD_STALE_OR_INVALID_PROBE' 2 -ExpHold $true)
[void](Test-Plan 'missing observed game context holds' (New-BootState -Safe $true -NoObserved $true) 'HOLD_GAME_CONTEXT_REQUIRED' 'TBG-BOOT-05' 'NONE' 'HOLD_GAME_CONTEXT_REQUIRED' 2 -ExpHold $true)
[void](Test-Plan 'missing observed UI evidence holds' (New-BootState -Safe $true -OmitObservedUi $true) 'HOLD_UI_AFFORDANCE_REQUIRED' 'TBG-BOOT-05' 'NONE' 'HOLD_UI_AFFORDANCE_REQUIRED' 2 -ExpHold $true)
[void](Test-Plan 'observed disabled UI holds' (New-BootState -Safe $true -ObservedControlState 'DISABLED') 'HOLD_UI_CONTROL_DISABLED' 'TBG-BOOT-05' 'NONE' 'HOLD_UI_CONTROL_DISABLED' 2 -ExpHold $true)
[void](Test-Plan 'observed UI not from current screen holds' (New-BootState -Safe $true -ObservedFromScreen $false) 'HOLD_UI_AFFORDANCE_REQUIRED' 'TBG-BOOT-05' 'NONE' 'HOLD_UI_AFFORDANCE_REQUIRED' 2 -ExpHold $true)
[void](Test-Plan 'observed battle activity yields' (New-BootState -Safe $true -ObservedBattle $true) 'YIELD_OPERATOR_IN_PROGRESS' 'TBG-BOOT-05' 'NONE' 'YIELD_OPERATOR_IN_PROGRESS' 0 -ExpYield $true -ExpCandidate 'CLICK_SAFE_MODE_NO')
[void](Test-Plan 'observed dialogue activity yields' (New-BootState -Safe $true -ObservedDialogue $true) 'YIELD_OPERATOR_DIALOGUE_ACTIVE' 'TBG-BOOT-05' 'NONE' 'YIELD_OPERATOR_DIALOGUE_ACTIVE' 0 -ExpYield $true -ExpCandidate 'CLICK_SAFE_MODE_NO')
[void](Test-Plan 'invalid schema holds' (New-BootState -Schema 'tbg.boot-state/v0') 'HOLD_INVALID_STATE' 'TBG-BOOT-00' 'NONE' 'NOT_APPLICABLE' 1 -ExpHold $true)
$badModeState = Convert-StateToObject (New-BootState)
$badModeState.mode = 'supervisor'
$badMode = Get-TbgBootPlanDecision -State $badModeState
Add-Check 'invalid mode holds with exit 1' (($badMode.state -eq 'HOLD_INVALID_STATE') -and ($badMode.ruleId -eq 'TBG-BOOT-00') -and ([int]$badMode.exitCode -eq 1))

$matchDecision = Get-TbgBootPlanDecision -State (Convert-StateToObject (New-BootState -Safe $true -Shadow 'CLICK_SAFE_MODE_NO'))
Add-Check 'shadow parity MATCH against recorded manual click' ($matchDecision.shadowParity -eq 'MATCH')
$mismatchDecision = Get-TbgBootPlanDecision -State (Convert-StateToObject (New-BootState -Safe $true -Shadow 'CLICK_CAUTION_CONFIRM'))
Add-Check 'shadow parity MISMATCH against different manual click' ($mismatchDecision.shadowParity -eq 'MISMATCH')
$noShadowDecision = Get-TbgBootPlanDecision -State (Convert-StateToObject (New-BootState))
Add-Check 'shadow parity NOT_RUN without baseline' ($noShadowDecision.shadowParity -eq 'NOT_RUN')
Add-Check 'decision provenance seed is deterministic code' (($noShadowDecision.provenance.actorAuthority -eq 'DETERMINISTIC_CODE') -and ($noShadowDecision.provenance.ruleId -eq 'TBG-BOOT-14') -and ([string]$noShadowDecision.provenance.inputDigest -match '^[0-9a-f]{64}$'))
Add-Check 'decision input digest is stable across runs' ($noShadowDecision.inputDigest -eq (Get-TbgBootPlanDecision -State (Convert-StateToObject (New-BootState))).inputDigest)

# ---------- Provenance library and CLI ----------
$provLibLedger = Join-Path $workDir 'prov-lib.jsonl'
$p1 = New-TbgProvenanceRecord -ParentRef 'selftest' -Lifecycle 'launcher-start' -Stage 'boot-decision' -RuleId 'TBG-BOOT-05' -InputDigest ('a' * 64) -Decision 'EXECUTE_PRIMITIVE' -ShadowParity 'MATCH' -PrevRecordDigest 'GENESIS'
[void](Add-TbgProvenanceRecord -Record $p1 -LedgerPath $provLibLedger)
$p2 = New-TbgProvenanceRecord -ParentRef 'selftest' -Lifecycle 'launcher-start' -Stage 'boot-decision' -RuleId 'TBG-BOOT-14' -InputDigest ('b' * 64) -Decision 'EXECUTE_PRIMITIVE' -PrevRecordDigest (Get-TbgProvenanceLedgerTail $provLibLedger)
[void](Add-TbgProvenanceRecord -Record $p2 -LedgerPath $provLibLedger)
Add-Check 'provenance chain starts at GENESIS' ($p1.prevRecordDigest -eq 'GENESIS')
Add-Check 'provenance record digest is 64 hex' ([string]$p1.recordDigest -match '^[0-9a-f]{64}$')
Add-Check 'provenance second record links to first digest' ($p2.prevRecordDigest -eq $p1.recordDigest)
$verifyLib = Test-TbgProvenanceChain -LedgerPath $provLibLedger
Add-Check 'provenance library verify valid (2 records)' (($verifyLib.valid -eq $true) -and ([int]$verifyLib.records -eq 2))
$badAuthority = $false
try { [void](New-TbgProvenanceRecord -ParentRef 'selftest' -Lifecycle 'x' -Stage 'y' -RuleId 'z' -InputDigest ('c' * 64) -Decision 'd' -ActorAuthority 'AGENT_VIBES') } catch { $badAuthority = $true }
Add-Check 'provenance library rejects unknown actor authority' $badAuthority
$badDigest = $false
try { [void](New-TbgProvenanceRecord -ParentRef 'selftest' -Lifecycle 'x' -Stage 'y' -RuleId 'z' -InputDigest 'not-a-digest' -Decision 'd') } catch { $badDigest = $true }
Add-Check 'provenance library rejects non-hex input digest' $badDigest

$provCliLedger = Join-Path $workDir 'prov-cli.jsonl'
$provInput1 = ([ordered]@{
        schema = 'tbg.lifecycle-provenance.input/v1'; parentRef = 'selftest'; lifecycle = 'boot-lifecycle'; stage = 'boot-decision'; ruleId = 'TBG-BOOT-05'; ruleVersion = '1.0.0'
        decision = 'EXECUTE_PRIMITIVE'; actorAuthority = 'DETERMINISTIC_CODE'; baseline = 'MANUAL_AGENT'; shadowParity = 'MATCH'
        effect = 'ONE_BOUNDED_CLICK_CANDIDATE_NOT_EXECUTED'; readbackStatus = 'NOT_OBSERVED'; proofCeiling = 'SOURCE_LEVEL'
        evidenceRefs = @('TBG-BOOT-05'); input = [ordered]@{ mode = 'play'; dialogs = [ordered]@{ safeMode = $true } }
    } | ConvertTo-Json -Depth 8)
$r1 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1' -StdinText $provInput1 -CliArgs @('record', '-LedgerPath', $provCliLedger)
Add-Check 'provenance CLI record exit 0' ($r1.Code -eq 0) "exit=$($r1.Code) raw=$($r1.Raw)"
Add-Check 'provenance CLI record prev GENESIS' ((Get-F (Get-F $r1.Json 'record') 'prevRecordDigest') -eq 'GENESIS')
Add-Check 'provenance CLI record output has digest' ([string](Get-F (Get-F $r1.Json 'record') 'recordDigest') -match '^[0-9a-f]{64}$')
$provInput2 = ([ordered]@{
        schema = 'tbg.lifecycle-provenance.input/v1'; parentRef = 'selftest'; lifecycle = 'boot-lifecycle'; stage = 'boot-decision'; ruleId = 'TBG-BOOT-14'
        decision = 'EXECUTE_PRIMITIVE'; evidenceRefs = @('TBG-BOOT-14'); input = [ordered]@{ mode = 'play'; dialogs = [ordered]@{ safeMode = $false } }
    } | ConvertTo-Json -Depth 8)
$r2 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1' -StdinText $provInput2 -CliArgs @('record', '-LedgerPath', $provCliLedger)
Add-Check 'provenance CLI second record links to first' ((Get-F (Get-F $r2.Json 'record') 'prevRecordDigest') -eq (Get-F (Get-F $r1.Json 'record') 'recordDigest'))
$provVerify = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1' -CliArgs @('verify', '-LedgerPath', $provCliLedger)
Add-Check 'provenance CLI verify valid exit 0' (($provVerify.Code -eq 0) -and ((Get-F $provVerify.Json 'valid') -eq $true) -and ([int](Get-F $provVerify.Json 'records') -eq 2))
$provForbidden = ([ordered]@{ schema = 'tbg.lifecycle-provenance.input/v1'; parentRef = 'selftest'; lifecycle = 'x'; stage = 'y'; ruleId = 'TBG-BOOT-05'; decision = 'd'; rawUiText = 'clicked the button'; inputDigest = ('d' * 64) } | ConvertTo-Json -Depth 5)
$rForbidden = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1' -StdinText $provForbidden -CliArgs @('record', '-LedgerPath', $provCliLedger)
Add-Check 'provenance CLI rejects raw UI text field' (($rForbidden.Code -eq 1) -and (Test-Contains $rForbidden.Raw 'rawUiText'))
$provUnknown = ([ordered]@{ schema = 'tbg.lifecycle-provenance.input/v1'; parentRef = 'selftest'; lifecycle = 'x'; stage = 'y'; ruleId = 'TBG-BOOT-05'; decision = 'd'; extraField = 'nope'; inputDigest = ('d' * 64) } | ConvertTo-Json -Depth 5)
$rUnknown = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1' -StdinText $provUnknown -CliArgs @('record', '-LedgerPath', $provCliLedger)
Add-Check 'provenance CLI rejects unknown input field' ($rUnknown.Code -eq 1)
$linesBefore = @(Get-Content -LiteralPath $provCliLedger -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$tamperedRecord = $linesBefore[0] | ConvertFrom-Json
$tamperedRecord.decision = 'TAMPERED'
$tamperedLine = ($tamperedRecord | ConvertTo-Json -Compress -Depth 8)
$newLines = @($tamperedLine) + @($linesBefore[1..($linesBefore.Count - 1)])
[IO.File]::WriteAllText($provCliLedger, (($newLines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
$provTampered = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1' -CliArgs @('verify', '-LedgerPath', $provCliLedger)
Add-Check 'provenance CLI verify detects tampered record (exit 2)' (($provTampered.Code -eq 2) -and ((Get-F $provTampered.Json 'valid') -eq $false))

# ---------- Boot plan CLI + provenance record ----------
$bootProvLedger = Join-Path $workDir 'boot-prov.jsonl'
$safeStateJson = (New-BootState -Safe $true | ConvertTo-Json -Depth 10 -Compress)
$bp1 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgBootPlan.ps1' -StdinText $safeStateJson -CliArgs @('-RecordProvenance', '-ProvenanceLedgerPath', $bootProvLedger)
Add-Check 'boot plan CLI safe mode exit 0' (($bp1.Code -eq 0) -and ((Get-F $bp1.Json 'ruleId') -eq 'TBG-BOOT-05') -and ((Get-F $bp1.Json 'primitive') -eq 'CLICK_SAFE_MODE_NO'))
Add-Check 'boot plan CLI records provenance with GENESIS link' ((Get-F (Get-F $bp1.Json 'provenanceRecord') 'prevRecordDigest') -eq 'GENESIS')
Add-Check 'boot plan CLI provenance record digest present' ([string](Get-F (Get-F $bp1.Json 'provenanceRecord') 'recordDigest') -match '^[0-9a-f]{64}$')
$bpBootLedgerCheck = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgLifecycleProvenance.ps1' -CliArgs @('verify', '-LedgerPath', $bootProvLedger)
Add-Check 'boot plan provenance ledger verifies valid' (($bpBootLedgerCheck.Code -eq 0) -and ((Get-F $bpBootLedgerCheck.Json 'valid') -eq $true))
$runStateJson = (New-BootState -Running $true | ConvertTo-Json -Depth 10 -Compress)
$bp2 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgBootPlan.ps1' -StdinText $runStateJson
Add-Check 'boot plan CLI hold exits 2' (($bp2.Code -eq 2) -and ((Get-F $bp2.Json 'state') -eq 'BLOCKED_GAME_RUNNING') -and ((Get-F $bp2.Json 'primitive') -eq 'NONE'))
$bp3 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgBootPlan.ps1' -StdinText 'not json'
Add-Check 'boot plan CLI invalid JSON exits 1' (($bp3.Code -eq 1) -and ((Get-F $bp3.Json 'state') -eq 'HOLD_INVALID_STATE'))

# ---------- Strangler CLI ----------
$strLedger = Join-Path $workDir 'strangler.jsonl'
$close0 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -CliArgs @('close', '-SprintId', 'sprint-selftest', '-LedgerPath', $strLedger)
Add-Check 'strangler close refuses unannotated sprint (exit 3)' (($close0.Code -eq 3) -and ((Get-F $close0.Json 'state') -eq 'STRANGLER_ANNOTATION_MISSING') -and ((Get-F $close0.Json 'allowed') -eq $false))

function New-StranglerEvent {
    param([string]$Sprint, [string]$Kind = 'OBSERVED', [string]$Mechanism = '', [string]$Maturity = 'CODED', [string]$Judgment = 'DETERMINISTIC_CODE', [string]$Lifecycle = 'launcher-dialogs', [string[]]$Evidence = @(), $Tokens = 'NULL', [string]$Shadow = 'NOT_APPLICABLE', [int]$Frequency = 1)
    $ev = [ordered]@{ schema = 'tbg.workflow-strangler-event/v1'; sprintId = $Sprint; lifecycle = $Lifecycle; kind = $Kind }
    if ($Kind -eq 'OBSERVED') {
        $ev['mechanismId'] = $Mechanism
        $ev['title'] = "Mechanism $Mechanism"
        $ev['judgmentClass'] = $Judgment
        $ev['maturity'] = $Maturity
        $ev['frequency'] = $Frequency
        $ev['tokensMeasured'] = if ($Tokens -eq 'NULL') { $null } else { [long]$Tokens }
        $ev['baseline'] = 'MANUAL_AGENT'
        $ev['shadowParity'] = $Shadow
        $ev['evidenceRefs'] = @($Evidence)
    }
    return ($ev | ConvertTo-Json -Depth 8 -Compress)
}
$noOpp = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText (New-StranglerEvent -Sprint 'sprint-selftest' -Kind 'NO_OPPORTUNITY' -Lifecycle 'governance') -CliArgs @('record', '-LedgerPath', $strLedger)
Add-Check 'strangler records NO_OPPORTUNITY event' (($noOpp.Code -eq 0) -and ((Get-F (Get-F $noOpp.Json 'event') 'kind') -eq 'NO_OPPORTUNITY'))
$close1 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -CliArgs @('close', '-SprintId', 'sprint-selftest', '-LedgerPath', $strLedger)
Add-Check 'strangler close allows annotated sprint' (($close1.Code -eq 0) -and ((Get-F $close1.Json 'state') -eq 'SPRINT_CLOSEOUT_ANNOTATED') -and ((Get-F $close1.Json 'annotations') -eq 1))

$chainSpecs = @(
    @{ m = 'boot-safe-mode-click'; mat = 'OBSERVED'; ev = @(); shadow = 'NOT_APPLICABLE' },
    @{ m = 'boot-safe-mode-click'; mat = 'CODED'; ev = @('scripts/tbg/TbgBootPlanner.ps1'); shadow = 'NOT_APPLICABLE' },
    @{ m = 'boot-safe-mode-click'; mat = 'TESTED'; ev = @('scripts/tbg/Test-TbgStranglerBootProvenance.ps1'); shadow = 'NOT_APPLICABLE' },
    @{ m = 'boot-safe-mode-click'; mat = 'SHADOW_PARITY'; ev = @('docs/conventions/boot-lifecycle.md'); shadow = 'MATCH' },
    @{ m = 'boot-safe-mode-click'; mat = 'HOST_CERTIFIED'; ev = @('artifacts/latest/twelfth-gear/route.result.json'); shadow = 'MATCH' },
    @{ m = 'boot-safe-mode-click'; mat = 'CUTOVER_APPROVED'; ev = @('docs/conventions/boot-lifecycle.md'); shadow = 'MATCH' }
)
$recordOk = $true
foreach ($spec in $chainSpecs) {
    $evJson = New-StranglerEvent -Sprint 'sprint-selftest' -Mechanism $spec.m -Maturity $spec.mat -Evidence $spec.ev -Shadow $spec.shadow -Frequency 3
    $res = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText $evJson -CliArgs @('record', '-LedgerPath', $strLedger)
    if ($res.Code -ne 0) { $recordOk = $false }
}
Add-Check 'strangler records full promotion ladder' $recordOk
$eval1 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -CliArgs @('evaluate', '-LedgerPath', $strLedger)
$mech = Get-F (Get-F $eval1.Json 'mechanisms') 'boot-safe-mode-click'
Add-Check 'strangler evaluate ladder PASS exit 0' (($eval1.Code -eq 0) -and ((Get-F $eval1.Json 'verdict') -eq 'PASS'))
Add-Check 'strangler evaluate shows CUTOVER_APPROVED' ((Get-F $mech 'maxMaturity') -eq 'CUTOVER_APPROVED')
Add-Check 'strangler evaluate counts shadow parity checks' ([int](Get-F $mech 'shadowChecks') -eq 3) "shadowChecks=$(Get-F $mech 'shadowChecks')"
Add-Check 'strangler evaluate token unknown is not zero' (([int](Get-F $eval1.Json 'tokensUnknownCount') -eq 6) -and ([int](Get-F $eval1.Json 'tokensMeasuredTotal') -eq 0)) "unknown=$(Get-F $eval1.Json 'tokensUnknownCount') total=$(Get-F $eval1.Json 'tokensMeasuredTotal')"
Add-Check 'strangler evaluate mechanism not yet recurrence' (-not (@(Get-F $eval1.Json 'recurrence') -contains 'boot-safe-mode-click'))

$recSprint2 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText (New-StranglerEvent -Sprint 'sprint-selftest-2' -Mechanism 'boot-safe-mode-click' -Maturity 'CODED' -Evidence @('scripts/tbg/TbgBootPlanner.ps1')) -CliArgs @('record', '-LedgerPath', $strLedger)
Add-Check 'strangler records second sprint annotation' ($recSprint2.Code -eq 0)
$eval2 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -CliArgs @('evaluate', '-LedgerPath', $strLedger)
Add-Check 'strangler evaluate detects recurrence across sprints' (@(Get-F $eval2.Json 'recurrence') -contains 'boot-safe-mode-click')
$forbiddenEvent = '{"schema":"tbg.workflow-strangler-event/v1","sprintId":"sprint-x","lifecycle":"governance","kind":"NO_OPPORTUNITY","screenshot":"base64"}'
$strForbidden = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText $forbiddenEvent -CliArgs @('record', '-LedgerPath', $strLedger)
Add-Check 'strangler rejects raw screenshot field' (($strForbidden.Code -eq 1) -and (Test-Contains $strForbidden.Raw 'screenshot'))
$noEvidence = New-StranglerEvent -Sprint 'sprint-selftest' -Mechanism 'no-evidence-mech' -Maturity 'TESTED' -Evidence @()
$strNoEvidence = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText $noEvidence -CliArgs @('record', '-LedgerPath', $strLedger)
Add-Check 'strangler rejects maturity beyond OBSERVED without evidence' ($strNoEvidence.Code -eq 1)
$badEvent = '{"schema":"tbg.workflow-strangler-event/v1","sprintId":"sprint-x","lifecycle":"governance","kind":"OBSERVED","mechanismId":"m1","title":"t","judgmentClass":"VIBES","maturity":"CODED","evidenceRefs":["a"]}'
$strBadClass = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText $badEvent -CliArgs @('record', '-LedgerPath', $strLedger)
Add-Check 'strangler rejects unknown judgment class' ($strBadClass.Code -eq 1)

$violLedger = Join-Path $workDir 'strangler-violation.jsonl'
$violSkip = New-StranglerEvent -Sprint 'sprint-viol' -Mechanism 'skip-mech' -Maturity 'SHADOW_PARITY' -Evidence @('docs/conventions/boot-lifecycle.md') -Shadow 'MATCH'
$v1 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText $violSkip -CliArgs @('record', '-LedgerPath', $violLedger)
$violCutover = New-StranglerEvent -Sprint 'sprint-viol' -Mechanism 'skip-mech' -Maturity 'CUTOVER_APPROVED' -Evidence @('docs/conventions/boot-lifecycle.md')
$v2 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText $violCutover -CliArgs @('record', '-LedgerPath', $violLedger)
Add-Check 'strangler violation fixture records accepted structurally' (($v1.Code -eq 0) -and ($v2.Code -eq 0))
$evalViol = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -CliArgs @('evaluate', '-LedgerPath', $violLedger)
Add-Check 'strangler evaluate catches skipped promotion rungs (exit 2)' (($evalViol.Code -eq 2) -and ((Get-F $evalViol.Json 'verdict') -eq 'VIOLATIONS') -and (@(Get-F $evalViol.Json 'violations').Count -ge 2)) "exit=$($evalViol.Code) errors=$(@(Get-F $evalViol.Json 'violations').Count)"
$tokLedger = Join-Path $workDir 'strangler-tokens.jsonl'
$tokEv = New-StranglerEvent -Sprint 'sprint-tok' -Mechanism 'tok-mech' -Maturity 'CODED' -Evidence @('scripts/tbg/TbgBootPlanner.ps1') -Tokens 120
$t1 = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -StdinText $tokEv -CliArgs @('record', '-LedgerPath', $tokLedger)
$evalTok = Invoke-ChildPwsh -ScriptRelative 'scripts/tbg/Invoke-TbgWorkflowStrangler.ps1' -CliArgs @('evaluate', '-LedgerPath', $tokLedger)
Add-Check 'strangler reports measured tokens' (($t1.Code -eq 0) -and ([int](Get-F $evalTok.Json 'tokensMeasuredTotal') -eq 120) -and ([int](Get-F $evalTok.Json 'tokensUnknownCount') -eq 0))

# ---------- Optional local witness: Twelfth-Gear route artifact ----------
$routeInfo = $null
$routePath = Resolve-RepoPath 'artifacts/latest/twelfth-gear/route.result.json'
if (Test-Path -LiteralPath $routePath -PathType Leaf) {
    try {
        $routeInfo = Get-Content -LiteralPath $routePath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        Add-Check 'Twelfth-Gear route witness reports 0 model tokens' (([int](Get-F $routeInfo 'model_tokens') -eq 0) -and -not [string]::IsNullOrWhiteSpace([string](Get-F $routeInfo 'mode'))) "mode=$(Get-F $routeInfo 'mode')"
    }
    catch { Add-Check 'Twelfth-Gear route witness parses' $false }
}

# ---------- Result ----------
$failures = @($script:Checks | Where-Object { -not $_.passed })
$result = [ordered]@{
    schema       = 'tbg.strangler-governance.result.v1'
    verdict      = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
    checkedUtc   = (Get-Date).ToUniversalTime().ToString('o')
    total        = $script:Checks.Count
    passed       = $script:Checks.Count - $failures.Count
    failed       = $failures.Count
    failures     = @($failures | ForEach-Object { [ordered]@{ name = $_.name; detail = $_.detail } })
    twelfthGear  = $routeInfo
    proofCeiling = 'SOURCE_LEVEL_POLICY_STATIC_TESTS_AND_CLI_FIXTURES_NOT_LIVE_HOST_CERTIFICATION'
}
$resultDir = Resolve-RepoPath 'artifacts/latest/strangler-governance'
if (-not (Test-Path -LiteralPath $resultDir)) { New-Item -ItemType Directory -Force -Path $resultDir | Out-Null }
$resultPath = Join-Path $resultDir 'strangler-governance.result.json'
[IO.File]::WriteAllText($resultPath, (($result | ConvertTo-Json -Depth 10) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
if (Test-Path -LiteralPath $workDir) { Remove-Item -LiteralPath $workDir -Recurse -Force }
Write-Output ("strangler-governance: {0} passed={1} failed={2} total={3}" -f $result.verdict, $result.passed, $result.failed, $result.total)
foreach ($f in $failures) { Write-Output ("FAIL: {0} ({1})" -f $f.name, $f.detail) }
if ($failures.Count -gt 0) { exit 1 }
exit 0
