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

$contract = Get-Content -LiteralPath (Join-Path $RepoRoot '.tbg/workflows/workshop-economy.contract.json') -Raw | ConvertFrom-Json
Assert-True ([string]$contract.schema -eq 'tbg.workshop-economy/v1') 'contract schema'
Assert-True ([string]$contract.ruleId -eq 'TBG-WORKSHOP-ECONOMY-001') 'contract rule id'
Assert-True ([string]$contract.entrypoint -eq 'WorkshopEconomy.cmd') 'contract entrypoint'
Assert-True ([string]$contract.script -eq 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1') 'contract script'
Assert-True (@($contract.catalogSources).Count -eq 3) 'contract catalog sources'
Assert-True (@($contract.modes) -contains 'atlas' -and @($contract.modes) -contains 'record' -and @($contract.modes) -contains 'report') 'contract modes'
Assert-True (@($contract.warStates) -contains 'village_raided' -and @($contract.warStates) -contains 'siege') 'contract war states'
Assert-True ([string]$contract.threeIterationRule -match '3 distinct iteration') 'contract three-iteration rule'
Assert-True ([string]$contract.proofCeiling -match 'NOT_LIVE_HOST_CERTIFICATION') 'contract proof ceiling'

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

    $r = Invoke-WorkshopEconomy -Arguments @('-Mode', 'report', '-AtlasPath', $atlasPath, '-AtlasMarkdownPath', $atlasMd, '-LedgerPath', $ledgerPath, '-ReportPath', $reportPath)
    Assert-True ($r.ExitCode -eq 0) 'empty-ledger report exits 0'
    $emptyReport = Get-Content -LiteralPath $reportPath -Raw
    Assert-True ($emptyReport -match 'No live output iterations have been recorded yet') 'empty report does not claim live profit'
    Assert-True ($emptyReport -match 'Static cycle-0 baseline') 'empty report contains static baseline'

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
