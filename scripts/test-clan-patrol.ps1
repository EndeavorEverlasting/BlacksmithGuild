# Offline validator for the Clan Patrol and Friendly Clan command wiring.
# Reads source files only. Never touches the game.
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
    $patrolPath = Join-Path $repoRoot 'src/BlacksmithGuild/ClanPatrol/ClanPatrolService.cs'
    $friendlyPath = Join-Path $repoRoot 'src/BlacksmithGuild/ClanPatrol/FriendlyClanService.cs'
    $registryPath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs'
    $busPath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandBus.cs'
    $nativePath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs'
    $surfacePath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CommandSurfaceService.cs'
    $behaviorPath = Join-Path $repoRoot 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs'
    $namesPath = Join-Path $repoRoot 'scripts/dev-command-names.ps1'

    Assert-True 'ClanPatrolService exists' (Test-Path -LiteralPath $patrolPath -PathType Leaf) $patrolPath
    Assert-True 'FriendlyClanService exists' (Test-Path -LiteralPath $friendlyPath -PathType Leaf) $friendlyPath

    $patrol = [IO.File]::ReadAllText($patrolPath)
    $friendly = [IO.File]::ReadAllText($friendlyPath)
    $registry = [IO.File]::ReadAllText($registryPath)
    $bus = [IO.File]::ReadAllText($busPath)
    $native = [IO.File]::ReadAllText($nativePath)
    $surface = [IO.File]::ReadAllText($surfacePath)
    $behavior = [IO.File]::ReadAllText($behaviorPath)
    $names = [IO.File]::ReadAllText($namesPath)

    Assert-True 'patrol command exposes console and inbox entry points' ($patrol -match 'CommandLineArgumentFunction\("clan_patrol", "tbg"\)' -and $patrol -match 'SpawnCommand = "SpawnClanPatrol"') ''
    Assert-True 'patrol creates heroes and clan parties' ($patrol -match 'HeroCreator\.CreateSpecialHero' -and $patrol -match 'MobilePartyHelper\.CreateNewClanMobileParty') ''
    Assert-True 'patrol issues and maintains patrol orders' ($patrol -match 'SetMovePatrolAroundSettlement' -and $patrol -match 'Maintain\(string source\)' -and $patrol -match 'OnCampaignTick\(\)' -and $patrol -match 'SyncData\(IDataStore dataStore\)') ''
    Assert-True 'patrol auto-levels new heroes' ($patrol -match 'CompanionProgressionParityService\.TryApplyFromCommand') ''
    Assert-True 'friendly clan command exposes console and inbox entry points' ($friendly -match 'CommandLineArgumentFunction\("friendly_clan", "tbg"\)' -and $friendly -match 'CreateCommand = "CreateFriendlyClan"') ''
    Assert-True 'friendly clan creates clan, leader, relation, party and caravan' ($friendly -match 'Clan\.CreateClan\(' -and $friendly -match 'ChangeRelationAction\.ApplyRelationChangeBetweenHeroes' -and $friendly -match 'CreateNewClanMobileParty' -and $friendly -match 'CaravanPartyComponent\.CreateCaravanParty') ''
    Assert-True 'friendly clan joins a kingdom for vanilla war AI' ($friendly -match 'ChangeKingdomAction\.ApplyByJoinToKingdom') ''

    Assert-True 'DevCommandRegistry registers both commands' ($registry -match 'ClanPatrol\.ClanPatrolService\.SpawnCommand' -and $registry -match 'ClanPatrol\.FriendlyClanService\.CreateCommand') ''
    Assert-True 'DevCommandBus routes both commands' ($bus -match 'case ClanPatrol\.ClanPatrolService\.SpawnCommand' -and $bus -match 'case ClanPatrol\.FriendlyClanService\.CreateCommand') ''
    Assert-True 'both commands are risky-gated mutations' ($bus -match 'RequiresRiskyGate[\s\S]{0,3000}ClanPatrolService\.SpawnCommand' -and $bus -match 'RequiresRiskyGate[\s\S]{0,3000}FriendlyClanService\.CreateCommand' -and $bus -match 'IsMutationCommand[\s\S]{0,3000}ClanPatrolService\.SpawnCommand' -and $bus -match 'IsMutationCommand[\s\S]{0,3000}FriendlyClanService\.CreateCommand' -and $surface -match 'ClanPatrolService\.SpawnCommand' -and $surface -match 'FriendlyClanService\.CreateCommand') ''
    Assert-True 'native console transport dispatches both commands' ($native -match 'ClanPatrolService\.IsConsoleCommand' -and $native -match 'FriendlyClanService\.IsConsoleCommand') ''
    Assert-True 'campaign behavior hooks patrol maintenance and save sync' ($behavior -match 'ClanPatrolService\.OnDailyTick\(\)' -and $behavior -match 'ClanPatrolService\.OnCampaignTick\(\)' -and $behavior -match 'ClanPatrolService\.SyncData\(dataStore\)') ''
    Assert-True 'dev-command-names.ps1 lists both commands' ($names -match "'SpawnClanPatrol'" -and $names -match "'CreateFriendlyClan'") ''
}
catch {
    Add-Failure ("Unhandled error: " + $_.Exception.Message)
}

Write-Host ""
Write-Host ("Clan patrol checks: {0} passed, {1} failed" -f $passes, $failures.Count)
if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Host (" - " + $_) -ForegroundColor Red }
    exit 1
}
exit 0
