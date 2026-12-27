# Static validator for docs/conventions/execution-entry-points.md and its contract.
# Read-only: no game, process, save, or network mutation.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$OutputPath = 'artifacts/latest/execution-entry-points/execution-entry-points.result.json'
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
function Require-Values([string]$Label, [object[]]$Actual, [string[]]$Expected) {
    $values = @($Actual | ForEach-Object { [string]$_ })
    $missing = @($Expected | Where-Object { $values -notcontains $_ })
    if ($missing.Count -eq 0) { Add-Pass $Label } else { Add-Failure "$Label missing $($missing -join ', ')" }
}

$docPath = 'docs/conventions/execution-entry-points.md'
$contractPath = '.tbg/workflows/execution-entry-points.contract.json'
$doc = Get-Text $docPath
$contractRaw = Get-Text $contractPath
$contract = $null
if ($null -ne $contractRaw) {
    try { $contract = $contractRaw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure "invalid JSON $contractPath" }
}
$attachScript = Get-Text 'scripts/run-character-build-attach.ps1'
$reloadScript = Get-Text 'scripts/forge-reload.ps1'
$closeLib = Get-Text 'scripts/tbg/TbgOperatorApprovedClose.ps1'
$attachContractRaw = Get-Text '.tbg/workflows/character-build-attach.contract.json'
$agents = Get-Text 'AGENTS.md'
$skill = Get-Text '.tbg/skills/launcher-lifecycle/SKILL.md'
$liveDoc = Get-Text 'docs/conventions/live-game-computer-use.md'

Require-Match 'doc names Forge.cmd' $doc 'Forge\.cmd'
Require-Match 'doc names ForgeContinue.cmd' $doc 'ForgeContinue\.cmd'
Require-Match 'doc names RunCharacterBuildAttach.cmd' $doc 'RunCharacterBuildAttach\.cmd'
Require-Match 'doc names ForgeStop.cmd' $doc 'ForgeStop\.cmd'
Require-Match 'doc names the launcher checkbox authority' $doc 'LauncherData\.xml'
Require-Match 'doc forbids a second game' $doc 'never start Steam, the launcher exe'
Require-Match 'doc forbids ad-hoc close' $doc 'Alt\+F4'
Require-Match 'doc requires the mod to be loaded' $doc 'BLOCKED_MOD_NOT_ENABLED'
Require-Match 'doc requires one game at a time' $doc 'BLOCKED_GAME_RUNNING'
Require-Match 'doc forbids manual tedium' $doc 'No manual tedium'
Require-Match 'doc points to live-game computer-use governance' $doc 'live-game-computer-use\.md'
Require-Match 'doc states the restart gate hold state' $doc 'HOLD_RESTART_NOT_AUTHORIZED'
Require-Match 'doc states the saved idle goal-set restart gate' $doc 'operator has saved[\s\S]*operator is idle[\s\S]*goal set includes restart'
Require-Match 'doc allows governed computer use inside an existing game' $doc 'computer use inside an existing game'
Require-Match 'doc names save-verified close through ForgeReload' $doc 'SAVE_VERIFIED_CLOSE'
Require-Match 'doc names human-only Authorize-TbgRestart' $doc 'Authorize-TbgRestart\.cmd'
Require-Match 'doc states -GoalIncludesRestart never authorizes by itself' $doc 'never authorizes a restart or close'
Require-Match 'doc forbids agents writing the restart authorization file' $doc 'must never create, edit, or delete'
Require-Match 'doc forbids AI-authored save for close' $doc 'never creates or accepts an AI-authored save'

if ($contract) {
    if ($contract.schema -eq 'tbg.execution-entry-points.contract.v1') { Add-Pass 'contract schema' } else { Add-Failure 'contract schema' }
    Require-Values 'contract entry points' @($contract.entryPoints | ForEach-Object { $_.id }) @(
        'play-new-campaign', 'continue-save', 'attach-character-creation', 'stop-session', 'compat-check'
    )
    Require-Values 'contract forbidden actions' @($contract.forbiddenAgentActions) @(
        'force-enable the mod in LauncherData.xml', 'improvise another launch path when a registered entry point blocks'
    )
    $blockedProps = @($contract.blockedStates.PSObject.Properties | ForEach-Object { $_.Name })
    Require-Values 'contract blocked states' $blockedProps @('BLOCKED_GAME_RUNNING', 'BLOCKED_MOD_NOT_ENABLED', 'BLOCKED_GAME_BUILD_UNVALIDATED')
    if ([string]$contract.authority -eq $docPath) { Add-Pass 'contract points to doc' } else { Add-Failure 'contract points to doc' }
    if ([string]$contract.computerUseContract -eq '.tbg/workflows/live-game-computer-use.contract.json') { Add-Pass 'contract points to the computer-use contract' } else { Add-Failure 'contract points to the computer-use contract' }
    Require-Values 'contract allowed computer use' @($contract.allowedComputerUse) @(
        'computer use inside an existing game, across all life cycles, when the goal set or task workflow grants it'
    )
    if (@($contract.forbiddenScope) -contains 'driving the game UI with computer use') { Add-Failure 'contract allows governed computer use in a live game' }
    else { Add-Pass 'contract allows governed computer use in a live game' }
    if ($contract.restartGate.requiresAll -eq $true -and [string]$contract.restartGate.holdState -eq 'HOLD_RESTART_NOT_AUTHORIZED') { Add-Pass 'contract restart gate requires all preconditions' }
    else { Add-Failure 'contract restart gate requires all preconditions' }
    if ($null -ne $contract.saveVerifiedClose -and [string]$contract.saveVerifiedClose.primitive -eq 'SAVE_VERIFIED_CLOSE' -and [string]$contract.saveVerifiedClose.entryPoint -eq 'ForgeReload.cmd') { Add-Pass 'contract binds save-verified close to ForgeReload' }
    else { Add-Failure 'contract binds save-verified close to ForgeReload' }
    if ($null -ne $contract.saveVerifiedClose -and [string]$contract.saveVerifiedClose.rule -match 'Authorize-TbgRestart\.cmd' -and [string]$contract.saveVerifiedClose.rule -match 'non-AI-authored') { Add-Pass 'contract save-verified close requires operator authorization and operator save' }
    else { Add-Failure 'contract save-verified close requires operator authorization and operator save' }
    Require-Values 'contract restart gate preconditions' @($contract.restartGate.preconditions) @('operator has saved', 'operator is idle', 'goal set includes restart', 'fresh operator restart authorization from human-only Authorize-TbgRestart.cmd; -GoalIncludesRestart alone never authorizes')
}

Require-Match 'AGENTS points to live-game computer-use governance' $agents 'live-game-computer-use\.md'
Require-Match 'AGENTS states the restart gate hold state' $agents 'HOLD_RESTART_NOT_AUTHORIZED'
if ($null -eq $agents) { }
elseif ($agents -match 'never drive the launcher or character creation by computer use') { Add-Failure 'AGENTS no longer bans computer use in a live game' }
else { Add-Pass 'AGENTS no longer bans computer use in a live game' }
if ($null -ne $liveDoc) {
    Require-Match 'live-game computer-use doc covers all life cycles' $liveDoc 'all life cycles'
    Require-Match 'live-game computer-use doc keeps the entry points for launch and stop' $liveDoc 'registered entry point'
}

if ($reloadScript) {
    Require-Match 'reload script sources operator-approved close library' $reloadScript 'TbgOperatorApprovedClose\.ps1'
    Require-Match 'reload script uses operator-approved close decision' $reloadScript 'Get-TbgOperatorApprovedCloseDecision'
    if ($reloadScript -match 'Get-SaveCloseGateDecision') { Add-Failure 'reload script duplicates close decision outside the close library' } else { Add-Pass 'reload script has no duplicate close decision' }
    Require-Match 'reload script closes with operator-approved close function' $reloadScript 'Close-TbgOperatorApprovedGameWindow'
    Require-Match 'reload script waits with operator-approved exit helper' $reloadScript 'Wait-TbgOperatorApprovedGameExit'
}
if ($closeLib) {
    Require-Match 'close library defines operator-approved close decision' $closeLib 'function Get-TbgOperatorApprovedCloseDecision'
    Require-Match 'close library reads restart authorization' $closeLib 'Test-TbgOperatorRestartAuthorization'
    Require-Match 'close library defines graceful window close' $closeLib 'function Close-TbgOperatorApprovedGameWindow'
    Require-Match 'close library uses CloseMainWindow' $closeLib 'CloseMainWindow'
    if ($closeLib -match 'Stop-Process|taskkill') { Add-Failure 'close library contains a force kill' } else { Add-Pass 'close library has no force kill' }
}

Require-Match 'AGENTS points to execution entry points' $agents 'execution-entry-points\.md'
Require-Match 'launcher-lifecycle skill reads the contract' $skill 'execution-entry-points\.contract\.json'

if ($attachScript) {
    Require-Match 'attach entry checks the mod is selected' $attachScript 'Assert-ModSelectedInLauncher'
    Require-Match 'attach entry blocks when the mod is disabled' $attachScript "Stop-Blocked 'MOD_NOT_ENABLED'"
    Require-Match 'attach entry reads LauncherData.xml' $attachScript 'LauncherData\.xml'
    if ($attachScript -match 'steam://|Alt\+F4|Stop-Process|taskkill|CloseMainWindow') {
        Add-Failure 'attach entry contains an ad-hoc launch or close'
    } else {
        Add-Pass 'attach entry has no ad-hoc launch or close'
    }
}

if ($attachContractRaw) {
    Require-Match 'attach contract follows the entry-point contract' $attachContractRaw 'execution-entry-points\.contract\.json'
    Require-Match 'attach contract forbids ad-hoc close' $attachContractRaw 'close or stop a Bannerlord session'
    Require-Match 'attach contract forbids a raw launch' $attachContractRaw 'launch the game with a Steam link or raw desktop click'
}

$result = [ordered]@{
    schema     = 'tbg.execution-entry-points.result.v1'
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
