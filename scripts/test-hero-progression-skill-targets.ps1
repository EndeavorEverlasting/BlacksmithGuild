# Offline validator for direct skill-level targets in the hero progression native paths.
# Uses only dry-run commands and source checks. Never touches the game.
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$heroScript = Join-Path $repoRoot 'scripts/tbg/Invoke-TbgHeroPoints.ps1'

$failures = New-Object System.Collections.Generic.List[string]
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }
function Assert-True([string]$Label, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { Add-Pass $Label } else { Add-Failure "$Label $Detail" }
}

function Invoke-HeroScript([string[]]$Arguments) {
    $output = & pwsh -NoProfile -ExecutionPolicy Bypass -File $heroScript @Arguments 2>&1 | Out-String
    return [pscustomobject]@{ Output = $output; ExitCode = $LASTEXITCODE }
}

try {
    $rulesPath = Join-Path $repoRoot 'docs/evidence/character-rules/aserai-trade-smith-commander/rules.json'
    $rules = [IO.File]::ReadAllText($rulesPath) | ConvertFrom-Json
    $ruleSkillIds = @($rules.skills | ForEach-Object { [string]$_.id })

    $native = Invoke-HeroScript @('-SkillLevels', 'Steward=25,Smithing=300', '-DryRun')
    Assert-True 'native skill dry-run exits 0' ($native.ExitCode -eq 0) "exit=$($native.ExitCode) $($native.Output)"
    Assert-True 'native path sets Steward' ($native.Output -match 'campaign\.set_skill_player Steward \| 25') $native.Output
    Assert-True 'native path maps Smithing alias to Crafting' ($native.Output -match 'campaign\.set_skill_player Crafting \| 300') $native.Output
    Assert-True 'native path prints no sending claim on dry run' ($native.Output -match 'nothing sent') $native.Output

    $all = Invoke-HeroScript @('-AllSkills', '250', '-DryRun')
    Assert-True 'native all-skills dry-run exits 0' ($all.ExitCode -eq 0) "exit=$($all.ExitCode)"
    Assert-True 'native all-skills count matches captured game skills' (([regex]::Matches($all.Output, 'campaign\.set_skill_player ')).Count -eq $ruleSkillIds.Count) "count=$(([regex]::Matches($all.Output, 'campaign\.set_skill_player ')).Count) rules=$($ruleSkillIds.Count)"
    foreach ($skillId in $ruleSkillIds) {
        Assert-True "native all-skills includes $skillId" ($all.Output -match ("campaign\.set_skill_player " + [regex]::Escape($skillId) + " \| 250")) ''
    }

    $combined = Invoke-HeroScript @('-AttributePoints', '100', '-FocusPoints', '50', '-SkillLevels', 'Steward=25,Trade=300', '-DryRun')
    Assert-True 'native combined points and skills dry-run exits 0' ($combined.ExitCode -eq 0) "exit=$($combined.ExitCode)"
    Assert-True 'native combined includes attribute grant' ($combined.Output -match 'campaign\.add_attribute_points_to_hero 100') ''
    Assert-True 'native combined includes focus grant' ($combined.Output -match 'campaign\.add_focus_points_to_hero 50') ''
    Assert-True 'native combined includes both skill commands' (([regex]::Matches($combined.Output, 'campaign\.set_skill_player ')).Count -eq 2) ''

    $companions = Invoke-HeroScript @('-AttributePoints', '30', '-FocusPoints', '30', '-IncludeCompanions', '-DryRun')
    Assert-True 'native companion points dry-run exits 0' ($companions.ExitCode -eq 0) "exit=$($companions.ExitCode) $($companions.Output)"
    Assert-True 'native companion points use tbg.grant_party_points' ($companions.Output -match 'tbg\.grant_party_points 30 30') $companions.Output
    Assert-True 'native companion points do not also send main-only attribute command' ($companions.Output -notmatch 'campaign\.add_attribute_points_to_hero') $companions.Output
    Assert-True 'native companion points do not send config.cheat_mode' ($companions.Output -notmatch 'config\.cheat_mode') $companions.Output
    Assert-True 'native main-hero points still enable cheat mode for campaign commands' ($combined.Output -match 'config\.cheat_mode 1') ''

    $companionSkillsNative = Invoke-HeroScript @('-SkillLevels', 'Steward=25', '-IncludeCompanions', '-DryRun')
    Assert-True 'native companion skill levels are rejected without ViaInbox' ($companionSkillsNative.ExitCode -ne 0 -and $companionSkillsNative.Output -match '-ViaInbox') "exit=$($companionSkillsNative.ExitCode) $($companionSkillsNative.Output)"

    $companionSkillsInbox = Invoke-HeroScript @('-AttributePoints', '30', '-FocusPoints', '30', '-SkillLevels', 'Steward=25', '-IncludeCompanions', '-ViaInbox', '-DryRun')
    Assert-True 'inbox companion skills dry-run exits 0' ($companionSkillsInbox.ExitCode -eq 0) "exit=$($companionSkillsInbox.ExitCode) $($companionSkillsInbox.Output)"

    $inbox = Invoke-HeroScript @('-AttributePoints', '25', '-FocusPoints', '10', '-SkillLevels', 'Steward=500,Trade=300', '-ViaInbox', '-DryRun')
    Assert-True 'inbox dry-run exits 0' ($inbox.ExitCode -eq 0) "exit=$($inbox.ExitCode) $($inbox.Output)"
    Assert-True 'inbox payload includes skillTargets map' ($inbox.Output -match '"skillTargets"\s*:\s*\{') $inbox.Output
    Assert-True 'inbox payload holds Steward 500' ($inbox.Output -match '"Steward"\s*:\s*500') $inbox.Output
    Assert-True 'inbox payload holds Trade 300' ($inbox.Output -match '"Trade"\s*:\s*300') $inbox.Output
    Assert-True 'inbox payload holds attribute and focus amounts' ($inbox.Output -match '"addAttributePoints"\s*:\s*25' -and $inbox.Output -match '"addFocusPoints"\s*:\s*10') $inbox.Output
    Assert-True 'inbox dry-run names GrantProgressionPoints' ($inbox.Output -match 'GrantProgressionPoints') ''

    $over = Invoke-HeroScript @('-SkillLevels', 'Steward=500', '-DryRun')
    Assert-True 'native path rejects skill levels over 300' ($over.ExitCode -ne 0 -and $over.Output -match 'caps skills at 300') "exit=$($over.ExitCode) $($over.Output)"
    Assert-True 'native rejection points to ViaInbox' ($over.Output -match '-ViaInbox') ''

    $invalidLevel = Invoke-HeroScript @('-SkillLevels', 'Steward=0', '-DryRun')
    Assert-True 'skill level 0 is rejected' ($invalidLevel.ExitCode -ne 0 -and $invalidLevel.Output -match 'must be 1\.\.1000') "exit=$($invalidLevel.ExitCode) $($invalidLevel.Output)"

    $invalidEntry = Invoke-HeroScript @('-SkillLevels', 'Steward', '-DryRun')
    Assert-True 'malformed skill entry is rejected' ($invalidEntry.ExitCode -ne 0 -and $invalidEntry.Output -match 'Invalid -SkillLevels entry') "exit=$($invalidEntry.ExitCode)"

    $empty = Invoke-HeroScript @('-DryRun')
    Assert-True 'no targets is rejected' ($empty.ExitCode -ne 0 -and $empty.Output -match 'Specify -AttributePoints') "exit=$($empty.ExitCode)"

    $progressionText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs') -Raw
    $scenarioText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CharacterProgressionTestScenarios.cs') -Raw
    $trainerText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/Trainer/TrainerModelService.cs') -Raw
    $wrapperText = Get-Content -LiteralPath $heroScript -Raw
    Assert-True 'progression helper has direct skill setter' ($progressionText -match 'SetSkillLevel' -and $progressionText -match 'SetInitialSkillLevel') ''
    Assert-True 'progression helper resolves skills from live Skills.All' ($progressionText -match 'FindSkill' -and $progressionText -match 'Skills\.All') ''
    Assert-True 'GrantProgressionPoints reads skillTargets map' ($scenarioText -match 'ReadJsonIntMap\(raw, "skillTargets"\)') ''
    Assert-True 'GrantProgressionPoints applies direct skill levels' ($scenarioText -match 'HeroProgressionDevTools\.SetSkillLevel') ''
    Assert-True 'GrantProgressionPoints applies preferred perks' ($scenarioText -match 'EnsurePreferredPerks') ''
    Assert-True 'GrantProgressionPoints fails closed on unknown skills' ($scenarioText -match 'unknown skill target') ''
    Assert-True 'GrantProgressionPoints validates skill range' ($scenarioText -match 'Invalid skill level' -and $scenarioText -match 'MinSkillLevel') ''
    Assert-True 'trainer uses shared skill setter' ($trainerText -match 'HeroProgressionDevTools\.SetSkillLevel') ''
    $trainerWrapperText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/Invoke-TbgTrainer.ps1') -Raw
    $grantServiceText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/PartyPointGrantService.cs') -Raw
    Assert-True 'party point grant service is a native console command' ($grantServiceText -match 'CommandLineArgumentFunction' -and $grantServiceText -match 'tbg\.grant_party_points') ''
    Assert-True 'party point grant default is 30' ($grantServiceText -match 'DefaultPoints = 30') ''
    Assert-True 'party point grant reuses companion targets' ($grantServiceText -match 'GetPartyProgressionTargets') ''
    Assert-True 'progression helper resolves clan companions directly' ($progressionText -match 'Clan\.PlayerClan\?\.Companions') ''
    Assert-True 'progression helper includes player companions by Hero.IsPlayerCompanion' ($progressionText -match 'IsPlayerCompanion') ''
    Assert-True 'progression helper includes player-clan parties and caravans' ($progressionText -match 'MobileParty\.All' -and $progressionText -match 'party\.ActualClan == playerClan') ''
    Assert-True 'progression helper includes companions away from the main party' ($progressionText -match 'hero\.PartyBelongedTo == mainParty' -and $progressionText -match 'TryAddHero\(party\.LeaderHero\)') ''
    Assert-True 'progression helper includes prisoner companions' ($progressionText -notmatch '!hero\.IsPrisoner') ''
    Assert-True 'party point grant records away status' ($grantServiceText -match 'inMainParty' -and $grantServiceText -match 'away from main party') ''
    Assert-True 'hidden backend dispatches party point grant' ((Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs') -Raw) -match 'GrantPartyPointsCommand') ''
    Assert-True 'hero wrapper accepts SkillLevels and AllSkills' ($wrapperText -match '\$SkillLevels' -and $wrapperText -match '\$AllSkills') ''
    Assert-True 'hero wrapper accepts Character screen console path' ($wrapperText -match 'Assert-TbgNativeConsoleSurface' -and $wrapperText -match 'CharacterDeveloperState') ''
    Assert-True 'hero wrapper waits for operator idle before native console input' ($wrapperText -match 'Wait-TbgOperatorIdleForGameEffect' -and $wrapperText -match 'TbgSessionGuard\.ps1') ''
    Assert-True 'hero wrapper discovers extra game skills from rules capture' ($wrapperText -match 'BlacksmithGuild_CharacterRules\.json') ''
    Assert-True 'trainer wrapper discovers extra game skills from rules capture' ($trainerWrapperText -match 'BlacksmithGuild_CharacterRules\.json' -and $trainerWrapperText -match 'Get-TbgSkillIdsForAll') ''

    $resultDir = Join-Path $repoRoot 'artifacts/latest/character-builds'
    New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
    $result = [ordered]@{
        schema = 'tbg.hero-progression-skill-targets.validation.v1'
        verdict = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
        passes = $passes
        failures = @($failures.ToArray())
        capturedSkillCount = $ruleSkillIds.Count
        nativeConsoleMaxSkillLevel = 300
        inboxMaxSkillLevel = 1000
        proofCeiling = 'LOCAL_DRYRUN_AND_STATIC_SOURCE_NOT_LIVE_RUN'
    }
    [IO.File]::WriteAllText((Join-Path $resultDir 'hero-progression-skill-targets.result.json'), (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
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
