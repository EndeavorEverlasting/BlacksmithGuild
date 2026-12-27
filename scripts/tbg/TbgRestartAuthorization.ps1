# Operator restart authorization (restart-reload lifecycle).
# The agent flag -GoalIncludesRestart is only a claim that restart is in the goal set.
# It is never proof of operator authorization. Only the human operator can create
# this artifact, through the interactive Authorize-TbgRestart.cmd command.
# Agents must never run Authorize-TbgRestart.cmd and must never create, edit, or
# delete the authorization file.

$script:TbgRestartAuthorizationSchema = 'tbg.operator-restart-authorization/v1'
$script:TbgRestartAuthorizationPhrase = 'AUTHORIZE RESTART AND RELOAD'
$script:TbgRestartAuthorizationDefaultTtlMinutes = 15
$script:TbgRestartAuthorizationMaxTtlMinutes = 30

function Get-TbgRestartAuthorizationPath {
    if (-not [string]::IsNullOrWhiteSpace($env:TBG_RESTART_AUTHORIZATION_PATH)) {
        return [string]$env:TBG_RESTART_AUTHORIZATION_PATH
    }
    $base = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($base)) { $base = [IO.Path]::GetTempPath() }
    return (Join-Path $base 'TheBlacksmithGuild\Home\operator-restart-authorization.json')
}

function ConvertTo-TbgNormalizedRepoRoot {
    param([string]$RepoRoot)
    if ([string]::IsNullOrWhiteSpace($RepoRoot)) { return '' }
    try { $full = [IO.Path]::GetFullPath($RepoRoot) } catch { $full = $RepoRoot }
    return ($full.Trim().TrimEnd('\', '/') -replace '/', '\').ToLowerInvariant()
}

function Test-TbgOperatorRestartAuthorization {
    param(
        [string]$Path = '',
        [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
        [datetime]$NowUtc = [datetime]::UtcNow,
        [int]$MaxAgeMinutes = $script:TbgRestartAuthorizationDefaultTtlMinutes
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = Get-TbgRestartAuthorizationPath }
    $decision = [ordered]@{
        schema       = 'tbg.operator-restart-authorization.decision/v1'
        valid        = $false
        state        = 'HOLD_RESTART_NOT_AUTHORIZED'
        reason       = ''
        path         = $Path
        id           = ''
        createdAtUtc = $null
        expiresAtUtc = $null
        consumed     = $false
    }
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $decision.reason = 'operator restart authorization is missing; the operator must run Authorize-TbgRestart.cmd'
        return [pscustomobject]$decision
    }
    $artifact = $null
    try { $artifact = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
    catch { $decision.reason = 'operator restart authorization is not valid JSON'; return [pscustomobject]$decision }
    if ($null -eq $artifact -or [string]$artifact.schema -ne $script:TbgRestartAuthorizationSchema) {
        $decision.reason = 'operator restart authorization schema is not ' + $script:TbgRestartAuthorizationSchema
        return [pscustomobject]$decision
    }
    if ([string]$artifact.actor -ne 'operator' -or [string]$artifact.phrase -cne $script:TbgRestartAuthorizationPhrase) {
        $decision.reason = 'operator restart authorization was not created through the human-only confirmation'
        return [pscustomobject]$decision
    }
    if ([string]::IsNullOrWhiteSpace([string]$artifact.id)) {
        $decision.reason = 'operator restart authorization has no id'
        return [pscustomobject]$decision
    }
    $decision.id = [string]$artifact.id
    if (-not [string]::IsNullOrWhiteSpace([string]$artifact.usedAtUtc)) {
        $decision.consumed = $true
        $decision.reason = 'operator restart authorization was already used'
        return [pscustomobject]$decision
    }
    if ((ConvertTo-TbgNormalizedRepoRoot ([string]$artifact.repoRoot)) -ne (ConvertTo-TbgNormalizedRepoRoot $RepoRoot)) {
        $decision.reason = 'operator restart authorization is for a different repository'
        return [pscustomobject]$decision
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$artifact.machineName) -and [string]$artifact.machineName -ne [Environment]::MachineName) {
        $decision.reason = 'operator restart authorization is for a different machine'
        return [pscustomobject]$decision
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$artifact.userName) -and [string]$artifact.userName -ne [Environment]::UserName) {
        $decision.reason = 'operator restart authorization is for a different user'
        return [pscustomobject]$decision
    }
    try {
        # ConvertFrom-Json may already turn an ISO timestamp into a local DateTime.
        # Convert from that object directly so a timezone shift is never applied twice.
        $createdRaw = $artifact.createdAtUtc
        $expiresRaw = $artifact.expiresAtUtc
        if ($createdRaw -is [datetime]) { $created = $createdRaw.ToUniversalTime() }
        elseif ($createdRaw -is [datetimeoffset]) { $created = $createdRaw.UtcDateTime }
        else { $created = [datetimeoffset]::Parse([string]$createdRaw, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime }
        if ($expiresRaw -is [datetime]) { $expires = $expiresRaw.ToUniversalTime() }
        elseif ($expiresRaw -is [datetimeoffset]) { $expires = $expiresRaw.UtcDateTime }
        else { $expires = [datetimeoffset]::Parse([string]$expiresRaw, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime }
    }
    catch {
        $decision.reason = 'operator restart authorization timestamps are invalid'
        return [pscustomobject]$decision
    }
    $decision.createdAtUtc = $created.ToString('o')
    $decision.expiresAtUtc = $expires.ToString('o')
    if ($created -gt $NowUtc.AddMinutes(2)) {
        $decision.reason = 'operator restart authorization was created in the future'
        return [pscustomobject]$decision
    }
    if ($NowUtc -gt $expires) {
        $decision.reason = 'operator restart authorization is expired'
        return [pscustomobject]$decision
    }
    if (($NowUtc - $created).TotalMinutes -gt [Math]::Max(1, $MaxAgeMinutes)) {
        $decision.reason = 'operator restart authorization is older than the allowed window'
        return [pscustomobject]$decision
    }
    $decision.valid = $true
    $decision.state = 'OPERATOR_RESTART_AUTHORIZATION_VALID'
    $decision.reason = 'fresh operator restart authorization'
    return [pscustomobject]$decision
}

function New-TbgOperatorRestartAuthorization {
    param(
        [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
        [int]$TtlMinutes = $script:TbgRestartAuthorizationDefaultTtlMinutes,
        [string]$Path = ''
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = Get-TbgRestartAuthorizationPath }
    if ($TtlMinutes -lt 1 -or $TtlMinutes -gt $script:TbgRestartAuthorizationMaxTtlMinutes) {
        throw "TtlMinutes must be between 1 and $($script:TbgRestartAuthorizationMaxTtlMinutes)"
    }
    $now = [datetime]::UtcNow
    $artifact = [ordered]@{
        schema       = $script:TbgRestartAuthorizationSchema
        id           = [guid]::NewGuid().ToString('N')
        actor        = 'operator'
        phrase       = $script:TbgRestartAuthorizationPhrase
        repoRoot     = (Resolve-Path $RepoRoot).Path
        machineName  = [Environment]::MachineName
        userName     = [Environment]::UserName
        createdAtUtc = $now.ToString('o')
        expiresAtUtc = $now.AddMinutes($TtlMinutes).ToString('o')
        usedAtUtc    = $null
        note         = 'Created by the human operator through Authorize-TbgRestart.cmd. Agents must not create or change this file.'
    }
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $json = ($artifact | ConvertTo-Json -Depth 5) -replace "`r`n", "`n"
    [IO.File]::WriteAllText($Path, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
    return [pscustomobject]$artifact
}

function Invoke-TbgConsumeOperatorRestartAuthorization {
    param([string]$Path = '', [string]$Id = '')
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = Get-TbgRestartAuthorizationPath }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        $artifact = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        if (-not [string]::IsNullOrWhiteSpace($Id) -and [string]$artifact.id -ne $Id) { return $false }
        $artifact | Add-Member -NotePropertyName usedAtUtc -NotePropertyValue ([datetime]::UtcNow.ToString('o')) -Force
        $json = ($artifact | ConvertTo-Json -Depth 5) -replace "`r`n", "`n"
        [IO.File]::WriteAllText($Path, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
        return $true
    }
    catch { return $false }
}
