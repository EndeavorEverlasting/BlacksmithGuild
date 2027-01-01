# Offline validator and regression test for the general hero configuration policy.
# Reads policy and source files only. Never touches the game.
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

$failures = New-Object System.Collections.Generic.List[string]
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }

function Assert-True([string]$Label, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { Add-Pass $Label } else { Add-Failure "$Label $Detail" }
}

try {
    $policyPath = Join-Path $repoRoot '.tbg/harness/policies/hero-general-configuration.policy.json'
    Assert-True 'policy file exists' (Test-Path -LiteralPath $policyPath -PathType Leaf) $policyPath
    $policy = [IO.File]::ReadAllText($policyPath) | ConvertFrom-Json
    Assert-True 'policy schema' ([string]$policy.schema -eq 'tbg.hero-general-configuration.v1') ([string]$policy.schema)
    Assert-True 'policy is codified' ([string]$policy.status -eq 'codified') ([string]$policy.status)

    $skillOrder = @($policy.source.skillOrder)
    Assert-True 'skill order has 18 skills' ($skillOrder.Count -eq 18) ([string]$skillOrder.Count)
    $attributeOrder = @($policy.source.attributes)
    Assert-True 'attribute order has 6 attributes' ($attributeOrder.Count -eq 6) ([string]$attributeOrder.Count)

    $generalAttributes = @($policy.general.attributes.PSObject.Properties)
    Assert-True 'general has 6 attributes' ($generalAttributes.Count -eq 6) ([string]$generalAttributes.Count)
    Assert-True 'all general attributes are 10' (@($generalAttributes | Where-Object { [int]$_.Value -eq 10 }).Count -eq 6) ''

    $focusProps = @($policy.general.focus.PSObject.Properties)
    Assert-True 'general focus covers 10 skills' ($focusProps.Count -eq 10) ([string]$focusProps.Count)
    Assert-True 'all general focus values are 5' (@($focusProps | Where-Object { [int]$_.Value -eq 5 }).Count -eq 10) ''

    $archetypeProps = @($policy.archetypes.PSObject.Properties)
    Assert-True 'policy has 67 wanderer archetypes' ($archetypeProps.Count -eq 67) ([string]$archetypeProps.Count)
    $skillSets = @($archetypeProps | ForEach-Object { [string]$_.Value.skillSetId } | Sort-Object -Unique)
    Assert-True 'all 67 skill set ids are unique' ($skillSets.Count -eq 67) ([string]$skillSets.Count)

    $skillCountsOk = $true
    foreach ($entry in $archetypeProps) {
        $skills = @($entry.Value.skills.PSObject.Properties)
        if ($skills.Count -ne 18) { $skillCountsOk = $false; Add-Failure "archetype $($entry.Name) has $($skills.Count) skills" }
        foreach ($skill in $skillOrder) {
            if ($null -eq $entry.Value.skills.PSObject.Properties[$skill]) { $skillCountsOk = $false; Add-Failure "archetype $($entry.Name) misses $skill" }
        }
    }
    Assert-True 'every archetype defines all 18 skills' $skillCountsOk ''

    $statsOk = $true
    $floorsOk = $true
    foreach ($skill in $skillOrder) {
        $values = @($archetypeProps | ForEach-Object { [int]$_.Value.skills.PSObject.Properties[$skill].Value })
        $stat = $policy.general.skillStatistics.PSObject.Properties[$skill].Value
        $min = ($values | Measure-Object -Minimum).Minimum
        $mean = ($values | Measure-Object -Average).Average
        if ([int]$stat.n -ne 67) { $statsOk = $false; Add-Failure "$skill n=$($stat.n)" }
        if ([int]$stat.min -ne $min -or [int]$stat.max -ne ($values | Measure-Object -Maximum).Maximum) { $statsOk = $false; Add-Failure "$skill min/max mismatch" }
        if ([Math]::Abs([double]$stat.mean - $mean) -gt 0.1) { $statsOk = $false; Add-Failure "$skill mean $($stat.mean) vs $mean" }
        if ([double]$stat.ci95[0] -gt [double]$stat.mean -or [double]$stat.ci95[1] -lt [double]$stat.mean) { $statsOk = $false; Add-Failure "$skill CI does not contain mean" }
        if ([int]$policy.general.skillFloors.PSObject.Properties[$skill].Value -ne $min) { $floorsOk = $false; Add-Failure "$skill floor mismatch" }
    }
    Assert-True 'skill statistics match archetypes (n, min, max, mean, CI contains mean)' $statsOk ''
    Assert-True 'general skill floors equal per-skill minimum' $floorsOk ''

    $judgments = @($policy.mainCharacter.judgments)
    Assert-True 'main character judgments cover 18 skills' ($judgments.Count -eq 18) ([string]$judgments.Count)
    $steward = $judgments | Where-Object { $_.skill -eq 'Steward' } | Select-Object -First 1
    Assert-True 'Steward 39 judged below CI (probable mistake)' ([string]$steward.verdict -eq 'below_ci' -and [int]$steward.mainCharacter -eq 39 -and [string]$steward.judgment -match 'mistake') ''
    $crossbow = $judgments | Where-Object { $_.skill -eq 'Crossbow' } | Select-Object -First 1
    $throwing = $judgments | Where-Object { $_.skill -eq 'Throwing' } | Select-Object -First 1
    Assert-True 'Crossbow and Throwing below CI are not judged mistakes' ([string]$crossbow.verdict -eq 'below_ci' -and [string]$throwing.verdict -eq 'below_ci' -and [string]$crossbow.judgment -match 'not a mistake' -and [string]$throwing.judgment -match 'not a mistake') ''
    $aboveCount = @($judgments | Where-Object { $_.verdict -eq 'above_ci' }).Count
    Assert-True '15 main character skills are above CI' ($aboveCount -eq 15) ([string]$aboveCount)

    $conflicts = @($policy.conflicts)
    Assert-True 'conflicts record 4 entries' ($conflicts.Count -eq 4) ([string]$conflicts.Count)
    Assert-True 'SandBoxCore conflict is resolved to SandBox' (@($conflicts | Where-Object { $_.id -eq 'sandboxcore-vs-sandbox-skill-sets' -and $_.severity -eq 'resolved' }).Count -eq 1) ''
    Assert-True 'unreferenced vlandia_0n set is ignored' (@($conflicts | Where-Object { $_.id -eq 'sandbox-unreferenced-vlandia-0n' -and $_.severity -eq 'ignored' }).Count -eq 1) ''

    $registryPath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/AutoCharacterBuild/HeroGeneralConfigurationRegistry.cs'
    $registryText = Get-Content -LiteralPath $registryPath -Raw
    $block = [regex]::Match($registryText, 'ArchetypeRows =\s*\{(?<body>.*?)\};', [Text.RegularExpressions.RegexOptions]::Singleline).Groups['body'].Value
    $rows = @([regex]::Matches($block, '"(?<row>[^"]+)"') | ForEach-Object { $_.Groups['row'].Value })
    Assert-True 'C# registry embeds 67 archetype rows' ($rows.Count -eq 67) ([string]$rows.Count)
    $mirrorOk = $true
    foreach ($row in $rows) {
        $parts = $row.Split('|')
        if ($parts.Length -ne 6) { $mirrorOk = $false; Add-Failure "C# row $($parts[0]) has $($parts.Length) fields"; continue }
        $id = $parts[0]
        $entry = $policy.archetypes.PSObject.Properties[$id]
        if ($null -eq $entry) { $mirrorOk = $false; Add-Failure "C# row $id is not in policy"; continue }
        $vals = @($parts[5].Split(',') | ForEach-Object { [int]$_ })
        $expected = @($skillOrder | ForEach-Object { [int]$entry.Value.skills.PSObject.Properties[$_].Value })
        if (($vals -join ',') -ne ($expected -join ',')) { $mirrorOk = $false; Add-Failure "C# row $id skill values differ from policy" }
        if ($parts[2] -ne [string]$entry.Value.culture -or $parts[3] -ne [string]$entry.Value.name -or $parts[1] -ne [string]$entry.Value.skillSetId) { $mirrorOk = $false; Add-Failure "C# row $id metadata differs from policy" }
    }
    Assert-True 'C# registry mirrors every policy archetype skill value' $mirrorOk ''
    Assert-True 'C# registry mirrors general attributes and focus' ($registryText -match 'GeneralAttributes' -and $registryText -match 'GeneralFocus' -and $registryText -match 'GeneralSkillFloors') ''
    Assert-True 'C# registry exposes generation entry points' ($registryText -match 'GenerateForDoctrine' -and $registryText -match 'GenerateForCulture' -and $registryText -match 'TryMatchArchetypeByName') ''
    Assert-True 'C# registry records confidence bands' ($registryText -match 'HeroConfidenceBand' -and $registryText -match 'CiLow') ''

    $kinds = @($policy.configurationKinds)
    Assert-True 'policy defines 4 configuration kinds' ($kinds.Count -eq 4) ([string]$kinds.Count)
    Assert-True 'configuration kinds are Hero, Wanderer, Companion, Suitor' ((@($kinds | ForEach-Object { [string]$_.kind }) -join ',') -eq 'Hero,Wanderer,Companion,Suitor') ''
    Assert-True 'each kind has its own runtime type' (@($kinds | Where-Object { [string]$_.runtimeType -in @('HeroConfiguration','WandererConfiguration','CompanionConfiguration','SuitorConfiguration') }).Count -eq 4) ''
    $suitorTraits = $policy.suitorTraitTargets
    Assert-True 'suitor trait targets: 4 good traits at 2, Calculating at -2' ([int]$suitorTraits.Valor -eq 2 -and [int]$suitorTraits.Honor -eq 2 -and [int]$suitorTraits.Mercy -eq 2 -and [int]$suitorTraits.Generosity -eq 2 -and [int]$suitorTraits.Calculating -eq -2) ''
    $traitTotalOk = $true
    foreach ($trait in @($policy.traitStatistics.PSObject.Properties)) {
        $dist = $trait.Value.distribution
        if (([int]$dist.'-1' + [int]$dist.'0' + [int]$dist.'1') -ne 67) { $traitTotalOk = $false; Add-Failure "trait $($trait.Name) distribution does not total 67" }
    }
    Assert-True 'trait statistics cover all 5 traits and total 67' (@($policy.traitStatistics.PSObject.Properties).Count -eq 5 -and $traitTotalOk) ''
    Assert-True 'wanderer trait values stay in -1..+1' (-not ($policy.archetypes.PSObject.Properties | Where-Object { $_.Value.traits.PSObject.Properties | Where-Object { [int]$_.Value -lt -1 -or [int]$_.Value -gt 1 } })) ''
    Assert-True 'C# registry defines 4 kinds and their own classes' ($registryText -match 'enum HeroConfigurationKind' -and $registryText -match 'class HeroConfiguration' -and $registryText -match 'class WandererConfiguration' -and $registryText -match 'class CompanionConfiguration' -and $registryText -match 'class SuitorConfiguration') ''
    Assert-True 'C# registry has kind-specific generators' ($registryText -match 'GenerateHero\(\)' -and $registryText -match 'GenerateWanderer\(' -and $registryText -match 'GenerateCompanion\(' -and $registryText -match 'GenerateSuitor\(\)' -and $registryText -match 'GenerateByKind\(') ''
    Assert-True 'C# suitor trait targets mirror policy' ($registryText -match 'SuitorTraitTargets' -and $registryText -match '\{ "Valor", 2 \}' -and $registryText -match '\{ "Calculating", -2 \}') ''

    $servicePath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/AutoCharacterBuild/HeroGeneralConfigurationService.cs'
    $serviceText = Get-Content -LiteralPath $servicePath -Raw
    Assert-True 'service applies attributes, focus, floors and preferred perks' ($serviceText -match 'EnsureAttribute' -and $serviceText -match 'EnsureFocus' -and $serviceText -match 'EnsureSkillFloor' -and $serviceText -match 'EnsurePreferredPerks') ''
    Assert-True 'service writes both report files' ($serviceText -match 'BlacksmithGuild_HeroGeneralConfiguration\.json' -and $serviceText -match 'BlacksmithGuild_HeroGeneralConfigurationApply\.json') ''
    Assert-True 'service applies traits per kind and preserves Hero traits' ($serviceText -match 'TraitSource != "preserve"' -and $serviceText -match 'SetTraitLevel' -and $serviceText -match 'FindTrait') ''
    Assert-True 'service resolves main hero as Hero and companions as Companion' ($serviceText -match 'GenerateHero\(\)' -and $serviceText -match 'GenerateCompanion\(' -and $serviceText -match 'GenerateCompanionForCulture') ''

    $registryCmdText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs') -Raw
    $busText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandBus.cs') -Raw
    $surfaceText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CommandSurfaceService.cs') -Raw
    $namesText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/dev-command-names.ps1') -Raw
    Assert-True 'DevCommandRegistry registers both commands' ($registryCmdText -match 'HeroGeneralConfigurationService\.GenerateCommand' -and $registryCmdText -match 'HeroGeneralConfigurationService\.ApplyCommand') ''
    Assert-True 'DevCommandBus routes both commands' ($busText -match 'case AutoCharacterBuild\.HeroGeneralConfigurationService\.GenerateCommand' -and $busText -match 'case AutoCharacterBuild\.HeroGeneralConfigurationService\.ApplyCommand') ''
    Assert-True 'Apply command is gated as risky mutation' ($busText -match 'HeroGeneralConfigurationService\.ApplyCommand' -and $surfaceText -match 'HeroGeneralConfigurationService\.ApplyCommand') ''
    Assert-True 'dev-command-names.ps1 lists both commands' ($namesText -match "'GenerateHeroGeneralConfigurations'" -and $namesText -match "'ApplyHeroGeneralConfiguration'") ''

    $resultDir = Join-Path $repoRoot 'artifacts/latest/character-builds'
    New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
    $result = [ordered]@{
        schema = 'tbg.hero-general-configuration.validation.v1'
        verdict = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
        passes = $passes
        failures = @($failures.ToArray())
        archetypeCount = $archetypeProps.Count
        belowCi = @($judgments | Where-Object { $_.verdict -eq 'below_ci' } | ForEach-Object { $_.skill })
        aboveCi = $aboveCount
        probableMistake = 'Steward'
        proofCeiling = 'LOCAL_POLICY_RULES_AND_SOURCE_MIRROR_NOT_LIVE_RUN'
    }
    [IO.File]::WriteAllText((Join-Path $resultDir 'hero-general-configuration.result.json'), (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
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
