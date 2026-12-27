# TBG trade advice: scan nearby town markets (read-only) and print where to sell
# carried goods and what to buy here for a profitable ride. Sends MarketSnapshotNow
# to the running mod inbox; never buys, sells, moves the party, or writes a save.
param(
    [string]$Command = 'MarketSnapshotNow',
    [switch]$RestoreFocus
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$reportFileName = 'BlacksmithGuild_MarketIntel.json'

function Get-TbgMarketStatus {
    $statusPath = Find-NewestExistingPath -Candidates (Get-StatusJsonCandidates -BannerlordRoot $bannerlordRoot) `
        -Preferred (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_Status.json')
    if (-not $statusPath -or -not (Test-Path -LiteralPath $statusPath)) {
        throw 'BlacksmithGuild_Status.json not found. Start Bannerlord and load a campaign.'
    }
    try {
        return Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    }
    catch {
        throw "Could not read Bannerlord status JSON: $($_.Exception.Message)"
    }
}

function Assert-TbgMarketSurface {
    $status = Get-TbgMarketStatus
    if (-not [bool]$status.campaignReady -or -not [bool]$status.mainHeroReady) {
        throw 'Bannerlord is not on a campaign with a ready main hero. Load a campaign, then rerun. The game stays open; nothing was sent.'
    }

    $stateName = ''
    if ($status.PSObject.Properties.Name -contains 'stateMachine' -and $status.stateMachine -and
        $status.stateMachine.PSObject.Properties.Name -contains 'activeStateName') {
        $stateName = [string]$status.stateMachine.activeStateName
    }
    if ($stateName -in @('InventoryState', 'CraftingState', 'PartyState', 'CharacterCreationState', 'MissionState', 'BattleState')) {
        throw "Bannerlord is on $stateName, which is not console-safe. Return to the campaign map or town menu, then rerun. The game stays open; nothing was sent."
    }
}

function Get-TbgMarketReportPath {
    $candidates = @(
        (Join-Path $bannerlordRoot $reportFileName),
        (Join-Path (Get-BannerlordDocsRoot) $reportFileName)
    )
    return Find-NewestExistingPath -Candidates $candidates -Preferred (Join-Path $bannerlordRoot $reportFileName)
}

function Show-TbgTradeAdvice {
    param([string]$ReportPath)

    if (-not $ReportPath -or -not (Test-Path -LiteralPath $ReportPath)) {
        Write-Host "Market intel report not found: $reportFileName" -ForegroundColor Yellow
        return
    }

    try {
        $report = Get-Content -LiteralPath $ReportPath -Raw | ConvertFrom-Json
    }
    catch {
        Write-Host "Could not read market intel report: $($_.Exception.Message)" -ForegroundColor Yellow
        return
    }

    $nearestTown = [string]$report.nearestTown
    $nearestDistance = [double]$report.nearestDistance
    $townsScanned = [int]$report.townsScanned

    Write-Host ''
    Write-Host ("=== TRADE ADVICE: near {0} ({1:0.0}u), compared {2} towns ===" -f $nearestTown, $nearestDistance, $townsScanned) -ForegroundColor Cyan
    Write-Host ("Scanned: " + ((@($report.towns) | ForEach-Object { "{0} ({1:0.0}u)" -f $_.name, $_.distance }) -join ', '))

    $plan = @($report.actionPlan)
    if ($plan.Count -gt 0) {
        Write-Host ''
        Write-Host 'DO THIS NEXT' -ForegroundColor Green
        foreach ($step in $plan) {
            Write-Host ("  {0}. {1}" -f $step.step, $step.text)
        }
    }

    $inventory = @($report.inventoryRows)
    $townTotals = @($report.inventoryTownTotals)
    Write-Host ''
    Write-Host 'WHERE TO SELL WHAT YOU CARRY' -ForegroundColor Green
    if ($townTotals.Count -gt 0) {
        Write-Host '  Best towns to sell all carried trade goods:'
        foreach ($row in @($townTotals | Select-Object -First 3)) {
            Write-Host ("    {0} ({1:0.0}u): ~{2} denars for {3} goods" -f $row.townName, $row.distance, $row.totalSellValue, $row.itemKinds)
        }
    }
    if ($inventory.Count -eq 0) {
        Write-Host '  No trade goods in your inventory.'
    }
    else {
        foreach ($row in $inventory) {
            $total = [int]$row.quantity * [int]$row.bestSellPrice
            $here = if ([string]::Equals([string]$row.bestSellTown, $nearestTown, [StringComparison]::OrdinalIgnoreCase)) { ' (sell here)' } else { '' }
            Write-Host ("    {0} x{1}: best {2} @ {3} = {4} denars{5} [spread vs worst +{6}]" -f `
                $row.itemName, $row.quantity, $row.bestSellTown, $row.bestSellPrice, $total, $here, $row.spreadVsWorst)
        }
    }

    $routes = @($report.routeRows)
    Write-Host ''
    Write-Host ("WHERE TO BUY AT {0} AND SELL NEXT" -f $nearestTown) -ForegroundColor Green
    if ($routes.Count -eq 0) {
        Write-Host '  No profitable buy-here/sell-there route in the scanned towns.'
    }
    else {
        foreach ($row in $routes) {
            $smith = if ($row.isSmithingInput -eq $true) { ' [smith]' } else { '' }
            Write-Host ("    {0}: buy @ {1} {2} (stock {3}) -> sell @ {4} {5} (+{6} per item, {7:0.0}u){8}" -f `
                $row.itemName, $row.buyTown, $row.buyPrice, $row.stock, $row.sellTown, $row.sellPrice, $row.spread, $row.sellDistance, $smith)
        }
    }

    $spreads = @($report.spreadRows)
    if ($spreads.Count -gt 0) {
        Write-Host ''
        Write-Host 'OTHER CROSS-TOWN SPREADS (any starting town)' -ForegroundColor Green
        foreach ($row in @($spreads | Select-Object -First 5)) {
            Write-Host ("    {0}: buy @ {1} {2} -> sell @ {3} {4} (+{5})" -f `
                $row.itemName, $row.buyTown, $row.buyPrice, $row.sellTown, $row.sellPrice, $row.spread)
        }
    }

    Write-Host ''
    Write-Host ("Report: {0}" -f $ReportPath) -ForegroundColor Cyan
    Write-Host 'Read-only advice: the mod did not buy, sell, or move your party.' -ForegroundColor DarkGray
}

if ([string]::IsNullOrWhiteSpace($Command) -or $Command -ne 'MarketSnapshotNow') {
    throw 'This wrapper only runs MarketSnapshotNow.'
}

Assert-TbgMarketSurface
$null = Wait-TbgOperatorIdleForGameEffect -Purpose 'market_intel_inbox'
$reportPath = Get-TbgMarketReportPath
$beforeWriteUtc = [datetime]::MinValue
if ($reportPath -and (Test-Path -LiteralPath $reportPath)) {
    $beforeWriteUtc = (Get-Item -LiteralPath $reportPath).LastWriteTimeUtc
}
Write-Host 'Sending MarketSnapshotNow to the running mod file inbox. The game stays open.' -ForegroundColor Cyan
& (Join-Path $repoRoot 'forge.ps1') -Command $Command -Wait
$exitCode = $LASTEXITCODE
if ($exitCode -eq 0) {
    $reportPath = Get-TbgMarketReportPath
    $afterWriteUtc = [datetime]::MinValue
    if ($reportPath -and (Test-Path -LiteralPath $reportPath)) {
        $afterWriteUtc = (Get-Item -LiteralPath $reportPath).LastWriteTimeUtc
    }
    if (-not $reportPath -or -not (Test-Path -LiteralPath $reportPath) -or $afterWriteUtc -le $beforeWriteUtc) {
        Write-Host 'No fresh market intel report was written. The game may be on a non-map screen or the mod inbox did not poll; the old report was not used.' -ForegroundColor Yellow
        exit 1
    }
    Show-TbgTradeAdvice -ReportPath $reportPath
}

if ($exitCode -eq 0 -and -not $RestoreFocus) {
    try {
        Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgNativeConsole.cs') -Raw) -ErrorAction Stop
        $focusError = $null
        if ([TbgTrainerConsole]::FocusGame([ref]$focusError)) {
            Write-Host 'Focus returned to Bannerlord. Use -RestoreFocus to keep focus in the terminal.' -ForegroundColor Cyan
        }
    }
    catch {
        Write-Host "Could not focus Bannerlord for the receipt: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

exit $exitCode
