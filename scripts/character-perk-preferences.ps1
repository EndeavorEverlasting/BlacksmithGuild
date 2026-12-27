# Archetype perk preference helpers.
# Reads the tracked policy and captured character rules. Pure data logic; never touches the game.

function Get-TbgCharacterPerkPreferencePolicy {
    param([string]$RepoRoot = (Split-Path -Parent $PSScriptRoot))

    $path = Join-Path $RepoRoot '.tbg/harness/policies/character-perk-preferences.policy.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Character perk preference policy not found: $path"
    }
    return ([IO.File]::ReadAllText($path) | ConvertFrom-Json)
}

function Get-TbgCharacterPerkPreferenceArchetype {
    param(
        [Parameter(Mandatory = $true)][object]$Policy,
        [string]$Archetype = 'AseraiTradeSmithCommander'
    )

    if ([string]::IsNullOrWhiteSpace($Archetype)) { throw 'Archetype id is required.' }
    $entry = $Policy.archetypes.PSObject.Properties[$Archetype]
    if ($null -eq $entry) {
        throw "Unknown archetype '$Archetype' in character perk preference policy."
    }
    return $entry.Value
}

function Resolve-TbgCharacterPerkPreferences {
    param(
        [Parameter(Mandatory = $true)][object]$Policy,
        [string]$Archetype = 'AseraiTradeSmithCommander',
        [string]$Skill = 'Steward'
    )

    $null = Get-TbgCharacterPerkPreferenceArchetype -Policy $Policy -Archetype $Archetype
    if ([string]::IsNullOrWhiteSpace($Skill)) { throw 'Skill id is required.' }
    $defaultProperty = $Policy.defaults.PSObject.Properties[$Skill]
    if ($null -eq $defaultProperty) {
        throw "No default perk preferences are codified for skill '$Skill'."
    }

    $resolved = @{}
    foreach ($entry in @($defaultProperty.Value)) {
        $level = [int]$entry.level
        if ($resolved.ContainsKey($level)) {
            throw "Duplicate default milestone $level for skill '$Skill'."
        }
        $resolved[$level] = [pscustomobject]@{
            skill = $Skill
            level = $level
            perkId = [string]$entry.perkId
            perkName = [string]$entry.perkName
            alternativeId = if ($null -eq $entry.alternativeId) { $null } else { [string]$entry.alternativeId }
            reason = [string]$entry.reason
            source = 'default'
        }
    }

    $archetypeEntry = Get-TbgCharacterPerkPreferenceArchetype -Policy $Policy -Archetype $Archetype
    $overrides = $archetypeEntry.PSObject.Properties['overrides']
    if ($null -ne $overrides -and $null -ne $overrides.Value) {
        $skillOverride = $overrides.Value.PSObject.Properties[$Skill]
        if ($null -ne $skillOverride) {
            foreach ($entry in @($skillOverride.Value)) {
                $level = [int]$entry.level
                if (-not $resolved.ContainsKey($level)) {
                    throw "Archetype '$Archetype' overrides unknown milestone $level for skill '$Skill'."
                }
                $resolved[$level] = [pscustomobject]@{
                    skill = $Skill
                    level = $level
                    perkId = [string]$entry.perkId
                    perkName = [string]$entry.perkName
                    alternativeId = if ($null -eq $entry.alternativeId) { $null } else { [string]$entry.alternativeId }
                    reason = [string]$entry.reason
                    source = "override:$Archetype"
                }
            }
        }
    }

    return @($resolved.Values | Sort-Object level)
}

function Get-TbgObjectPropertyValue {
    param([object]$Object, [string]$Name)
    if ($null -eq $Object -or [string]::IsNullOrWhiteSpace($Name)) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-TbgObservedStewardLevel {
    param([object]$Observed, [string]$Skill)
    if ($null -eq $Observed) { return $null }
    $hero = Get-TbgObjectPropertyValue -Object $Observed -Name 'hero'
    $roots = @($hero, $Observed) | Where-Object { $null -ne $_ }
    foreach ($root in $roots) {
        foreach ($containerName in @('skills', 'skillLevels', 'Skills')) {
            $container = Get-TbgObjectPropertyValue -Object $root -Name $containerName
            $value = Get-TbgObjectPropertyValue -Object $container -Name $Skill
            if ($null -ne $value) { return [int]$value }
        }
        $direct = Get-TbgObjectPropertyValue -Object $root -Name $Skill
        if ($direct -is [int] -or $direct -is [long] -or $direct -is [double]) { return [int]$direct }
    }
    return $null
}

function Get-TbgObservedPerkIds {
    param([object]$Observed)
    $ids = New-Object System.Collections.Generic.List[string]
    if ($null -eq $Observed) { return @() }
    $hero = Get-TbgObjectPropertyValue -Object $Observed -Name 'hero'
    $sources = @($hero, $Observed) | Where-Object { $null -ne $_ }
    foreach ($root in $sources) {
        foreach ($name in @('selectedPerks', 'perks', 'Perks')) {
            $value = Get-TbgObjectPropertyValue -Object $root -Name $name
            if ($null -eq $value) { continue }
            if ($value -is [string]) {
                $ids.Add($value) | Out-Null
                continue
            }
            if ($value -is [System.Collections.IDictionary]) {
                foreach ($key in $value.Keys) {
                    if ([bool]$value[$key]) { $ids.Add([string]$key) | Out-Null }
                }
                continue
            }
            foreach ($item in @($value)) {
                if ($item -is [string]) {
                    $ids.Add($item) | Out-Null
                    continue
                }
                foreach ($key in @('perkId', 'id', 'StringId', 'stringId', 'name')) {
                    $itemValue = Get-TbgObjectPropertyValue -Object $item -Name $key
                    if ($null -ne $itemValue -and -not [string]::IsNullOrWhiteSpace([string]$itemValue)) {
                        $ids.Add([string]$itemValue) | Out-Null
                        break
                    }
                }
            }
        }
    }
    return @($ids | Sort-Object -Unique)
}

function Test-TbgCharacterPerkCertificationObserved {
    param(
        [Parameter(Mandatory = $true)][object]$Policy,
        [Parameter(Mandatory = $true)][object]$Observed,
        [string]$Archetype = 'AseraiTradeSmithCommander',
        [string]$Skill = 'Steward',
        [int]$TargetLevel = 25
    )

    $preferences = @(Resolve-TbgCharacterPerkPreferences -Policy $Policy -Archetype $Archetype -Skill $Skill)
    $expected = @($preferences | Where-Object { $_.level -le $TargetLevel })
    $observedLevel = Get-TbgObservedStewardLevel -Observed $Observed -Skill $Skill
    $selected = @(Get-TbgObservedPerkIds -Observed $Observed)
    $missing = New-Object System.Collections.Generic.List[string]
    $conflicts = New-Object System.Collections.Generic.List[string]
    $reasons = New-Object System.Collections.Generic.List[string]

    if ($null -eq $observedLevel) {
        $reasons.Add("$Skill level is missing from the observed snapshot.") | Out-Null
    } elseif ($observedLevel -lt $TargetLevel) {
        $reasons.Add("$Skill level is $observedLevel; target is $TargetLevel.") | Out-Null
    }

    foreach ($preference in $expected) {
        $preferredSelected = @($selected | Where-Object { $_ -match "^$([regex]::Escape($preference.perkId))$" }).Count -gt 0
        if (-not $preferredSelected) {
            $missing.Add($preference.perkId) | Out-Null
            $reasons.Add("Preferred perk $($preference.perkId) at level $($preference.level) is not selected.") | Out-Null
        }
        if (-not [string]::IsNullOrWhiteSpace($preference.alternativeId)) {
            $alternativeSelected = @($selected | Where-Object { $_ -match "^$([regex]::Escape($preference.alternativeId))$" }).Count -gt 0
            if ($alternativeSelected) {
                $conflicts.Add($preference.alternativeId) | Out-Null
                $reasons.Add("Forbidden alternative $($preference.alternativeId) at level $($preference.level) is selected.") | Out-Null
            }
        }
    }

    return [pscustomobject]@{
        schema = 'tbg.character-perk-certification.result.v1'
        pass = ($reasons.Count -eq 0)
        archetype = $Archetype
        skill = $Skill
        targetLevel = $TargetLevel
        observedLevel = $observedLevel
        selectedPerks = $selected
        expectedPreferences = $expected
        missingPerks = @($missing.ToArray())
        conflictingAlternatives = @($conflicts.ToArray())
        reasons = @($reasons.ToArray())
        proofCeiling = 'LOCAL_OBSERVED_SNAPSHOT_CHECK_NOT_LIVE_RUN'
    }
}
