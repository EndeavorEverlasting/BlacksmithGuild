# TBG Home local profile/settings store.
# Lives outside the native game and outside the repository by default:
#   %LOCALAPPDATA%\TheBlacksmithGuild\Home
# Override with TBG_HOME_DIR for tests or portable runs.
$script:TbgHomeProfileSchema = 'tbg.home.profile.v1'
$script:TbgHomeSettingsSchema = 'tbg.home.settings.v1'
$script:TbgHomeArchetypeDefault = 'AseraiTradeSmithCommander'

function Get-TbgHomeRoot {
    if (-not [string]::IsNullOrWhiteSpace($env:TBG_HOME_DIR)) {
        return $env:TBG_HOME_DIR
    }

    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        return (Join-Path $env:LOCALAPPDATA 'TheBlacksmithGuild\Home')
    }

    return (Join-Path $HOME '.local/share/tbg-home')
}

function Initialize-TbgHomeDirectory {
    $root = Get-TbgHomeRoot
    if (-not (Test-Path -LiteralPath $root -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $root | Out-Null
    }
    return $root
}

function Get-TbgHomePaths {
    $root = Initialize-TbgHomeDirectory
    return [ordered]@{
        root        = $root
        profile     = (Join-Path $root 'profile.json')
        settings    = (Join-Path $root 'settings.json')
        receipts    = (Join-Path $root 'receipts.jsonl')
        serverInfo  = (Join-Path $root 'server.json')
        serverLog   = (Join-Path $root 'server.log')
    }
}

function Get-TbgObjectProperty {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function ConvertTo-TbgBool {
    param($Value, [bool]$Default = $false)
    if ($null -eq $Value) { return $Default }
    if ($Value -is [bool]) { return $Value }
    $text = ([string]$Value).Trim().ToLowerInvariant()
    if ($text -in @('1', 'true', 'yes', 'on')) { return $true }
    if ($text -in @('0', 'false', 'no', 'off')) { return $false }
    return $Default
}

function Read-TbgHomeJsonFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    return ($raw | ConvertFrom-Json -AsHashtable)
}

function Write-TbgHomeJsonFile {
    param([string]$Path, $Value)
    $directory = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }
    $json = ($Value | ConvertTo-Json -Depth 12) + "`n"
    $tempPath = "$Path.tmp.$PID"
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tempPath, $json, $encoding)
    Move-Item -LiteralPath $tempPath -Destination $Path -Force
}

function Get-TbgHomeProfileDefaults {
    $now = [DateTime]::UtcNow.ToString('o')
    return [ordered]@{
        schema              = $script:TbgHomeProfileSchema
        profileId           = 'local-default'
        displayName         = 'Quartermaster'
        archetype           = $script:TbgHomeArchetypeDefault
        culture             = 'Aserai'
        preferredPerksPolicy = '.tbg/harness/policies/character-perk-preferences.policy.json'
        createdAtUtc        = $now
        updatedUtc          = $now
    }
}

function Get-TbgHomeSettingsDefaults {
    return [ordered]@{
        schema                    = $script:TbgHomeSettingsSchema
        keepGameFocused           = $true
        writeInGameReceipt        = $true
        defaultSkillTargets       = 'Steward=25'
        defaultGoldTarget         = 0
        preferredSettlement       = ''
        preferredGameScreen       = ''
        selectedAudioDeviceIds    = @()
        audioAutoSwitch           = $true
        audioPreferredOutput      = 'headphones'
        updatedUtc                = [DateTime]::UtcNow.ToString('o')
    }
}

function Get-TbgHomePreferredGameScreen {
    param([string]$SettingsPath = '')
    $path = $SettingsPath
    if ([string]::IsNullOrWhiteSpace($path)) {
        try { $paths = Get-TbgHomePaths; $path = [string]$paths.settings } catch { return '' }
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return '' }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return '' }
        $settings = $raw | ConvertFrom-Json -ErrorAction Stop
        return ([string](Get-TbgObjectProperty $settings 'preferredGameScreen' '')).Trim()
    }
    catch { return '' }
}

function Initialize-TbgHomeStore {
    $paths = Get-TbgHomePaths
    if (-not (Test-Path -LiteralPath $paths.profile -PathType Leaf)) {
        Write-TbgHomeJsonFile -Path $paths.profile -Value (Get-TbgHomeProfileDefaults)
    }
    if (-not (Test-Path -LiteralPath $paths.settings -PathType Leaf)) {
        Write-TbgHomeJsonFile -Path $paths.settings -Value (Get-TbgHomeSettingsDefaults)
    }
    return $paths
}

function Get-TbgHomeReceipts {
    param([int]$Limit = 25)
    $paths = Initialize-TbgHomeStore
    if (-not (Test-Path -LiteralPath $paths.receipts -PathType Leaf)) { return @() }

    $records = New-Object System.Collections.Generic.List[object]
    foreach ($line in (Get-Content -LiteralPath $paths.receipts -Encoding UTF8)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try {
            $record = $line | ConvertFrom-Json -AsHashtable
            $records.Add($record) | Out-Null
        }
        catch {
            continue
        }
    }

    $selected = @($records.ToArray() | Select-Object -Last $Limit)
    [array]::Reverse($selected)
    return $selected
}

function Add-TbgHomeReceipt {
    param(
        [Parameter(Mandatory = $true)][string]$Action,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Summary = '',
        $Detail = $null
    )
    $paths = Initialize-TbgHomeStore
    $record = [ordered]@{
        timestampUtc = [DateTime]::UtcNow.ToString('o')
        action       = $Action
        status       = $Status
        summary      = $Summary
        detail       = $Detail
    }
    $line = ($record | ConvertTo-Json -Depth 10 -Compress) + "`n"
    [System.IO.File]::AppendAllText($paths.receipts, $line, (New-Object System.Text.UTF8Encoding($false)))
    return $record
}

function Save-TbgHomeProfile {
    param($Body)
    $paths = Initialize-TbgHomeStore
    $existing = Read-TbgHomeJsonFile -Path $paths.profile
    if ($null -eq $existing) { $existing = Get-TbgHomeProfileDefaults }

    $displayName = ([string](Get-TbgObjectProperty $Body 'displayName' (Get-TbgObjectProperty $existing 'displayName' 'Quartermaster'))).Trim()
    if ([string]::IsNullOrWhiteSpace($displayName)) { throw 'displayName is required.' }
    if ($displayName.Length -gt 80) { throw 'displayName must be 80 characters or fewer.' }
    if ($displayName -match '[\x00-\x1f\x7f]') { throw 'displayName contains control characters.' }

    $archetype = ([string](Get-TbgObjectProperty $Body 'archetype' (Get-TbgObjectProperty $existing 'archetype' $script:TbgHomeArchetypeDefault))).Trim()
    if ($archetype -notmatch '^[A-Za-z0-9_.-]{1,80}$') { throw 'archetype must be 1..80 letters, digits, dot, dash, or underscore.' }

    $culture = ([string](Get-TbgObjectProperty $Body 'culture' (Get-TbgObjectProperty $existing 'culture' 'Aserai'))).Trim()
    if ($culture.Length -gt 40 -or $culture -match '[\x00-\x1f\x7f]') { throw 'culture must be 40 characters or fewer without control characters.' }

    $now = [DateTime]::UtcNow.ToString('o')
    $profile = [ordered]@{
        schema               = $script:TbgHomeProfileSchema
        profileId            = [string](Get-TbgObjectProperty $existing 'profileId' ('local-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))))
        displayName          = $displayName
        archetype            = $archetype
        culture              = $culture
        preferredPerksPolicy = [string](Get-TbgObjectProperty $existing 'preferredPerksPolicy' '.tbg/harness/policies/character-perk-preferences.policy.json')
        createdAtUtc         = [string](Get-TbgObjectProperty $existing 'createdAtUtc' $now)
        updatedUtc           = $now
    }
    Write-TbgHomeJsonFile -Path $paths.profile -Value $profile
    return $profile
}

function Test-TbgHomeSkillTargetsText {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    $trimmed = $Value.Trim()
    if ($trimmed.Length -gt 240) { throw 'defaultSkillTargets must be 240 characters or fewer.' }
    foreach ($piece in ($trimmed -split '[,;]')) {
        $item = $piece.Trim()
        if ([string]::IsNullOrWhiteSpace($item)) { continue }
        $match = [regex]::Match($item, '^[A-Za-z][A-Za-z0-9 _-]*=\d+$')
        if (-not $match.Success) { throw "Invalid defaultSkillTargets entry '$item'. Use Skill=Level, for example Steward=25." }
        $level = [int](($item -split '=')[1])
        if ($level -lt 1 -or $level -gt 1000) { throw "defaultSkillTargets level for '$item' must be 1..1000." }
    }
    return $trimmed
}

function Save-TbgHomeSettings {
    param($Body)
    $paths = Initialize-TbgHomeStore
    $existing = Read-TbgHomeJsonFile -Path $paths.settings
    if ($null -eq $existing) { $existing = Get-TbgHomeSettingsDefaults }

    $skillTargets = Test-TbgHomeSkillTargetsText -Value ([string](Get-TbgObjectProperty $Body 'defaultSkillTargets' (Get-TbgObjectProperty $existing 'defaultSkillTargets' 'Steward=25')))
    $goldTarget = [int](Get-TbgObjectProperty $Body 'defaultGoldTarget' (Get-TbgObjectProperty $existing 'defaultGoldTarget' 0))
    if ($goldTarget -lt 0 -or $goldTarget -gt 100000000) { throw 'defaultGoldTarget must be 0..100000000.' }
    $settlement = ([string](Get-TbgObjectProperty $Body 'preferredSettlement' (Get-TbgObjectProperty $existing 'preferredSettlement' ''))).Trim()
    if ($settlement -notmatch '^[A-Za-z0-9_.-]{0,80}$') { throw 'preferredSettlement must be a settlement id (0..80 safe characters).' }
    $gameScreen = ([string](Get-TbgObjectProperty $Body 'preferredGameScreen' (Get-TbgObjectProperty $existing 'preferredGameScreen' ''))).Trim()
    if ($gameScreen -notmatch '^(\\\\.\\DISPLAY\d+)?$') { throw 'preferredGameScreen must be empty or a Windows display device such as \\\\.\\DISPLAY2.' }
    $selectedAudio = @()
    foreach ($rawAudioId in @(Get-TbgObjectProperty $Body 'selectedAudioDeviceIds' (Get-TbgObjectProperty $existing 'selectedAudioDeviceIds' @()))) {
        $audioId = ([string]$rawAudioId).Trim()
        if ([string]::IsNullOrWhiteSpace($audioId)) { continue }
        if ($audioId.Length -gt 200 -or $audioId -match '[\x00-\x1f\x7f]') { throw 'selectedAudioDeviceIds contains an invalid device id.' }
        if ($selectedAudio -notcontains $audioId) { $selectedAudio += $audioId }
    }
    if ($selectedAudio.Count -gt 8) { throw 'selectedAudioDeviceIds has too many entries.' }
    $preferredOutput = ([string](Get-TbgObjectProperty $Body 'audioPreferredOutput' (Get-TbgObjectProperty $existing 'audioPreferredOutput' 'headphones'))).Trim().ToLowerInvariant()
    if ($preferredOutput -notin @('headphones', 'bluetooth')) { throw "audioPreferredOutput must be 'headphones' or 'bluetooth'." }

    $settings = [ordered]@{
        schema                  = $script:TbgHomeSettingsSchema
        keepGameFocused         = ConvertTo-TbgBool (Get-TbgObjectProperty $Body 'keepGameFocused' (Get-TbgObjectProperty $existing 'keepGameFocused' $true)) $true
        writeInGameReceipt      = ConvertTo-TbgBool (Get-TbgObjectProperty $Body 'writeInGameReceipt' (Get-TbgObjectProperty $existing 'writeInGameReceipt' $true)) $true
        defaultSkillTargets     = $skillTargets
        defaultGoldTarget       = $goldTarget
        preferredSettlement     = $settlement
        preferredGameScreen     = $gameScreen
        selectedAudioDeviceIds  = @($selectedAudio)
        audioAutoSwitch         = ConvertTo-TbgBool (Get-TbgObjectProperty $Body 'audioAutoSwitch' (Get-TbgObjectProperty $existing 'audioAutoSwitch' $true)) $true
        audioPreferredOutput    = $preferredOutput
        updatedUtc              = [DateTime]::UtcNow.ToString('o')
    }
    Write-TbgHomeJsonFile -Path $paths.settings -Value $settings
    return $settings
}

function Get-TbgHomeLiveStatus {
    param([string]$BannerlordRoot = '')
    $candidates = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        $docs = Join-Path $env:USERPROFILE 'Documents\Mount and Blade II Bannerlord'
        $candidates.Add((Join-Path $docs 'BlacksmithGuild_Status.json')) | Out-Null
        $candidates.Add((Join-Path $docs 'BlacksmithGuild_CharacterBuildSnapshot.json')) | Out-Null
    }
    if (-not [string]::IsNullOrWhiteSpace($BannerlordRoot)) {
        $candidates.Add((Join-Path $BannerlordRoot 'BlacksmithGuild_Status.json')) | Out-Null
        $candidates.Add((Join-Path $BannerlordRoot 'BlacksmithGuild_CharacterBuildSnapshot.json')) | Out-Null
    }

    function Find-NewestCandidate([string]$FileName) {
        $best = $null
        $bestTime = [DateTime]::MinValue
        foreach ($path in $candidates) {
            if ((Split-Path -Leaf $path) -ne $FileName) { continue }
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            try {
                $item = Get-Item -LiteralPath $path -ErrorAction Stop
                if ($item.LastWriteTimeUtc -gt $bestTime) {
                    $bestTime = $item.LastWriteTimeUtc
                    $best = $path
                }
            }
            catch { continue }
        }
        return $best
    }

    $statusPath = Find-NewestCandidate 'BlacksmithGuild_Status.json'
    $snapshotPath = Find-NewestCandidate 'BlacksmithGuild_CharacterBuildSnapshot.json'
    $status = $null
    if ($statusPath) {
        try { $status = Get-Content -LiteralPath $statusPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable } catch { $status = $null }
    }
    $snapshot = $null
    if ($snapshotPath) {
        try { $snapshot = Get-Content -LiteralPath $snapshotPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable } catch { $snapshot = $null }
    }

    $live = [ordered]@{
        available    = ($null -ne $status)
        statusPath   = $statusPath
        updatedAt    = [string](Get-TbgObjectProperty $status 'updatedAt' '')
        modLoaded    = Get-TbgObjectProperty $status 'modLoaded' $false
        campaignReady = Get-TbgObjectProperty $status 'campaignReady' $false
        mainHeroReady = Get-TbgObjectProperty $status 'mainHeroReady' $false
        session      = $null
        focusContinuity = $null
        snapshot     = $null
    }
    if ($null -ne $status) {
        $session = Get-TbgObjectProperty $status 'session' $null
        if ($null -ne $session) {
            $live.session = [ordered]@{
                phase                  = [string](Get-TbgObjectProperty $session 'phase' '')
                readinessSurface       = [string](Get-TbgObjectProperty $session 'readinessSurface' '')
                settlementMenuId       = [string](Get-TbgObjectProperty $session 'settlementMenuId' '')
                campaignMapSurfaceOpen = [bool](Get-TbgObjectProperty $session 'campaignMapSurfaceOpen' $false)
                mapReady               = [bool](Get-TbgObjectProperty $session 'mapReady' $false)
                canPollFileInbox       = [bool](Get-TbgObjectProperty $session 'canPollFileInbox' $false)
            }
        }
        $focus = Get-TbgObjectProperty $status 'focusContinuity' $null
        if ($null -ne $focus) {
            $live.focusContinuity = [ordered]@{
                enabled   = [bool](Get-TbgObjectProperty $focus 'enabled' $false)
                active    = [bool](Get-TbgObjectProperty $focus 'active' $false)
                holdApplied = [bool](Get-TbgObjectProperty $focus 'holdApplied' $false)
                stopGameOnFocusLost = [bool](Get-TbgObjectProperty $focus 'stopGameOnFocusLost' $true)
                gameWindowFocused = Get-TbgObjectProperty $focus 'gameWindowFocused' $null
                patchesInstalled = [bool](Get-TbgObjectProperty $focus 'patchesInstalled' $false)
                mapFocusGuardHookInstalled = [bool](Get-TbgObjectProperty $focus 'mapFocusGuardHookInstalled' $false)
                missionEscapeFocusGuardHookInstalled = [bool](Get-TbgObjectProperty $focus 'missionEscapeFocusGuardHookInstalled' $false)
                focusLossEvents = [int](Get-TbgObjectProperty $focus 'focusLossEvents' 0)
                focusLossEventsProtected = [int](Get-TbgObjectProperty $focus 'focusLossEventsProtected' 0)
            }
        }
    }
    if ($null -ne $snapshot) {
        $live.snapshot = [ordered]@{
            generatedUtc     = [string](Get-TbgObjectProperty $snapshot 'generatedUtc' '')
            gold             = [int](Get-TbgObjectProperty $snapshot 'gold' 0)
            renown           = [int](Get-TbgObjectProperty $snapshot 'renown' 0)
            attributes       = Get-TbgObjectProperty $snapshot 'attributes' $null
            skills           = Get-TbgObjectProperty $snapshot 'skills' $null
            focus            = Get-TbgObjectProperty $snapshot 'focus' $null
            equipmentSummary = [string](Get-TbgObjectProperty $snapshot 'equipmentSummary' '')
        }
    }
    return $live
}

function Get-TbgHomeState {
    param([string]$BannerlordRoot = '')
    $paths = Initialize-TbgHomeStore
    $profile = Read-TbgHomeJsonFile -Path $paths.profile
    $settings = Read-TbgHomeJsonFile -Path $paths.settings
    return [ordered]@{
        schema      = 'tbg.home.state.v1'
        homeRoot    = $paths.root
        profile     = $profile
        settings    = $settings
        receipts    = @(Get-TbgHomeReceipts -Limit 25)
        live        = Get-TbgHomeLiveStatus -BannerlordRoot $BannerlordRoot
        generatedUtc = [DateTime]::UtcNow.ToString('o')
    }
}
