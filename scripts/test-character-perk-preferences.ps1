# Offline validator and regression test for codified archetype perk preferences.
# Reads policy, captured rules and source files only. Never touches the game.
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'character-perk-preferences.ps1')

$failures = New-Object System.Collections.Generic.List[string]
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }

function Assert-True([string]$Label, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { Add-Pass $Label } else { Add-Failure "$Label $Detail" }
}

try {
    $policy = Get-TbgCharacterPerkPreferencePolicy -RepoRoot $repoRoot
    Assert-True 'policy schema' ([string]$policy.schema -eq 'tbg.character-perk-preferences.v1') ([string]$policy.schema)
    Assert-True 'policy is codified' ([string]$policy.status -eq 'codified') ([string]$policy.status)

    $rulesPath = Join-Path $repoRoot ([string]$policy.sourceRules)
    Assert-True 'source rules file exists' (Test-Path -LiteralPath $rulesPath -PathType Leaf) $rulesPath
    $rules = [IO.File]::ReadAllText($rulesPath) | ConvertFrom-Json
    Assert-True 'policy game version matches captured rules' ([string]$policy.gameVersion -eq [string]$rules.gameVersion) "policy=$($policy.gameVersion) rules=$($rules.gameVersion)"

    $perkIndex = @{}
    foreach ($perk in @($rules.perks)) { $perkIndex[[string]$perk.id] = $perk }
    $expectedStewardLevels = @($rules.perks | Where-Object { $_.skill -eq 'Steward' } | ForEach-Object { [int]$_.requiredSkill } | Sort-Object -Unique)
    Assert-True 'captured Steward milestones cover 25..275' (($expectedStewardLevels -join ',') -eq ((25..275 | Where-Object { $_ % 25 -eq 0 }) -join ',')) ($expectedStewardLevels -join ',')

    $defaultPreferences = @(Resolve-TbgCharacterPerkPreferences -Policy $policy -Archetype 'AseraiTradeSmithCommander' -Skill 'Steward')
    $defaultLevels = @($defaultPreferences | ForEach-Object { [int]$_.level })
    Assert-True 'default Steward preferences cover every captured milestone' (($defaultLevels -join ',') -eq ($expectedStewardLevels -join ',')) ($defaultLevels -join ',')
    Assert-True 'default Steward preference count is 11' ($defaultPreferences.Count -eq 11) ([string]$defaultPreferences.Count)

    foreach ($preference in $defaultPreferences) {
        $rule = $perkIndex[$preference.perkId]
        if ($null -eq $rule) { Add-Failure "unknown preferred perk id $($preference.perkId) at level $($preference.level)"; continue }
        Assert-True "perk $($preference.perkId) belongs to Steward" ([string]$rule.skill -eq 'Steward') ([string]$rule.skill)
        Assert-True "perk $($preference.perkId) matches milestone $($preference.level)" ([int]$rule.requiredSkill -eq [int]$preference.level) ([string]$rule.requiredSkill)
        Assert-True "perk name $($preference.perkId) matches rules" ([string]$rule.name -eq [string]$preference.perkName) "policy=$($preference.perkName) rules=$($rule.name)"
        $expectedAlternative = if ($null -eq $rule.alternative) { '' } else { [string]$rule.alternative }
        $policyAlternative = if ($null -eq $preference.alternativeId) { '' } else { [string]$preference.alternativeId }
        Assert-True "alternative for $($preference.perkId) matches rules" ($policyAlternative -eq $expectedAlternative) "policy=$policyAlternative rules=$expectedAlternative"
        if ($policyAlternative) {
            $alternativeRule = $perkIndex[$policyAlternative]
            Assert-True "alternative $policyAlternative is paired back to $($preference.perkId)" ($null -ne $alternativeRule -and [string]$alternativeRule.alternative -eq [string]$preference.perkId) ''
        }
        Assert-True "reason is recorded for $($preference.perkId)" (-not [string]::IsNullOrWhiteSpace([string]$preference.reason))
    }

    $registryPath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/AutoCharacterBuild/CharacterPerkPreferenceRegistry.cs'
    $registryText = Get-Content -LiteralPath $registryPath -Raw
    $profileIds = @('ForgeQuartermasterWarlord') + @([regex]::Matches($registryText, 'Build\(\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
    $archetypeIds = @($profileIds | Sort-Object -Unique) + @('AseraiTradeSmithCommander')
    foreach ($archetypeId in ($archetypeIds | Sort-Object -Unique)) {
        $entry = $policy.archetypes.PSObject.Properties[$archetypeId]
        Assert-True "archetype $archetypeId exists in policy" ($null -ne $entry) ''
        if ($null -eq $entry) { continue }
        $resolved = @(Resolve-TbgCharacterPerkPreferences -Policy $policy -Archetype $archetypeId -Skill 'Steward')
        Assert-True "archetype $archetypeId resolves all Steward milestones" ((@($resolved | ForEach-Object { [int]$_.level }) -join ',') -eq ($expectedStewardLevels -join ',')) ''
        foreach ($preference in $resolved) {
            Assert-True "archetype $archetypeId perk $($preference.perkId) is valid" ($perkIndex.ContainsKey($preference.perkId) -and [int]$perkIndex[$preference.perkId].requiredSkill -eq [int]$preference.level) ''
        }
    }

    $warCaptain = @(Resolve-TbgCharacterPerkPreferences -Policy $policy -Archetype 'WarCaptain' -Skill 'Steward')
    Assert-True 'WarCaptain overrides Steward 50 to Seven Veterans' (($warCaptain | Where-Object { $_.level -eq 50 }).perkId -eq 'StewardSevenVeterans') ''
    Assert-True 'WarCaptain overrides Steward 250 to Master of Warcraft' (($warCaptain | Where-Object { $_.level -eq 250 }).perkId -eq 'StewardMasterOfWarcraft') ''
    Assert-True 'default Steward 250 remains Master of Planning' (($defaultPreferences | Where-Object { $_.level -eq 250 }).perkId -eq 'StewardMasterOfPlanning') ''

    $allPerkIds = @($defaultPreferences | ForEach-Object { $_.perkId }) + @($warCaptain | ForEach-Object { $_.perkId }) | Sort-Object -Unique
    foreach ($perkId in $allPerkIds) {
        Assert-True "C# registry mirrors $perkId" ($registryText.Contains('"' + $perkId + '"')) ''
    }
    Assert-True 'C# registry exposes ordered lookup' ($registryText -match 'GetOrderedPreferences' -and $registryText -match 'GetPreferredPerkId') ''
    $progressionText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs') -Raw
    $autoBuildText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/AutoCharacterBuild/AutoCharacterBuildService.cs') -Raw
    $trainerText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/Trainer/TrainerModelService.cs') -Raw
    Assert-True 'progression helper applies preferred perks' ($progressionText -match 'EnsurePreferredPerks') ''
    Assert-True 'auto character build applies preferred perks' ($autoBuildText -match 'EnsurePreferredPerks') ''
    Assert-True 'trainer skill target applies preferred perks' ($trainerText -match 'EnsurePreferredPerks') ''

    $live = $policy.liveCertification
    Assert-True 'live certification target is Steward 25' ([string]$live.skill -eq 'Steward' -and [int]$live.targetLevel -eq 25) ''
    $livePrefs = @(Resolve-TbgCharacterPerkPreferences -Policy $policy -Archetype ([string]$live.archetype) -Skill ([string]$live.skill))
    $liveTargetPref = $livePrefs | Where-Object { $_.level -eq [int]$live.targetLevel } | Select-Object -First 1
    Assert-True 'live certification expects Frugal at Steward 25' ($null -ne $liveTargetPref -and $liveTargetPref.perkId -eq 'StewardFrugal') ''
    Assert-True 'live certification forbids Warrior Diet alternative' ([string]$liveTargetPref.alternativeId -eq "StewardWarriorsDiet") ''
    Assert-True 'live run is not claimed proven' ($live.liveRunProven -eq $false) ''

    $unknownBlocked = $false
    try { Resolve-TbgCharacterPerkPreferences -Policy $policy -Archetype 'NoSuchArchetype' -Skill 'Steward' | Out-Null }
    catch { $unknownBlocked = $_.Exception.Message -match 'Unknown archetype' }
    Assert-True 'unknown archetype fails closed' $unknownBlocked ''

    $good = [pscustomobject]@{ hero = [pscustomobject]@{ skills = [pscustomobject]@{ Steward = 25 }; perks = @('StewardFrugal') } }
    $goodResult = Test-TbgCharacterPerkCertificationObserved -Policy $policy -Observed $good -Archetype 'AseraiTradeSmithCommander' -Skill 'Steward' -TargetLevel 25
    Assert-True 'observed Steward 25 with Frugal passes' $goodResult.pass ($goodResult.reasons -join '; ')

    $low = [pscustomobject]@{ hero = [pscustomobject]@{ skills = [pscustomobject]@{ Steward = 24 }; perks = @('StewardFrugal') } }
    $lowResult = Test-TbgCharacterPerkCertificationObserved -Policy $policy -Observed $low -Archetype 'AseraiTradeSmithCommander' -Skill 'Steward' -TargetLevel 25
    Assert-True 'observed Steward 24 fails target 25' (-not $lowResult.pass) ''

    $wrong = [pscustomobject]@{ hero = [pscustomobject]@{ skills = [pscustomobject]@{ Steward = 25 }; perks = @('StewardWarriorsDiet') } }
    $wrongResult = Test-TbgCharacterPerkCertificationObserved -Policy $policy -Observed $wrong -Archetype 'AseraiTradeSmithCommander' -Skill 'Steward' -TargetLevel 25
    Assert-True 'observed wrong alternative fails' (-not $wrongResult.pass -and @($wrongResult.conflictingAlternatives).Count -eq 1) ''

    $both = [pscustomobject]@{ hero = [pscustomobject]@{ skills = [pscustomobject]@{ Steward = 25 }; perks = @('StewardFrugal', 'StewardWarriorsDiet') } }
    $bothResult = Test-TbgCharacterPerkCertificationObserved -Policy $policy -Observed $both -Archetype 'AseraiTradeSmithCommander' -Skill 'Steward' -TargetLevel 25
    Assert-True 'selecting both pair perks fails' (-not $bothResult.pass -and @($bothResult.conflictingAlternatives).Count -eq 1) ''

    $tempDir = Join-Path ([IO.Path]::GetTempPath()) "tbg-perk-cert-$PID"
    New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
    try {
        $observedPath = Join-Path $tempDir 'observed.json'
        $outputPath = Join-Path $tempDir 'result.json'
        [IO.File]::WriteAllText($observedPath, ($good | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
        & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'verify-character-perk-certification.ps1') -ObservedPath $observedPath -Archetype 'AseraiTradeSmithCommander' -Skill 'Steward' -TargetLevel 25 -OutputPath $outputPath | Out-Null
        $cliExit = $LASTEXITCODE
        Assert-True 'verification CLI exits 0 on passing snapshot' ($cliExit -eq 0 -and (Test-Path -LiteralPath $outputPath)) "exit=$cliExit"
    }
    finally {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $resultDir = Join-Path $repoRoot 'artifacts/latest/character-builds'
    New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
    $result = [ordered]@{
        schema = 'tbg.character-perk-preferences.validation.v1'
        verdict = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
        passes = $passes
        failures = @($failures.ToArray())
        archetype = 'AseraiTradeSmithCommander'
        skill = 'Steward'
        milestones = $defaultLevels
        liveTargetLevel = 25
        liveTargetPerk = 'StewardFrugal'
        proofCeiling = 'LOCAL_POLICY_RULES_AND_SYNTHETIC_SNAPSHOT_NOT_LIVE_RUN'
    }
    [IO.File]::WriteAllText((Join-Path $resultDir 'character-perk-preferences.result.json'), (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
}
catch {
    Add-Failure "test crashed: $($_.Exception.Message)"
}

if ($failures.Count -gt 0) {
    Write-Host "FAIL (${passes} passed, $($failures.Count) failed)" -ForegroundColor Red
    exit 1
}
Write-Host "PASS ($passes passed, 0 failed)" -ForegroundColor Green
exit 0
