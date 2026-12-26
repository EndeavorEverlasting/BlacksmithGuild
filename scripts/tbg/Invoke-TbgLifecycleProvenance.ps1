#!/usr/bin/env pwsh
# TBG lifecycle provenance ledger CLI: record and verify typed, chained provenance records.
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Action = 'verify',
    [string]$RecordJson = '',
    [string]$RecordFile = '',
    [string]$LedgerPath = '',
    [int]$Tail = 5,
    [string]$OutputPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $PSScriptRoot 'TbgLifecycleProvenance.ps1')

$allowedInputKeys = @('schema', 'parentRef', 'lifecycle', 'stage', 'ruleId', 'ruleVersion', 'decision', 'actorAuthority', 'baseline', 'shadowParity', 'effect', 'readbackStatus', 'proofCeiling', 'evidenceRefs', 'observedState', 'input', 'inputDigest', 'observedStateDigest', 'evidenceRefs')
$forbiddenKeys = @('rawUiText', 'screenshot', 'screenshotBase64', 'windowTitle', 'credentials', 'secret', 'token', 'clientData', 'privatePath', 'apiKey')

function Resolve-Ledger([string]$Explicit) {
    $p = if (-not [string]::IsNullOrWhiteSpace($Explicit)) { $Explicit } else { $script:TbgProvenanceDefaultLedger }
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $RepoRoot $p }
    return $p
}
function Write-Result($Object, [int]$ExitCode = 0) {
    $json = ($Object | ConvertTo-Json -Depth 12) -replace "`r`n", "`n"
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
function Stop-Invalid([string]$Message) {
    Write-Result ([ordered]@{ schema = 'tbg.lifecycle-provenance.error/v1'; state = 'HOLD_INVALID_REQUEST'; error = $Message }) 1
}

$ledger = Resolve-Ledger $LedgerPath
$actionKey = $Action.Trim().ToLowerInvariant()
switch ($actionKey) {
    'record' {
        $raw = $RecordJson
        if (-not [string]::IsNullOrWhiteSpace($RecordFile)) {
            $file = $RecordFile
            if (-not [IO.Path]::IsPathRooted($file)) { $file = Join-Path $RepoRoot $file }
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Stop-Invalid "record file not found: $file" }
            $raw = Get-Content -LiteralPath $file -Raw
        }
        if ([string]::IsNullOrWhiteSpace($raw)) { $raw = [Console]::In.ReadToEnd() }
        if ([string]::IsNullOrWhiteSpace($raw)) { Stop-Invalid 'no provenance record JSON supplied' }
        $req = $null
        try { $req = $raw | ConvertFrom-Json -ErrorAction Stop } catch { Stop-Invalid "invalid JSON: $($_.Exception.Message)" }
        foreach ($prop in $req.PSObject.Properties) {
            if ($forbiddenKeys -contains $prop.Name) { Stop-Invalid "forbidden raw field '$($prop.Name)': provenance holds only opaque rule ids, digests and evidence refs" }
            if ($allowedInputKeys -notcontains $prop.Name) { Stop-Invalid "unknown field '$($prop.Name)'" }
        }
        if ([string]$req.schema -ne 'tbg.lifecycle-provenance.input/v1') { Stop-Invalid "schema must be tbg.lifecycle-provenance.input/v1" }
        $inputDigest = ''
        if ($null -ne $req.PSObject.Properties['inputDigest']) { $inputDigest = [string]$req.inputDigest }
        if ($null -ne $req.PSObject.Properties['input'] -and $null -ne $req.input) { $inputDigest = Get-TbgSha256Hex (Get-TbgCanonicalJson $req.input) }
        $observedStateDigest = ''
        if ($null -ne $req.PSObject.Properties['observedStateDigest']) { $observedStateDigest = [string]$req.observedStateDigest }
        if ($null -ne $req.PSObject.Properties['observedState'] -and $null -ne $req.observedState) { $observedStateDigest = Get-TbgSha256Hex (Get-TbgCanonicalJson $req.observedState) }
        $prev = Get-TbgProvenanceLedgerTail $ledger
        if ($prev -eq 'CORRUPT') { Stop-Invalid 'existing provenance ledger tail is corrupt; refusing to extend the chain' }
        $record = $null
        try {
            $record = New-TbgProvenanceRecord -ParentRef ([string]$req.parentRef) -Lifecycle ([string]$req.lifecycle) -Stage ([string]$req.stage) -RuleId ([string]$req.ruleId) -RuleVersion $(if ($null -ne $req.PSObject.Properties['ruleVersion'] -and $req.ruleVersion) { [string]$req.ruleVersion } else { '1.0.0' }) -InputDigest $inputDigest -Decision ([string]$req.decision) -ActorAuthority $(if ($null -ne $req.PSObject.Properties['actorAuthority'] -and $req.actorAuthority) { [string]$req.actorAuthority } else { 'DETERMINISTIC_CODE' }) -Baseline $(if ($null -ne $req.PSObject.Properties['baseline'] -and $req.baseline) { [string]$req.baseline } else { 'MANUAL_AGENT' }) -ShadowParity $(if ($null -ne $req.PSObject.Properties['shadowParity'] -and $req.shadowParity) { [string]$req.shadowParity } else { 'NOT_APPLICABLE' }) -Effect $(if ($null -ne $req.PSObject.Properties['effect'] -and $req.effect) { [string]$req.effect } else { 'NO_EFFECT_DECISION_ONLY' }) -ReadbackStatus $(if ($null -ne $req.PSObject.Properties['readbackStatus'] -and $req.readbackStatus) { [string]$req.readbackStatus } else { 'NOT_OBSERVED' }) -ProofCeiling $(if ($null -ne $req.PSObject.Properties['proofCeiling'] -and $req.proofCeiling) { [string]$req.proofCeiling } else { 'SOURCE_LEVEL_POLICY_NOT_LIVE_HOST_CERTIFICATION' }) -EvidenceRefs @($(if ($null -ne $req.PSObject.Properties['evidenceRefs']) { @($req.evidenceRefs) } else { @() })) -ObservedStateDigest $observedStateDigest -PrevRecordDigest $prev
        }
        catch { Stop-Invalid $_.Exception.Message }
        [void](Add-TbgProvenanceRecord -Record $record -LedgerPath $ledger)
        $readback = Test-TbgProvenanceChain -LedgerPath $ledger
        if (-not $readback.valid) { Write-Result ([ordered]@{ schema = 'tbg.lifecycle-provenance.error/v1'; state = 'HOLD_LEDGER_VERIFY_FAILED'; record = $record; verification = $readback }) 2 }
        Write-Result ([ordered]@{ schema = 'tbg.lifecycle-provenance.recorded/v1'; ledger = $ledger; record = $record; chain = $readback }) 0
    }
    'verify' {
        $verification = Test-TbgProvenanceChain -LedgerPath $ledger
        $code = if ($verification.valid) { 0 } else { 2 }
        Write-Result $verification $code
    }
    'show' {
        if (-not (Test-Path -LiteralPath $ledger -PathType Leaf)) { Write-Result ([ordered]@{ schema = 'tbg.lifecycle-provenance.tail/v1'; ledger = $ledger; records = @() }) 0 }
        $lines = @(Get-Content -LiteralPath $ledger -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $take = [Math]::Max(0, [Math]::Min($Tail, $lines.Count))
        $startIdx = $lines.Count - $take
        $records = @()
        for ($i = $startIdx; $i -lt $lines.Count; $i++) {
            try { $records += ($lines[$i] | ConvertFrom-Json -ErrorAction Stop) } catch { }
        }
        Write-Result ([ordered]@{ schema = 'tbg.lifecycle-provenance.tail/v1'; ledger = $ledger; records = $records }) 0
    }
    default {
        Write-Result ([ordered]@{ schema = 'tbg.lifecycle-provenance.error/v1'; state = 'HOLD_INVALID_REQUEST'; error = "unknown action '$Action'; use record, verify, or show" }) 1
    }
}
