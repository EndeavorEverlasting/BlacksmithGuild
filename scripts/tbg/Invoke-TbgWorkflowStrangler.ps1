#!/usr/bin/env pwsh
# TBG Strangler-pattern workflow governance CLI: record research observations, evaluate mechanism maturity, guard sprint closeout.
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Action = 'evaluate',
    [string]$EventJson = '',
    [string]$EventFile = '',
    [string]$SprintId = '',
    [string]$LedgerPath = '',
    [string]$OutputPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

$eventSchema = 'tbg.workflow-strangler-event/v1'
$defaultLedger = 'artifacts/strangler/events.jsonl'
$kinds = @('OBSERVED', 'NO_OPPORTUNITY')
$judgmentClasses = @('DETERMINISTIC_CODE', 'EVIDENCE_ACQUISITION', 'QUALIFIED_DECISION_MODEL', 'OPERATOR_AUTHORITY')
$maturityOrder = @('OBSERVED', 'CODED', 'TESTED', 'SHADOW_PARITY', 'HOST_CERTIFIED', 'CUTOVER_APPROVED')
$allowedKeys = @('schema', 'sprintId', 'lifecycle', 'kind', 'mechanismId', 'title', 'judgmentClass', 'maturity', 'frequency', 'tokensMeasured', 'baseline', 'shadowParity', 'evidenceRefs')
$forbiddenKeys = @('rawUiText', 'screenshot', 'screenshotBase64', 'windowTitle', 'credentials', 'secret', 'token', 'clientData', 'privatePath', 'apiKey')

function Resolve-Ledger([string]$Explicit) {
    $p = if (-not [string]::IsNullOrWhiteSpace($Explicit)) { $Explicit } else { $defaultLedger }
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
    Write-Result ([ordered]@{ schema = 'tbg.workflow-strangler-error/v1'; state = 'HOLD_INVALID_EVENT'; error = $Message }) 1
}
function Read-Ledger([string]$Path) {
    $records = @()
    $bad = 0
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        foreach ($line in $lines) {
            try { $records += ($line | ConvertFrom-Json -ErrorAction Stop) } catch { $bad++ }
        }
    }
    return [pscustomobject]@{ Records = $records; BadLines = $bad }
}

$ledger = Resolve-Ledger $LedgerPath
$actionKey = $Action.Trim().ToLowerInvariant()
switch ($actionKey) {
    'record' {
        $raw = $EventJson
        if (-not [string]::IsNullOrWhiteSpace($EventFile)) {
            $file = $EventFile
            if (-not [IO.Path]::IsPathRooted($file)) { $file = Join-Path $RepoRoot $file }
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Stop-Invalid "event file not found: $file" }
            $raw = Get-Content -LiteralPath $file -Raw
        }
        if ([string]::IsNullOrWhiteSpace($raw)) { $raw = [Console]::In.ReadToEnd() }
        if ([string]::IsNullOrWhiteSpace($raw)) { Stop-Invalid 'no strangler event JSON supplied' }
        $ev = $null
        try { $ev = $raw | ConvertFrom-Json -ErrorAction Stop } catch { Stop-Invalid "invalid JSON: $($_.Exception.Message)" }
        foreach ($prop in $ev.PSObject.Properties) {
            if ($forbiddenKeys -contains $prop.Name) { Stop-Invalid "forbidden raw field '$($prop.Name)': events carry opaque ids only" }
            if ($allowedKeys -notcontains $prop.Name) { Stop-Invalid "unknown field '$($prop.Name)'" }
        }
        if ([string]$ev.schema -ne $eventSchema) { Stop-Invalid "schema must be $eventSchema" }
        $sid = [string]$ev.sprintId
        if ($sid -notmatch '^[a-z0-9][a-z0-9._-]{2,79}$') { Stop-Invalid "sprintId must match ^[a-z0-9][a-z0-9._-]{2,79}$" }
        $lifecycle = [string]$ev.lifecycle
        if ($lifecycle -notmatch '^[a-z0-9][a-z0-9._-]{1,79}$') { Stop-Invalid 'lifecycle must be an opaque lifecycle id' }
        $kind = ([string]$ev.kind).ToUpperInvariant()
        if ($kinds -notcontains $kind) { Stop-Invalid "kind must be OBSERVED or NO_OPPORTUNITY" }
        $record = [ordered]@{
            schema       = $eventSchema
            eventId      = 'str-' + [guid]::NewGuid().ToString('N').Substring(0, 16)
            recordedUtc  = (Get-Date).ToUniversalTime().ToString('o')
            sprintId     = $sid
            lifecycle    = $lifecycle
            kind         = $kind
        }
        if ($kind -eq 'OBSERVED') {
            $mechanismId = [string]$ev.mechanismId
            if ($mechanismId -notmatch '^[a-z0-9][a-z0-9._-]{1,79}$') { Stop-Invalid 'OBSERVED events require an opaque mechanismId' }
            $judgment = ([string]$ev.judgmentClass).ToUpperInvariant()
            if ($judgmentClasses -notcontains $judgment) { Stop-Invalid "judgmentClass must be one of $($judgmentClasses -join ', ')" }
            $maturity = ([string]$ev.maturity).ToUpperInvariant()
            if ($maturityOrder -notcontains $maturity) { Stop-Invalid "maturity must be one of $($maturityOrder -join ', ')" }
            $title = [string]$ev.title
            if ($null -eq $ev.PSObject.Properties['title'] -or [string]::IsNullOrWhiteSpace($title)) { Stop-Invalid 'OBSERVED events require a short opaque title' }
            if ($title.Length -gt 160) { Stop-Invalid 'title must be 160 characters or fewer' }
            $frequency = 0
            if ($null -ne $ev.PSObject.Properties['frequency'] -and $null -ne $ev.frequency) {
                if (-not ($ev.frequency -is [int] -or $ev.frequency -is [long]) -or [long]$ev.frequency -lt 0) { Stop-Invalid 'frequency must be a non-negative integer' }
                $frequency = [int]$ev.frequency
            }
            $tokensMeasured = $null
            if ($null -ne $ev.PSObject.Properties['tokensMeasured'] -and $null -ne $ev.tokensMeasured) {
                if (-not ($ev.tokensMeasured -is [int] -or $ev.tokensMeasured -is [long]) -or [long]$ev.tokensMeasured -lt 0) { Stop-Invalid 'tokensMeasured must be null (UNKNOWN) or a non-negative integer' }
                $tokensMeasured = [long]$ev.tokensMeasured
            }
            $baseline = 'MANUAL_AGENT'
            if ($null -ne $ev.PSObject.Properties['baseline'] -and [string]$ev.baseline) {
                $baseline = ([string]$ev.baseline).ToUpperInvariant()
                if (@('MANUAL_AGENT', 'CODE', 'NONE') -notcontains $baseline) { Stop-Invalid 'baseline must be MANUAL_AGENT, CODE, or NONE' }
            }
            $shadowParity = 'NOT_APPLICABLE'
            if ($null -ne $ev.PSObject.Properties['shadowParity'] -and [string]$ev.shadowParity) {
                $shadowParity = ([string]$ev.shadowParity).ToUpperInvariant()
                if (@('NOT_APPLICABLE', 'NOT_RUN', 'MATCH', 'MISMATCH') -notcontains $shadowParity) { Stop-Invalid 'shadowParity must be NOT_APPLICABLE, NOT_RUN, MATCH, or MISMATCH' }
            }
            $evidenceRefs = @()
            if ($null -ne $ev.PSObject.Properties['evidenceRefs']) { $evidenceRefs = @($ev.evidenceRefs | ForEach-Object { [string]$_ }) }
            if ($maturity -ne 'OBSERVED' -and $evidenceRefs.Count -eq 0) { Stop-Invalid 'maturity beyond OBSERVED requires at least one evidenceRef' }
            $record['mechanismId'] = $mechanismId
            $record['title'] = $title
            $record['judgmentClass'] = $judgment
            $record['maturity'] = $maturity
            $record['frequency'] = $frequency
            $record['tokensMeasured'] = $tokensMeasured
            $record['baseline'] = $baseline
            $record['shadowParity'] = $shadowParity
            $record['evidenceRefs'] = @($evidenceRefs)
        }
        $dir = Split-Path -Parent $ledger
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $line = ($record | ConvertTo-Json -Compress -Depth 8)
        [IO.File]::AppendAllText($ledger, $line + "`n", (New-Object System.Text.UTF8Encoding($false)))
        Write-Result ([ordered]@{ schema = 'tbg.workflow-strangler.recorded/v1'; ledger = $ledger; event = $record }) 0
    }
    'evaluate' {
        $ledgerData = Read-Ledger $ledger
        $events = @($ledgerData.Records)
        if (-not [string]::IsNullOrWhiteSpace($SprintId)) { $events = @($events | Where-Object { [string]$_.sprintId -eq $SprintId }) }
        $violations = [System.Collections.Generic.List[string]]::new()
        $mechanisms = [ordered]@{}
        $sprints = [ordered]@{}
        $tokensKnown = [long]0
        $tokensUnknown = 0
        $index = 0
        foreach ($ev in $events) {
            $index++
            $sid = [string]$ev.sprintId
            if (-not $sprints.Contains($sid)) { $sprints[$sid] = 0 }
            $sprints[$sid] = $sprints[$sid] + 1
            if ([string]$ev.kind -ne 'OBSERVED') { continue }
            $mid = [string]$ev.mechanismId
            if (-not $mechanisms.Contains($mid)) {
                $mechanisms[$mid] = [ordered]@{
                    mechanismId   = $mid
                    lifecycles    = @()
                    sprints       = @()
                    judgmentClass = [string]$ev.judgmentClass
                    maxMaturity   = [string]$ev.maturity
                    seenMaturities = @()
                    recurrence    = $false
                    shadowChecks  = 0
                    evidenceRefs  = @()
                }
            }
            $m = $mechanisms[$mid]
            if ($m.lifecycles -notcontains [string]$ev.lifecycle) { $m.lifecycles += [string]$ev.lifecycle }
            if ($m.sprints -notcontains $sid) { $m.sprints += $sid }
            $mat = [string]$ev.maturity
            $matRank = [Array]::IndexOf($maturityOrder, $mat)
            $maxRank = [Array]::IndexOf($maturityOrder, [string]$m.maxMaturity)
            if ($matRank -gt $maxRank) { $m.maxMaturity = $mat }
            $refs = @($ev.evidenceRefs)
            foreach ($ref in $refs) { if ($m.evidenceRefs -notcontains [string]$ref) { $m.evidenceRefs += [string]$ref } }
            if ($matRank -gt 0 -and $refs.Count -eq 0) { $violations.Add("event $index ($mid): maturity $mat requires evidenceRefs") | Out-Null }
            if ($mat -eq 'SHADOW_PARITY' -and ($m.seenMaturities -notcontains 'TESTED')) { $violations.Add("event $index ($mid): SHADOW_PARITY claimed before TESTED was recorded") | Out-Null }
            if ($mat -eq 'HOST_CERTIFIED' -and ($m.seenMaturities -notcontains 'SHADOW_PARITY')) { $violations.Add("event $index ($mid): HOST_CERTIFIED claimed before SHADOW_PARITY was recorded") | Out-Null }
            if ($mat -eq 'CUTOVER_APPROVED' -and ($m.seenMaturities -notcontains 'HOST_CERTIFIED')) { $violations.Add("event $index ($mid): CUTOVER_APPROVED claimed before HOST_CERTIFIED was recorded") | Out-Null }
            if ($mat -eq 'TESTED' -and ($m.seenMaturities -notcontains 'CODED' -and $m.seenMaturities -notcontains 'OBSERVED')) { $violations.Add("event $index ($mid): TESTED claimed before CODED/OBSERVED was recorded") | Out-Null }
            if ($m.seenMaturities -notcontains $mat) { $m.seenMaturities += $mat }
            if ($null -ne $ev.PSObject.Properties['shadowParity'] -and [string]$ev.shadowParity -in @('MATCH', 'MISMATCH')) { $m.shadowChecks = $m.shadowChecks + 1 }
            if ($null -ne $ev.PSObject.Properties['tokensMeasured'] -and $null -ne $ev.tokensMeasured) { $tokensKnown += [long]$ev.tokensMeasured } else { $tokensUnknown++ }
        }
        foreach ($mid in $mechanisms.Keys) {
            $m = $mechanisms[$mid]
            $m.recurrence = (@($m.sprints).Count -gt 1)
        }
        $verdict = if ($violations.Count -eq 0) { 'PASS' } else { 'VIOLATIONS' }
        $result = [ordered]@{
            schema                 = 'tbg.workflow-strangler-evaluation/v1'
            verdict                = $verdict
            sprintFilter           = $SprintId
            eventCount             = @($events).Count
            badLedgerLines         = $ledgerData.BadLines
            sprints                = $sprints
            mechanisms             = $mechanisms
            recurrence             = @($mechanisms.Values | Where-Object { $_.recurrence } | ForEach-Object { $_.mechanismId })
            ungraduated            = @($mechanisms.Values | Where-Object { $_.maxMaturity -ne 'CUTOVER_APPROVED' } | ForEach-Object { $_.mechanismId })
            tokensMeasuredTotal    = $tokensKnown
            tokensUnknownCount     = $tokensUnknown
            tokenEconomics         = 'UNKNOWN_IS_NOT_ZERO'
            violations             = @($violations)
            proofCeiling           = 'AGENT_ATTESTED_PRIVATE_OBSERVATION_NOT_INDEPENDENT_LIVE_PROOF'
        }
        $code = if ($violations.Count -eq 0) { 0 } else { 2 }
        Write-Result $result $code
    }
    'close' {
        if ([string]::IsNullOrWhiteSpace($SprintId)) { Stop-Invalid 'close requires -SprintId' }
        $ledgerData = Read-Ledger $ledger
        $events = @($ledgerData.Records | Where-Object { [string]$_.sprintId -eq $SprintId })
        if ($events.Count -eq 0) {
            Write-Result ([ordered]@{ schema = 'tbg.workflow-strangler.closeout/v1'; sprintId = $SprintId; state = 'STRANGLER_ANNOTATION_MISSING'; allowed = $false; reason = 'record at least one OBSERVED or NO_OPPORTUNITY event for this sprint before a closeout claim' }) 3
        }
        $observed = @($events | Where-Object { [string]$_.kind -eq 'OBSERVED' })
        $noOpportunity = @($events | Where-Object { [string]$_.kind -eq 'NO_OPPORTUNITY' })
        $mechanisms = @($observed | ForEach-Object { [string]$_.mechanismId } | Sort-Object -Unique)
        Write-Result ([ordered]@{ schema = 'tbg.workflow-strangler.closeout/v1'; sprintId = $SprintId; state = 'SPRINT_CLOSEOUT_ANNOTATED'; allowed = $true; annotations = $events.Count; observed = $observed.Count; noOpportunity = $noOpportunity.Count; mechanisms = $mechanisms; note = 'annotation present is not sprint completion proof' }) 0
    }
    default {
        Write-Result ([ordered]@{ schema = 'tbg.workflow-strangler-error/v1'; state = 'HOLD_INVALID_REQUEST'; error = "unknown action '$Action'; use record, evaluate, or close" }) 1
    }
}
