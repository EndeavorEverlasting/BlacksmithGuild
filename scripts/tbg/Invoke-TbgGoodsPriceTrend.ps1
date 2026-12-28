# TBG goods price trend tracker (rule TBG-GOODS-PRICE-TREND-001).
# Ingests the mod goods price watch log into an append-only price ledger and builds a
# deterministic goods price trend state (per-item time series, price/stock change, scarcity,
# and campaign-wide phase) plus a Markdown report.
# Read-only with respect to the game, saves, and console. No game input is sent.
param(
    [ValidateSet('ingest', 'report')]
    [string]$Mode = 'report',
    [string]$GameRoot = '',
    [string]$PriceLogPath = '',
    [string]$PriceJsonPath = '',
    [string]$LedgerPath = '',
    [string]$StatePath = '',
    [string]$ReportPath = '',
    [switch]$AllowMissing
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ruleId = 'TBG-GOODS-PRICE-TREND-001'
$observationSchema = 'tbg.goods-price-observation/v1'
$trendsSchema = 'tbg.goods-price-trends/v1'
$reportSchema = 'tbg.goods-price-report/v1'
$trendThresholdPct = 3.0
$minTrendDays = 0.5
$invariant = [System.Globalization.CultureInfo]::InvariantCulture

function Write-TbgUtf8NoBom {
    param([string]$Path, [string]$Text)
    $parent = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-Prop {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Round-N {
    param([double]$Value, [int]$Digits = 2)
    $rounded = [Math]::Round($Value, $Digits)
    if ($rounded -eq 0) { return 0.0 }
    return $rounded
}

function ConvertTo-PriceNumber {
    param($Value, [string]$FieldName, [switch]$Integer, [switch]$AllowNegative)
    if ($null -eq $Value) { throw "Price row is missing '$FieldName'." }
    $number = 0.0
    if (-not [double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, $invariant, [ref]$number)) {
        throw "Price row field '$FieldName' is not numeric (got '$Value')."
    }
    if (-not $AllowNegative -and $number -lt 0) {
        throw "Price row field '$FieldName' must be zero or greater (got '$Value')."
    }
    if ($Integer) { return [int][Math]::Round($number) }
    return $number
}

function Resolve-TbgGameRoot {
    param([string]$ExplicitRoot)
    if (-not [string]::IsNullOrWhiteSpace($ExplicitRoot)) { return (Resolve-Path -LiteralPath $ExplicitRoot).Path }
    $pathsScript = Join-Path $PSScriptRoot '..\bannerlord-paths.ps1'
    if (Test-Path -LiteralPath $pathsScript -PathType Leaf) {
        . $pathsScript
        $root = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
        if (-not [string]::IsNullOrWhiteSpace($root)) { return $root }
    }
    throw 'Bannerlord game root not found. Pass -GameRoot or -PriceLogPath.'
}

function Read-TbgPriceLedger {
    param([string]$Path)
    $rows = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    foreach ($line in @(Get-Content -LiteralPath $Path)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try { $parsed = $line | ConvertFrom-Json } catch { throw "Goods price ledger has an invalid JSON line: $line" }
        $rows.Add($parsed) | Out-Null
    }
    return @($rows.ToArray())
}

function Read-TbgPriceWatchRows {
    param([string]$LogPath, [string]$JsonPath)
    $rows = New-Object System.Collections.Generic.List[object]
    if (-not [string]::IsNullOrWhiteSpace($LogPath) -and (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
        foreach ($line in @(Get-Content -LiteralPath $LogPath)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try { $parsed = $line | ConvertFrom-Json } catch { throw "Goods price watch log has an invalid JSON line: $line" }
            $rows.Add($parsed) | Out-Null
        }
        return [pscustomobject]@{ Rows = @($rows.ToArray()); SourceKind = 'log' }
    }
    if (-not [string]::IsNullOrWhiteSpace($JsonPath) -and (Test-Path -LiteralPath $JsonPath -PathType Leaf)) {
        $parsed = Get-Content -LiteralPath $JsonPath -Raw | ConvertFrom-Json
        $schema = [string](Get-Prop $parsed 'schema')
        if ($schema -ne 'tbg.goods-price-watch/v1') { throw "Goods price watch report has unexpected schema '$schema'." }
        $rows.Add($parsed) | Out-Null
        return [pscustomobject]@{ Rows = @(); Snapshot = $parsed; SourceKind = 'report' }
    }
    return $null
}

function ConvertTo-NormalizedPriceRow {
    param($Raw, [int]$Iteration)
    $oid = [string](Get-Prop $Raw 'observationId')
    if ([string]::IsNullOrWhiteSpace($oid)) { throw 'Goods price observation is missing observationId.' }
    $campaignDay = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'campaignDay') -FieldName 'campaignDay'
    if ($campaignDay -le 0) { throw "Goods price observation '$oid' has campaignDay <= 0." }
    $itemId = [string](Get-Prop $Raw 'itemId')
    if ([string]::IsNullOrWhiteSpace($itemId)) { throw "Goods price observation '$oid' is missing itemId." }
    $town = [string](Get-Prop $Raw 'town')
    if ([string]::IsNullOrWhiteSpace($town)) { $town = [string](Get-Prop $Raw 'settlementId') }
    if ([string]::IsNullOrWhiteSpace($town)) { throw "Goods price observation '$oid' is missing town." }
    $buyPrice = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'buyPrice') -FieldName 'buyPrice' -Integer
    $sellPrice = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'sellPrice') -FieldName 'sellPrice' -Integer
    $stock = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'stock') -FieldName 'stock' -Integer
    $baseValue = 0
    if ($null -ne (Get-Prop $Raw 'baseValue')) { $baseValue = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'baseValue') -FieldName 'baseValue' -Integer }
    $hasBaseline = [bool](Get-Prop $Raw 'hasBaseline')
    $elapsedDays = $null
    if ($null -ne (Get-Prop $Raw 'elapsedDays')) { $elapsedDays = [Math]::Round((ConvertTo-PriceNumber -Value (Get-Prop $Raw 'elapsedDays') -FieldName 'elapsedDays'), 4) }
    if ($hasBaseline -and ($null -eq $elapsedDays -or $elapsedDays -le 0)) {
        throw "Goods price observation '$oid' has hasBaseline=true but elapsedDays is missing or not greater than 0."
    }
    $priceDelta = $null
    $stockDelta = $null
    if ($hasBaseline) {
        $prevBuy = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'previousBuyPrice') -FieldName 'previousBuyPrice' -Integer
        $prevSell = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'previousSellPrice') -FieldName 'previousSellPrice' -Integer
        $prevStock = ConvertTo-PriceNumber -Value (Get-Prop $Raw 'previousStock') -FieldName 'previousStock' -Integer
        $priceDelta = [int]($buyPrice - $prevBuy)
        $sellDelta = [int]($sellPrice - $prevSell)
        $stockDelta = [int]($stock - $prevStock)
        $sellPriceOut = $sellPrice
        $sellNote = $sellDelta
    } else {
        $sellPriceOut = $sellPrice
        $sellNote = $null
    }
    $itemName = [string](Get-Prop $Raw 'itemName')
    if ([string]::IsNullOrWhiteSpace($itemName)) { $itemName = $itemId }
    return [ordered]@{
        schema               = $observationSchema
        observationId        = $oid
        iteration            = $Iteration
        campaignDay          = [Math]::Round($campaignDay, 4)
        observedAtUtc        = [string](Get-Prop $Raw 'observedAtUtc')
        trigger              = [string](Get-Prop $Raw 'trigger')
        settlementId         = [string](Get-Prop $Raw 'settlementId')
        town                 = $town
        itemId               = $itemId
        itemName             = $itemName
        baseValue            = $baseValue
        buyPrice             = $buyPrice
        sellPrice            = $sellPriceOut
        stock                = $stock
        prosperity           = if ($null -eq (Get-Prop $Raw 'prosperity')) { $null } else { ConvertTo-PriceNumber -Value (Get-Prop $Raw 'prosperity') -FieldName 'prosperity' -Integer }
        warState             = [string](Get-Prop $Raw 'warState')
        playerAtWar          = Get-Prop $Raw 'playerAtWar'
        warKingdomCount      = Get-Prop $Raw 'warKingdomCount'
        hasBaseline          = $hasBaseline
        baselineReason       = Get-Prop $Raw 'baselineReason'
        elapsedDays          = $elapsedDays
        buyPriceDelta        = $priceDelta
        sellPriceDelta       = $sellNote
        stockDelta           = $stockDelta
        source               = 'mod_export'
        notes                = ("mod price watch trigger={0}; warState={1}" -f [string](Get-Prop $Raw 'trigger'), [string](Get-Prop $Raw 'warState'))
    }
}

function Get-TownLatestRows {
    param([object[]]$Rows)
    $firstByTown = @{}
    $lastByTown = @{}
    foreach ($row in @($Rows | Sort-Object @{ Expression = { [double](Get-Prop $_ 'campaignDay') } }, @{ Expression = { [string](Get-Prop $_ 'observedAtUtc') } }, @{ Expression = { [string](Get-Prop $_ 'observationId') } })) {
        $townKey = ([string](Get-Prop $row 'town')).ToLowerInvariant()
        if (-not $firstByTown.ContainsKey($townKey)) { $firstByTown[$townKey] = $row }
        $lastByTown[$townKey] = $row
    }
    return [pscustomobject]@{ First = $firstByTown; Last = $lastByTown }
}

function Build-TbgPriceSeriesPoint {
    param([object[]]$Rows)
    $buyPrices = @($Rows | Where-Object { $b = [int](Get-Prop $_ 'buyPrice'); $b -gt 0 })
    $sellPrices = @($Rows | Where-Object { $s = [int](Get-Prop $_ 'sellPrice'); $s -gt 0 })
    $vsBase = New-Object System.Collections.Generic.List[double]
    foreach ($row in @($Rows)) {
        $b = [int](Get-Prop $row 'buyPrice')
        $base = [int](Get-Prop $row 'baseValue')
        if ($b -gt 0 -and $base -gt 0) { $vsBase.Add((($b / [double]$base) * 100.0)) | Out-Null }
    }
    $avgBuy = $null
    if ($buyPrices.Count -gt 0) { $avgBuy = Round-N ((@($buyPrices | ForEach-Object { [double](Get-Prop $_ 'buyPrice') }) | Measure-Object -Average).Average) 2 }
    $avgSell = $null
    if ($sellPrices.Count -gt 0) { $avgSell = Round-N ((@($sellPrices | ForEach-Object { [double](Get-Prop $_ 'sellPrice') }) | Measure-Object -Average).Average) 2 }
    $avgVsBase = $null
    if ($vsBase.Count -gt 0) { $avgVsBase = Round-N ((@($vsBase.ToArray()) | Measure-Object -Average).Average) 2 }
    $totalStock = 0
    foreach ($row in @($Rows)) { $totalStock += [int](Get-Prop $row 'stock') }
    $townsStocked = @($Rows | Where-Object { [int](Get-Prop $_ 'stock') -gt 0 } | ForEach-Object { [string](Get-Prop $_ 'town') } | Sort-Object -Unique).Count
    $townCount = @($Rows | ForEach-Object { [string](Get-Prop $_ 'town') } | Sort-Object -Unique).Count
    return [ordered]@{
        campaignDay    = [Math]::Round([double](Get-Prop $Rows[0] 'campaignDay'), 4)
        sampleCount    = @($Rows).Count
        avgBuyPrice    = $avgBuy
        avgSellPrice   = $avgSell
        avgBuyVsBasePct = $avgVsBase
        totalStock     = $totalStock
        townsStocked   = $townsStocked
        townCount      = $townCount
    }
}

function Build-TbgPriceTrends {
    param([object[]]$Rows)
    $sortedRows = @($Rows | Sort-Object @{ Expression = { [double](Get-Prop $_ 'campaignDay') } }, @{ Expression = { [string](Get-Prop $_ 'town') } }, @{ Expression = { [string](Get-Prop $_ 'itemId') } }, @{ Expression = { [string](Get-Prop $_ 'observationId') } })
    $deltaRows = @($sortedRows | Where-Object { [bool](Get-Prop $_ 'hasBaseline') })
    $baselineRows = @($sortedRows | Where-Object { -not [bool](Get-Prop $_ 'hasBaseline') })
    $firstCampaignDay = $null
    $latestCampaignDay = $null
    if ($sortedRows.Count -gt 0) {
        $days = @($sortedRows | ForEach-Object { [double](Get-Prop $_ 'campaignDay') })
        $firstCampaignDay = [Math]::Round((@($days) | Measure-Object -Minimum).Minimum, 4)
        $latestCampaignDay = [Math]::Round((@($days) | Measure-Object -Maximum).Maximum, 4)
    }

    $items = New-Object System.Collections.Generic.List[object]
    $itemGroups = @{}
    foreach ($row in $sortedRows) {
        $itemKey = ([string](Get-Prop $row 'itemId')).ToLowerInvariant()
        if (-not $itemGroups.ContainsKey($itemKey)) { $itemGroups[$itemKey] = New-Object System.Collections.Generic.List[object] }
        $itemGroups[$itemKey].Add($row) | Out-Null
    }

    foreach ($itemKey in @($itemGroups.Keys | Sort-Object)) {
        $itemRows = @($itemGroups[$itemKey].ToArray() | Sort-Object @{ Expression = { [double](Get-Prop $_ 'campaignDay') } }, @{ Expression = { [string](Get-Prop $_ 'town') } }, @{ Expression = { [string](Get-Prop $_ 'observationId') } })
        $latestItemRow = $itemRows[$itemRows.Count - 1]
        $itemId = [string](Get-Prop $latestItemRow 'itemId')
        $itemName = [string](Get-Prop $latestItemRow 'itemName')
        $baseValue = [int](Get-Prop $latestItemRow 'baseValue')

        $townMap = Get-TownLatestRows -Rows $itemRows
        $latestTownRows = @($townMap.Last.Values)
        $buyValues = @($latestTownRows | Where-Object { [int](Get-Prop $_ 'buyPrice') -gt 0 } | ForEach-Object { [double](Get-Prop $_ 'buyPrice') })
        $sellValues = @($latestTownRows | Where-Object { [int](Get-Prop $_ 'sellPrice') -gt 0 } | ForEach-Object { [double](Get-Prop $_ 'sellPrice') })
        $latestAvgBuy = $null
        if ($buyValues.Count -gt 0) { $latestAvgBuy = Round-N ((@($buyValues) | Measure-Object -Average).Average) 2 }
        $latestAvgSell = $null
        if ($sellValues.Count -gt 0) { $latestAvgSell = Round-N ((@($sellValues) | Measure-Object -Average).Average) 2 }
        $priceVsBase = $null
        if ($null -ne $latestAvgBuy -and $baseValue -gt 0) { $priceVsBase = Round-N ((($latestAvgBuy - $baseValue) / [double]$baseValue) * 100.0) 2 }
        $latestTotalStock = 0
        foreach ($row in $latestTownRows) { $latestTotalStock += [int](Get-Prop $row 'stock') }
        $townsObserved = $latestTownRows.Count
        $townsStocked = @($latestTownRows | Where-Object { [int](Get-Prop $_ 'stock') -gt 0 }).Count

        $priceChanges = New-Object System.Collections.Generic.List[double]
        $firstStockSum = 0.0
        $latestStockSum = 0.0
        $matched = 0
        $maxWindow = 0.0
        foreach ($townKey in @($townMap.Last.Keys | Sort-Object)) {
            $last = $townMap.Last[$townKey]
            $first = $townMap.First[$townKey]
            $window = [double](Get-Prop $last 'campaignDay') - [double](Get-Prop $first 'campaignDay')
            if ($window -lt $minTrendDays) { continue }
            $matched++
            if ($window -gt $maxWindow) { $maxWindow = $window }
            $firstBuy = [int](Get-Prop $first 'buyPrice')
            $lastBuy = [int](Get-Prop $last 'buyPrice')
            if ($firstBuy -gt 0 -and $lastBuy -gt 0) {
                $priceChanges.Add(((($lastBuy - $firstBuy) / [double]$firstBuy) * 100.0)) | Out-Null
            }
            $firstStockSum += [int](Get-Prop $first 'stock')
            $latestStockSum += [int](Get-Prop $last 'stock')
        }

        $priceChangePct = $null
        $trend = 'insufficient_history'
        if ($priceChanges.Count -gt 0) {
            $priceChangePct = Round-N ((@($priceChanges.ToArray()) | Measure-Object -Average).Average) 2
            if ($priceChangePct -gt $trendThresholdPct) { $trend = 'rising' }
            elseif ($priceChangePct -lt -$trendThresholdPct) { $trend = 'falling' }
            else { $trend = 'stable' }
        }
        $stockChangePct = $null
        $stockTrend = 'insufficient_history'
        if ($matched -gt 0 -and $firstStockSum -gt 0) {
            $stockChangePct = Round-N ((($latestStockSum - $firstStockSum) / $firstStockSum) * 100.0) 2
            if ($stockChangePct -lt -$trendThresholdPct) { $stockTrend = 'shrinking' }
            elseif ($stockChangePct -gt $trendThresholdPct) { $stockTrend = 'growing' }
            else { $stockTrend = 'stable' }
        }
        $scarcity = 'scarce'
        if ($townsObserved -gt 0) {
            $ratio = $townsStocked / [double]$townsObserved
            if ($ratio -ge 0.85) { $scarcity = 'abundant' }
            elseif ($ratio -ge 0.5) { $scarcity = 'normal' }
        }

        $series = New-Object System.Collections.Generic.List[object]
        $dayGroups = @{}
        foreach ($row in $itemRows) {
            $dayKey = ([double](Get-Prop $row 'campaignDay')).ToString('0.####', $invariant)
            if (-not $dayGroups.ContainsKey($dayKey)) { $dayGroups[$dayKey] = New-Object System.Collections.Generic.List[object] }
            $dayGroups[$dayKey].Add($row) | Out-Null
        }
        foreach ($dayKey in @($dayGroups.Keys | Sort-Object { [double]$_ })) {
            $dayRows = @($dayGroups[$dayKey].ToArray())
            $series.Add((Build-TbgPriceSeriesPoint -Rows $dayRows)) | Out-Null
        }

        $towns = New-Object System.Collections.Generic.List[object]
        foreach ($townKey in @($townMap.Last.Keys | Sort-Object)) {
            $row = $townMap.Last[$townKey]
            $towns.Add([ordered]@{
                town         = [string](Get-Prop $row 'town')
                settlementId = [string](Get-Prop $row 'settlementId')
                campaignDay  = [Math]::Round([double](Get-Prop $row 'campaignDay'), 4)
                buyPrice     = [int](Get-Prop $row 'buyPrice')
                sellPrice    = [int](Get-Prop $row 'sellPrice')
                stock        = [int](Get-Prop $row 'stock')
                warState     = [string](Get-Prop $row 'warState')
            }) | Out-Null
        }

        $items.Add([ordered]@{
            id               = $itemId
            name             = $itemName
            baseValue        = $baseValue
            latestAvgBuyPrice = $latestAvgBuy
            latestAvgSellPrice = $latestAvgSell
            latestTotalStock = $latestTotalStock
            townsObserved    = $townsObserved
            townsStocked     = $townsStocked
            matchedTowns     = $matched
            windowDays       = if ($matched -gt 0) { Round-N $maxWindow 2 } else { $null }
            priceChangePct   = $priceChangePct
            stockChangePct   = $stockChangePct
            priceVsBasePct   = $priceVsBase
            trend            = $trend
            stockTrend       = $stockTrend
            scarcity         = $scarcity
            matchedFirstStock = $firstStockSum
            matchedLatestStock = $latestStockSum
            series           = @($series.ToArray())
            towns            = @($towns.ToArray())
        }) | Out-Null
    }

    $itemsSorted = @($items.ToArray() | Sort-Object { $_.id })

    # Campaign-wide phase: average item price change and aggregate stock change over matched towns.
    $evaluated = @($itemsSorted | Where-Object { $null -ne $_.priceChangePct })
    $phaseLabel = 'insufficient_history'
    $phaseSummary = 'Not enough repeat samples yet. The watch needs samples at least 0.5 campaign days apart.'
    $phasePrice = $null
    $phaseStock = $null
    $phaseWindow = $null
    if ($evaluated.Count -gt 0) {
        $phasePrice = Round-N ((@($evaluated | ForEach-Object { [double]$_.priceChangePct }) | Measure-Object -Average).Average) 2
        $firstStockTotal = 0.0
        $latestStockTotal = 0.0
        $maxWindow = 0.0
        foreach ($item in $evaluated) {
            $firstStockTotal += [double]$item.matchedFirstStock
            $latestStockTotal += [double]$item.matchedLatestStock
            if ($null -ne $item.windowDays -and [double]$item.windowDays -gt $maxWindow) { $maxWindow = [double]$item.windowDays }
        }
        if ($firstStockTotal -gt 0) { $phaseStock = Round-N ((($latestStockTotal - $firstStockTotal) / $firstStockTotal) * 100.0) 2 }
        $phaseWindow = Round-N $maxWindow 2
        $priceUp = $phasePrice -gt $trendThresholdPct
        $priceDown = $phasePrice -lt -$trendThresholdPct
        $stockDown = ($null -ne $phaseStock) -and ($phaseStock -lt -$trendThresholdPct)
        $stockUp = ($null -ne $phaseStock) -and ($phaseStock -gt $trendThresholdPct)
        if ($priceUp -and $stockDown) {
            $phaseLabel = 'tightening'
            $phaseSummary = 'Prices are rising and stock is shrinking: the scarcity phase.'
        } elseif ($priceUp) {
            $phaseLabel = 'inflation'
            $phaseSummary = 'Prices are rising while stock is steady or growing.'
        } elseif ($priceDown -and $stockUp) {
            $phaseLabel = 'glut'
            $phaseSummary = 'Prices are falling while stock is growing.'
        } elseif ($priceDown) {
            $phaseLabel = 'deflation'
            $phaseSummary = 'Prices are falling while stock is steady or shrinking.'
        } else {
            $phaseLabel = 'stable'
            $phaseSummary = 'Average prices and stock are within the stable band.'
        }
    }

    # Campaign-wide day series (price vs base value and total stock over time).
    $phaseSeries = New-Object System.Collections.Generic.List[object]
    $allDayGroups = @{}
    foreach ($row in $sortedRows) {
        $dayKey = ([double](Get-Prop $row 'campaignDay')).ToString('0.####', $invariant)
        if (-not $allDayGroups.ContainsKey($dayKey)) { $allDayGroups[$dayKey] = New-Object System.Collections.Generic.List[object] }
        $allDayGroups[$dayKey].Add($row) | Out-Null
    }
    foreach ($dayKey in @($allDayGroups.Keys | Sort-Object { [double]$_ })) {
        $dayPoint = Build-TbgPriceSeriesPoint -Rows @($allDayGroups[$dayKey].ToArray())
        $phaseSeries.Add([ordered]@{
            campaignDay     = $dayPoint.campaignDay
            sampleCount     = $dayPoint.sampleCount
            avgBuyVsBasePct = $dayPoint.avgBuyVsBasePct
            totalStock      = $dayPoint.totalStock
            townsSampled    = $dayPoint.townCount
        }) | Out-Null
    }

    $townNames = @($sortedRows | ForEach-Object { [string](Get-Prop $_ 'town') } | Sort-Object -Unique)
    $windowDays = $null
    if ($null -ne $firstCampaignDay -and $null -ne $latestCampaignDay) { $windowDays = Round-N ($latestCampaignDay - $firstCampaignDay) 4 }

    return [ordered]@{
        schema   = $trendsSchema
        ruleId   = $ruleId
        contract = '.tbg/workflows/workshop-economy.contract.json'
        schemaFile = '.tbg/workflows/goods-price-trends.schema.json'
        sourceFiles = [ordered]@{
            ledger = 'docs/evidence/economy/goods-price-ledger.jsonl'
            report = 'docs/evidence/economy/goods-price-report.md'
        }
        observationStatus = [ordered]@{
            ledgerRows        = $sortedRows.Count
            deltaRows         = $deltaRows.Count
            baselineRows      = $baselineRows.Count
            itemCount         = $itemsSorted.Count
            townCount         = $townNames.Count
            firstCampaignDay  = $firstCampaignDay
            latestCampaignDay = $latestCampaignDay
            windowDays        = $windowDays
        }
        semantics = [ordered]@{
            buyPrice         = 'price the player pays to buy the good in that town (Town.GetItemPrice isSelling=false)'
            sellPrice        = 'price the player gets when selling the good in that town (Town.GetItemPrice isSelling=true)'
            stock            = 'town roster count for the good; zero means the town has none'
            priceChangePct   = 'mean per-town buy price change from first sample to latest sample over matched towns (same town, at least 0.5 campaign days apart)'
            stockChangePct   = 'total latest stock vs total first stock over the same matched towns'
            priceVsBasePct   = 'latest average buy price vs the item base value (100 * buyPrice / baseValue - 100)'
            trend            = 'rising when priceChangePct > 3, falling when < -3, stable in between, insufficient_history otherwise'
            scarcity         = 'scarce when fewer than 50% of sampled towns have stock, normal below 85%, abundant at 85% or more'
            phase            = 'tightening when average price is up more than 3% and total stock is down more than 3%; inflation, glut, deflation, stable, or insufficient_history otherwise'
            deterministic    = 'State is derived only from the price ledger. The same ledger produces the same bytes. No wall-clock timestamp is included.'
        }
        phase = [ordered]@{
            label          = $phaseLabel
            summary        = $phaseSummary
            priceChangePct = $phasePrice
            stockChangePct = $phaseStock
            windowDays     = $phaseWindow
            evaluatedItems = $evaluated.Count
        }
        phaseSeries = @($phaseSeries.ToArray())
        items = @($itemsSorted | ForEach-Object {
            $sourceItem = $_
            $entry = [ordered]@{}
            foreach ($key in $sourceItem.Keys) {
                if ($key -eq 'matchedFirstStock' -or $key -eq 'matchedLatestStock') { continue }
                $entry[$key] = $sourceItem[$key]
            }
            $entry
        })
    }
}

function Format-Num {
    param($Value, [string]$Format = '0.##')
    if ($null -eq $Value) { return '-' }
    return ([double]$Value).ToString($Format, $invariant)
}

function Format-ChangePct {
    param($Value)
    if ($null -eq $Value) { return '-' }
    $v = [double]$Value
    $text = $v.ToString('0.##', $invariant)
    if ($v -gt 0) { return '+' + $text + '%' }
    return $text + '%'
}

function Write-TbgPriceReport {
    param($Trends, [string]$Path)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# Goods price trend report')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Rule: `TBG-GOODS-PRICE-TREND-001`. Derived from `docs/evidence/economy/goods-price-ledger.jsonl` (mod-observed town goods prices and stock over campaign days). Machine-readable trend state: `docs/evidence/economy/goods-price-trends.json`.')
    [void]$sb.AppendLine('')
    $status = $Trends.observationStatus
    $phase = $Trends.phase
    [void]$sb.AppendLine('## Economy phase')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('- Phase: **' + $phase.label + '** — ' + $phase.summary)
    [void]$sb.AppendLine('- Average price change: ' + (Format-ChangePct $phase.priceChangePct) + ' over ' + (Format-Num $phase.windowDays '0.0') + ' campaign days (' + $phase.evaluatedItems + ' evaluated goods)')
    [void]$sb.AppendLine('- Total stock change: ' + (Format-ChangePct $phase.stockChangePct))
    [void]$sb.AppendLine('- Observations: ' + $status.ledgerRows + ' rows (' + $status.deltaRows + ' delta, ' + $status.baselineRows + ' baseline), ' + $status.itemCount + ' goods, ' + $status.townCount + ' towns, campaign days ' + (Format-Num $status.firstCampaignDay '0.##') + ' to ' + (Format-Num $status.latestCampaignDay '0.##'))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Phase bands: `tightening` = average price up more than 3% and total stock down more than 3%; `inflation` = price up; `glut` = price down and stock up; `deflation` = price down; `stable` = within the 3% band; `insufficient_history` = no matched town samples at least 0.5 days apart.')
    [void]$sb.AppendLine('')

    $series = @($Trends.phaseSeries)
    if ($series.Count -gt 0) {
        [void]$sb.AppendLine('## Price index trajectory over time')
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('| Campaign day | Samples | Avg buy price vs base | Total stock | Towns sampled |')
        [void]$sb.AppendLine('|---:|---:|---:|---:|---:|')
        foreach ($point in $series) {
            [void]$sb.AppendLine('| ' + (Format-Num $point.campaignDay '0.##') + ' | ' + $point.sampleCount + ' | ' + (Format-Num $point.avgBuyVsBasePct '0.0') + '% | ' + $point.totalStock + ' | ' + $point.townsSampled + ' |')
        }
        [void]$sb.AppendLine('')
    }

    [void]$sb.AppendLine('## Goods price trend')
    [void]$sb.AppendLine('')
    $items = @($Trends.items)
    if ($items.Count -eq 0) {
        [void]$sb.AppendLine('_No goods price observations recorded yet. Play with the latest BlacksmithGuild build, then run `WorkshopEconomy.cmd -Mode ingest`._')
    } else {
        [void]$sb.AppendLine('| Item | Base value | Avg buy | Avg sell | Vs base | Price change | Stock change | Total stock | Stocked towns | Trend | Scarcity |')
        [void]$sb.AppendLine('|---|---:|---:|---:|---:|---:|---:|---:|---|---|---|')
        $ordered = @($items | Sort-Object @{ Expression = { if ($null -eq $_.priceChangePct) { [double]::MinValue } else { [double]$_.priceChangePct } }; Descending = $true }, @{ Expression = { $_.id } })
        foreach ($item in $ordered) {
            [void]$sb.AppendLine('| ' + $item.name + ' (`' + $item.id + '`) | ' + $item.baseValue + ' | ' + (Format-Num $item.latestAvgBuyPrice) + ' | ' + (Format-Num $item.latestAvgSellPrice) + ' | ' + (Format-ChangePct $item.priceVsBasePct) + ' | ' + (Format-ChangePct $item.priceChangePct) + ' | ' + (Format-ChangePct $item.stockChangePct) + ' | ' + $item.latestTotalStock + ' | ' + $item.townsStocked + '/' + $item.townsObserved + ' | ' + $item.trend + ' | ' + $item.scarcity + ' |')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Limits')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('- Prices are the values the player sees at sample time (town buy/sell price for the main party), not a guarantee of future prices.')
    [void]$sb.AppendLine('- Stock is the town roster count at sample time. Low stocked-town share marks scarcity; it does not prove zero supply elsewhere.')
    [void]$sb.AppendLine('- Per-day trajectory is sampled on daily ticks, town entries, map ready, and manual snapshots. Gap days keep their campaign day in the series.')
    [void]$sb.AppendLine('- A recorded row is a claim from its declared source; mod-export rows are raw game value samples from the stated build and are not independent live automation proof.')
    Write-TbgUtf8NoBom -Path $Path -Text $sb.ToString()
}

# Resolve paths
if ([string]::IsNullOrWhiteSpace($LedgerPath)) { $script:LedgerPath = [IO.Path]::Combine($repoRoot, 'docs', 'evidence', 'economy', 'goods-price-ledger.jsonl') }
if ([string]::IsNullOrWhiteSpace($StatePath)) { $script:StatePath = [IO.Path]::Combine((Split-Path -Parent $LedgerPath), 'goods-price-trends.json') }
if ([string]::IsNullOrWhiteSpace($ReportPath)) { $script:ReportPath = [IO.Path]::Combine((Split-Path -Parent $LedgerPath), 'goods-price-report.md') }

if ($Mode -eq 'ingest') {
    if ([string]::IsNullOrWhiteSpace($PriceLogPath) -and [string]::IsNullOrWhiteSpace($PriceJsonPath)) {
        $root = Resolve-TbgGameRoot -ExplicitRoot $GameRoot
        $script:PriceLogPath = [IO.Path]::Combine($root, 'BlacksmithGuild_GoodsPriceLog.jsonl')
        $script:PriceJsonPath = [IO.Path]::Combine($root, 'BlacksmithGuild_GoodsPriceWatch.json')
    }
    $watch = Read-TbgPriceWatchRows -LogPath $PriceLogPath -JsonPath $PriceJsonPath
    if ($null -eq $watch) {
        if ($AllowMissing) {
            Write-Host ("TBG goods price watch input not found (skipped): {0}" -f $PriceLogPath)
            if (-not (Test-Path -LiteralPath $LedgerPath -PathType Leaf)) { exit 0 }
        } else {
            throw ("Goods price watch input not found. Expected log '{0}' or report '{1}'. Play with the latest BlacksmithGuild build, or pass -PriceLogPath." -f $PriceLogPath, $PriceJsonPath)
        }
    } else {
        $existingRows = @(Read-TbgPriceLedger -Path $LedgerPath)
        $existingIds = @{}
        $itemCounts = @{}
        foreach ($row in $existingRows) {
            $oid = [string](Get-Prop $row 'observationId')
            if (-not [string]::IsNullOrWhiteSpace($oid)) { $existingIds[$oid] = $true }
            $k = [string](Get-Prop $row 'itemId')
            if (-not $itemCounts.ContainsKey($k)) { $itemCounts[$k] = 0 }
            $itemCounts[$k] = [int]$itemCounts[$k] + 1
        }
        $appended = 0
        $duplicateSkipped = 0
        $baselineCount = 0
        $deltaCount = 0
        $pending = New-Object System.Collections.Generic.List[object]
        foreach ($obs in @($watch.Rows)) {
            $schemaText = [string](Get-Prop $obs 'schema')
            if ($schemaText -ne $observationSchema) { throw "Goods price watch row has unexpected schema '$schemaText'. Expected $observationSchema." }
            $oid = [string](Get-Prop $obs 'observationId')
            if ([string]::IsNullOrWhiteSpace($oid)) { throw 'Goods price watch observation is missing observationId.' }
            if ($existingIds.ContainsKey($oid)) { $duplicateSkipped++; continue }
            $normalized = ConvertTo-NormalizedPriceRow -Raw $obs -Iteration 1
            $k = [string]$normalized.itemId
            if (-not $itemCounts.ContainsKey($k)) { $itemCounts[$k] = 0 }
            $itemCounts[$k] = [int]$itemCounts[$k] + 1
            $normalized.iteration = [int]$itemCounts[$k]
            if ($normalized.hasBaseline) { $deltaCount++ } else { $baselineCount++ }
            $existingIds[$oid] = $true
            $pending.Add($normalized) | Out-Null
        }
        if ($pending.Count -gt 0) {
            $ledgerParent = Split-Path -Parent $LedgerPath
            if (-not [string]::IsNullOrWhiteSpace($ledgerParent) -and -not (Test-Path -LiteralPath $ledgerParent -PathType Container)) { New-Item -ItemType Directory -Force -Path $ledgerParent | Out-Null }
            $sb = New-Object System.Text.StringBuilder
            foreach ($row in $pending.ToArray()) {
                [void]$sb.Append(($row | ConvertTo-Json -Depth 6 -Compress)).Append("`n")
                $appended++
            }
            [IO.File]::AppendAllText($LedgerPath, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
        }
        Write-Host ("TBG goods price ingest (rule {0}): source={1} rows={2} appended={3} delta={4} baseline={5} duplicateSkipped={6}" -f $ruleId, $watch.SourceKind, @($watch.Rows).Count, $appended, $deltaCount, $baselineCount, $duplicateSkipped)
    }
}

$ledgerRows = @(Read-TbgPriceLedger -Path $LedgerPath)
$trends = Build-TbgPriceTrends -Rows $ledgerRows
$json = $trends | ConvertTo-Json -Depth 12
Write-TbgUtf8NoBom -Path $StatePath -Text ($json + [Environment]::NewLine)
Write-TbgPriceReport -Trends $trends -Path $ReportPath

if ($Mode -eq 'ingest') {
    Write-Host ("TBG goods price trend refreshed (rule {0}): {1}" -f $ruleId, $ReportPath)
}
Write-Host ("TBG goods price trend state (rule {0}): rows={1} items={2} towns={3} phase={4} priceChange={5} stockChange={6}" -f $ruleId, $trends.observationStatus.ledgerRows, $trends.observationStatus.itemCount, $trends.observationStatus.townCount, $trends.phase.label, (Format-ChangePct $trends.phase.priceChangePct), (Format-ChangePct $trends.phase.stockChangePct))
