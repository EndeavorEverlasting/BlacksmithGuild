# TBG lifecycle provenance ledger library.
# Typed provenance records with chained SHA-256 digests. Private ledger lives under artifacts/ (gitignored).
# No raw UI text, screenshots, credentials, client data or private host paths belong in a record.

$script:TbgProvenanceSchema = 'tbg.lifecycle-provenance/v1'
$script:TbgProvenanceGenesis = 'GENESIS'
$script:TbgProvenanceDefaultLedger = 'artifacts/provenance/lifecycle-provenance.jsonl'
$script:TbgProvenanceActorAuthorities = @('DETERMINISTIC_CODE', 'QUALIFIED_DECISION_MODEL', 'OPERATOR_AUTHORITY', 'AGENT_ATTESTED')
$script:TbgProvenanceShadowParity = @('NOT_APPLICABLE', 'NOT_RUN', 'MATCH', 'MISMATCH')
$script:TbgProvenanceReadback = @('NOT_OBSERVED', 'OBSERVED', 'UNKNOWN')

function Get-TbgProvenanceField {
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

function ConvertTo-TbgCanonicalObject {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffffffZ') }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) { return $Value }
    if ($Value -is [System.Collections.IDictionary]) {
        $sorted = [ordered]@{}
        foreach ($key in ($Value.Keys | Sort-Object)) { $sorted[[string]$key] = ConvertTo-TbgCanonicalObject $Value[$key] }
        return $sorted
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $list = @()
        foreach ($item in $Value) { $list += , (ConvertTo-TbgCanonicalObject $item) }
        return $list
    }
    $props = @($Value.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' })
    if ($props.Count -gt 0) {
        $sorted = [ordered]@{}
        foreach ($name in ($props.Name | Sort-Object)) { $sorted[[string]$name] = ConvertTo-TbgCanonicalObject $Value.PSObject.Properties[[string]$name].Value }
        return $sorted
    }
    return [string]$Value
}

function Get-TbgCanonicalJson {
    param($Value)
    $canonical = ConvertTo-TbgCanonicalObject $Value
    return ($canonical | ConvertTo-Json -Compress -Depth 16)
}

function Get-TbgSha256Hex {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Get-TbgProvenanceLedgerTail {
    param([string]$LedgerPath)
    if (-not (Test-Path -LiteralPath $LedgerPath -PathType Leaf)) { return $script:TbgProvenanceGenesis }
    $lines = @(Get-Content -LiteralPath $LedgerPath -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($lines.Count -eq 0) { return $script:TbgProvenanceGenesis }
    try {
        $last = $lines[$lines.Count - 1] | ConvertFrom-Json -ErrorAction Stop
        $digest = [string]$last.recordDigest
        if ($digest -match '^[0-9a-f]{64}$') { return $digest }
    }
    catch { }
    return 'CORRUPT'
}

function New-TbgProvenanceRecord {
    param(
        [Parameter(Mandatory = $true)][string]$ParentRef,
        [Parameter(Mandatory = $true)][string]$Lifecycle,
        [Parameter(Mandatory = $true)][string]$Stage,
        [Parameter(Mandatory = $true)][string]$RuleId,
        [string]$RuleVersion = '1.0.0',
        [Parameter(Mandatory = $true)][string]$InputDigest,
        [Parameter(Mandatory = $true)][string]$Decision,
        [string]$ActorAuthority = 'DETERMINISTIC_CODE',
        [string]$Baseline = 'MANUAL_AGENT',
        [string]$ShadowParity = 'NOT_APPLICABLE',
        [string]$Effect = 'NO_EFFECT_DECISION_ONLY',
        [string]$ReadbackStatus = 'NOT_OBSERVED',
        [string]$ProofCeiling = 'SOURCE_LEVEL_POLICY_NOT_LIVE_HOST_CERTIFICATION',
        [string[]]$EvidenceRefs = @(),
        [string]$ObservedStateDigest = '',
        [string]$PrevRecordDigest = ''
    )
    if ($script:TbgProvenanceActorAuthorities -notcontains $ActorAuthority) { throw "invalid actorAuthority '$ActorAuthority'" }
    if ($script:TbgProvenanceShadowParity -notcontains $ShadowParity) { throw "invalid shadowParity '$ShadowParity'" }
    if ($script:TbgProvenanceReadback -notcontains $ReadbackStatus) { throw "invalid readbackStatus '$ReadbackStatus'" }
    if ($InputDigest -notmatch '^[0-9a-f]{64}$') { throw 'inputDigest must be a 64-hex sha256 digest' }
    if ([string]::IsNullOrWhiteSpace($ParentRef)) { throw 'parentRef is required' }
    if ([string]::IsNullOrWhiteSpace($RuleId)) { throw 'ruleId is required' }
    if ([string]::IsNullOrWhiteSpace($ProofCeiling)) { throw 'proofCeiling is required' }
    if ([string]::IsNullOrWhiteSpace($PrevRecordDigest)) { $PrevRecordDigest = 'GENESIS' }
    $timestamp = (Get-Date).ToUniversalTime().ToString('o')
    $body = [ordered]@{
        schema              = $script:TbgProvenanceSchema
        parentRef           = $ParentRef
        lifecycle           = $Lifecycle
        stage               = $Stage
        ruleId              = $RuleId
        ruleVersion         = $RuleVersion
        inputDigest         = $InputDigest
        observedStateDigest = $ObservedStateDigest
        decision            = $Decision
        actorAuthority      = $ActorAuthority
        baseline            = $Baseline
        shadowParity        = $ShadowParity
        effect              = $Effect
        readbackStatus      = $ReadbackStatus
        proofCeiling        = $ProofCeiling
        evidenceRefs        = @($EvidenceRefs)
        prevRecordDigest    = $PrevRecordDigest
        recordedUtc         = $timestamp
    }
    $recordId = 'prov-' + (Get-TbgSha256Hex (Get-TbgCanonicalJson $body)).Substring(0, 16)
    $body['recordId'] = $recordId
    $recordDigest = Get-TbgSha256Hex (Get-TbgCanonicalJson $body)
    $body['recordDigest'] = $recordDigest
    return $body
}

function Add-TbgProvenanceRecord {
    param($Record, [string]$LedgerPath)
    $target = $LedgerPath
    if ([string]::IsNullOrWhiteSpace($target)) { $target = $script:TbgProvenanceDefaultLedger }
    $dir = Split-Path -Parent $target
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $line = (Get-TbgCanonicalJson $Record)
    [IO.File]::AppendAllText($target, $line + "`n", (New-Object System.Text.UTF8Encoding($false)))
    return $Record
}

function Test-TbgProvenanceChain {
    param([string]$LedgerPath)
    $failures = [System.Collections.Generic.List[string]]::new()
    $count = 0
    $expectedPrev = $script:TbgProvenanceGenesis
    if (Test-Path -LiteralPath $LedgerPath -PathType Leaf) {
        $lines = @(Get-Content -LiteralPath $LedgerPath -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $count++
            try { $record = $lines[$i] | ConvertFrom-Json -ErrorAction Stop }
            catch { $failures.Add("record $($i + 1): invalid JSON") | Out-Null; continue }
            if ([string]$record.schema -ne $script:TbgProvenanceSchema) { $failures.Add("record $($i + 1): schema mismatch") | Out-Null }
            if ([string]$record.prevRecordDigest -ne $expectedPrev) { $failures.Add("record $($i + 1): prevRecordDigest chain break") | Out-Null }
            $stored = [string]$record.recordDigest
            $copy = [ordered]@{}
            foreach ($prop in $record.PSObject.Properties) {
                if ($prop.Name -ne 'recordDigest') { $copy[$prop.Name] = $prop.Value }
            }
            $recomputed = Get-TbgSha256Hex (Get-TbgCanonicalJson $copy)
            if ($stored -notmatch '^[0-9a-f]{64}$' -or $recomputed -ne $stored) { $failures.Add("record $($i + 1): recordDigest mismatch") | Out-Null }
            if ($stored -match '^[0-9a-f]{64}$') { $expectedPrev = $stored }
        }
    }
    return [ordered]@{
        schema   = 'tbg.lifecycle-provenance.verification/v1'
        ledger   = $LedgerPath
        valid    = ($failures.Count -eq 0)
        records  = $count
        failures = @($failures)
    }
}
