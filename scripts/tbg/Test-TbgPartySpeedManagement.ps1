#!/usr/bin/env pwsh
# Static validator for the read-only party speed management plan.
# Read-only: no game, process, save, input or network mutation.
[CmdletBinding()]
param(
    [string]$RepoRoot = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}

$script:passes = 0
$script:failures = [System.Collections.Generic.List[string]]::new()
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }

function Get-Text([string]$RelativePath) {
    $path = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Add-Failure "missing file $RelativePath"
        return $null
    }
    return Get-Content -LiteralPath $path -Raw
}

function Get-Json([string]$RelativePath) {
    $raw = Get-Text $RelativePath
    if ($null -eq $raw) { return $null }
    try { return $raw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure "invalid JSON $RelativePath"; return $null }
}

function Require-Match([string]$Label, [AllowNull()][string]$Text, [string]$Pattern) {
    if ($null -eq $Text) { return }
    if ($Text -match $Pattern) { Add-Pass $Label }
    else { Add-Failure "$Label missing $Pattern" }
}

$contract = Get-Json '.tbg/workflows/party-speed-management.contract.json'
$service = Get-Text 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs'
$registry = Get-Text 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs'
$bus = Get-Text 'src/BlacksmithGuild/DevTools/DevCommandBus.cs'
$names = Get-Text 'scripts/dev-command-names.ps1'
$wrapper = Get-Text 'Run-PartySpeedAdvisor.cmd'
$doc = Get-Text 'docs/conventions/party-speed-management.md'
$disposalDoc = Get-Text 'docs/conventions/party-disposal-governance.md'
$agents = Get-Text 'AGENTS.md'
$clickable = Get-Text 'docs/clickable-command-surface.md'
$launch = Get-Text 'docs/launch-and-doc-index.md'
$guide = Get-Text 'docs/player-command-guide.md'
$playbook = Get-Text 'docs/automation-playbook.md'
$status = Get-Text 'docs/functionality-status.md'
$codebaseMap = Get-Text 'CODEBASE_MAP.md'

if ($contract) {
    if ([string]$contract.schema -eq 'tbg.party-speed-management.contract.v1') { Add-Pass 'party speed contract schema' } else { Add-Failure 'party speed contract schema' }
    if ([string]$contract.commands.analyze -eq 'AnalyzePartySpeed' -and [string]$contract.commands.showCached -eq 'ShowPartySpeedPlan') { Add-Pass 'party speed contract binds commands' } else { Add-Failure 'party speed contract binds commands' }
    if ([string]$contract.wrapper -eq 'Run-PartySpeedAdvisor.cmd' -and [string]$contract.report -eq 'BlacksmithGuild_PartySpeedPlan.json') { Add-Pass 'party speed contract binds wrapper and report' } else { Add-Failure 'party speed contract binds wrapper and report' }
    if ($contract.readOnly -eq $true -and $contract.mutationAuthorized -eq $false -and $contract.policy.profitTradingDeprioritized -eq $true) { Add-Pass 'party speed contract is read-only and deprioritizes profit trade' } else { Add-Failure 'party speed contract is read-only and deprioritizes profit trade' }
    if ([string]$contract.policy.mode -eq 'speed_first_food_only_no_profit_trade') { Add-Pass 'party speed contract mode' } else { Add-Failure 'party speed contract mode' }
    if ([int]$contract.policy.foodReserveDays -eq 7 -and [int]$contract.policy.foodDiversityFloor -eq 3) { Add-Pass 'party speed contract food reserve' } else { Add-Failure 'party speed contract food reserve' }
    if ([string]$contract.policy.herdTarget -match 'animals <= total party men' -and [string]$contract.policy.herdingFormula -match '-0\.3 x \(animals - men\) / men') { Add-Pass 'party speed contract herd target' } else { Add-Failure 'party speed contract herd target' }
    if ($contract.policy.townTradeFirst -eq $true -and $contract.policy.discardFallbackOnly -eq $true -and $contract.policy.neverTakeAllDiscard -eq $true -and $contract.policy.noTroopDilution -eq $true) { Add-Pass 'party speed contract disposal governance' } else { Add-Failure 'party speed contract disposal governance' }
    $required = @($contract.requiredReportFields)
    if ($required -contains 'speedLines' -and $required -contains 'currentHerdingExcess' -and $required -contains 'surplusCargoWeight' -and $required -contains 'scenarios' -and $required -contains 'disposalItems') { Add-Pass 'party speed contract report fields' } else { Add-Failure 'party speed contract report fields' }
}

if ($service) {
    Require-Match 'service exposes analyze command' $service 'AnalyzePartySpeedCommand = "AnalyzePartySpeed"'
    Require-Match 'service exposes cached show command' $service 'ShowPartySpeedPlanCommand = "ShowPartySpeedPlan"'
    Require-Match 'service writes report file' $service 'BlacksmithGuild_PartySpeedPlan\.json'
    Require-Match 'service reads native speed lines' $service 'party\.SpeedExplained\.GetLines\(\)'
    Require-Match 'service marks plan read-only' $service 'MutationAuthorized = false'
    Require-Match 'service marks profit trading deprioritized' $service 'ProfitTradingDeprioritized = true'
    Require-Match 'service uses speed-first mode' $service 'speed_first_food_only_no_profit_trade'
    Require-Match 'service protects food reserve' $service 'FoodDemandPolicy\.TargetFoodBufferDays'
    Require-Match 'service protects food diversity' $service 'FoodProtectionPolicy\.MinimumFoodDiversityFloor'
    Require-Match 'service protects quest items' $service 'IsQuestItem'
    Require-Match 'service protects unique and non-merchandise items' $service 'IsUniqueItem \|\| row\.NotMerchandise'
    Require-Match 'service keeps fastest mounts for footmen' $service 'fastest_mount_reserve_for_footmen'
    Require-Match 'service classifies mounts with shared classifier' $service 'HorseMarketClassifier\.Classify'
    Require-Match 'service uses shared herding formula' $service '0\.3f \* excess / men'
    Require-Match 'service caps herding penalty' $service 'Math\.Min\(0\.8f'
    Require-Match 'service targets herding at member men' $service 'Math\.Max\(0, report\.CurrentAnimals - report\.MemberCount\)'
    Require-Match 'service uses town-trade-first disposition' $service 'sell_at_town_trade_first'
    Require-Match 'service uses town-trade-first disposal rule' $service 'town_trade_first_discard_only_unbuyable_remainder'
    Require-Match 'service allows discard fallback only' $service 'DiscardFallbackOnly = true'
    Require-Match 'service warns against Take All' $service 'Never use the discard-panel Take All double-arrow'
    Require-Match 'service does not add troops' $service 'do not add troops to dilute herding'
    Require-Match 'service builds scenarios' $service 'combined_plan'
    Require-Match 'service estimates speed from native lines' $service 'EstimateHerdingRecovery'
    Require-Match 'service estimates cargo recovery' $service 'EstimateCargoRecovery'
    Require-Match 'service reports food actions' $service 'protect_food_runway'
    Require-Match 'service reports herding action' $service 'reduce_herding_and_excess_animals'
    Require-Match 'service reports cargo action' $service 'sell_surplus_cargo_town_first'
    Require-Match 'service reports other native lines' $service 'review_other_native_speed_lines'
    Require-Match 'service serializes speed lines' $service '\\"speedLines\\"'
    Require-Match 'service serializes disposal items' $service '\\"disposalItems\\"'
    Require-Match 'service serializes keep items' $service '\\"keepItems\\"'
    Require-Match 'service serializes scenarios' $service '\\"scenarios\\"'
}

Require-Match 'registry registers analyze command' $registry 'PartySpeedManagementService\.AnalyzePartySpeedCommand'
Require-Match 'registry registers show command' $registry 'PartySpeedManagementService\.ShowPartySpeedPlanCommand'
Require-Match 'bus handles analyze command' $bus 'case PartySpeedManagementService\.AnalyzePartySpeedCommand'
Require-Match 'bus handles show command' $bus 'case PartySpeedManagementService\.ShowPartySpeedPlanCommand'
Require-Match 'bus reports failure reason' $bus 'PartySpeedManagementService\.LastFailReason \?\? "party speed plan failed"'
Require-Match 'command names include analyze' $names "'AnalyzePartySpeed'"
Require-Match 'command names include show' $names "'ShowPartySpeedPlan'"

Require-Match 'wrapper invokes AnalyzePartySpeed' $wrapper 'forge\.ps1" -Command AnalyzePartySpeed -Wait'
Require-Match 'wrapper reports read-only posture' $wrapper 'This does NOT sell, discard, or buy items\.'
Require-Match 'wrapper names report' $wrapper 'BlacksmithGuild_PartySpeedPlan\.json'
Require-Match 'wrapper pauses for operator' $wrapper 'pause'
Require-Match 'wrapper returns exit code' $wrapper 'exit /b %TBG_EXIT%'

Require-Match 'doc names wrapper' $doc 'Run-PartySpeedAdvisor\.cmd'
Require-Match 'doc names analyze command' $doc 'AnalyzePartySpeed'
Require-Match 'doc names cached replay' $doc 'ShowPartySpeedPlan'
Require-Match 'doc names report' $doc 'BlacksmithGuild_PartySpeedPlan\.json'
Require-Match 'doc records food-only policy' $doc 'profitTradingDeprioritized: true'
Require-Match 'doc records town trade first' $doc 'Town trade first'
Require-Match 'doc records discard fallback' $doc 'Discard only named stacks the merchant cannot buy'
Require-Match 'doc records Take All prohibition' $doc 'Never click the discard-panel Take All double-arrow'
Require-Match 'doc records food reserve' $doc '7-day food reserve'
Require-Match 'doc records herd target' $doc 'total party men'
Require-Match 'doc records herding formula' $doc '-0\.3 x \(animals - men\) / men'
Require-Match 'doc records no troop dilution' $doc 'Never add troops to dilute herding'
Require-Match 'doc records fast mount reserve' $doc 'Footmen on horses'
Require-Match 'doc records scenarios' $doc 'combined_plan'
Require-Match 'doc records estimate caveat' $doc 'Speed gain is an estimate'
Require-Match 'doc links disposal governance' $doc 'party-disposal-governance\.md'

Require-Match 'disposal governance links party speed plan' $disposalDoc 'Run-PartySpeedAdvisor\.cmd'
Require-Match 'disposal governance links analyze command' $disposalDoc 'AnalyzePartySpeed'
Require-Match 'AGENTS links party speed plan' $agents 'party-speed-management\.md'
Require-Match 'AGENTS names party speed command' $agents 'AnalyzePartySpeed'
Require-Match 'clickable doc lists wrapper' $clickable 'Run-PartySpeedAdvisor\.cmd'
Require-Match 'clickable doc lists analyze command' $clickable 'AnalyzePartySpeed'
Require-Match 'launch index lists wrapper' $launch 'Run-PartySpeedAdvisor\.cmd'
Require-Match 'player guide lists wrapper' $guide 'Run-PartySpeedAdvisor\.cmd'
Require-Match 'player guide lists analyze command' $guide 'AnalyzePartySpeed'
Require-Match 'automation playbook lists wrapper' $playbook 'Run-PartySpeedAdvisor\.cmd'
Require-Match 'functionality status lists party speed plan' $status 'AnalyzePartySpeed'
Require-Match 'codebase map lists party speed service' $codebaseMap 'PartySpeed/PartySpeedManagementService\.cs'

if ($script:failures.Count -gt 0) {
    Write-Host "FAIL ($($script:passes) passed, $($script:failures.Count) failed)" -ForegroundColor Red
    exit 1
}

Write-Host "PASS ($($script:passes) passed, 0 failed)" -ForegroundColor Green
exit 0
