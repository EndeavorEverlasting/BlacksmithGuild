param(
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

$ErrorActionPreference = 'Stop'

function Assert-Contains {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [string]$Label = $Pattern
    )
    $full = Join-Path $RepoRoot $Path
    if (-not (Test-Path -LiteralPath $full)) { throw "Missing file: $Path" }
    $text = Get-Content -LiteralPath $full -Raw
    if ($text -notmatch [regex]::Escape($Pattern)) { throw "Missing '$Label' in $Path" }
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
    Write-Host "PASS: $Message" -ForegroundColor Green
}

function Invoke-WorkshopEconomy {
    param([string[]]$Arguments)
    $shell = (Get-Process -Id $PID).Path
    $scriptPath = Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1'
    $fullArgs = @('-NoProfile')
    if ($shell -match 'powershell\.exe$') { $fullArgs += @('-ExecutionPolicy', 'Bypass') }
    $fullArgs += @('-File', $scriptPath)
    $fullArgs += $Arguments
    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $shell @fullArgs 2>&1 | Out-String
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = $output }
}

Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'Invoke-TbgWorkshopEconomy.ps1'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'pause'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'Save impact: none'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'TBG-WORKSHOP-ECONOMY-001'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'spworkshops.xml'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'settlements.xml'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'tbg.workshop-observation/v1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'distinct iteration'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'tbg.workshop-profit-observation/v1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'Read-TbgWatchObservations'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'Live profitability by business (mod-observed deltas)'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern '-Mode ingest'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'Automatic mod delta watch'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'WorkshopProfitSnapshotNow'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'capitalPerDay'
Assert-Contains -Path 'src/BlacksmithGuild/Workshops/WorkshopProfitWatchService.cs' -Pattern 'tbg.workshop-profit-observation/v1'
Assert-Contains -Path 'src/BlacksmithGuild/Workshops/WorkshopProfitWatchService.cs' -Pattern 'WorkshopProfitSnapshotNow'
Assert-Contains -Path 'src/BlacksmithGuild/Workshops/WorkshopProfitWatchService.cs' -Pattern 'OnSettlementEntered'
Assert-Contains -Path 'src/BlacksmithGuild/Workshops/WorkshopProfitWatchService.cs' -Pattern 'capitalPerDay'
Assert-Contains -Path 'src/BlacksmithGuild/Workshops/WorkshopProfitWatchService.cs' -Pattern 'ObserveAllTownsLocked'
Assert-Contains -Path 'src/BlacksmithGuild/Workshops/WorkshopProfitWatchService.cs' -Pattern 'OwnerRelation'
Assert-Contains -Path 'src/BlacksmithGuild/Workshops/WorkshopProfitWatchService.cs' -Pattern 'GetRelationWithPlayer'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'Live workshop inventory'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'tbg.workshop-economy-state/v1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'Write-TbgEconomyStateJson'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'workshop-economy-state.json'
Assert-Contains -Path '.tbg/workflows/workshop-economy-state.schema.json' -Pattern 'tbg.workshop-economy-state/v1'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'workshop-economy-state.json'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'ownerRelation'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'WorkshopProfitWatchService.OnSettlementEntered'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'WorkshopProfitWatchService.OnDailyTick'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'WorkshopProfitWatchService.SnapshotNowCommand'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'WorkshopProfitSnapshotNow'"
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'TBG-WORKSHOP-ECONOMY-001'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'Three-iteration protocol'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'warState'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'Proof ceiling'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'WorkshopEconomy.cmd'
Assert-Contains -Path 'scripts/verify-clickable-command-surface.ps1' -Pattern 'WorkshopEconomy.cmd'

$scriptTokens = $null
$scriptErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1'), [ref]$scriptTokens, [ref]$scriptErrors)
Assert-True ($scriptErrors.Count -eq 0) 'workshop economy script parses without PowerShell syntax errors'

$validatorTokens = $null
$validatorErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $RepoRoot 'scripts/verify-workshop-economy-contract.ps1'), [ref]$validatorTokens, [ref]$validatorErrors)
Assert-True ($validatorErrors.Count -eq 0) 'validator parses without PowerShell syntax errors'

$liveCertTokens = $null
$liveCertErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $RepoRoot 'scripts/verify-workshop-economy-live.ps1'), [ref]$liveCertTokens, [ref]$liveCertErrors)
Assert-True ($liveCertErrors.Count -eq 0) 'live cert script parses without PowerShell syntax errors'

$priceTokens = $null
$priceErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1'), [ref]$priceTokens, [ref]$priceErrors)
Assert-True ($priceErrors.Count -eq 0) 'goods price trend script parses without PowerShell syntax errors'

$emptyGameRoot = Join-Path ([IO.Path]::GetTempPath()) ('tbg-workshop-livecert-empty-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $emptyGameRoot | Out-Null
try {
    $shell = (Get-Process -Id $PID).Path
    $liveArgs = @('-NoProfile')
    if ($shell -match 'powershell\.exe$') { $liveArgs += @('-ExecutionPolicy', 'Bypass') }
    $liveArgs += @('-File', (Join-Path $RepoRoot 'scripts/verify-workshop-economy-live.ps1'), '-RepoRoot', $RepoRoot, '-GameRoot', $emptyGameRoot, '-NoWrite')
    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $liveOutput = & $shell @liveArgs 2>&1 | Out-String
        $liveExit = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
    Assert-True ($liveExit -ne 0 -and $liveOutput -match 'FAIL installed-dll-matches-repo-build' -and $liveOutput -match 'Workshop economy live cert: FAIL') 'live cert fails closed when game artifacts are missing'
}
finally {
    Remove-Item -Recurse -Force -LiteralPath $emptyGameRoot -ErrorAction SilentlyContinue
}

$contract = Get-Content -LiteralPath (Join-Path $RepoRoot '.tbg/workflows/workshop-economy.contract.json') -Raw | ConvertFrom-Json
Assert-True ([string]$contract.schema -eq 'tbg.workshop-economy/v1') 'contract schema'
Assert-True ([string]$contract.ruleId -eq 'TBG-WORKSHOP-ECONOMY-001') 'contract rule id'
Assert-True ([string]$contract.entrypoint -eq 'WorkshopEconomy.cmd') 'contract entrypoint'
Assert-True ([string]$contract.script -eq 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1') 'contract script'
Assert-True (@($contract.catalogSources).Count -eq 3) 'contract catalog sources'
Assert-True (@($contract.modes) -contains 'atlas' -and @($contract.modes) -contains 'record' -and @($contract.modes) -contains 'report' -and @($contract.modes) -contains 'ingest') 'contract modes'
Assert-True ([string]$contract.modWatch.observationSchema -eq 'tbg.workshop-profit-observation/v1') 'contract mod watch observation schema'
Assert-True ([string]$contract.modWatch.reportSchema -eq 'tbg.workshop-profit-watch/v1') 'contract mod watch report schema'
Assert-True (@($contract.invariants) -contains 'MOD_EXPORT_REQUIRES_OBSERVATION_ID_DEDUPE' -and @($contract.invariants) -contains 'MOD_DELTA_REQUIRES_ELAPSED_DAYS_GREATER_THAN_ZERO') 'contract mod watch invariants'
Assert-True (@($contract.modWatch.ownerFields) -contains 'ownerRelation' -and @($contract.modWatch.ownerFields) -contains 'owner') 'contract mod watch owner fields'
Assert-True ([string]$contract.modWatch.capturePolicy -match 'every town') 'contract mod watch reads every town without travel'
Assert-True (@($contract.warStates) -contains 'village_raided' -and @($contract.warStates) -contains 'siege') 'contract war states'
Assert-True ([string]$contract.threeIterationRule -match '3 distinct iteration') 'contract three-iteration rule'
Assert-True ([string]$contract.proofCeiling -match 'NOT_LIVE_HOST_CERTIFICATION') 'contract proof ceiling'
Assert-True ([string]$contract.liveCert.script -eq 'scripts/verify-workshop-economy-live.ps1' -and [string]$contract.liveCert.schema -eq 'tbg.workshop-economy-live-cert/v1' -and [bool]$contract.liveCert.readOnly) 'contract live cert script, schema, and read-only flag'
Assert-True (@($contract.liveCert.checks) -contains 'loaded-dll-identity' -and @($contract.liveCert.checks) -contains 'same-type-workshops-separate' -and @($contract.liveCert.checks) -contains 'ledger-has-session-rows') 'contract live cert check list'
Assert-True (@($contract.liveCert.checks) -contains 'price-watch-rows-this-session' -and @($contract.liveCert.checks) -contains 'price-ledger-has-session-rows' -and @($contract.liveCert.checks) -contains 'price-state-consistent' -and @($contract.liveCert.checks) -contains 'price-report-refreshed') 'contract live cert goods price check list'
Assert-True ([string]$contract.goodsPriceTrend.ruleId -eq 'TBG-GOODS-PRICE-TREND-001' -and [string]$contract.goodsPriceTrend.script -eq 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1') 'contract goods price trend rule and script'
Assert-True ([string]$contract.goodsPriceTrend.stateStructure.schema -eq 'tbg.goods-price-trends/v1' -and [bool]$contract.goodsPriceTrend.stateStructure.deterministic) 'contract goods price trend state schema and determinism'
Assert-True (@($contract.goodsPriceTrend.modWatch.consoleCommands) -contains 'tbg.prices' -and @($contract.goodsPriceTrend.modWatch.consoleCommands) -contains 'tbg.economy') 'contract goods price console commands'
Assert-True (@($contract.goodsPriceTrend.stateStructure.phaseLabels) -contains 'tightening' -and @($contract.goodsPriceTrend.stateStructure.phaseLabels) -contains 'insufficient_history') 'contract goods price phase labels'
Assert-True ([string]$contract.outputs.goodsPriceLedger -eq 'docs/evidence/economy/goods-price-ledger.jsonl' -and [string]$contract.outputs.goodsPriceTrends -eq 'docs/evidence/economy/goods-price-trends.json' -and [string]$contract.outputs.goodsPriceReport -eq 'docs/evidence/economy/goods-price-report.md') 'contract goods price output paths'
Assert-Contains -Path 'scripts/verify-workshop-economy-live.ps1' -Pattern 'tbg.workshop-economy-live-cert/v1'
Assert-Contains -Path 'scripts/verify-workshop-economy-live.ps1' -Pattern 'same-type-workshops-separate'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1' -Pattern 'TBG-GOODS-PRICE-TREND-001'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1' -Pattern 'tbg.goods-price-observation/v1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1' -Pattern 'tbg.goods-price-trends/v1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1' -Pattern 'tightening'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1' -Pattern 'phaseSeries'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'Invoke-TbgGoodsPriceTrend.ps1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'Goods price trend (live market)'
Assert-Contains -Path 'src/BlacksmithGuild/Market/GoodsPriceWatchService.cs' -Pattern 'tbg.goods-price-observation/v1'
Assert-Contains -Path 'src/BlacksmithGuild/Market/GoodsPriceWatchService.cs' -Pattern 'tbg.goods-price-watch/v1'
Assert-Contains -Path 'src/BlacksmithGuild/Market/GoodsPriceWatchService.cs' -Pattern 'tbg.prices'
Assert-Contains -Path 'src/BlacksmithGuild/Market/GoodsPriceWatchService.cs' -Pattern 'tbg.economy'
Assert-Contains -Path 'src/BlacksmithGuild/Market/GoodsPriceWatchService.cs' -Pattern 'ObserveAllTownsLocked'
Assert-Contains -Path 'src/BlacksmithGuild/Market/GoodsPriceWatchService.cs' -Pattern 'TownWarStateResolver'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'GoodsPriceWatchService.OnDailyTick'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'GoodsPriceWatchService.OnSettlementEntered'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'GoodsPriceWatchService.SnapshotNowCommand'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'GoodsPriceSnapshotNow'"
Assert-Contains -Path '.tbg/workflows/goods-price-trends.schema.json' -Pattern 'tbg.goods-price-trends/v1'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'Goods price trend (rule TBG-GOODS-PRICE-TREND-001)'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'tbg.prices'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'tbg.economy'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'tbg.prices'
Assert-Contains -Path 'scripts/verify-workshop-economy-live.ps1' -Pattern 'price-state-consistent'
Assert-Contains -Path 'scripts/verify-workshop-economy-live.ps1' -Pattern 'price-ledger-has-session-rows'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'Live certification'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'verify-workshop-economy-live.ps1'
Assert-True ([string]$contract.outputs.state -eq 'docs/evidence/economy/workshop-economy-state.json') 'contract state output path'
Assert-True ([string]$contract.stateStructure.schema -eq 'tbg.workshop-economy-state/v1' -and [bool]$contract.stateStructure.deterministic) 'contract state structure schema and determinism'

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('tbg-workshop-selftest-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
try {
    $atlasPath = Join-Path $tempRoot 'atlas.json'
    $atlasMd = Join-Path $tempRoot 'atlas.md'
    $ledgerPath = Join-Path $tempRoot 'ledger.jsonl'
    $reportPath = Join-Path $tempRoot 'report.md'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'atlas', '-AtlasPath', $atlasPath, '-AtlasMarkdownPath', $atlasMd, '-LedgerPath', $ledgerPath, '-ReportPath', $reportPath)
    Assert-True ($r.ExitCode -eq 0) 'atlas mode exits 0'
    Assert-True ((Test-Path -LiteralPath $atlasPath) -and (Test-Path -LiteralPath $atlasMd)) 'atlas JSON and Markdown are written'
    $atlas = Get-Content -LiteralPath $atlasPath -Raw | ConvertFrom-Json
    Assert-True ([string]$atlas.schema -eq 'tbg.workshop-economy-atlas/v1') 'atlas schema'
    Assert-True ([int]$atlas.semantics.townCount -ge 50 -and [int]$atlas.semantics.villageCount -ge 250) 'atlas covers installed towns and villages'
    Assert-True (@($atlas.workshopTypes).Count -ge 10) 'atlas covers visible workshop types'
    $sanala = @($atlas.towns | Where-Object { $_.name -eq 'Sanala' })
    Assert-True ($sanala.Count -eq 1 -and @($sanala[0].boundVillages).Count -ge 1) 'atlas contains Sanala with bound villages'
    Assert-True ($null -ne $sanala[0].supply.grain) 'atlas contains per-input supply proxy'
    Assert-True (@($atlas.workshopTypes | Where-Object { $_.id -eq 'brewery' -and $_.pricedOutputBaseValue -eq 100 }).Count -eq 1) 'atlas prices brewery output from installed items'
    Assert-True (@($atlas.workshopTypes | Where-Object { $_.id -eq 'artisans' -and $_.name -eq 'Artisans' }).Count -eq 1) 'atlas includes the hidden artisans workshop type so live Artisans rows ingest'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'report', '-AtlasPath', $atlasPath, '-AtlasMarkdownPath', $atlasMd, '-LedgerPath', $ledgerPath, '-ReportPath', $reportPath)
    Assert-True ($r.ExitCode -eq 0) 'empty-ledger report exits 0'
    $emptyReport = Get-Content -LiteralPath $reportPath -Raw
    Assert-True ($emptyReport -match 'No live output iterations have been recorded yet') 'empty report does not claim live profit'
    Assert-True ($emptyReport -match 'Static cycle-0 baseline') 'empty report contains static baseline'

    $statePath = Join-Path $tempRoot 'workshop-economy-state.json'
    Assert-True (Test-Path -LiteralPath $statePath) 'report mode writes the stable machine-readable state JSON'
    $emptyState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    Assert-True ([string]$emptyState.schema -eq 'tbg.workshop-economy-state/v1' -and [string]$emptyState.ruleId -eq 'TBG-WORKSHOP-ECONOMY-001') 'state JSON schema id and rule id'
    Assert-True (@($emptyState.businesses).Count -eq 0 -and @($emptyState.towns).Count -eq 0) 'empty ledger gives empty state arrays'
    $stateHash1 = (Get-FileHash -LiteralPath $statePath -Algorithm SHA256).Hash
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'report', '-AtlasPath', $atlasPath, '-AtlasMarkdownPath', $atlasMd, '-LedgerPath', $ledgerPath, '-ReportPath', $reportPath)
    $stateHash2 = (Get-FileHash -LiteralPath $statePath -Algorithm SHA256).Hash
    Assert-True ($r.ExitCode -eq 0 -and $stateHash1 -eq $stateHash2) 'state JSON is byte-identical on repeated report runs'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'Sanala', '-Business', 'Brewery', '-Iteration', '1', '-ProfitPerDay', '180', '-OutputQuantity', '12', '-SalesCount', '2', '-OutputPrice', '50', '-WarState', 'none', '-Source', 'operator_observation', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -eq 0) 'record iteration 1 exits 0'
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'Sanala', '-Business', 'Brewery', '-Iteration', '2', '-ProfitPerDay', '160', '-OutputQuantity', '10', '-SalesCount', '2', '-OutputPrice', '48', '-WarState', 'none', '-Source', 'operator_observation', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -eq 0) 'record iteration 2 exits 0'
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'Sanala', '-Business', 'Brewery', '-Iteration', '3', '-ProfitPerDay', '70', '-OutputQuantity', '5', '-SalesCount', '1', '-OutputPrice', '52', '-WarState', 'village_raided', '-Source', 'operator_observation', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -eq 0) 'record iteration 3 with war state exits 0'
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'Sanala', '-Business', 'Pottery Shop', '-Iteration', '1', '-DiscoveryOnly', '-WarState', 'none', '-Source', 'screenshot_observation', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -eq 0) 'discovery-only row exits 0'
    Assert-True (@(Get-Content -LiteralPath $ledgerPath).Count -eq 4) 'ledger appends one line per observation'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'report', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath, '-ReportPath', $reportPath)
    Assert-True ($r.ExitCode -eq 0) 'populated report exits 0'
    Assert-True ($r.Output -match 'ready\(3\+\)= 1' -and $r.Output -match 'provisional=0') 'three distinct iterations make one business ranking-ready'
    $report = Get-Content -LiteralPath $reportPath -Raw
    Assert-True ($report -match '\| 1 \| Sanala \| Brewery \| 3 \| 136\.7 \| 70 \| 1\.7 \| 9 \| 50 \| 1 \| -100 \|') 'confirmed ranking sorts by profit and reports sales/quantity/price/war delta'
    Assert-True ($report -match 'village_raided' -and $report -match '\| Sanala \| Brewery \| 1 \| village_raided \| 170 \| 70 \| -100 \|') 'warfare watch compares war and non-war profit'
    Assert-True ($report -match 'Sanala \| Brewery, Pottery Shop') 'observed-business-by-town includes discovery row'

    $beforeCount = @(Get-Content -LiteralPath $ledgerPath).Count
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'NotATown', '-Business', 'Brewery', '-Iteration', '1', '-ProfitPerDay', '1', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match "Unknown town 'NotATown'") 'unknown town fails closed'
    Assert-True (@(Get-Content -LiteralPath $ledgerPath).Count -eq $beforeCount) 'failed unknown town writes no ledger row'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'Sanala', '-Business', 'NotAWorkshop', '-Iteration', '1', '-ProfitPerDay', '1', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match "Unknown business 'NotAWorkshop'") 'unknown business fails closed'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'Sanala', '-Business', 'Brewery', '-Iteration', '1', '-OutputQuantity', '-5', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'outputQuantity') 'negative output quantity fails closed'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-Town', 'Sanala', '-Business', 'Brewery', '-Iteration', '1', '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'no economics fields') 'row without economics or discovery flag fails closed'

    $watchPrefix = '"schema":"tbg.workshop-profit-observation/v1","observedAtUtc":"2026-12-27T10:00:00Z"'
    $watchRows = @(
        ('{' + $watchPrefix + ',"observationId":"w1","campaignDay":10.0,"trigger":"town_visit","settlementId":"Sanala","town":"Sanala","workshopTypeId":"brewery","business":"Brewery","owner":"Notable A","ownedByPlayer":false,"warState":"none","prosperity":4300,"capital":3100,"initialCapital":3000,"profitMade":100,"hasBaseline":false,"baselineReason":"first_observation","elapsedDays":null,"profitDelta":null,"capitalDelta":null,"profitPerDay":null,"capitalPerDay":null}'),
        ('{' + $watchPrefix + ',"observationId":"w2","campaignDay":12.0,"trigger":"town_visit","settlementId":"Sanala","town":"Sanala","workshopTypeId":"brewery","business":"Brewery","owner":"Notable A","ownedByPlayer":false,"warState":"none","prosperity":4300,"capital":3160,"initialCapital":3000,"profitMade":160,"hasBaseline":true,"baselineReason":null,"elapsedDays":2.0,"profitDelta":60,"capitalDelta":60,"profitPerDay":30.0,"capitalPerDay":30.0}'),
        ('{' + $watchPrefix + ',"observationId":"w3","campaignDay":15.0,"trigger":"town_visit","settlementId":"Sanala","town":"Sanala","workshopTypeId":"brewery","business":"Brewery","owner":"Notable A","ownedByPlayer":false,"warState":"none","prosperity":4300,"capital":3220,"initialCapital":3000,"profitMade":220,"hasBaseline":true,"baselineReason":null,"elapsedDays":3.0,"profitDelta":60,"capitalDelta":60,"profitPerDay":20.0,"capitalPerDay":20.0}'),
        ('{' + $watchPrefix + ',"observationId":"w4","campaignDay":18.0,"trigger":"town_visit","settlementId":"Sanala","town":"Sanala","workshopTypeId":"brewery","business":"Brewery","owner":"Notable A","ownedByPlayer":false,"warState":"active_war","playerAtWar":true,"warKingdomCount":0,"prosperity":4300,"capital":3310,"initialCapital":3000,"profitMade":310,"hasBaseline":true,"baselineReason":null,"elapsedDays":3.0,"profitDelta":90,"capitalDelta":90,"profitPerDay":30.0,"capitalPerDay":30.0}'),
        ('{' + $watchPrefix + ',"observationId":"w2","campaignDay":12.0,"trigger":"town_visit","settlementId":"Sanala","town":"Sanala","workshopTypeId":"brewery","business":"Brewery","owner":"Notable A","ownedByPlayer":false,"warState":"none","prosperity":4300,"capital":3160,"initialCapital":3000,"profitMade":160,"hasBaseline":true,"baselineReason":null,"elapsedDays":2.0,"profitDelta":60,"capitalDelta":60,"profitPerDay":30.0,"capitalPerDay":30.0}'),
        ('{' + $watchPrefix + ',"observationId":"w6","campaignDay":12.0,"trigger":"town_visit","settlementId":"Sanala","town":"Sanala","workshopTypeId":"not_a_workshop","business":"NotAWorkshop","owner":"Notable A","ownedByPlayer":false,"warState":"none","prosperity":4300,"capital":1000,"initialCapital":1000,"profitMade":0,"hasBaseline":false}'),
        ('{' + $watchPrefix + ',"observationId":"s1","campaignDay":10.0,"trigger":"town_visit","settlementId":"Seonon","town":"Seonon","workshopTypeId":"pottery_shop","business":"Pottery Shop","owner":"Notable B","ownedByPlayer":false,"warState":"none","prosperity":2400,"capital":1200,"initialCapital":1200,"profitMade":0,"hasBaseline":false,"baselineReason":"first_observation"}'),
        ('{' + $watchPrefix + ',"observationId":"s2","campaignDay":13.0,"trigger":"town_visit","settlementId":"Seonon","town":"Seonon","workshopTypeId":"pottery_shop","business":"Pottery Shop","owner":"Notable B","ownedByPlayer":false,"warState":"none","prosperity":2400,"capital":1250,"initialCapital":1200,"profitMade":50,"hasBaseline":true,"baselineReason":null,"elapsedDays":3.0,"profitDelta":50,"capitalDelta":50,"profitPerDay":16.7,"capitalPerDay":16.7}'),
        ('{' + $watchPrefix + ',"observationId":"t1","campaignDay":10.0,"trigger":"daily_owned","settlementId":"Sibir","town":"Sibir","workshopTypeId":"tannery","business":"Tannery","owner":"Player Hero","ownedByPlayer":true,"warState":"none","prosperity":1900,"capital":1000,"initialCapital":1000,"profitMade":0,"hasBaseline":false,"baselineReason":"first_observation"}'),
        ('{' + $watchPrefix + ',"observationId":"t2","campaignDay":12.0,"trigger":"daily_owned","settlementId":"Sibir","town":"Sibir","workshopTypeId":"tannery","business":"Tannery","owner":"Player Hero","ownedByPlayer":true,"warState":"active_war","playerAtWar":true,"warKingdomCount":0,"prosperity":1900,"capital":950,"initialCapital":1000,"profitMade":0,"hasBaseline":true,"baselineReason":null,"elapsedDays":2.0,"profitDelta":0,"capitalDelta":-50,"profitPerDay":0.0,"capitalPerDay":-25.0}')
    )
    $watchLog = Join-Path $tempRoot 'watch-log.jsonl'
    $missingWatchJson = Join-Path $tempRoot 'missing-watch.json'
    [IO.File]::WriteAllText($watchLog, (($watchRows -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    $ingestLedger = Join-Path $tempRoot 'watch-ledger.jsonl'
    $ingestReport = Join-Path $tempRoot 'watch-report.md'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'ingest', '-WatchLogPath', $watchLog, '-WatchJsonPath', $missingWatchJson, '-AtlasPath', $atlasPath, '-LedgerPath', $ingestLedger, '-ReportPath', $ingestReport)
    Assert-True ($r.ExitCode -eq 0) 'ingest mode exits 0'
    Assert-True ($r.Output -match 'appended=8' -and $r.Output -match 'numeric=5' -and $r.Output -match 'baselines=3' -and $r.Output -match 'duplicateSkipped=1' -and $r.Output -match 'unknownSkipped=1') 'ingest reports appended, numeric, baseline, duplicate, and unknown counts'
    Assert-True (@(Get-Content -LiteralPath $ingestLedger).Count -eq 8) 'ingest appends baselines as discovery rows and deltas as numeric rows'
    $ingestReportText = Get-Content -LiteralPath $ingestReport -Raw
    Assert-True ($ingestReportText -match 'Live profitability by business \(mod-observed deltas\)') 'ingest report contains live mod-delta section'
    Assert-True ($ingestReportText -match '\| 1 \| Sanala \| Brewery \| Notable A \| no \| confirmed \(3\+\) \| 3 \| 8 \| 26\.7 \| 30 \| 210 \| mod_export \|') 'ingest ranks confirmed business by signed delta profit/day with ownership and days'
    Assert-True ($ingestReportText -match '\| 2 \| Seonon \| Pottery Shop \| Notable B \| no \| provisional \(1\) \| 1 \| 3 \| 16\.7 \| 16\.7 \| 50 \| mod_export \|') 'ingest keeps a one-delta business provisional with computed profit/day'
    Assert-True ($ingestReportText -match '\| 3 \| Sibir \| Tannery \| Player Hero \| yes \| provisional \(1\) \| 1 \| 2 \| -25 \| -25 \| -50 \| mod_export \|') 'ingest shows player-owned loss as negative profit/day'
    Assert-True ($ingestReportText -match '\| 1 \| Sanala \| Brewery \| 3 \| 26\.7 \| 30 \| - \| - \| - \| 1 \| 5 \|') 'mod delta rows feed the confirmed ranking and war comparison'
    Assert-True ($ingestReportText -match '\| Sanala \| Brewery \| 1 \| active_war \| 25 \| 30 \| 5 \|') 'ingest keeps war vs non-war profit comparison'
    $ingestState = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    Assert-True ([string]$ingestState.schema -eq 'tbg.workshop-economy-state/v1') 'ingest refreshes state JSON schema'
    $stateSanala = @($ingestState.businesses | Where-Object { $_.town -eq 'Sanala' -and $_.business -eq 'Brewery' })
    Assert-True ($stateSanala.Count -eq 1 -and [string]$stateSanala[0].id -eq 'Sanala|brewery' -and [string]$stateSanala[0].confidence -eq 'confirmed' -and [double]$stateSanala[0].netPerDayWeighted -gt 26 -and [double]$stateSanala[0].netPerDayWeighted -lt 27) 'state JSON carries weighted net per day and confidence for Sanala Brewery'
    $stateTown = @($ingestState.towns | Where-Object { $_.name -eq 'Sanala' })
    Assert-True ($stateTown.Count -eq 1 -and [string]$stateTown[0].bestPurchaseCandidateId -eq 'Sanala|brewery' -and @($ingestState.warfare.warAffectedBusinessIds) -contains 'Sibir|tannery') 'state JSON town aggregate and warfare block carry the ingested facts'
    Assert-True ([bool]$stateSanala[0].playerAtWar -eq $true -and [int]$stateSanala[0].warKingdomCount -eq 0 -and @($ingestState.warfare.playerWarAffectedBusinessIds) -contains 'Sanala|brewery' -and @($ingestState.warfare.playerWarAffectedBusinessIds) -contains 'Sibir|tannery') 'state JSON carries player-war extra signal and war kingdom count'

    $beforeIngestCount = @(Get-Content -LiteralPath $ingestLedger).Count
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'ingest', '-WatchLogPath', $watchLog, '-WatchJsonPath', $missingWatchJson, '-AtlasPath', $atlasPath, '-LedgerPath', $ingestLedger, '-ReportPath', $ingestReport)
    Assert-True ($r.ExitCode -eq 0 -and $r.Output -match 'appended=0' -and $r.Output -match 'duplicateSkipped=9') 're-running ingest skips duplicate observation ids'
    Assert-True (@(Get-Content -LiteralPath $ingestLedger).Count -eq $beforeIngestCount) 'duplicate ingest writes no extra ledger rows'

    $badWatchLog = Join-Path $tempRoot 'bad-watch.jsonl'
    $badRow = '{"schema":"tbg.workshop-profit-observation/v1","observationId":"bad1","campaignDay":20.0,"settlementId":"Sanala","town":"Sanala","workshopTypeId":"brewery","business":"Brewery","owner":"Notable A","ownedByPlayer":false,"warState":"none","capital":3200,"initialCapital":3000,"profitMade":200,"hasBaseline":true,"elapsedDays":0.0,"profitDelta":10,"capitalDelta":10,"profitPerDay":1.0,"capitalPerDay":1.0}'
    [IO.File]::WriteAllText($badWatchLog, ($badRow + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'ingest', '-WatchLogPath', $badWatchLog, '-WatchJsonPath', $missingWatchJson, '-AtlasPath', $atlasPath, '-LedgerPath', $ingestLedger, '-ReportPath', $ingestReport)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'elapsedDays') 'delta row with non-positive elapsedDays fails closed'
    Assert-True (@(Get-Content -LiteralPath $ingestLedger).Count -eq $beforeIngestCount) 'failed ingest writes no ledger row'

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'ingest', '-WatchLogPath', (Join-Path $tempRoot 'no-such-log.jsonl'), '-WatchJsonPath', (Join-Path $tempRoot 'no-such-watch.json'), '-AtlasPath', $atlasPath, '-LedgerPath', $ingestLedger, '-ReportPath', $ingestReport)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'not found') 'missing watch input fails closed with a clear message'

    $watchJson = Join-Path $tempRoot 'watch-report.json'
    $watchJsonPayload = '{"schema":"tbg.workshop-profit-watch/v1","recentObservations":[' + $watchRows[0] + ',' + $watchRows[1] + ']}'
    [IO.File]::WriteAllText($watchJson, $watchJsonPayload, (New-Object System.Text.UTF8Encoding($false)))
    $jsonLedger = Join-Path $tempRoot 'json-ledger.jsonl'
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'ingest', '-WatchLogPath', (Join-Path $tempRoot 'no-such-log.jsonl'), '-WatchJsonPath', $watchJson, '-AtlasPath', $atlasPath, '-LedgerPath', $jsonLedger, '-ReportPath', $ingestReport)
    Assert-True ($r.ExitCode -eq 0 -and $r.Output -match 'source=report' -and $r.Output -match 'appended=2') 'ingest falls back to the watch JSON report when the log is absent'

    # Goods price trend pipeline self-test (rule TBG-GOODS-PRICE-TREND-001).
    $priceLog = Join-Path $tempRoot 'price-log.jsonl'
    $priceLedger = Join-Path $tempRoot 'price-ledger.jsonl'
    $priceState = Join-Path $tempRoot 'goods-price-trends.json'
    $priceReport = Join-Path $tempRoot 'goods-price-report.md'
    $priceRow1 = '{"schema":"tbg.goods-price-observation/v1","observationId":"p1","observedAtUtc":"2026-12-28T10:00:00Z","campaignDay":100.0,"trigger":"daily_all_towns","settlementId":"Sanala","town":"Sanala","itemId":"grain","itemName":"Grain","baseValue":10,"buyPrice":10,"sellPrice":8,"stock":100,"prosperity":4300,"warState":"none","playerAtWar":false,"warKingdomCount":0,"hasBaseline":false,"baselineReason":"first_observation","elapsedDays":null}'
    $priceRow2 = '{"schema":"tbg.goods-price-observation/v1","observationId":"p2","observedAtUtc":"2026-12-28T10:00:00Z","campaignDay":100.0,"trigger":"daily_all_towns","settlementId":"Sanala","town":"Sanala","itemId":"iron_ore","itemName":"Iron Ore","baseValue":40,"buyPrice":50,"sellPrice":40,"stock":40,"prosperity":4300,"warState":"active_war","playerAtWar":false,"warKingdomCount":2,"hasBaseline":false,"baselineReason":"first_observation","elapsedDays":null}'
    $priceRow3 = '{"schema":"tbg.goods-price-observation/v1","observationId":"p3","observedAtUtc":"2026-12-28T11:00:00Z","campaignDay":103.0,"trigger":"daily_all_towns","settlementId":"Sanala","town":"Sanala","itemId":"grain","itemName":"Grain","baseValue":10,"buyPrice":12,"sellPrice":9,"stock":60,"prosperity":4300,"warState":"none","playerAtWar":false,"warKingdomCount":0,"hasBaseline":true,"baselineReason":null,"previousBuyPrice":10,"previousSellPrice":8,"previousStock":100,"elapsedDays":3.0,"buyPriceDelta":2,"sellPriceDelta":1,"stockDelta":-40}'
    $priceRow4 = '{"schema":"tbg.goods-price-observation/v1","observationId":"p4","observedAtUtc":"2026-12-28T11:00:00Z","campaignDay":103.0,"trigger":"daily_all_towns","settlementId":"Sanala","town":"Sanala","itemId":"iron_ore","itemName":"Iron Ore","baseValue":40,"buyPrice":53,"sellPrice":42,"stock":30,"prosperity":4300,"warState":"active_war","playerAtWar":false,"warKingdomCount":2,"hasBaseline":true,"baselineReason":null,"previousBuyPrice":50,"previousSellPrice":40,"previousStock":40,"elapsedDays":3.0,"buyPriceDelta":3,"sellPriceDelta":2,"stockDelta":-10}'
    [IO.File]::WriteAllText($priceLog, (($priceRow1, $priceRow2, $priceRow3, $priceRow4, $priceRow3) -join "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
    $priceScriptPath = Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgGoodsPriceTrend.ps1'
    $shell = (Get-Process -Id $PID).Path
    $invokePrice = {
        param([string[]]$PriceArguments)
        $fullArgs = @('-NoProfile')
        if ($shell -match 'powershell\.exe$') { $fullArgs += @('-ExecutionPolicy', 'Bypass') }
        $fullArgs += @('-File', $priceScriptPath)
        $fullArgs += $PriceArguments
        $previousErrorAction = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $output = & $shell @fullArgs 2>&1 | Out-String
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorAction
        }
        return [pscustomobject]@{ ExitCode = $exitCode; Output = $output }
    }
    $r = & $invokePrice @('-Mode', 'ingest', '-PriceLogPath', $priceLog, '-LedgerPath', $priceLedger, '-StatePath', $priceState, '-ReportPath', $priceReport)
    Assert-True ($r.ExitCode -eq 0 -and $r.Output -match 'appended=4' -and $r.Output -match 'delta=2' -and $r.Output -match 'baseline=2' -and $r.Output -match 'duplicateSkipped=1') 'goods price ingest reports appended, delta, baseline, and duplicate counts'
    Assert-True (@(Get-Content -LiteralPath $priceLedger).Count -eq 4) 'goods price ingest appends one ledger row per unique observation'
    $priceTrends1 = Get-Content -LiteralPath $priceState -Raw
    $priceHasState1 = (Get-FileHash -LiteralPath $priceState -Algorithm SHA256).Hash
    $priceTrends = $priceTrends1 | ConvertFrom-Json
    Assert-True ([string]$priceTrends.schema -eq 'tbg.goods-price-trends/v1' -and [string]$priceTrends.ruleId -eq 'TBG-GOODS-PRICE-TREND-001') 'goods price trend state schema and rule id'
    Assert-True ([string]$priceTrends.phase.label -eq 'tightening' -and [double]$priceTrends.phase.priceChangePct -eq 13 -and [double]$priceTrends.phase.stockChangePct -lt -35) 'rising price with shrinking stock is the tightening scarcity phase'
    Assert-True (@($priceTrends.items).Count -eq 2 -and @($priceTrends.phaseSeries).Count -eq 2 -and [int]$priceTrends.observationStatus.ledgerRows -eq 4) 'goods price trend state carries items, phase series, and observation counts'
    $grainTrend = @($priceTrends.items | Where-Object { $_.id -eq 'grain' })
    Assert-True ($grainTrend.Count -eq 1 -and [string]$grainTrend[0].trend -eq 'rising' -and [string]$grainTrend[0].stockTrend -eq 'shrinking' -and @($grainTrend[0].series).Count -eq 2 -and @($grainTrend[0].towns).Count -eq 1) 'goods price trend item carries trend, stock trend, series, and town prices'
    $priceReportText = Get-Content -LiteralPath $priceReport -Raw
    Assert-True ($priceReportText -match '## Economy phase' -and $priceReportText -match 'tightening' -and $priceReportText -match '## Price index trajectory over time' -and $priceReportText -match 'Grain') 'goods price report contains phase, trajectory, and item trend'

    $r = & $invokePrice @('-Mode', 'report', '-LedgerPath', $priceLedger, '-StatePath', $priceState, '-ReportPath', $priceReport)
    $priceHasState2 = (Get-FileHash -LiteralPath $priceState -Algorithm SHA256).Hash
    Assert-True ($r.ExitCode -eq 0 -and $priceHasState1 -eq $priceHasState2) 'goods price trend state is byte-identical on repeated report runs'
    $r = & $invokePrice @('-Mode', 'ingest', '-PriceLogPath', $priceLog, '-LedgerPath', $priceLedger, '-StatePath', $priceState, '-ReportPath', $priceReport)
    Assert-True ($r.ExitCode -eq 0 -and $r.Output -match 'appended=0' -and $r.Output -match 'duplicateSkipped=5') 're-running goods price ingest skips duplicate observation ids'
    Assert-True (@(Get-Content -LiteralPath $priceLedger).Count -eq 4) 'duplicate goods price ingest writes no extra ledger row'

    $badPriceLog = Join-Path $tempRoot 'bad-price.jsonl'
    $badPriceRow = '{"schema":"tbg.goods-price-observation/v1","observationId":"bp1","campaignDay":105.0,"town":"Sanala","settlementId":"Sanala","itemId":"grain","itemName":"Grain","baseValue":10,"buyPrice":13,"sellPrice":9,"stock":50,"warState":"none","hasBaseline":true,"elapsedDays":0.0,"previousBuyPrice":12,"previousSellPrice":9,"previousStock":60}'
    [IO.File]::WriteAllText($badPriceLog, ($badPriceRow + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    $r = & $invokePrice @('-Mode', 'ingest', '-PriceLogPath', $badPriceLog, '-LedgerPath', $priceLedger, '-StatePath', $priceState, '-ReportPath', $priceReport)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'elapsedDays') 'goods price delta row with non-positive elapsedDays fails closed'
    Assert-True (@(Get-Content -LiteralPath $priceLedger).Count -eq 4) 'failed goods price ingest writes no ledger row'
    $badSchemaLog = Join-Path $tempRoot 'bad-schema-price.jsonl'
    [IO.File]::WriteAllText($badSchemaLog, ('{"schema":"wrong/v1","observationId":"bs1"}' + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    $r = & $invokePrice @('-Mode', 'ingest', '-PriceLogPath', $badSchemaLog, '-LedgerPath', $priceLedger, '-StatePath', $priceState, '-ReportPath', $priceReport)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'unexpected schema') 'goods price row with wrong schema fails closed'
    $r = & $invokePrice @('-Mode', 'ingest', '-PriceLogPath', (Join-Path $tempRoot 'no-such-price.jsonl'), '-LedgerPath', $priceLedger, '-StatePath', $priceState, '-ReportPath', $priceReport)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'not found') 'missing goods price input fails closed without -AllowMissing'

    $batchPath = Join-Path $tempRoot 'batch.json'
    $batchJson = '{"observations":[{"iteration":1,"town":"Sanala","business":"Winery","profitPerDay":1,"source":"operator_observation"}]}'
    [IO.File]::WriteAllText($batchPath, $batchJson, (New-Object System.Text.UTF8Encoding($false)))
    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'record', '-RecordPath', $batchPath, '-AtlasPath', $atlasPath, '-LedgerPath', $ledgerPath)
    Assert-True ($r.ExitCode -ne 0 -and $r.Output -match "Unknown business 'Winery'") 'batch record validates business names'
}
finally {
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
}

Write-Host 'Workshop economy contract: PASS' -ForegroundColor Green
