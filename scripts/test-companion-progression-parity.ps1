# Offline validator for companion progression parity policy and wiring.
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
    $policyPath = Join-Path $repoRoot '.tbg/harness/policies/companion-progression-parity.policy.json'
    Assert-True 'policy file exists' (Test-Path -LiteralPath $policyPath -PathType Leaf) $policyPath
    $policy = [IO.File]::ReadAllText($policyPath) | ConvertFrom-Json
    Assert-True 'policy schema' ([string]$policy.schema -eq 'tbg.companion-progression-parity.v1') ([string]$policy.schema)
    Assert-True 'policy is codified' ([string]$policy.status -eq 'codified') ([string]$policy.status)
    Assert-True 'reference hero is main hero' ([string]$policy.referenceHero -eq 'main hero') ([string]$policy.referenceHero)
    Assert-True 'auto apply is enabled by default and idempotent' ($policy.autoApply.enabledByDefault -eq $true -and $policy.autoApply.idempotent -eq $true) ''
    Assert-True 'auto hooks cover map-ready, daily-tick and companion join events' ((@($policy.autoApply.hooks) -join ',') -eq 'campaign-map-ready,daily-tick,new-companion-added,hero-joined-party,hero-changed-clan') (@($policy.autoApply.hooks) -join ',')
    Assert-True 'inbox command matches' ([string]$policy.commands.inbox -eq 'ApplyCompanionProgressionParity') ([string]$policy.commands.inbox)
    Assert-True 'console command matches' ([string]$policy.commands.console -eq 'tbg.match_companions') ([string]$policy.commands.console)
    Assert-True 'receipt result and ledger files named' ([string]$policy.receipt.resultFile -eq 'BlacksmithGuild_CompanionProgressionParity.json' -and [string]$policy.receipt.ledgerFile -eq 'BlacksmithGuild_CompanionProgressionParity.receipt.jsonl') ''
    Assert-True 'receipt fields include timestamp and pick counts' ((@($policy.receipt.fields) -contains 'generatedUtc') -and (@($policy.receipt.fields) -contains 'perksPicked')) ''

    $servicePath = Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/AutoCharacterBuild/CompanionProgressionParityService.cs'
    Assert-True 'service file exists' (Test-Path -LiteralPath $servicePath -PathType Leaf) $servicePath
    $service = Get-Content -LiteralPath $servicePath -Raw
    Assert-True 'service raises attributes to reference' ($service -match 'EnsureAttribute\(hero, attribute, reference\)' -and $service -match 'mainHero\.GetAttributeValue') ''
    Assert-True 'service raises focus to reference' ($service -match 'EnsureFocus\(hero, skill, reference\)' -and $service -match 'mainHero\.HeroDeveloper\.GetFocus') ''
    Assert-True 'service never lowers values' ($service -match 'if \(reference <= before\)') ''
    Assert-True 'service auto-picks preferred perks up to achieved level' ($service -match 'EnsurePreferredPerks' -and $service -match 'preference\.Level > achieved') ''
    Assert-True 'service reports conflicts instead of forcing alternatives' ($service -match 'already selected') ''
    Assert-True 'service writes result JSON with timestamp' ($service -match 'BlacksmithGuild_CompanionProgressionParity\.json' -and $service -match 'generatedUtc') ''
    Assert-True 'service appends receipt ledger' ($service -match 'BlacksmithGuild_CompanionProgressionParity\.receipt\.jsonl' -and $service -match 'AppendAllText') ''
    Assert-True 'service emits in-game receipt' ($service -match 'NativeConsoleReceipt\.EmitCert') ''
    Assert-True 'service defines console command attribute' ($service -match 'CommandLineArgumentFunction\("match_companions", "tbg"\)') ''
    Assert-True 'service defines map-ready and daily-tick hooks' ($service -match 'void OnCampaignMapReady' -and $service -match 'void OnDailyTick' -and $service -match 'TryApply\(source, auto: true\)') ''
    Assert-True 'service skips receipt when auto run changes nothing' ($service -match 'if \(!changed && auto\)') ''
    Assert-True 'service reuses party targets and perk registry' ($service -match 'GetPartyProgressionTargets' -and $service -match 'CharacterPerkPreferenceRegistry\.GetOrderedPreferences') ''

    $progressionText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs') -Raw
    Assert-True 'progression helper exposes public FindPerkById' ($progressionText -match 'public static PerkObject FindPerkById') ''

    $regCmd = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs') -Raw
    $bus = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandBus.cs') -Raw
    $surface = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CommandSurfaceService.cs') -Raw
    $native = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs') -Raw
    $names = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/dev-command-names.ps1') -Raw
    $flags = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/MapReadyHookFlags.cs') -Raw
    $orchestrator = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CampaignMapReadyOrchestrator.cs') -Raw
    $behavior = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs') -Raw

    Assert-True 'DevCommandRegistry registers ApplyCompanionProgressionParity' ($regCmd -match 'CompanionProgressionParityService\.ApplyCommand') ''
    Assert-True 'DevCommandBus routes the command' ($bus -match 'case AutoCharacterBuild\.CompanionProgressionParityService\.ApplyCommand') ''
    Assert-True 'command is risky-gated mutation' ($bus -match 'RequiresRiskyGate[\s\S]{0,3000}CompanionProgressionParityService\.ApplyCommand' -and $bus -match 'IsMutationCommand[\s\S]{0,3000}CompanionProgressionParityService\.ApplyCommand' -and $surface -match 'CompanionProgressionParityService\.ApplyCommand') ''
    Assert-True 'native console transport dispatches the command' ($native -match 'CompanionProgressionParityService\.IsConsoleCommand' -and $native -match 'CompanionProgressionParityService\.TryRunConsoleCommand') ''
    Assert-True 'dev-command-names lists the command' ($names -match "'ApplyCompanionProgressionParity'") ''
    Assert-True 'map-ready hook flag added to deferred set' ($flags -match 'CompanionProgressionParity = 1 << 12' -and $flags -match 'Deferred = [^\n]*CompanionProgressionParity') ''
    Assert-True 'orchestrator calls map-ready hook' ($orchestrator -match 'CompanionProgressionParityService\.OnCampaignMapReady') ''
    Assert-True 'campaign daily tick calls parity hook' ($behavior -match 'CompanionProgressionParityService\.OnDailyTick\(\)') ''
    Assert-True 'service exposes join event hook' ($service -match 'public static void OnHeroJoined\(Hero hero, string source\)') ''
    Assert-True 'campaign join events call parity hook' ($behavior -match 'NewCompanionAdded[\s\S]{0,600}CompanionProgressionParityService\.OnHeroJoined' -and $behavior -match 'OnHeroJoinedPartyEvent[\s\S]{0,900}CompanionProgressionParityService\.OnHeroJoined' -and $behavior -match 'OnHeroChangedClanEvent[\s\S]{0,1200}CompanionProgressionParityService\.OnHeroJoined') ''

    $resultDir = Join-Path $repoRoot 'artifacts/latest/character-builds'
    New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
    $result = [ordered]@{
        schema = 'tbg.companion-progression-parity.validation.v1'
        verdict = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
        passes = $passes
        failures = @($failures.ToArray())
        commands = @('ApplyCompanionProgressionParity', 'tbg.match_companions')
        receiptFiles = @('BlacksmithGuild_CompanionProgressionParity.json', 'BlacksmithGuild_CompanionProgressionParity.receipt.jsonl')
        proofCeiling = 'LOCAL_POLICY_RULES_AND_SOURCE_MIRROR_NOT_LIVE_RUN'
    }
    [IO.File]::WriteAllText((Join-Path $resultDir 'companion-progression-parity.result.json'), (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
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
