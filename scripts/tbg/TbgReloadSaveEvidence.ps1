# Save-verified close evidence (fresh-save coalescence).
# Contract: docs/conventions/interoperability-enforcement.md "Fresh-save close coalescence".
# The only automated close (ForgeReload.cmd -> SAVE_VERIFIED_CLOSE) accepts a save only when
# the save file itself was written for THIS close request by the operator (fresh inside the
# grace window, never TBG_AI_AUTHORED_*). A stale save on disk or a reload-save artifact left
# by an earlier request never proves the close. The evidence check below still validates mod
# auto-save artifacts for the dev command PrepareReloadCloseNow, which ForgeReload no longer uses.
# No caller invents its own freshness rule; ForgeReload and its tests share this one.

function ConvertTo-TbgUtcDateTime {
    param([object]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) {
        if ($Value.Kind -eq [System.DateTimeKind]::Utc) { return $Value }
        if ($Value.Kind -eq [System.DateTimeKind]::Local) { return $Value.ToUniversalTime() }
        return [datetime]::SpecifyKind($Value, [System.DateTimeKind]::Utc)
    }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParse(
            $text,
            [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal,
            [ref]$parsed)) {
        return [datetime]::SpecifyKind($parsed, [System.DateTimeKind]::Utc)
    }
    return $null
}

function Test-TbgReloadSaveEvidence {
    # Returns ok + reason. ok=$true only when the save file on disk (or artifact for the
    # same request) matches bytes, sha256, and a write time at or after the request start.
    param(
        [string]$SaveFilePath,
        [bool]$ArtifactVerified = $true,
        [object]$ArtifactRequestedUtc = $null,
        [object]$ArtifactSaveLastWriteUtc = $null,
        [long]$ArtifactSaveBytes = 0,
        [string]$ArtifactSaveSha256 = '',
        [datetime]$RequestStartUtc = [datetime]::MinValue,
        [datetime]$NowUtc = [datetime]::UtcNow,
        [int]$ClockSkewSec = 2,
        [scriptblock]$Sha256Provider = $null
    )

    if (-not $ArtifactVerified) {
        return [pscustomobject]@{ ok = $false; reason = 'artifact_not_verified' }
    }
    if ($null -eq $ArtifactRequestedUtc -or [string]::IsNullOrWhiteSpace([string]$ArtifactRequestedUtc)) {
        return [pscustomobject]@{ ok = $false; reason = 'artifact_requested_utc_missing' }
    }
    $requestedUtc = ConvertTo-TbgUtcDateTime $ArtifactRequestedUtc
    if ($null -eq $requestedUtc) {
        return [pscustomobject]@{ ok = $false; reason = 'artifact_requested_utc_invalid' }
    }
    if ($RequestStartUtc -ne [datetime]::MinValue -and $requestedUtc -lt $RequestStartUtc.AddSeconds(-$ClockSkewSec)) {
        return [pscustomobject]@{ ok = $false; reason = 'artifact_stale_from_earlier_request' }
    }
    if ($requestedUtc -gt $NowUtc.AddSeconds(60)) {
        return [pscustomobject]@{ ok = $false; reason = 'artifact_requested_utc_in_future' }
    }
    if ([string]::IsNullOrWhiteSpace($SaveFilePath) -or -not (Test-Path -LiteralPath $SaveFilePath -PathType Leaf)) {
        return [pscustomobject]@{ ok = $false; reason = 'save_file_missing' }
    }
    $fi = Get-Item -LiteralPath $SaveFilePath -ErrorAction SilentlyContinue
    if ($null -eq $fi -or $fi.Length -le 0) {
        return [pscustomobject]@{ ok = $false; reason = 'save_file_empty' }
    }
    $writtenUtc = $fi.LastWriteTimeUtc
    if ($writtenUtc -lt $RequestStartUtc.AddSeconds(-$ClockSkewSec)) {
        return [pscustomobject]@{ ok = $false; reason = 'save_predates_close_request' }
    }
    if ($writtenUtc -gt $NowUtc.AddSeconds(60)) {
        return [pscustomobject]@{ ok = $false; reason = 'save_timestamp_in_future' }
    }
    $artifactWriteUtc = ConvertTo-TbgUtcDateTime $ArtifactSaveLastWriteUtc
    if ($null -eq $artifactWriteUtc) {
        return [pscustomobject]@{ ok = $false; reason = 'artifact_save_timestamp_missing' }
    }
    if ([Math]::Abs(($writtenUtc - $artifactWriteUtc).TotalSeconds) -gt $ClockSkewSec) {
        return [pscustomobject]@{ ok = $false; reason = 'save_timestamp_mismatch' }
    }
    if ($ArtifactSaveBytes -gt 0 -and [long]$fi.Length -ne $ArtifactSaveBytes) {
        return [pscustomobject]@{ ok = $false; reason = 'save_bytes_mismatch' }
    }
    if ([string]::IsNullOrWhiteSpace($ArtifactSaveSha256)) {
        return [pscustomobject]@{ ok = $false; reason = 'save_sha_missing' }
    }
    $actualSha = ''
    try {
        if ($null -ne $Sha256Provider) {
            $actualSha = ([string](& $Sha256Provider $SaveFilePath)).Trim().ToLowerInvariant()
        }
        else {
            $actualSha = (Get-FileHash -LiteralPath $SaveFilePath -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    catch {
        return [pscustomobject]@{ ok = $false; reason = 'save_sha_unreadable' }
    }
    if ($actualSha -ne $ArtifactSaveSha256.Trim().ToLowerInvariant()) {
        return [pscustomobject]@{ ok = $false; reason = 'save_sha_mismatch' }
    }

    return [pscustomobject]@{
        ok = $true
        reason = 'fresh_save_for_this_request'
        saveBytes = [long]$fi.Length
        saveLastWriteUtc = $writtenUtc
        saveSha256 = $actualSha
    }
}

function Get-TbgFreshSaveFile {
    # Fresh-only save lookup. Returns a save written inside the fresh window (operator save or
    # TBG_AI_AUTHORED_ auto-save). A stale save is never returned: $null means HOLD.
    param(
        [string]$SavesRoot,
        [datetime]$ThresholdUtc,
        [datetime]$NowUtc = [datetime]::UtcNow,
        [switch]$ExcludeAiAuthored
    )
    if ([string]::IsNullOrWhiteSpace($SavesRoot) -or -not (Test-Path -LiteralPath $SavesRoot -PathType Container)) {
        return $null
    }
    try {
        $all = @(Get-ChildItem -LiteralPath $SavesRoot -Filter '*.sav' -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Length -gt 0 -and $_.LastWriteTimeUtc -le $NowUtc.AddSeconds(60) -and $_.LastWriteTimeUtc -ge $ThresholdUtc -and (-not $ExcludeAiAuthored -or $_.Name -notlike 'TBG_AI_AUTHORED_*') } |
            Sort-Object LastWriteTimeUtc -Descending)
        if ($all.Count -eq 0) { return $null }
        return $all[0]
    }
    catch {
        return $null
    }
}
