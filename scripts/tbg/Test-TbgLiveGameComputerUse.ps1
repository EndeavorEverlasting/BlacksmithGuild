# Static validator for docs/conventions/live-game-computer-use.md and its contract,
# plus a truth table over the three restart-gate preconditions.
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
function Get-RestartDecision([bool]$Saved, [bool]$Idle, [bool]$GoalIncludesRestart) {
    if ($Saved -and $Idle -and $GoalIncludesRestart) { return 'ALLOW_RESTART_LOAD_LATEST_MODS' }
    return 'HOLD_RESTART_NOT_AUTHORIZED'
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
Require-Match 'doc names the restart gate hold state' $doc 'HOLD_RESTART_NOT_AUTHORIZED'
Require-Match 'doc names operator has saved' $doc 'operator has saved'
Require-Match 'doc names operator is idle' $doc 'operator is idle'
Require-Match 'doc names goal set includes restart' $doc 'goal set includes restart'
Require-Match 'doc names ForgeStop for permitted restart' $doc 'ForgeStop\.cmd'
Require-Match 'doc keeps launcher checkbox authority' $doc 'LauncherData\.xml'
Require-Match 'doc names its contract' $doc 'live-game-computer-use\.contract\.json'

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
    if (($preconditionIds -join ',') -eq 'operator-saved,operator-idle,goal-set-includes-restart') { Add-Pass 'restart gate preconditions' } else { Add-Failure 'restart gate preconditions' }
    if ([string]$contract.restartGate.holdState -eq 'HOLD_RESTART_NOT_AUTHORIZED') { Add-Pass 'restart gate hold state' } else { Add-Failure 'restart gate hold state' }
    if ([string]$contract.restartGate.allowedState -eq 'ALLOW_RESTART_LOAD_LATEST_MODS') { Add-Pass 'restart gate allowed state' } else { Add-Failure 'restart gate allowed state' }
    if ($contract.restartGate.failClosedWhenGoalAbsent -eq $true) { Add-Pass 'restart gate fails closed when goal absent' } else { Add-Failure 'restart gate fails closed when goal absent' }
    if (@($contract.restartGate.forbiddenWhenHeld).Count -ge 3) { Add-Pass 'restart gate lists forbidden actions while held' } else { Add-Failure 'restart gate lists forbidden actions while held' }
    if ([string]$contract.crossReferences.executionEntryPoints -eq '.tbg/workflows/execution-entry-points.contract.json') { Add-Pass 'contract cross-references execution entry points' } else { Add-Failure 'contract cross-references execution entry points' }
}

for ($mask = 0; $mask -lt 8; $mask++) {
    $saved = (($mask -band 1) -ne 0)
    $idle = (($mask -band 2) -ne 0)
    $goal = (($mask -band 4) -ne 0)
    $decision = Get-RestartDecision -Saved $saved -Idle $idle -GoalIncludesRestart $goal
    $expected = if ($saved -and $idle -and $goal) { 'ALLOW_RESTART_LOAD_LATEST_MODS' } else { 'HOLD_RESTART_NOT_AUTHORIZED' }
    if ($decision -eq $expected) { Add-Pass "restart truth table saved=$saved idle=$idle goal=$goal -> $decision" }
    else { Add-Failure "restart truth table saved=$saved idle=$idle goal=$goal expected $expected got $decision" }
}

Require-Match 'AGENTS points to live-game computer-use governance' $agents 'live-game-computer-use\.md'
if ($null -eq $agents) { }
elseif ($agents -match 'never drive the launcher or character creation by computer use') { Add-Failure 'AGENTS still bans computer use in a live game' }
else { Add-Pass 'AGENTS allows governed computer use in a live game' }
Require-Match 'AGENTS states the restart gate hold state' $agents 'HOLD_RESTART_NOT_AUTHORIZED'
Require-Match 'execution entry points doc points to live-game computer-use governance' $entryDoc 'live-game-computer-use\.md'
if ($null -eq $entryContractRaw) { }
elseif ($entryContractRaw -match '"driving the game UI with computer use"') { Add-Failure 'entry-point contract still bans all game UI computer use' }
else { Add-Pass 'entry-point contract allows governed computer use' }
Require-Match 'entry-point contract references the computer-use contract' $entryContractRaw 'live-game-computer-use\.contract\.json'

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
