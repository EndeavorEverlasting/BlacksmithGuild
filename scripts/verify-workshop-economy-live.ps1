# TBG workshop economy live certification (rule TBG-WORKSHOP-ECONOMY-001).
# Read-only check that compares live game artifacts with the repo ledger, state, and report:
#   build identity, installed DLL, loaded DLL, live session, snapshot ACK, watch log rows,
#   delta rows, war-state fields, same-type workshop separation, ledger ingest, state, report,
#   and goods price watch rows, price war rows, price ledger ingest, trend state, price report.
# Sends no game input and mutates no game or save state. Writes one evidence JSON file unless -NoWrite.
param(
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path,
    [string]$GameRoot = '',
    [string]$OutputPath = '',
    [switch]$NoWrite
)

$ErrorActionPreference = 'Stop'
$ruleId = 'TBG-WORKSHOP-ECONOMY-001'
$schema = 'tbg.workshop-economy-live-cert/v1'
$maxHeartbeatAgeMinutes = 15
$maxDllSkewSeconds = 2

function Get-Prop {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-UtcDate {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) {
        $dt = [datetime]$Value
        if ($dt.Kind -eq [System.DateTimeKind]::Unspecified) { return [datetime]::SpecifyKind($dt, [System.DateTimeKind]::Utc) }
        return $dt.ToUniversalTime()
    }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParse($text, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) {
        return $parsed.ToUniversalTime()
    }
    return $null
}

function Read-JsonFile {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    # The running game rewrites these files often, so a read can catch a missing, empty, or
    # partial file. Retry a few times before treating the file as missing.
    for ($attempt = 0; $attempt -lt 6; $attempt++) {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            try {
                $text = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
                if (-not [string]::IsNullOrWhiteSpace($text)) {
                    return ($text | ConvertFrom-Json)
                }
            }
            catch { }
        }
        Start-Sleep -Milliseconds 250
    }
    return $null
}

function Read-JsonLines {
    param([string]$Path)
    $rows = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    foreach ($line in @(Get-Content -LiteralPath $Path)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try { $rows.Add(($line | ConvertFrom-Json)) | Out-Null } catch { }
    }
    return @($rows.ToArray())
}

function Read-JsonLinesSince {
    param([string]$Path, [datetime]$Since)
    $rows = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    $threshold = $Since.AddSeconds(-1)
    foreach ($line in @(Get-Content -LiteralPath $Path)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $match = [regex]::Match($line, '"observedAtUtc":"([^"]+)"')
        if (-not $match.Success) { continue }
        $observed = Get-UtcDate $match.Groups[1].Value
        if ($null -eq $observed -or $observed -lt $threshold) { continue }
        try { $rows.Add(($line | ConvertFrom-Json)) | Out-Null } catch { }
    }
    return @($rows.ToArray())
}

function Get-JsonLineIds {
    param([string]$Path)
    $ids = @{}
    $count = 0
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return [pscustomobject]@{ Count = 0; Ids = $ids } }
    foreach ($line in @(Get-Content -LiteralPath $Path)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $count++
        $match = [regex]::Match($line, '"observationId":"([^"]+)"')
        if ($match.Success) { $ids[$match.Groups[1].Value] = $true }
    }
    return [pscustomobject]@{ Count = $count; Ids = $ids }
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Text)
    $parent = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

$checks = New-Object System.Collections.Generic.List[object]
function Add-Check {
    param([string]$Name, [string]$Status, [string]$Detail)
    $checks.Add([ordered]@{ name = $Name; status = $Status; detail = $Detail }) | Out-Null
    $color = 'Green'
    if ($Status -eq 'WARN') { $color = 'Yellow' }
    if ($Status -eq 'FAIL') { $color = 'Red' }
    Write-Host ("{0} {1}: {2}" -f $Status, $Name, $Detail) -ForegroundColor $color
}

if ([string]::IsNullOrWhiteSpace($GameRoot)) {
    . (Join-Path $RepoRoot 'scripts\bannerlord-paths.ps1')
    $GameRoot = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
}
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).Path

$repoDll = Join-Path $RepoRoot 'Module\BlacksmithGuild\bin\Win64_Shipping_Client\BlacksmithGuild.dll'
$installedDll = Join-Path $GameRoot 'Modules\BlacksmithGuild\bin\Win64_Shipping_Client\BlacksmithGuild.dll'
$pendingPath = Join-Path $GameRoot 'BlacksmithGuild_PendingReload.json'
$ackPath = Join-Path $GameRoot 'BlacksmithGuild_CommandAck.json'
$watchLogPath = Join-Path $GameRoot 'BlacksmithGuild_WorkshopProfitLog.jsonl'
$docsRoot = Join-Path $env:USERPROFILE 'Documents\Mount and Blade II Bannerlord'
. (Join-Path $RepoRoot 'scripts\bannerlord-paths.ps1')
$crashPath = Find-NewestExistingPath -Candidates (Get-CrashContextJsonCandidates -BannerlordRoot $GameRoot) -Preferred (Join-Path $GameRoot 'BlacksmithGuild_CrashContext.json')
$lifecyclePath = Find-NewestExistingPath -Candidates (Get-AssistiveArtifactCandidates -BannerlordRoot $GameRoot -FileName 'BlacksmithGuild_RuntimeLifecycle.json') -Preferred (Join-Path $GameRoot 'BlacksmithGuild_RuntimeLifecycle.json')
$ledgerPath = Join-Path $RepoRoot 'docs\evidence\economy\workshop-profit-ledger.jsonl'
$statePath = Join-Path $RepoRoot 'docs\evidence\economy\workshop-economy-state.json'
$reportPath = Join-Path $RepoRoot 'docs\evidence\economy\workshop-profitability-report.md'
$priceLogPath = Join-Path $GameRoot 'BlacksmithGuild_GoodsPriceLog.jsonl'
$priceLedgerPath = Join-Path $RepoRoot 'docs\evidence\economy\goods-price-ledger.jsonl'
$priceTrendsPath = Join-Path $RepoRoot 'docs\evidence\economy\goods-price-trends.json'
$priceReportPath = Join-Path $RepoRoot 'docs\evidence\economy\goods-price-report.md'

if (-not (Test-Path -LiteralPath $installedDll -PathType Leaf)) {
    Add-Check -Name 'installed-dll-matches-repo-build' -Status 'FAIL' -Detail "missing installed DLL: $installedDll"
} elseif (-not (Test-Path -LiteralPath $repoDll -PathType Leaf)) {
    Add-Check -Name 'installed-dll-matches-repo-build' -Status 'FAIL' -Detail "missing repo build DLL: $repoDll"
} else {
    $installedHash = (Get-FileHash -LiteralPath $installedDll -Algorithm SHA256).Hash
    $repoHash = (Get-FileHash -LiteralPath $repoDll -Algorithm SHA256).Hash
    if ($installedHash -eq $repoHash) {
        Add-Check -Name 'installed-dll-matches-repo-build' -Status 'PASS' -Detail "sha256=$($installedHash.Substring(0, 16)) bytes=$((Get-Item -LiteralPath $installedDll).Length)"
    } else {
        Add-Check -Name 'installed-dll-matches-repo-build' -Status 'FAIL' -Detail "repo sha256=$($repoHash.Substring(0, 16)) installed sha256=$($installedHash.Substring(0, 16))"
    }
}

$pending = Read-JsonFile -Path $pendingPath
if ($null -eq $pending) {
    Add-Check -Name 'pending-reload-marker' -Status 'FAIL' -Detail "missing or unreadable $pendingPath"
} else {
    $status = [string](Get-Prop $pending 'installStatus')
    $bytes = Get-Prop $pending 'dllBytes'
    $installedBytes = if (Test-Path -LiteralPath $installedDll -PathType Leaf) { (Get-Item -LiteralPath $installedDll).Length } else { -1 }
    if ($status -eq 'installed' -and $null -ne $bytes -and [int64]$bytes -eq [int64]$installedBytes) {
        Add-Check -Name 'pending-reload-marker' -Status 'PASS' -Detail "installStatus=$status dllBytes=$bytes"
    } else {
        Add-Check -Name 'pending-reload-marker' -Status 'FAIL' -Detail "installStatus=$status dllBytes=$bytes installedBytes=$installedBytes"
    }
}

$crash = Read-JsonFile -Path $crashPath
$lifecycle = Read-JsonFile -Path $lifecyclePath
$moduleLoadedAt = Get-UtcDate (Get-Prop $lifecycle 'moduleLoadedAtUtc')
$installedWriteUtc = if (Test-Path -LiteralPath $installedDll -PathType Leaf) { (Get-Item -LiteralPath $installedDll).LastWriteTimeUtc } else { $null }
$crashDllUtc = Get-UtcDate (Get-Prop $crash 'dllUtc')
# CrashContext only carries dllUtc on some writes. The durable identity chain is:
# installed DLL write time -> moduleLoadedAtUtc in RuntimeLifecycle (loaded at or after install).
if ($null -eq $moduleLoadedAt) {
    Add-Check -Name 'loaded-dll-identity' -Status 'FAIL' -Detail "RuntimeLifecycle missing or has no moduleLoadedAtUtc: $lifecyclePath"
} elseif ($null -eq $installedWriteUtc) {
    Add-Check -Name 'loaded-dll-identity' -Status 'FAIL' -Detail 'installed DLL not found'
} elseif ($moduleLoadedAt -lt $installedWriteUtc.AddSeconds(-1 * $maxDllSkewSeconds)) {
    Add-Check -Name 'loaded-dll-identity' -Status 'FAIL' -Detail ("loaded build is older than installed DLL: installedWriteUtc={0} moduleLoadedAtUtc={1}" -f $installedWriteUtc.ToString('o'), $moduleLoadedAt.ToString('o'))
} elseif ($null -ne $crashDllUtc -and [Math]::Abs(($crashDllUtc - $installedWriteUtc).TotalSeconds) -gt $maxDllSkewSeconds) {
    Add-Check -Name 'loaded-dll-identity' -Status 'FAIL' -Detail ("CrashContext dllUtc differs from installed DLL: installedWriteUtc={0} crashDllUtc={1}" -f $installedWriteUtc.ToString('o'), $crashDllUtc.ToString('o'))
} else {
    $crashNote = if ($null -ne $crashDllUtc) { "dllUtc=" + $crashDllUtc.ToString('o') } else { 'crashDllUtc=absent' }
    Add-Check -Name 'loaded-dll-identity' -Status 'PASS' -Detail ("installedWriteUtc={0} moduleLoadedAtUtc={1} {2}" -f $installedWriteUtc.ToString('o'), $moduleLoadedAt.ToString('o'), $crashNote)
}

$heartbeat = Get-UtcDate (Get-Prop $lifecycle 'lastHeartbeatUtc')
$gameLifecycle = [string](Get-Prop $lifecycle 'lastKnownGameLifecycle')
$nowUtc = (Get-Date).ToUniversalTime()
if ($null -eq $heartbeat) {
    Add-Check -Name 'live-session' -Status 'FAIL' -Detail "RuntimeLifecycle missing or has no lastHeartbeatUtc: $lifecyclePath"
} else {
    $ageMin = [Math]::Round(($nowUtc - $heartbeat).TotalMinutes, 1)
    if ($gameLifecycle -eq 'campaign_loaded' -and $ageMin -le $maxHeartbeatAgeMinutes -and $ageMin -ge -1) {
        Add-Check -Name 'live-session' -Status 'PASS' -Detail "lifecycle=$gameLifecycle heartbeatAgeMin=$ageMin"
    } else {
        Add-Check -Name 'live-session' -Status 'FAIL' -Detail "lifecycle=$gameLifecycle heartbeatAgeMin=$ageMin maxAgeMin=$maxHeartbeatAgeMinutes"
    }
}

$ack = Read-JsonFile -Path $ackPath
if ($null -eq $ack) {
    Add-Check -Name 'snapshot-command-ack' -Status 'WARN' -Detail "no command ACK file: $ackPath"
} else {
    $ackCommand = [string](Get-Prop $ack 'command')
    $ackResult = [string](Get-Prop $ack 'result')
    $ackUtc = Get-UtcDate (Get-Prop $ack 'ackUtc')
    if ($ackCommand -ne 'WorkshopProfitSnapshotNow') {
        Add-Check -Name 'snapshot-command-ack' -Status 'WARN' -Detail "latest ACK is command=$ackCommand result=$ackResult"
    } elseif ($ackResult -ne 'Success') {
        Add-Check -Name 'snapshot-command-ack' -Status 'FAIL' -Detail "WorkshopProfitSnapshotNow result=$ackResult"
    } elseif ($null -ne $moduleLoadedAt -and $null -ne $ackUtc -and $ackUtc -ge $moduleLoadedAt.AddSeconds(-1)) {
        Add-Check -Name 'snapshot-command-ack' -Status 'PASS' -Detail ("command={0} result={1} ackUtc={2}" -f $ackCommand, $ackResult, $ackUtc.ToString('o'))
    } else {
        Add-Check -Name 'snapshot-command-ack' -Status 'WARN' -Detail 'snapshot ACK is from an earlier session; daily or map-ready samples only'
    }
}

$watchRows = @(Read-JsonLines -Path $watchLogPath)
$sessionRows = New-Object System.Collections.Generic.List[object]
if ($null -ne $moduleLoadedAt) {
    foreach ($row in $watchRows) {
        $observed = Get-UtcDate (Get-Prop $row 'observedAtUtc')
        if ($null -ne $observed -and $observed -ge $moduleLoadedAt.AddSeconds(-1)) { $sessionRows.Add($row) | Out-Null }
    }
}
$sessionRowArray = @($sessionRows.ToArray())

if ($sessionRowArray.Count -eq 0) {
    Add-Check -Name 'watch-rows-this-session' -Status 'FAIL' -Detail "no workshop watch rows at or after moduleLoadedAtUtc: $watchLogPath"
} else {
    $triggers = @($sessionRowArray | ForEach-Object { [string](Get-Prop $_ 'trigger') } | Sort-Object -Unique)
    Add-Check -Name 'watch-rows-this-session' -Status 'PASS' -Detail ("rows={0} triggers={1}" -f $sessionRowArray.Count, ($triggers -join ','))
}

$deltaRows = @($sessionRowArray | Where-Object { [bool](Get-Prop $_ 'hasBaseline') -and $null -ne (Get-Prop $_ 'elapsedDays') -and [double](Get-Prop $_ 'elapsedDays') -gt 0 })
if ($deltaRows.Count -eq 0) {
    Add-Check -Name 'delta-rows-this-session' -Status 'FAIL' -Detail 'no delta rows (hasBaseline=true, elapsedDays>0) in this session'
} else {
    Add-Check -Name 'delta-rows-this-session' -Status 'PASS' -Detail ("deltaRows={0} of sessionRows={1}" -f $deltaRows.Count, $sessionRowArray.Count)
}

$warActive = 0
$warNone = 0
$warUnknown = 0
$playerWarTrue = 0
$warEvaluated = 0
foreach ($row in $sessionRowArray) {
    $w = [string](Get-Prop $row 'warState')
    $count = Get-Prop $row 'warKingdomCount'
    if ($w -eq 'active_war') { $warActive++ }
    elseif ($w -eq 'none') { $warNone++ }
    else { $warUnknown++ }
    if (($w -eq 'active_war' -or $w -eq 'none') -and $null -ne $count) { $warEvaluated++ }
    $p = Get-Prop $row 'playerAtWar'
    if ($null -ne $p -and [bool]$p) { $playerWarTrue++ }
}
if ($warEvaluated -eq 0) {
    Add-Check -Name 'war-state-recorded' -Status 'FAIL' -Detail ("active_war={0} none={1} unknown={2} evaluated={3}" -f $warActive, $warNone, $warUnknown, $warEvaluated)
} else {
    Add-Check -Name 'war-state-recorded' -Status 'PASS' -Detail ("active_war={0} none={1} unknown={2} evaluated={3} playerAtWarTrue={4}" -f $warActive, $warNone, $warUnknown, $warEvaluated, $playerWarTrue)
}

$basisRows = @($sessionRowArray | Where-Object { [string](Get-Prop $_ 'baselineReason') -eq 'workshop_basis_changed' })
if ($basisRows.Count -eq 0) {
    Add-Check -Name 'basis-reset-churn' -Status 'PASS' -Detail 'workshop_basis_changed=0 in this session'
} else {
    Add-Check -Name 'basis-reset-churn' -Status 'WARN' -Detail ("workshop_basis_changed={0} in this session" -f $basisRows.Count)
}

$pairGroups = @{}
foreach ($row in $sessionRowArray) {
    $sid = [string](Get-Prop $row 'settlementId')
    $tid = [string](Get-Prop $row 'workshopTypeId')
    if ([string]::IsNullOrWhiteSpace($sid) -or [string]::IsNullOrWhiteSpace($tid)) { continue }
    $gk = ($sid + '|' + $tid).ToLowerInvariant()
    if (-not $pairGroups.ContainsKey($gk)) { $pairGroups[$gk] = New-Object System.Collections.Generic.List[object] }
    $pairGroups[$gk].Add($row) | Out-Null
}
$multiOwnerGroups = 0
$pairBasisRows = 0
$pairDeltaRows = 0
foreach ($gk in @($pairGroups.Keys)) {
    $g = @($pairGroups[$gk].ToArray())
    $owners = @($g | ForEach-Object { [string](Get-Prop $_ 'owner') } | Sort-Object -Unique)
    if ($owners.Count -le 1) { continue }
    $multiOwnerGroups++
    foreach ($r in $g) {
        if ([string](Get-Prop $r 'baselineReason') -eq 'workshop_basis_changed') { $pairBasisRows++ }
        if ([bool](Get-Prop $r 'hasBaseline') -and $null -ne (Get-Prop $r 'elapsedDays') -and [double](Get-Prop $r 'elapsedDays') -gt 0) { $pairDeltaRows++ }
    }
}
if ($multiOwnerGroups -eq 0) {
    Add-Check -Name 'same-type-workshops-separate' -Status 'WARN' -Detail 'no multi-owner same-type workshop group in this session'
} elseif ($pairBasisRows -gt 0) {
    Add-Check -Name 'same-type-workshops-separate' -Status 'FAIL' -Detail ("multiOwnerGroups={0} workshop_basis_changedRows={1}" -f $multiOwnerGroups, $pairBasisRows)
} else {
    Add-Check -Name 'same-type-workshops-separate' -Status 'PASS' -Detail ("multiOwnerGroups={0} pairDeltaRows={1} workshop_basis_changedRows=0" -f $multiOwnerGroups, $pairDeltaRows)
}

$ledgerRows = @(Read-JsonLines -Path $ledgerPath)
$ledgerIds = @{}
foreach ($lr in $ledgerRows) {
    $oid = [string](Get-Prop $lr 'observationId')
    if (-not [string]::IsNullOrWhiteSpace($oid)) { $ledgerIds[$oid] = $true }
}
$missingIds = 0
foreach ($row in $sessionRowArray) {
    $oid = [string](Get-Prop $row 'observationId')
    if ([string]::IsNullOrWhiteSpace($oid) -or -not $ledgerIds.ContainsKey($oid)) { $missingIds++ }
}
if ($ledgerRows.Count -eq 0) {
    Add-Check -Name 'ledger-has-session-rows' -Status 'FAIL' -Detail "missing or empty ledger: $ledgerPath"
} elseif ($missingIds -gt 0) {
    Add-Check -Name 'ledger-has-session-rows' -Status 'FAIL' -Detail ("sessionRows={0} missingFromLedger={1}; run WorkshopEconomy.cmd -Mode ingest" -f $sessionRowArray.Count, $missingIds)
} else {
    Add-Check -Name 'ledger-has-session-rows' -Status 'PASS' -Detail ("sessionRows={0} ledgerRows={1} missingFromLedger=0" -f $sessionRowArray.Count, $ledgerRows.Count)
}

$state = Read-JsonFile -Path $statePath
if ($null -eq $state) {
    Add-Check -Name 'state-consistent' -Status 'FAIL' -Detail "missing or unreadable state JSON: $statePath"
} else {
    $stateLedgerRows = Get-Prop (Get-Prop $state 'observationStatus') 'ledgerRows'
    $warBusinesses = @((Get-Prop $state 'businesses') | Where-Object { $w = [string](Get-Prop $_ 'warState'); $w -eq 'active_war' -or $w -eq 'none' }).Count
    $stateMtime = (Get-Item -LiteralPath $statePath).LastWriteTimeUtc
    $ledgerMtime = if (Test-Path -LiteralPath $ledgerPath -PathType Leaf) { (Get-Item -LiteralPath $ledgerPath).LastWriteTimeUtc } else { $null }
    $countsMatch = ($null -ne $stateLedgerRows -and [int]$stateLedgerRows -eq $ledgerRows.Count)
    $fresh = ($null -eq $ledgerMtime) -or ($stateMtime -ge $ledgerMtime.AddSeconds(-1))
    if ($countsMatch -and $fresh -and $warBusinesses -gt 0) {
        Add-Check -Name 'state-consistent' -Status 'PASS' -Detail ("ledgerRows={0} warKnownBusinesses={1}" -f $stateLedgerRows, $warBusinesses)
    } else {
        Add-Check -Name 'state-consistent' -Status 'FAIL' -Detail ("stateLedgerRows={0} ledgerRows={1} stateFresh={2} warKnownBusinesses={3}; run WorkshopEconomy.cmd -Mode report" -f $stateLedgerRows, $ledgerRows.Count, $fresh, $warBusinesses)
    }
}

if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
    Add-Check -Name 'report-refreshed' -Status 'FAIL' -Detail "missing report: $reportPath"
} else {
    $reportText = Get-Content -LiteralPath $reportPath -Raw
    $reportMtime = (Get-Item -LiteralPath $reportPath).LastWriteTimeUtc
    $ledgerMtime = if (Test-Path -LiteralPath $ledgerPath -PathType Leaf) { (Get-Item -LiteralPath $ledgerPath).LastWriteTimeUtc } else { $null }
    $fresh = ($null -eq $ledgerMtime) -or ($reportMtime -ge $ledgerMtime.AddSeconds(-1))
    $hasWarTable = ($reportText -match '## Warfare interruption watch') -and ($reportText -match '\|\s*active_war\s*\|')
    if ($fresh -and $hasWarTable) {
        Add-Check -Name 'report-refreshed' -Status 'PASS' -Detail 'report has warfare comparison rows and is newer than the ledger'
    } else {
        Add-Check -Name 'report-refreshed' -Status 'FAIL' -Detail ("reportFresh={0} hasWarTable={1}; run WorkshopEconomy.cmd -Mode report" -f $fresh, $hasWarTable)
    }
}

$priceSessionRows = @()
if ($null -ne $moduleLoadedAt) {
    $priceSessionRows = @(Read-JsonLinesSince -Path $priceLogPath -Since $moduleLoadedAt)
}
$priceDeltaRows = @($priceSessionRows | Where-Object { [bool](Get-Prop $_ 'hasBaseline') -and $null -ne (Get-Prop $_ 'elapsedDays') -and [double](Get-Prop $_ 'elapsedDays') -gt 0 })
if ($priceSessionRows.Count -eq 0) {
    Add-Check -Name 'price-watch-rows-this-session' -Status 'FAIL' -Detail "no goods price watch rows at or after moduleLoadedAtUtc: $priceLogPath"
} elseif ($priceDeltaRows.Count -eq 0) {
    Add-Check -Name 'price-watch-rows-this-session' -Status 'FAIL' -Detail ("priceRows={0} but no delta rows (hasBaseline=true, elapsedDays>0) in this session" -f $priceSessionRows.Count)
} else {
    $priceTriggers = @($priceSessionRows | ForEach-Object { [string](Get-Prop $_ 'trigger') } | Sort-Object -Unique)
    $priceItems = @($priceSessionRows | ForEach-Object { [string](Get-Prop $_ 'itemId') } | Sort-Object -Unique)
    Add-Check -Name 'price-watch-rows-this-session' -Status 'PASS' -Detail ("rows={0} deltaRows={1} items={2} triggers={3}" -f $priceSessionRows.Count, $priceDeltaRows.Count, $priceItems.Count, ($priceTriggers -join ','))
}

$priceWarActive = 0
$priceWarNone = 0
$priceWarUnknown = 0
$priceWarEvaluated = 0
foreach ($row in $priceSessionRows) {
    $w = [string](Get-Prop $row 'warState')
    $count = Get-Prop $row 'warKingdomCount'
    if ($w -eq 'active_war') { $priceWarActive++ }
    elseif ($w -eq 'none') { $priceWarNone++ }
    else { $priceWarUnknown++ }
    if (($w -eq 'active_war' -or $w -eq 'none') -and $null -ne $count) { $priceWarEvaluated++ }
}
if ($priceWarEvaluated -eq 0) {
    Add-Check -Name 'price-war-state-recorded' -Status 'FAIL' -Detail ("price rows carry no evaluated warState: active_war={0} none={1} unknown={2}" -f $priceWarActive, $priceWarNone, $priceWarUnknown)
} else {
    Add-Check -Name 'price-war-state-recorded' -Status 'PASS' -Detail ("active_war={0} none={1} unknown={2} evaluated={3}" -f $priceWarActive, $priceWarNone, $priceWarUnknown, $priceWarEvaluated)
}

$priceLedgerInfo = Get-JsonLineIds -Path $priceLedgerPath
$priceMissingIds = 0
foreach ($row in $priceSessionRows) {
    $oid = [string](Get-Prop $row 'observationId')
    if ([string]::IsNullOrWhiteSpace($oid) -or -not $priceLedgerInfo.Ids.ContainsKey($oid)) { $priceMissingIds++ }
}
if ($priceLedgerInfo.Count -eq 0) {
    Add-Check -Name 'price-ledger-has-session-rows' -Status 'FAIL' -Detail "missing or empty goods price ledger: $priceLedgerPath"
} elseif ($priceMissingIds -gt 0) {
    Add-Check -Name 'price-ledger-has-session-rows' -Status 'FAIL' -Detail ("priceSessionRows={0} missingFromPriceLedger={1}; run WorkshopEconomy.cmd -Mode ingest" -f $priceSessionRows.Count, $priceMissingIds)
} else {
    Add-Check -Name 'price-ledger-has-session-rows' -Status 'PASS' -Detail ("priceSessionRows={0} priceLedgerRows={1} missingFromPriceLedger=0" -f $priceSessionRows.Count, $priceLedgerInfo.Count)
}

$priceTrends = Read-JsonFile -Path $priceTrendsPath
$pricePhaseLabel = ''
if ($null -eq $priceTrends) {
    Add-Check -Name 'price-state-consistent' -Status 'FAIL' -Detail "missing or unreadable goods price trend state: $priceTrendsPath"
} else {
    $priceStatus = Get-Prop $priceTrends 'observationStatus'
    $pricePhase = Get-Prop $priceTrends 'phase'
    $pricePhaseLabel = [string](Get-Prop $pricePhase 'label')
    $priceLedgerRows = Get-Prop $priceStatus 'ledgerRows'
    $priceItemCount = Get-Prop $priceStatus 'itemCount'
    $allowedLabels = @('tightening', 'inflation', 'glut', 'deflation', 'stable', 'insufficient_history')
    $priceStateMtime = (Get-Item -LiteralPath $priceTrendsPath).LastWriteTimeUtc
    $priceLedgerMtime = if (Test-Path -LiteralPath $priceLedgerPath -PathType Leaf) { (Get-Item -LiteralPath $priceLedgerPath).LastWriteTimeUtc } else { $null }
    $priceCountsMatch = ($null -ne $priceLedgerRows -and [int]$priceLedgerRows -eq $priceLedgerInfo.Count)
    $priceFresh = ($null -eq $priceLedgerMtime) -or ($priceStateMtime -ge $priceLedgerMtime.AddSeconds(-1))
    if ($priceCountsMatch -and $priceFresh -and $priceItemCount -gt 0 -and $allowedLabels -contains $pricePhaseLabel) {
        Add-Check -Name 'price-state-consistent' -Status 'PASS' -Detail ("priceLedgerRows={0} items={1} phase={2}" -f $priceLedgerRows, $priceItemCount, $pricePhaseLabel)
    } else {
        Add-Check -Name 'price-state-consistent' -Status 'FAIL' -Detail ("priceStateLedgerRows={0} priceLedgerRows={1} stateFresh={2} items={3} phase={4}; run WorkshopEconomy.cmd -Mode report" -f $priceLedgerRows, $priceLedgerInfo.Count, $priceFresh, $priceItemCount, $pricePhaseLabel)
    }
}

if (-not (Test-Path -LiteralPath $priceReportPath -PathType Leaf)) {
    Add-Check -Name 'price-report-refreshed' -Status 'FAIL' -Detail "missing goods price report: $priceReportPath"
} else {
    $priceReportText = Get-Content -LiteralPath $priceReportPath -Raw
    $priceReportMtime = (Get-Item -LiteralPath $priceReportPath).LastWriteTimeUtc
    $priceLedgerMtime = if (Test-Path -LiteralPath $priceLedgerPath -PathType Leaf) { (Get-Item -LiteralPath $priceLedgerPath).LastWriteTimeUtc } else { $null }
    $priceReportFresh = ($null -eq $priceLedgerMtime) -or ($priceReportMtime -ge $priceLedgerMtime.AddSeconds(-1))
    $hasPhaseSection = $priceReportText -match '## Economy phase'
    $hasItemSection = $priceReportText -match '## Goods price trend'
    $workshopHasTrend = (Test-Path -LiteralPath $reportPath -PathType Leaf) -and ((Get-Content -LiteralPath $reportPath -Raw) -match '## Goods price trend \(live market\)')
    $priceTrendItems = if ($null -ne $priceTrends) { @((Get-Prop $priceTrends 'items')).Count } else { 0 }
    $hasReportedGoods = $priceTrendItems -gt 0 -and $priceReportText -match '\| `[a-z0-9_]+` \|'
    if ($priceReportFresh -and $hasPhaseSection -and $hasItemSection -and $workshopHasTrend -and $hasReportedGoods) {
        Add-Check -Name 'price-report-refreshed' -Status 'PASS' -Detail 'price report has phase and item trend rows, workshop report links the trend, and both are newer than the price ledger'
    } else {
        Add-Check -Name 'price-report-refreshed' -Status 'FAIL' -Detail ("priceReportFresh={0} hasPhaseSection={1} hasItemSection={2} hasReportedGoods={3} workshopHasTrend={4}; run WorkshopEconomy.cmd -Mode report" -f $priceReportFresh, $hasPhaseSection, $hasItemSection, $hasReportedGoods, $workshopHasTrend)
    }
}

$failCount = @($checks | Where-Object { $_.status -eq 'FAIL' }).Count
$warnCount = @($checks | Where-Object { $_.status -eq 'WARN' }).Count
$overall = if ($failCount -eq 0) { 'PASS' } else { 'FAIL' }

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $RepoRoot 'docs\evidence\economy\workshop-economy-live-cert.json'
}

$result = [ordered]@{
    schema         = $schema
    ruleId         = $ruleId
    generatedAtUtc = $nowUtc.ToString('o')
    readOnly       = $true
    gameRoot       = $GameRoot
    overall        = $overall
    failCount      = $failCount
    warnCount      = $warnCount
    checks         = @($checks.ToArray())
    summary        = [ordered]@{
        sessionRows        = $sessionRowArray.Count
        deltaRows          = $deltaRows.Count
        warEvaluatedRows   = $warEvaluated
        warActiveWarRows   = $warActive
        warNoneRows        = $warNone
        warUnknownRows     = $warUnknown
        playerAtWarRows    = $playerWarTrue
        basisChangedRows   = $basisRows.Count
        multiOwnerGroups   = $multiOwnerGroups
        ledgerRows         = $ledgerRows.Count
        missingLedgerIds   = $missingIds
        priceSessionRows   = $priceSessionRows.Count
        priceDeltaRows     = $priceDeltaRows.Count
        priceWarEvaluatedRows = $priceWarEvaluated
        priceLedgerRows    = $priceLedgerInfo.Count
        priceMissingLedgerIds = $priceMissingIds
        pricePhase         = $pricePhaseLabel
    }
}

if (-not $NoWrite -and -not [string]::IsNullOrWhiteSpace($OutputPath)) {
    $json = $result | ConvertTo-Json -Depth 8
    Write-Utf8NoBom -Path $OutputPath -Text ($json + [Environment]::NewLine)
    Write-Host ("Live cert evidence: {0}" -f $OutputPath) -ForegroundColor Cyan
}

Write-Host ("Workshop economy live cert: {0} (pass={1} warn={2} fail={3})" -f $overall, (@($checks | Where-Object { $_.status -eq 'PASS' }).Count), $warnCount, $failCount) -ForegroundColor $(if ($overall -eq 'PASS') { 'Green' } else { 'Red' })
if ($overall -ne 'PASS') { exit 1 }
exit 0
