#!/usr/bin/env pwsh
# Static validator for the high-value weapon specification reconciliation feature.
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

$contract = Get-Json '.tbg/workflows/blacksmithing-high-value-specifications.contract.json'
$catalog = Get-Json '.tbg/workflows/blacksmithing-high-value-specifications.catalog.json'
$service = Get-Text 'src/BlacksmithGuild/Forge/HighValueSpecificationService.cs'
$seeds = Get-Text 'src/BlacksmithGuild/Forge/HighValueSpecificationSeedCatalog.cs'
$native = Get-Text 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs'
$entry = Get-Text 'scripts/tbg/Invoke-TbgSmithing.ps1'
$order = Get-Text 'src/BlacksmithGuild/Forge/CraftingOrderService.cs'
$ladder = Get-Text 'src/BlacksmithGuild/Forge/LadderWeaponForgeService.cs'
$doc = Get-Text 'docs/conventions/blacksmithing-high-value-specifications.md'
$designDoc = Get-Text 'docs/conventions/blacksmithing-design-doctrine.md'
$algorithmDoc = Get-Text 'docs/conventions/blacksmithing-algorithm.md'
$clickableDoc = Get-Text 'docs/clickable-command-surface.md'
$playerGuide = Get-Text 'docs/player-command-guide.md'
$staminaRaw = Get-Text '.tbg/workflows/blacksmithing-stamina.contract.json'

if ($contract) {
    if ([string]$contract.schema -eq 'tbg.blacksmithing-high-value-specifications.contract.v1') { Add-Pass 'high-value contract schema' } else { Add-Failure 'high-value contract schema' }
    if ([string]$contract.singleEntryPoint.command -eq 'Smithing.cmd' -and [string]$contract.singleEntryPoint.action -eq 'specs' -and $contract.singleEntryPoint.readOnly -eq $true) { Add-Pass 'high-value contract binds Smithing.cmd specs' } else { Add-Failure 'high-value contract binds Smithing.cmd specs' }
    if ([string]$contract.singleEntryPoint.nativeConsole -match 'tbg\.high_value_specs') { Add-Pass 'high-value contract binds native console command' } else { Add-Failure 'high-value contract binds native console command' }
    if ([int]$contract.samplingRules.scaleMin -eq 60 -and [int]$contract.samplingRules.scaleMax -eq 140 -and [int]$contract.samplingRules.scaleStep -eq 5 -and [int]$contract.samplingRules.scalePasses -eq 2) { Add-Pass 'high-value contract defines slider grid' } else { Add-Failure 'high-value contract defines slider grid' }
    if ([int]$contract.samplingRules.defaultMaxEvaluations -eq 30000 -and [int]$contract.samplingRules.maxEvaluationsLimit -eq 500000 -and [int]$contract.samplingRules.defaultTopCount -eq 20) { Add-Pass 'high-value contract defines high-volume budgets' } else { Add-Failure 'high-value contract defines high-volume budgets' }
    if ($contract.reuseRules.repeatedRunsSeedFromPriorCatalog -eq $true -and @($contract.reuseRules.usedBy) -contains 'CraftingOrderService.FindBestDesign' -and @($contract.reuseRules.usedBy) -contains 'LadderWeaponForgeService.FindClosestDesign') { Add-Pass 'high-value contract defines reuse hooks' } else { Add-Failure 'high-value contract defines reuse hooks' }
    if ([string]$contract.formulaReconciliation.rule -match 'ItemObject\.Value' -and [string]$contract.formulaReconciliation.rule -match 'GetSmithingCostsForWeaponDesign' -and [string]$contract.formulaReconciliation.rule -match 'CalculateWeaponDesignDifficulty') { Add-Pass 'high-value contract reconciles value formulas' } else { Add-Failure 'high-value contract reconciles value formulas' }
    if ([int]$contract.observedBaseline.seedCount -eq 11 -and [int]$contract.observedBaseline.bestValue -eq 86059 -and [string]$contract.observedBaseline.bestTemplate -eq 'TwoHandedSword') { Add-Pass 'high-value contract records observed baseline' } else { Add-Failure 'high-value contract records observed baseline' }
}

if ($catalog) {
    if ([string]$catalog.schema -eq 'tbg.high-value-specifications/v1') { Add-Pass 'repo catalog schema' } else { Add-Failure 'repo catalog schema' }
    $entries = @($catalog.catalogEntries)
    if ($entries.Count -ge 11) { Add-Pass 'repo catalog has observed baseline entries' } else { Add-Failure 'repo catalog has observed baseline entries' }
    $top = @($entries | Sort-Object { [int]$_.nativeValue } -Descending | Select-Object -First 1)
    if ($top.Count -eq 1 -and [string]$top[0].templateId -eq 'TwoHandedSword' -and [int]$top[0].nativeValue -eq 86059) { Add-Pass 'repo catalog top specification is Two Handed Sword 86059' } else { Add-Failure 'repo catalog top specification is Two Handed Sword 86059' }
    $pike = @($entries | Where-Object { [string]$_.templateId -eq 'Pike' })
    if ($pike.Count -ge 1 -and [int]$pike[0].nativeValue -eq 68202) { Add-Pass 'repo catalog keeps Pike 68202' } else { Add-Failure 'repo catalog keeps Pike 68202' }
    $dagger = @($entries | Where-Object { [string]$_.templateId -eq 'Dagger' })
    if ($dagger.Count -ge 1 -and [int]$dagger[0].nativeValue -eq 9184 -and (@($dagger[0].scales) -join '/') -eq '130/100/140/60') { Add-Pass 'repo catalog keeps Dagger slider specification' } else { Add-Failure 'repo catalog keeps Dagger slider specification' }
}

Require-Match 'service exposes native console command' $service 'CommandLineArgumentFunction\("high_value_specs", "tbg"\)'
Require-Match 'service default high-volume budget' $service 'DefaultMaxEvaluations = 30000'
Require-Match 'service max evaluation limit' $service 'MaxEvaluationsLimit = 500000'
Require-Match 'service scale grid min' $service 'MinScalePercent = 60'
Require-Match 'service scale grid max' $service 'MaxScalePercent = 140'
Require-Match 'service scale grid step' $service 'ScaleStep = 5'
Require-Match 'service scale passes' $service 'ScalePasses = 2'
Require-Match 'service uses native preview item formula' $service 'Crafting\.GenerateItem'
Require-Match 'service uses native settlement quote' $service 'WeaponValuationService\.Describe'
Require-Match 'service uses baseline sell quote' $service 'WeaponValuationService\.ReadBaselineSellPrice'
Require-Match 'service uses material cost formula' $service 'GetSmithingCostsForWeaponDesign'
Require-Match 'service uses design difficulty formula' $service 'CalculateWeaponDesignDifficulty'
Require-Match 'service samples all templates' $service 'CraftingTemplate\.All'
Require-Match 'service loads prior catalog' $service 'LoadCatalogEntries'
Require-Match 'service merges prior and embedded seeds' $service 'HighValueSpecificationSeedCatalog\.All'
Require-Match 'service exposes reuse candidates' $service 'BuildSeedCandidates'
Require-Match 'service reports catalog filename' $service 'BlacksmithGuild_HighValueSpecifications\.json'
Require-Match 'seed catalog embeds observed baseline' $seeds 'observed-live-authorship-ledger'
Require-Match 'seed catalog has top sword value' $seeds 'NativeValue = 86059'
Require-Match 'seed catalog has pike value' $seeds 'NativeValue = 68202'
Require-Match 'native console transport routes high-value specs' $native 'HighValueSpecificationService\.TryRunConsoleCommand'
Require-Match 'entry script maps specs action' $entry "'specs' \{ Invoke-SmithingHighValueSpecs \}"
Require-Match 'entry script sends tbg.high_value_specs' $entry 'tbg\.high_value_specs'
Require-Match 'entry script updates repository catalog' $entry 'blacksmithing-high-value-specifications\.catalog\.json'
Require-Match 'order search reuses codified specs' $order 'HighValueSpecificationService\.BuildSeedCandidates'
Require-Match 'ladder search reuses codified specs' $ladder 'HighValueSpecificationService\.BuildSeedCandidates'
Require-Match 'stamina contract exposes specs action' $staminaRaw '"specs": "read-only high-volume sampling'
Require-Match 'high-value doc names entry point' $doc 'Smithing\.cmd specs'
Require-Match 'high-value doc names native console command' $doc 'tbg\.high_value_specs'
Require-Match 'high-value doc records slider grid' $doc 'scale `60` to `140` in steps of `5`'
Require-Match 'high-value doc records observed baseline' $doc '86059'
Require-Match 'design doctrine links high-value rule' $designDoc 'blacksmithing-high-value-specifications\.md'
Require-Match 'algorithm doc links high-value rule' $algorithmDoc 'blacksmithing-high-value-specifications\.md'
Require-Match 'clickable command surface lists specs' $clickableDoc 'Smithing\.cmd specs'
Require-Match 'player command guide lists specs' $playerGuide 'Smithing\.cmd specs'

if ($script:failures.Count -gt 0) {
    Write-Host "FAIL ($($script:passes) passed, $($script:failures.Count) failed)" -ForegroundColor Red
    exit 1
}

Write-Host "PASS ($($script:passes) passed, 0 failed)" -ForegroundColor Green
exit 0
