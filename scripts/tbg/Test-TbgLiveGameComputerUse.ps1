# Static validator for docs/conventions/live-game-computer-use.md and its contract,
# plus a truth table over the save-verified close preconditions (save verified, 3000 ms idle, safe screen).
# Read-only: no game, process, save, or network mutation.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$OutputPath = 'artifacts/latest/live-game-computer-use/live-game-computer-use.result.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
if (-not [IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath = Join-Path $RepoRoot $OutputPath
}

$failures = [System.Collections.Generic.List[string]]::new()
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }

function Get-Text([string]$RelativePath) {
    $path = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Add-Failure "missing file $RelativePath"; return $null }
    return Get-Content -LiteralPath $path -Raw
}
function Require-Match([string]$Label, [AllowNull()][string]$Text, [string]$Pattern) {
    if ($null -eq $Text) { return }
    if ($Text -match $Pattern) { Add-Pass $Label } else { Add-Failure "$Label missing $Pattern" }
}
function Get-SaveCloseDecision([bool]$Saved, [bool]$Idle, [bool]$Safe) {
    if (-not $Safe) { return 'HOLD_OPERATOR_IN_PROGRESS' }
    if (-not $Idle) { return 'HOLD_OPERATOR_NOT_IDLE' }
    if (-not $Saved) { return 'HOLD_RELOAD_SAVE_REQUIRED' }
    return 'ALLOW_SAVE_VERIFIED_CLOSE'
}
function Get-RestartDecision([bool]$Saved, [bool]$Idle, [bool]$Safe) {
    if (-not $Safe) { return 'HOLD_OPERATOR_IN_PROGRESS' }
    if (-not $Idle) { return 'HOLD_OPERATOR_NOT_IDLE' }
    if (-not $Saved) { return 'HOLD_RELOAD_SAVE_REQUIRED' }
    return 'ALLOW_RESTART_LOAD_LATEST_MODS'
}

$docPath = 'docs/conventions/live-game-computer-use.md'
$contractPath = '.tbg/workflows/live-game-computer-use.contract.json'
$doc = Get-Text $docPath
$contractRaw = Get-Text $contractPath
$contract = $null
if ($null -ne $contractRaw) {
    try { $contract = $contractRaw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure "invalid JSON $contractPath" }
}
$agents = Get-Text 'AGENTS.md'
$entryDoc = Get-Text 'docs/conventions/execution-entry-points.md'
$entryContractRaw = Get-Text '.tbg/workflows/execution-entry-points.contract.json'

Require-Match 'doc governs computer use in an existing Bannerlord session' $doc 'computer use inside an existing Bannerlord session'
Require-Match 'doc covers all life cycles' $doc 'all life cycles'
Require-Match 'doc names the save-verified close hold states' $doc 'HOLD_OPERATOR_NOT_IDLE'
Require-Match 'doc names the 3000 ms idle signal' $doc '3000 ms'
Require-Match 'doc states no human authorization file and no goal-set gate' $doc 'no human authorization file and no goal-set gate'
if ($doc -match 'TBG_AI_AUTHORED_Reload_') { Add-Failure 'doc still describes the mod auto-save close fallback' } else { Add-Pass 'doc retires the mod auto-save close fallback' }
Require-Match 'doc names the resume pointer' $doc 'BlacksmithGuild_ResumeSave\.json'
Require-Match 'doc states a stale status file is unknown' $doc 'stale status file is unknown'
Require-Match 'doc names the operator own fresh save' $doc "operator's own fresh save"
Require-Match 'doc names ForgeStop for permitted restart' $doc 'ForgeStop\.cmd'
Require-Match 'doc keeps launcher checkbox authority' $doc 'LauncherData\.xml'
Require-Match 'doc names its contract' $doc 'live-game-computer-use\.contract\.json'
Require-Match 'doc yields during operator in-progress game activity' $doc 'YIELD_OPERATOR_IN_PROGRESS'
Require-Match 'doc yields during dialogue and names dialogue yield' $doc 'YIELD_OPERATOR_DIALOGUE_ACTIVE'
Require-Match 'doc lets operator finish a battle' $doc 'finish the battle'
Require-Match 'doc forbids clicking disabled or grayed controls' $doc 'disabled or grayed-out'
Require-Match 'doc forbids NPC dialogue option selection' $doc 'Never select an NPC dialogue option'
Require-Match 'doc names bottom-left ellipsis and Leave affordances' $doc 'bottom-left ellipsis'
Require-Match 'doc records disabled Save And Exit during conversation' $doc 'Save And Exit'
Require-Match 'doc names UI disabled hold' $doc 'HOLD_UI_CONTROL_DISABLED'
Require-Match 'doc names dialogue-option hold' $doc 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED'
Require-Match 'doc names save-verified close primitive' $doc 'SAVE_VERIFIED_CLOSE'
Require-Match 'doc names ForgeReload save-verified close entry' $doc 'ForgeReload\.cmd'
Require-Match 'doc names operator save hold' $doc 'HOLD_RELOAD_SAVE_REQUIRED'
if ($doc -match 'Authorize-TbgRestart') { Add-Failure 'doc still requires human restart authorization' } else { Add-Pass 'doc retires human restart authorization' }
if ($doc -match 'goal set includes restart') { Add-Failure 'doc still has the goal-set restart gate' } else { Add-Pass 'doc drops the goal-set gate' }

if ($contract) {
    if ($contract.schema -eq 'tbg.live-game-computer-use.contract.v1') { Add-Pass 'contract schema' } else { Add-Failure 'contract schema' }
    if ([string]$contract.authority -eq $docPath) { Add-Pass 'contract points to doc' } else { Add-Failure 'contract points to doc' }
    if ($contract.computerUse.allowedInsideExistingSession -eq $true) { Add-Pass 'contract allows computer use inside an existing session' } else { Add-Failure 'contract allows computer use inside an existing session' }
    $lifecycleIds = @($contract.computerUse.lifecycles | ForEach-Object { [string]$_.id })
    $expectedLifecycles = @('launcher-dialogs', 'main-menu-new-campaign', 'character-creation', 'campaign-map', 'menus-dialogs')
    $missingLifecycles = @($expectedLifecycles | Where-Object { $lifecycleIds -notcontains $_ })
    if ($missingLifecycles.Count -eq 0) { Add-Pass 'contract covers all life cycles' } else { Add-Failure "contract life cycles missing $($missingLifecycles -join ', ')" }
    $allAllowed = @($contract.computerUse.lifecycles | Where-Object { $_.allowed -ne $true }).Count -eq 0
    if ($allAllowed) { Add-Pass 'contract allows computer use in every listed life cycle' } else { Add-Failure 'contract allows computer use in every listed life cycle' }
    if (@($contract.computerUse.stillForbidden).Count -ge 3) { Add-Pass 'contract keeps forbidden actions' } else { Add-Failure 'contract keeps forbidden actions' }
    if ($contract.restartGate.requiresAll -eq $true) { Add-Pass 'restart gate requires all preconditions' } else { Add-Failure 'restart gate requires all preconditions' }
    $preconditionIds = @($contract.restartGate.preconditions | ForEach-Object { [string]$_.id })
    if (($preconditionIds -join ',') -eq 'operator-idle,safe-game-screen,save-verified') { Add-Pass 'restart gate preconditions' } else { Add-Failure "restart gate preconditions got $($preconditionIds -join ',')" }
    if ($contract.restartGate.noHumanAuthorizationFile -eq $true -and $contract.restartGate.noGoalSetGate -eq $true) { Add-Pass 'restart gate drops human authorization and goal-set gate' } else { Add-Failure 'restart gate drops human authorization and goal-set gate' }
    if ([string]$contract.restartGate.allowedState -eq 'ALLOW_RESTART_LOAD_LATEST_MODS') { Add-Pass 'restart gate allowed state' } else { Add-Failure 'restart gate allowed state' }
    if (@($contract.restartGate.forbiddenWhenHeld).Count -ge 3) { Add-Pass 'restart gate lists forbidden actions while held' } else { Add-Failure 'restart gate lists forbidden actions while held' }
    if ([string]$contract.crossReferences.executionEntryPoints -eq '.tbg/workflows/execution-entry-points.contract.json') { Add-Pass 'contract cross-references execution entry points' } else { Add-Failure 'contract cross-references execution entry points' }
    $forbiddenText = @($contract.computerUse.stillForbidden) -join ' '
    if ($forbiddenText -match 'battle' -and $forbiddenText -match 'NPC dialogue option' -and $forbiddenText -match 'grayed-out') { Add-Pass 'contract forbids in-progress input, dialogue options, and disabled-control clicks' } else { Add-Failure 'contract forbids in-progress input, dialogue options, and disabled-control clicks' }
    $op = $contract.operatorInProgressPolicy
    if ($null -ne $op -and [string]$op.schema -eq 'tbg.live-game-operator-progress-policy/v1') { Add-Pass 'contract has operatorInProgressPolicy' } else { Add-Failure 'contract has operatorInProgressPolicy' }
    if ($null -ne $op -and (@($op.yieldStates) -contains 'YIELD_OPERATOR_IN_PROGRESS') -and (@($op.yieldStates) -contains 'YIELD_OPERATOR_DIALOGUE_ACTIVE')) { Add-Pass 'operator progress policy yields for battle and dialogue' } else { Add-Failure 'operator progress policy yields for battle and dialogue' }
    if ($null -ne $op -and ([string]$op.battleRule -match 'finish') -and ([string]$op.dialogueRule -match 'Never choose an NPC dialogue option') -and ([string]$op.dialogueRule -match 'Save And Exit')) { Add-Pass 'operator progress policy battle rule and dialogue rule' } else { Add-Failure 'operator progress policy battle rule and dialogue rule' }
    if ($null -ne $op -and (@($op.lifecycleSafeActivities.'campaign-map') -contains 'CAMPAIGN_MAP') -and (@($op.lifecycleSafeActivities.'menus-dialogs') -contains 'SAVE_DIALOG')) { Add-Pass 'operator progress policy maps safe activities per lifecycle' } else { Add-Failure 'operator progress policy maps safe activities per lifecycle' }
    $ui = $contract.uiAffordancePolicy
    if ($null -ne $ui -and [string]$ui.schema -eq 'tbg.live-game-ui-affordance-policy/v1') { Add-Pass 'contract has uiAffordancePolicy' } else { Add-Failure 'contract has uiAffordancePolicy' }
    if ($null -ne $ui -and (@($ui.requiredFields) -contains 'observedFromCurrentScreen') -and [string]$ui.enabledState -eq 'enabled' -and (@($ui.disabledStates) -contains 'grayed_out')) { Add-Pass 'UI affordance policy requires current-screen enabled state and rejects grayed controls' } else { Add-Failure 'UI affordance policy requires current-screen enabled state and rejects grayed controls' }
    if ($null -ne $ui -and (@($ui.dialogueActionKinds) -contains 'DIALOGUE_OPTION') -and (@($ui.holdStates) -contains 'HOLD_OPERATOR_DIALOGUE_ACTION_DENIED') -and ([string]$ui.rule -match 'Leave') -and ([string]$ui.rule -match 'ellipsis')) { Add-Pass 'UI affordance policy forbids dialogue options and prefers named Leave/ellipsis controls' } else { Add-Failure 'UI affordance policy forbids dialogue options and prefers named Leave/ellipsis controls' }
    if ($null -ne $contract.interoperabilityEnforcement -and (@($contract.interoperabilityEnforcement.yieldStates) -contains 'YIELD_OPERATOR_IN_PROGRESS') -and (@($contract.interoperabilityEnforcement.holdStates) -contains 'HOLD_UI_CONTROL_DISABLED')) { Add-Pass 'interoperability enforcement lists new yields and holds' } else { Add-Failure 'interoperability enforcement lists new yields and holds' }
    $svc = $contract.saveVerifiedClose
    if ($null -ne $svc -and [string]$svc.schema -eq 'tbg.live-game-save-verified-close-policy/v3' -and [string]$svc.primitive -eq 'SAVE_VERIFIED_CLOSE' -and (@($svc.entryPoints) -contains 'ForgeReload.cmd') -and [string]$svc.lifecycles -eq 'all') { Add-Pass 'save-verified close policy binds ForgeReload entry, primitive, and all lifecycles' } else { Add-Failure 'save-verified close policy binds ForgeReload entry, primitive, and all lifecycles' }
    $svcPre = (@($svc.preconditions) -join ' ')
    $svcClose = (@($svc.closeMethods) -join ' ')
    if ($null -ne $svc -and $svcPre -match 'battle/mission must complete' -and $svcPre -match 'NEW automation-authored save' -and $svcPre -match 'never overwrites' -and $svc.requiresAuthorizationFile -eq $false -and $svc.goalSetGate -eq $false -and $svcClose -match 'Utilities\.QuitGame' -and $svcClose -match 'TBG_AI_AUTHORED_Reload_') { Add-Pass 'automation save close policy requires a new automation-authored save, battle completion, and the mod clean engine quit' } else { Add-Failure 'automation save close policy requires a new automation-authored save, battle completion, and the mod clean engine quit' }
    if ($contract.saveAuthorship.saveVerifiedCloseAllowed -eq $true -and $contract.saveAuthorship.saveVerifiedClosePrimitive -eq 'SAVE_VERIFIED_CLOSE' -and [string]$contract.saveAuthorship.saveVerifiedCloseEntry -eq 'ForgeReload.cmd' -and $contract.saveAuthorship.automatedGameTerminationAllowed -eq $true -and $contract.saveAuthorship.newSaveOnly -eq $true -and $contract.saveAuthorship.overwriteExistingSaveAllowed -eq $false -and $contract.saveAuthorship.battleMustComplete -eq $true) { Add-Pass 'save authorship allows the new automation-authored save close with battle completion' } else { Add-Failure 'save authorship allows the new automation-authored save close with battle completion' }
}

for ($mask = 0; $mask -lt 8; $mask++) {
    $saved = (($mask -band 1) -ne 0)
    $idle = (($mask -band 2) -ne 0)
    $safe = (($mask -band 4) -ne 0)
    $decision = Get-SaveCloseDecision -Saved $saved -Idle $idle -Safe $safe
    $expected = if (-not $safe) { 'HOLD_OPERATOR_IN_PROGRESS' } elseif (-not $idle) { 'HOLD_OPERATOR_NOT_IDLE' } elseif (-not $saved) { 'HOLD_RELOAD_SAVE_REQUIRED' } else { 'ALLOW_SAVE_VERIFIED_CLOSE' }
    if ($decision -eq $expected) { Add-Pass "save-verified close truth table saved=$saved idle=$idle safe=$safe -> $decision" }
    else { Add-Failure "save-verified close truth table saved=$saved idle=$idle safe=$safe expected $expected got $decision" }
    $restartDecision = Get-RestartDecision -Saved $saved -Idle $idle -Safe $safe
    $expectedRestart = if (-not $safe) { 'HOLD_OPERATOR_IN_PROGRESS' } elseif (-not $idle) { 'HOLD_OPERATOR_NOT_IDLE' } elseif (-not $saved) { 'HOLD_RELOAD_SAVE_REQUIRED' } else { 'ALLOW_RESTART_LOAD_LATEST_MODS' }
    if ($restartDecision -eq $expectedRestart) { Add-Pass "restart truth table saved=$saved idle=$idle safe=$safe -> $restartDecision" }
    else { Add-Failure "restart truth table saved=$saved idle=$idle safe=$safe expected $expectedRestart got $restartDecision" }
}

Require-Match 'AGENTS points to live-game computer-use governance' $agents 'live-game-computer-use\.md'
if ($null -eq $agents) { }
elseif ($agents -match 'never drive the launcher or character creation by computer use') { Add-Failure 'AGENTS still bans computer use in a live game' }
else { Add-Pass 'AGENTS allows governed computer use in a live game' }
Require-Match 'AGENTS names save-verified close rule' $agents 'SAVE_VERIFIED_CLOSE'
Require-Match 'AGENTS names the 3000 ms idle rule for restart and play' $agents '3000 ms'
if ($null -ne $agents -and $agents -match 'Authorize-TbgRestart') { Add-Failure 'AGENTS still requires human restart authorization' } else { Add-Pass 'AGENTS retires human restart authorization' }
Require-Match 'execution entry points doc points to live-game computer-use governance' $entryDoc 'live-game-computer-use\.md'
if ($null -eq $entryContractRaw) { }
elseif ($entryContractRaw -match '"driving the game UI with computer use"') { Add-Failure 'entry-point contract still bans all game UI computer use' }
else { Add-Pass 'entry-point contract allows governed computer use' }
Require-Match 'entry-point contract references the computer-use contract' $entryContractRaw 'live-game-computer-use\.contract\.json'
if ($null -ne $entryContractRaw -and $entryContractRaw -match 'AUTOMATION_SAVE_CLEAN_CLOSE') { Add-Pass 'entry-point contract names the automation save close gate' } else { Add-Failure 'entry-point contract names the automation save close gate' }
Require-Match 'entry-point contract names the resume pointer' $entryContractRaw 'BlacksmithGuild_ResumeSave'
if ($null -ne $entryContractRaw -and $entryContractRaw -match 'Authorize-TbgRestart') { Add-Failure 'entry-point contract still requires human restart authorization' } else { Add-Pass 'entry-point contract retires human restart authorization' }
Require-Match 'live-game contract binds the 3000 ms idle threshold' $contractRaw '3000'
if ($null -ne $contractRaw -and $contractRaw -match 'TBG_AI_AUTHORED_Reload_' -and $contractRaw -match 'AUTOMATION_SAVE_CLEAN_CLOSE') { Add-Pass 'live-game contract names the new automation-authored save close' } else { Add-Failure 'live-game contract names the new automation-authored save close' }
Require-Match 'live-game contract names the resume pointer' $contractRaw 'BlacksmithGuild_ResumeSave'
if ($null -ne $contractRaw -and $contractRaw -match 'Authorize-TbgRestart') { Add-Failure 'live-game contract still binds human restart authorization' } else { Add-Pass 'live-game contract retires human restart authorization' }

$result = [ordered]@{
    schema     = 'tbg.live-game-computer-use.result.v1'
    verdict    = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
    passes     = $passes
    failures   = @($failures)
    checkedUtc = (Get-Date).ToUniversalTime().ToString('o')
}
$dir = Split-Path -Parent $OutputPath
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[IO.File]::WriteAllText($OutputPath, (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("{0} ({1} passed, {2} failed)" -f $result.verdict, $passes, $failures.Count)
if ($failures.Count -gt 0) { exit 1 }
exit 0
