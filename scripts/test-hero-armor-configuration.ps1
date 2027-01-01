# Offline validator for the hero armor configuration policy and command wiring.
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
    $policyPath = Join-Path $repoRoot '.tbg/harness/policies/hero-armor-configuration.policy.json'
    Assert-True 'policy file exists' (Test-Path -LiteralPath $policyPath -PathType Leaf) $policyPath
    $policy = [IO.File]::ReadAllText($policyPath) | ConvertFrom-Json
    Assert-True 'policy schema' ([string]$policy.schema -eq 'tbg.hero-armor-configuration.v1') ([string]$policy.schema)
    Assert-True 'policy is codified' ([string]$policy.status -eq 'codified') ([string]$policy.status)

    $slots = @($policy.slots)
    Assert-True 'policy lists 11 equipment slots' ($slots.Count -eq 11) ([string]$slots.Count)
    Assert-True 'weapon slots are 4 skill-gated weapons' (@($slots | Where-Object { $_.group -eq 'weapon' }).Count -eq 4 -and @($slots | Where-Object { $_.group -eq 'weapon' -and $_.skillGated -eq $true }).Count -eq 4) ''
    Assert-True 'armor slots are 5 non-gated armor pieces' (@($slots | Where-Object { $_.group -eq 'armor' }).Count -eq 5 -and @($slots | Where-Object { $_.group -eq 'armor' -and $_.skillGated -eq $false }).Count -eq 5) ''
    Assert-True 'mount slots are Horse and HorseHarness' ((@($slots | Where-Object { $_.group -eq 'mount' } | ForEach-Object { $_.slot }) -join ',') -eq 'Horse,HorseHarness') ''
    $expectedIndices = @(0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11)
    Assert-True 'slot indices match Bannerlord EquipmentIndex values' ((@($slots | ForEach-Object { [int]$_.index }) -join ',') -eq ($expectedIndices -join ',')) ''

    $kinds = @($policy.kinds)
    Assert-True 'policy defines 5 armor kinds' ($kinds.Count -eq 5) ([string]$kinds.Count)
    Assert-True 'armor kinds are Hero, Wanderer, Companion, Suitor, Child' ((@($kinds | ForEach-Object { [string]$_.kind }) -join ',') -eq 'Hero,Wanderer,Companion,Suitor,Child') ''
    Assert-True 'each armor kind has its own runtime type' (@($kinds | Where-Object { [string]$_.runtimeType -in @('HeroArmorConfiguration','WandererArmorConfiguration','CompanionArmorConfiguration','SuitorArmorConfiguration','ChildArmorConfiguration') }).Count -eq 5) ''

    $copy = $policy.copyPolicy
    Assert-True 'copy policy copies battle and civilian equipment' ($copy.copyBattleEquipment -eq $true -and $copy.copyCivilianEquipment -eq $true) ''
    Assert-True 'copy policy skips main hero and clears unused slots' ($copy.skipMainHero -eq $true -and $copy.unusedSlotCleared -eq $true) ''
    Assert-True 'copy policy gates weapons by skill and always copies armor' ($copy.weaponsSkillGated -eq $true -and $copy.armorAlwaysCopied -eq $true) ''
    Assert-True 'copy policy includes children and companions' ($copy.includeChildren -eq $true -and $copy.includeCompanions -eq $true -and $copy.includeDead -eq $false) ''

    Assert-True 'auto apply policy is on by default and uses join events plus daily tick' ($policy.autoApply.enabledByDefault -eq $true -and [string]$policy.autoApply.stateFile -eq 'BlacksmithGuild_HeroArmorAutoApply.json' -and [string]$policy.autoApply.hook -match 'NewCompanionAdded' -and [string]$policy.autoApply.hook -match 'DailyTickEvent') ''
    Assert-True 'spawn policy ages are 6..60 default 20' ([int]$policy.spawnPolicy.ageMin -eq 6 -and [int]$policy.spawnPolicy.ageMax -eq 60 -and [int]$policy.spawnPolicy.defaultAge -eq 20) ''
    Assert-True 'spawn policy joins clan and applies main hero armor' ($policy.spawnPolicy.joinsPlayerClan -eq $true -and $policy.spawnPolicy.appliesMainHeroArmor -eq $true) ''

    $cmds = $policy.commands
    Assert-True 'command names match policy' ([string]$cmds.apply -eq 'ApplyHeroArmorToParty' -and [string]$cmds.autoOn -eq 'AutoApplyHeroArmorOn' -and [string]$cmds.autoOff -eq 'AutoApplyHeroArmorOff' -and [string]$cmds.spawn -eq 'SpawnDynastyHero') ''
    Assert-True 'console names match policy' ([string]$cmds.consoleApply -eq 'tbg.apply_my_armor' -and [string]$cmds.consoleAuto -eq 'tbg.auto_armor' -and [string]$cmds.consoleSpawn -eq 'tbg.spawn_dynasty_hero') ''

    $registryPath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/AutoCharacterBuild/HeroArmorConfigurationRegistry.cs'
    $registryText = Get-Content -LiteralPath $registryPath -Raw
    Assert-True 'registry defines HeroArmorKind enum with 5 kinds' ($registryText -match 'enum HeroArmorKind' -and $registryText -match 'Hero,\s*Wanderer,\s*Companion,\s*Suitor,\s*Child') ''
    Assert-True 'registry defines base and 5 armor configuration classes' ($registryText -match 'class ArmorLoadoutConfiguration' -and $registryText -match 'class HeroArmorConfiguration' -and $registryText -match 'class WandererArmorConfiguration' -and $registryText -match 'class CompanionArmorConfiguration' -and $registryText -match 'class SuitorArmorConfiguration' -and $registryText -match 'class ChildArmorConfiguration') ''
    Assert-True 'registry has kind-specific generators' ($registryText -match 'GenerateHero\(\)' -and $registryText -match 'GenerateWanderer\(\)' -and $registryText -match 'GenerateCompanion\(\)' -and $registryText -match 'GenerateSuitor\(\)' -and $registryText -match 'GenerateChild\(\)' -and $registryText -match 'GenerateByKind\(') ''
    $registrySlotsOk = $true
    foreach ($slot in $slots) {
        if ($registryText -notmatch [regex]::Escape("Slot = `"$($slot.slot)`", Index = $($slot.index), Group = `"$($slot.group)`"")) {
            $registrySlotsOk = $false
            Add-Failure "registry missing slot $($slot.slot) index $($slot.index) group $($slot.group)"
        }
    }
    Assert-True 'registry mirrors every policy slot' $registrySlotsOk ''
    Assert-True 'registry mirrors spawn age limits' ($registryText -match 'SpawnMinAge = 6' -and $registryText -match 'SpawnMaxAge = 60' -and $registryText -match 'SpawnDefaultAge = 20') ''

    $servicePath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/AutoCharacterBuild/HeroArmorConfigurationService.cs'
    $serviceText = Get-Content -LiteralPath $servicePath -Raw
    Assert-True 'service copies battle and civilian equipment slots' ($serviceText -match 'CopyEquipmentSet' -and $serviceText -match 'BattleEquipment' -and $serviceText -match 'CivilianEquipment' -and $serviceText -match 'GetEquipmentFromSlot' -and $serviceText -match 'AddEquipmentToSlotWithoutAgent') ''
    Assert-True 'service gates weapons by relevant skill and difficulty' ($serviceText -match 'RelevantSkill' -and $serviceText -match 'Difficulty' -and $serviceText -match 'GetSkillValue' -and $serviceText -match 'WeaponsSkipped') ''
    Assert-True 'service checks slot fit and clears unused slots' ($serviceText -match 'IsItemFitsToSlot' -and $serviceText -match 'ClearUnusedSlots' -and $serviceText -match 'SlotsCleared') ''
    Assert-True 'service targets clan, companions and children and skips main hero' ($serviceText -match 'playerClan\.Heroes' -and $serviceText -match 'playerClan\.Companions' -and $serviceText -match 'ReferenceEquals\(hero, mainHero\)') ''
    Assert-True 'service writes the armor report and auto state' ($serviceText -match 'BlacksmithGuild_HeroArmorConfiguration\.json' -and $serviceText -match 'HeroArmorConfigurationRegistry\.AutoStateFileName') ''
    Assert-True 'service defines apply, auto on/off and daily tick hooks' ($serviceText -match 'ApplyMainHeroArmor' -and $serviceText -match 'EnableAutoApply' -and $serviceText -match 'DisableAutoApply' -and $serviceText -match 'OnDailyTick') ''
    Assert-True 'auto apply is enabled by default and can be turned off only by the operator' ($serviceText -match 'public bool Enabled = true' -and $serviceText -match 'DisabledByOperator' -and $serviceText -match 'disabledByOperator') ''
    Assert-True 'joining heroes get armor immediately and slots already equal to main hero are skipped' ($serviceText -match 'OnHeroJoined\(' -and $serviceText -match 'OnCampaignMapReady\(' -and $serviceText -match 'targetElement\.Item == copy\.Item') ''
    $behaviorText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs') -Raw
    Assert-True 'campaign behavior listens for companion and hero join events' ($behaviorText -match 'CampaignEvents\.NewCompanionAdded\.AddNonSerializedListener' -and $behaviorText -match 'CampaignEvents\.OnHeroJoinedPartyEvent\.AddNonSerializedListener' -and $behaviorText -match 'CampaignEvents\.OnHeroChangedClanEvent\.AddNonSerializedListener' -and $behaviorText -match 'HeroArmorConfigurationService\.OnHeroJoined\(') ''
    $flagsText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/MapReadyHookFlags.cs') -Raw
    $orchestratorText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CampaignMapReadyOrchestrator.cs') -Raw
    Assert-True 'map-ready hook re-syncs armor for existing heroes' ($flagsText -match 'ArmorAutoApply = 1 << 13' -and $orchestratorText -match 'HeroArmorConfigurationService\.OnCampaignMapReady') ''
    Assert-True 'service exposes console apply and auto commands' ($serviceText -match 'CommandLineArgumentFunction\("apply_my_armor", "tbg"\)' -and $serviceText -match 'CommandLineArgumentFunction\("auto_armor", "tbg"\)' -and $serviceText -match 'ConsoleApplyCommand = "tbg\.apply_my_armor"' -and $serviceText -match 'ConsoleAutoCommand = "tbg\.auto_armor"') ''
    Assert-True 'service public ApplyToHero exists for spawn' ($serviceText -match 'public static HeroArmorTargetResult ApplyToHero\(') ''

    $spawnPath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DynastySpawnService.cs'
    $spawnText = Get-Content -LiteralPath $spawnPath -Raw
    Assert-True 'spawn service creates hero from template' ($spawnText -match 'HeroCreator\.CreateSpecialHero\(') ''
    Assert-True 'spawn service joins player clan and main party' ($spawnText -match 'AddCompanionAction\.Apply' -and $spawnText -match 'AddHeroToPartyAction\.Apply') ''
    Assert-True 'spawn service applies main hero armor and writes report' ($spawnText -match 'HeroArmorConfigurationService\.ApplyToHero' -and $spawnText -match 'BlacksmithGuild_DynastySpawn\.json') ''
    Assert-True 'spawn service exposes console command' ($spawnText -match 'CommandLineArgumentFunction\("spawn_dynasty_hero", "tbg"\)' -and $spawnText -match 'ConsoleSpawnCommand = "tbg\.spawn_dynasty_hero"') ''
    Assert-True 'spawn service keeps the requested hero name and repairs a pending name' ($spawnText -match 'ResolveRequestedHeroName\(' -and $spawnText -match 'HeroNamingService\.ApplyToHero\(hero, requestedName' -and $spawnText -match 'OnCampaignMapReady\(\)' -and [string]$policy.spawnPolicy.keepsRequestedHeroName -eq 'true') ''

    $regCmd = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs') -Raw
    $bus = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandBus.cs') -Raw
    $surface = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CommandSurfaceService.cs') -Raw
    $native = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs') -Raw
    $behavior = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs') -Raw
    $names = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/dev-command-names.ps1') -Raw

    Assert-True 'DevCommandRegistry registers four commands' ($regCmd -match 'HeroArmorConfigurationService\.ApplyCommand' -and $regCmd -match 'HeroArmorConfigurationService\.AutoOnCommand' -and $regCmd -match 'HeroArmorConfigurationService\.AutoOffCommand' -and $regCmd -match 'DynastySpawnService\.SpawnCommand') ''
    Assert-True 'DevCommandBus routes four commands' ($bus -match 'case AutoCharacterBuild\.HeroArmorConfigurationService\.ApplyCommand' -and $bus -match 'case AutoCharacterBuild\.HeroArmorConfigurationService\.AutoOnCommand' -and $bus -match 'case AutoCharacterBuild\.HeroArmorConfigurationService\.AutoOffCommand' -and $bus -match 'case DynastySpawnService\.SpawnCommand') ''
    Assert-True 'four commands are risky-gated mutations' ($bus -match 'RequiresRiskyGate[\s\S]{0,3000}HeroArmorConfigurationService\.ApplyCommand' -and $bus -match 'IsMutationCommand[\s\S]{0,3000}HeroArmorConfigurationService\.ApplyCommand' -and $surface -match 'HeroArmorConfigurationService\.ApplyCommand' -and $surface -match 'DynastySpawnService\.SpawnCommand') ''
    Assert-True 'native console transport dispatches armor and spawn commands' ($native -match 'HeroArmorConfigurationService\.IsConsoleCommand' -and $native -match 'DynastySpawnService\.IsConsoleCommand') ''
    Assert-True 'campaign daily tick hook applies auto armor' ($behavior -match 'HeroArmorConfigurationService\.OnDailyTick\(\)') ''
    Assert-True 'dev-command-names.ps1 lists four commands' ($names -match "'ApplyHeroArmorToParty'" -and $names -match "'AutoApplyHeroArmorOn'" -and $names -match "'AutoApplyHeroArmorOff'" -and $names -match "'SpawnDynastyHero'") ''

    $resultDir = Join-Path $repoRoot 'artifacts/latest/character-builds'
    New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
    $result = [ordered]@{
        schema = 'tbg.hero-armor-configuration.validation.v1'
        verdict = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
        passes = $passes
        failures = @($failures.ToArray())
        slotCount = $slots.Count
        kindCount = $kinds.Count
        commands = @('ApplyHeroArmorToParty', 'AutoApplyHeroArmorOn', 'AutoApplyHeroArmorOff', 'SpawnDynastyHero')
        consoleCommands = @('tbg.apply_my_armor', 'tbg.auto_armor', 'tbg.spawn_dynasty_hero')
        proofCeiling = 'LOCAL_POLICY_RULES_AND_SOURCE_MIRROR_NOT_LIVE_RUN'
    }
    [IO.File]::WriteAllText((Join-Path $resultDir 'hero-armor-configuration.result.json'), (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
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
