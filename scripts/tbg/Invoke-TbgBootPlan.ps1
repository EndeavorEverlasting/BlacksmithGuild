#!/usr/bin/env pwsh
# TBG boot lifecycle planner CLI: one observed boot state -> one deterministic next action + provenance.
[CmdletBinding()]
param(
    [string]$StateJson = '',
    [string]$StateFile = '',
    [string]$OutputPath = '',
    [switch]$RecordProvenance,
    [string]$ProvenanceLedgerPath = '',
    [string]$ParentRef = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $PSScriptRoot 'TbgInterop.ps1')
. (Join-Path $PSScriptRoot 'TbgLifecycleProvenance.ps1')
. (Join-Path $PSScriptRoot 'TbgBootPlanner.ps1')

function Write-Decision($Decision, [int]$ExitCode) {
    $json = ($Decision | ConvertTo-Json -Depth 14) -replace "`r`n", "`n"
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) {
        $target = $OutputPath
        if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $RepoRoot $target }
        $dir = Split-Path -Parent $target
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllText($target, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    Write-Output $json
    exit $ExitCode
}

$raw = $StateJson
if (-not [string]::IsNullOrWhiteSpace($StateFile)) {
    $file = $StateFile
    if (-not [IO.Path]::IsPathRooted($file)) { $file = Join-Path $RepoRoot $file }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Write-Decision ([ordered]@{ schema = 'tbg.boot-plan.decision/v1'; state = 'HOLD_INVALID_STATE'; ruleId = 'TBG-BOOT-00'; allowed = $false; hold = $true; reason = "state file not found: $file"; exitCode = 1 }) 1
    }
    $raw = Get-Content -LiteralPath $file -Raw
}
if ([string]::IsNullOrWhiteSpace($raw)) { $raw = [Console]::In.ReadToEnd() }
if ([string]::IsNullOrWhiteSpace($raw)) {
    Write-Decision ([ordered]@{ schema = 'tbg.boot-plan.decision/v1'; state = 'HOLD_INVALID_STATE'; ruleId = 'TBG-BOOT-00'; allowed = $false; hold = $true; reason = 'no boot state JSON supplied through -StateJson, -StateFile, or stdin'; exitCode = 1 }) 1
}
$state = $null
try { $state = $raw | ConvertFrom-Json -ErrorAction Stop }
catch {
    Write-Decision ([ordered]@{ schema = 'tbg.boot-plan.decision/v1'; state = 'HOLD_INVALID_STATE'; ruleId = 'TBG-BOOT-00'; allowed = $false; hold = $true; reason = "boot state JSON could not be parsed: $($_.Exception.Message)"; exitCode = 1 }) 1
}
if (-not [string]::IsNullOrWhiteSpace($ParentRef) -and $state -is [pscustomobject]) {
    if ($null -eq $state.PSObject.Properties['parentRef'] -or -not [string]$state.parentRef) { $state | Add-Member -NotePropertyName parentRef -NotePropertyValue $ParentRef -Force }
}
$decision = Get-TbgBootPlanDecision -State $state

if ($RecordProvenance) {
    $seed = $decision.provenance
    if ([string]::IsNullOrWhiteSpace([string]$seed.inputDigest)) {
        $decision['provenanceRecord'] = $null
        $decision['provenanceError'] = 'cannot record provenance: input digest unavailable'
        $decision['exitCode'] = 1
        Write-Decision $decision 1
    }
    $ledger = if (-not [string]::IsNullOrWhiteSpace($ProvenanceLedgerPath)) { $ProvenanceLedgerPath } else { $script:TbgProvenanceDefaultLedger }
    if (-not [IO.Path]::IsPathRooted($ledger)) { $ledger = Join-Path $RepoRoot $ledger }
    $prev = Get-TbgProvenanceLedgerTail $ledger
    if ($prev -eq 'CORRUPT') {
        $decision['provenanceRecord'] = $null
        $decision['provenanceError'] = 'existing provenance ledger tail is corrupt; refusing to extend the chain'
        $decision['exitCode'] = 1
        Write-Decision $decision 1
    }
    $record = New-TbgProvenanceRecord -ParentRef ([string]$seed.parentRef) -Lifecycle ([string]$seed.lifecycle) -Stage ([string]$seed.stage) -RuleId ([string]$seed.ruleId) -RuleVersion ([string]$seed.ruleVersion) -InputDigest ([string]$seed.inputDigest) -Decision ([string]$seed.decision) -ActorAuthority ([string]$seed.actorAuthority) -Baseline ([string]$seed.baseline) -ShadowParity ([string]$seed.shadowParity) -Effect ([string]$seed.effect) -ReadbackStatus ([string]$seed.readbackStatus) -ProofCeiling ([string]$seed.proofCeiling) -EvidenceRefs @($seed.evidenceRefs) -ObservedStateDigest ([string]$seed.observedStateDigest) -PrevRecordDigest $prev
    [void](Add-TbgProvenanceRecord -Record $record -LedgerPath $ledger)
    $decision['provenanceRecord'] = $record
}

Write-Decision $decision ([int]$decision.exitCode)
