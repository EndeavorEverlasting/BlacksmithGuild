#!/usr/bin/env pwsh
# Validator for the Strangler decision taxonomy and live launcher dialog wiring.
# Static source checks + contract checks only. Read-only: never touches the game, launcher, or desktop.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$OutputPath = 'artifacts/latest/strangler-decision-taxonomy/strangler-decision-taxonomy.result.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
if (-not [IO.Path]::IsPathRooted($OutputPath)) { $OutputPath = Join-Path $RepoRoot $OutputPath }

$failures = [System.Collections.Generic.List[string]]::new()
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }
function Get-Text([string]$RelativePath) {
    $path = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Add-Failure "missing file $RelativePath"; return $null }
    return Get-Content -LiteralPath $path -Raw -Encoding UTF8
}
function Require-Match([string]$Label, [AllowNull()][string]$Text, [string]$Pattern) {
    if ($null -eq $Text) { return }
    if ($Text -match $Pattern) { Add-Pass $Label } else { Add-Failure "$Label missing $Pattern" }
}
function Assert-True([string]$Label, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { Add-Pass $Label } else { Add-Failure "$Label $Detail" }
}

$docPath = 'docs/conventions/strangler-decision-taxonomy.md'
$contractPath = '.tbg/workflows/strangler-decision-taxonomy.contract.json'
$doc = Get-Text $docPath
$contractRaw = Get-Text $contractPath
$contract = $null
if ($null -ne $contractRaw) {
    try { $contract = $contractRaw | ConvertFrom-Json -ErrorAction Stop } catch { Add-Failure "invalid JSON $contractPath" }
}
$taxDoc = Get-Text 'docs/conventions/workflow-strangler.md'
$bootDoc = Get-Text 'docs/conventions/boot-lifecycle.md'
$bootContractRaw = Get-Text '.tbg/workflows/boot-lifecycle.contract.json'
$bootContract = $null
if ($null -ne $bootContractRaw) {
    try { $bootContract = $bootContractRaw | ConvertFrom-Json -ErrorAction Stop } catch { Add-Failure 'invalid JSON boot-lifecycle.contract.json' }
}
$frozenNav = Get-Text 'scripts/launcher-frozen-context-nav.ps1'
$autoNav = Get-Text 'scripts/launcher-auto-nav.ps1'
$dialogHost = Get-Text 'scripts/tbg/TbgLauncherDialogs.ps1'
$agents = Get-Text 'AGENTS.md'
$interopContractRaw = Get-Text '.tbg/workflows/interoperability-enforcement.contract.json'
$interopContract = $null
if ($null -ne $interopContractRaw) {
    try { $interopContract = $interopContractRaw | ConvertFrom-Json -ErrorAction Stop } catch { Add-Failure 'invalid JSON interoperability-enforcement.contract.json' }
}

Require-Match 'doc states deterministic becomes code' $doc 'Deterministic -> code'
Require-Match 'doc states non-deterministic becomes decision model' $doc 'Non-deterministic -> decision model'
Require-Match 'doc states harder goes to agent' $doc 'Anything harder -> agent'
Require-Match 'doc states no human gates' $doc 'No human gates'
Require-Match 'doc states 2000 ms response budget' $doc '2000 ms'
Require-Match 'doc forbids operator_action_required for known dialog' $doc 'never .*operator_action_required'
Require-Match 'doc binds live dialog host' $doc 'TbgLauncherDialogs\.ps1'
Require-Match 'doc binds frozen nav sweep' $doc 'Invoke-FrozenLauncherDialogSweep'
Require-Match 'doc binds boot rules' $doc 'TBG-BOOT-04'
Require-Match 'taxonomy doc references law' $doc 'no human gate'

if ($contract) {
    if ([string]$contract.schema -eq 'tbg.strangler-decision-taxonomy/v1') { Add-Pass 'contract schema' } else { Add-Failure 'contract schema' }
    if ([string]$contract.authority -eq $docPath) { Add-Pass 'contract points to doc' } else { Add-Failure 'contract points to doc' }
    if ($contract.noHumanGates -eq $true) { Add-Pass 'contract forbids human gates' } else { Add-Failure 'contract forbids human gates' }
    if ([int]$contract.deterministicResponseSlaMs -eq 2000) { Add-Pass 'contract sets 2000 ms deterministic response SLA' } else { Add-Failure 'contract sets 2000 ms deterministic response SLA' }
    if ([int]$contract.launcherPollMs -le 250) { Add-Pass 'contract polls launcher at 250 ms or faster' } else { Add-Failure 'contract polls launcher at 250 ms or faster' }
    $lawIds = @($contract.law | ForEach-Object { [string]$_.id })
    foreach ($id in @('DETERMINISTIC_TO_CODE', 'NON_DETERMINISTIC_TO_DECISION_MODEL', 'HARDER_TO_AGENT', 'NO_HUMAN_GATES')) {
        Assert-True "contract declares law $id" ($lawIds -contains $id)
    }
    $rules = @($contract.launcherDialogRules)
    $ruleIds = @($rules | ForEach-Object { [string]$_.ruleId })
    Assert-True 'contract maps all four known launcher dialogs to boot rules' ((@($ruleIds | Sort-Object) -join ',') -eq 'TBG-BOOT-04,TBG-BOOT-05,TBG-BOOT-06,TBG-BOOT-07')
    Assert-True 'every known launcher dialog has 2000 ms SLA' (@($rules | Where-Object { [int]$_.slaMs -ne 2000 }).Count -eq 0)
    Assert-True 'contract binds live dialog host and frozen nav' ([string]$contract.liveDispatch.dialogHost -eq 'scripts/tbg/TbgLauncherDialogs.ps1' -and [string]$contract.liveDispatch.frozenNav -eq 'scripts/launcher-frozen-context-nav.ps1' -and [string]$contract.liveDispatch.frozenNavFunction -eq 'Invoke-FrozenLauncherDialogSweep')
    $matrix = @($contract.lifecycleMatrix)
    $matrixIds = @($matrix | ForEach-Object { [string]$_.id } | Sort-Object -Unique)
    $expected = @('launcher-start', 'launcher-dialogs', 'main-menu-new-campaign', 'character-creation', 'campaign-map', 'menus-dialogs', 'session-stop', 'restart-reload', 'upstream-contract-walk', 'git-evidence-commit-push', 'closeout-report')
    Assert-True 'contract covers every lifecycle' ((@($expected | Where-Object { $matrixIds -notcontains $_ }).Count -eq 0))
    if ($null -ne $interopContract) {
        $enforced = @($interopContract.lifecycleEnforcement | ForEach-Object { [string]$_.id } | Sort-Object -Unique)
        Assert-True 'taxonomy matrix matches enforced interoperability lifecycle list' ((@($enforced | Where-Object { $matrixIds -notcontains $_ }).Count -eq 0))
    }
    Assert-True 'every lifecycle has a valid classification' (@($matrix | Where-Object { @('DETERMINISTIC_CODE', 'QUALIFIED_DECISION_MODEL', 'AGENT') -notcontains [string]$_.classification }).Count -eq 0)
    $forbiddenText = (@($contract.forbidden) -join ' ')
    Require-Match 'contract forbids operator_action_required for known launcher dialog' $forbiddenText 'operator_action_required for a known launcher dialog'
    Require-Match 'contract forbids human confirmation gate for deterministic click' $forbiddenText 'human confirmation gate for a deterministic launch click'
}

Require-Match 'boot doc says live launcher dialog wiring is active' $bootDoc 'wired into the live launcher dispatch'
Require-Match 'boot doc names 2000 ms dialog SLA' $bootDoc '2000 ms'
Require-Match 'taxonomy doc linked from workflow-strangler doc' $taxDoc 'strangler-decision-taxonomy\.md'
Require-Match 'workflow-strangler doc states deterministic becomes code' $taxDoc 'becomes code'
Require-Match 'workflow-strangler doc states no human gate' $taxDoc 'No human gate'
Require-Match 'AGENTS names decision taxonomy' $agents 'strangler-decision-taxonomy\.md'
Require-Match 'AGENTS states deterministic becomes code, non-deterministic decision model, harder agent' $agents 'deterministic.*becomes code.*decision model.*agent'
Require-Match 'AGENTS states 2000 ms launcher dialog SLA' $agents '2000 ms'

if ($bootContract) {
    Assert-True 'boot contract is wired into live dispatch' ($bootContract.wiredIntoLiveDispatch -eq $true)
    Assert-True 'boot contract declares 2000 ms dialog response SLA' ([int]$bootContract.dialogResponseSlaMs -eq 2000)
    $impl = @($bootContract.existingImplementations.'scripts/tbg/TbgLauncherDialogs.ps1')
    Assert-True 'boot contract lists dialog host implementations' ($impl -contains 'Invoke-TbgLauncherDialogResponse' -and $impl -contains 'Get-TbgLauncherDialogDetection')
    $frozenImpl = @($bootContract.existingImplementations.'scripts/launcher-frozen-context-nav.ps1')
    Assert-True 'boot contract lists frozen nav dialog sweep wiring' ($frozenImpl -contains 'Invoke-FrozenLauncherDialogSweep' -and $frozenImpl -contains 'Wait-FrozenGameSpawnOrInvalidation')
}

Require-Match 'frozen nav sources deterministic dialog host' $frozenNav 'TbgLauncherDialogs\.ps1'
Require-Match 'frozen nav defines dialog sweep' $frozenNav 'function Invoke-FrozenLauncherDialogSweep'
Require-Match 'frozen nav logs dialog responses with rule id' $frozenNav 'LAUNCH_STATE=dialog_response ruleId=\{0\} dialog=\{1\}'
Require-Match 'frozen nav logs cleared dialog state' $frozenNav 'LAUNCH_STATE=dialog_cleared ruleId=\{0\}'
Require-Match 'frozen nav carries 2000 ms dialog SLA' $frozenNav '\$script:FrozenDialogSlaMs = 2000'
Require-Match 'frozen nav sweeps dialogs in spawn wait loop' $frozenNav 'Invoke-FrozenLauncherDialogSweep -ExpectedPid \$ExpectedPid -Hwnd \$Hwnd'
Require-Match 'frozen nav sweeps dialogs after spawn' $frozenNav 'Invoke-FrozenLauncherDialogSweep -ExpectedPid \$ExpectedPid -Hwnd \(\[IntPtr\]::Zero\)'
Require-Match 'frozen nav holds known dialog that cannot be cleared' $frozenNav 'HOLD_LAUNCHER_DIALOG_UNRESPONDED'
Assert-True 'frozen nav no longer logs operator_action_required for known dialogs' ($frozenNav -notmatch 'LAUNCH_STATE=operator_action_required')
Require-Match 'auto nav keeps CAUTION code handler' $autoNav 'ClickCautionConfirm'
Require-Match 'auto nav keeps Module Mismatch code handler' $autoNav 'ClickModuleMismatchYes'
Require-Match 'auto nav keeps Safe Mode code handler' $autoNav 'ClickSafeModeNo'
Require-Match 'auto nav keeps crash reporter code handler' $autoNav 'ClickCrashReporterNo'

Require-Match 'dialog host maps crash reporter to TBG-BOOT-04' $dialogHost 'TBG-BOOT-04'
Require-Match 'dialog host maps Safe Mode to TBG-BOOT-05' $dialogHost 'TBG-BOOT-05'
Require-Match 'dialog host maps Module Mismatch to TBG-BOOT-06' $dialogHost 'TBG-BOOT-06'
Require-Match 'dialog host maps CAUTION to TBG-BOOT-07' $dialogHost 'TBG-BOOT-07'
Require-Match 'dialog host enforces 2000 ms clear budget' $dialogHost 'watch\.ElapsedMilliseconds < 2000'
Require-Match 'dialog host exposes detection function' $dialogHost 'function Get-TbgLauncherDialogDetection'
Require-Match 'dialog host exposes response function' $dialogHost 'function Invoke-TbgLauncherDialogResponse'
Require-Match 'dialog host scopes UIA to the launcher pid' $dialogHost 'AutomationElement\.ProcessIdProperty, pid'

$result = [ordered]@{
    schema     = 'tbg.strangler-decision-taxonomy.result.v1'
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
