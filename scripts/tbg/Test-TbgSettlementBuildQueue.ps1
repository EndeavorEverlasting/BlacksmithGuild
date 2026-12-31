# Static validator for the settlement build queue life cycle (contract, code anchors, docs).
# Read-only: no game, process, save or network mutation.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$OutputPath = 'artifacts/latest/settlement-build-queue/settlement-build-queue.result.json'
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

$contractRaw = Get-Text '.tbg/workflows/settlement-build-queue.contract.json'
$contract = $null
if ($null -ne $contractRaw) {
    try { $contract = $contractRaw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure 'invalid JSON .tbg/workflows/settlement-build-queue.contract.json' }
}

$service = Get-Text 'src/BlacksmithGuild/DevTools/SettlementBuildQueueService.cs'
$loop = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingStaminaLoopService.cs'
$war = Get-Text 'src/BlacksmithGuild/DevTools/WarResponseService.cs'
$doc = Get-Text 'docs/conventions/settlement-build-queue.md'

Require-Match 'service exposes native console toggle' $service 'CommandLineArgumentFunction\("build_queue", "tbg"\)'
Require-Match 'service fills empty queue only' $service 'BuildingsInProgress'
Require-Match 'service uses native queue change' $service 'ChangeCurrentBuildingQueue'
Require-Match 'service uses native default change' $service 'ChangeDefaultBuilding'
Require-Match 'service keeps owned settlements only' $service 'IsOwnedByPlayerFaction'
Require-Match 'service picks daily default by militia need' $service 'militiaRedundant'
Require-Match 'service checks garrison full' $service 'IsGarrisonFull'
Require-Match 'service uses loyalty alternative' $service 'Loyalty'
Require-Match 'service uses food alternative' $service 'FoodProduction'
Require-Match 'service uses prosperity alternative' $service 'Prosperity'
Require-Match 'service reports json' $service 'BlacksmithGuild_SettlementBuildQueue\.json'
Require-Match 'loop configures build queue on town visit' $loop 'SettlementBuildQueueService\.TryConfigureOnVisit'
Require-Match 'loop tracks build queue visit once' $loop '_buildQueueVisitSettlementId'
Require-Match 'war response configures build queue on town visit' $war 'SettlementBuildQueueService\.TryConfigureOnVisit'
Require-Match 'doc states daily default rule' $doc 'Train Militia'
Require-Match 'doc states redundant militia alternative' $doc 'redundant'
Require-Match 'doc states toggle' $doc 'tbg\.build_queue'

if ($contract) {
    if ([string]$contract.singleEntryPoint.nativeConsoleToggle -match 'tbg\.build_queue') { Add-Pass 'contract defines toggle' } else { Add-Failure 'contract defines toggle' }
    if ($contract.visits.'blacksmithing-loop' -and $contract.visits.'war-response') { Add-Pass 'contract defines visit hooks' } else { Add-Failure 'contract defines visit hooks' }
}

$result = [ordered]@{
    schema     = 'tbg.settlement-build-queue.result.v1'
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
