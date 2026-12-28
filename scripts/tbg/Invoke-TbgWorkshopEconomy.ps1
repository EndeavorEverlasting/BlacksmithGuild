# TBG workshop economy tracker (rule TBG-WORKSHOP-ECONOMY-001).
# Builds a static atlas from installed Bannerlord XML and maintains an append-only
# observation ledger for live workshop profitability, output, sales, and warfare context.
# Read-only with respect to the game, saves, and console. No game input is sent.
param(
    [ValidateSet('atlas', 'record', 'report', 'rebuild', 'ingest')]
    [string]$Mode = 'report',
    [string]$GameRoot = '',
    [string]$WatchLogPath = '',
    [string]$WatchJsonPath = '',
    [string]$GoodsPriceLogPath = '',
    [string]$GoodsPriceLedgerPath = '',
    [string]$GoodsPriceTrendsPath = '',
    [string]$GoodsPriceReportPath = '',
    [string]$AtlasPath = '',
    [string]$AtlasMarkdownPath = '',
    [string]$LedgerPath = '',
    [string]$ReportPath = '',
    [string]$StatePath = '',
    [string]$RecordPath = '',
    [string]$Town = '',
    [string]$Business = '',
    [int]$Iteration = 0,
    [string]$ProfitPerDay = '',
    [string]$ProfitSinceLastObservation = '',
    [string]$OutputQuantity = '',
    [string]$OutputValueSold = '',
    [string]$SalesCount = '',
    [string]$InputItem = '',
    [string]$InputPrice = '',
    [string]$OutputItem = '',
    [string]$OutputPrice = '',
    [string]$CampaignDay = '',
    [string]$WarState = '',
    [string]$WarNotes = '',
    [string]$Owner = '',
    [string]$Prosperity = '',
    [string]$Source = 'operator_observation',
    [string]$ObservedAtUtc = '',
    [string]$Notes = '',
    [switch]$DiscoveryOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ruleId = 'TBG-WORKSHOP-ECONOMY-001'
$schemaObservation = 'tbg.workshop-observation/v1'
$supplyRadius = 40.0
$supplyDistanceScale = 20.0
$invariant = [System.Globalization.CultureInfo]::InvariantCulture

$allowedSources = @('operator_observation', 'screenshot_observation', 'market_observation', 'mod_export', 'manual_entry')
$allowedWarStates = @('unknown', 'none', 'active_war', 'village_raided', 'village_hostile', 'siege', 'town_occupied', 'caravan_disrupted', 'trade_disrupted', 'other')
$villageTypeToInput = [ordered]@{
    wheat_farm   = 'grain'
    flax_plant   = 'flax'
    vineyard     = 'grape'
    olive_trees  = 'olives'
    clay_mine    = 'clay'
    iron_mine    = 'iron'
    silver_mine  = 'silver'
    lumberjack   = 'hardwood'
    sheep_farm   = 'wool'
    cattle_farm  = 'hides'
    swine_farm   = 'hides'
    silk_plant   = 'cotton'
}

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

function Get-XmlAttr {
    param($Node, [string]$Name)
    if ($null -eq $Node) { return '' }
    return [string]$Node.GetAttribute($Name)
}

function Remove-LocTag {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return ($Text -replace '^\{=[^}]+\}', '')
}

function ConvertTo-DoubleOrNull {
    param([string]$Text, [string]$FieldName, [bool]$AllowNegative = $false)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $value = 0.0
    if (-not [double]::TryParse($Text.Trim(), [System.Globalization.NumberStyles]::Float, $invariant, [ref]$value)) {
        throw "Field '$FieldName' must be numeric (got '$Text')."
    }
    if (-not $AllowNegative -and $value -lt 0) {
        throw "Field '$FieldName' must be zero or greater (got '$Text')."
    }
    return $value
}

function ConvertTo-IntOrNull {
    param([string]$Text, [string]$FieldName)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $value = 0
    if (-not [int]::TryParse($Text.Trim(), [ref]$value)) {
        throw "Field '$FieldName' must be an integer (got '$Text')."
    }
    return $value
}

function ConvertTo-ObservedSortTicks {
    param($Value)
    if ($null -eq $Value) { return [long]0 }
    if ($Value -is [datetime]) {
        $dt = [datetime]$Value
        if ($dt.Kind -eq [System.DateTimeKind]::Unspecified) { return [datetime]::SpecifyKind($dt, [System.DateTimeKind]::Utc).Ticks }
        return $dt.ToUniversalTime().Ticks
    }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return [long]0 }
    # Ledger timestamps written before the ISO format look like '12/27/2026 15:37:09' and hold UTC clock time.
    # Assume UTC when the text has no zone so old rows never sort ahead of newer UTC rows.
    $parsed = [datetime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ([datetime]::TryParse($text, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) {
        return $parsed.ToUniversalTime().Ticks
    }
    return [long]0
}

function Resolve-TbgGameRoot {
    param([string]$ExplicitRoot)
    if (-not [string]::IsNullOrWhiteSpace($ExplicitRoot)) {
        if (-not (Test-Path -LiteralPath $ExplicitRoot -PathType Container)) {
            throw "GameRoot not found: $ExplicitRoot"
        }
        return (Resolve-Path -LiteralPath $ExplicitRoot).Path
    }
    . (Join-Path $repoRoot 'scripts/bannerlord-paths.ps1')
    return (Get-BannerlordRootFromRepo -RepoRoot $repoRoot)
}

function Read-TbgWorkshopTypes {
    param([string]$Root)
    $path = [IO.Path]::Combine($Root, 'Modules', 'SandBox', 'ModuleData', 'spworkshops.xml')
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Workshop catalog not found: $path"
    }
    [xml]$document = Get-Content -LiteralPath $path -Raw
    $types = New-Object System.Collections.Generic.List[object]
    foreach ($node in @($document.DocumentElement.SelectNodes('WorkshopType'))) {
        $id = Get-XmlAttr $node 'id'
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        # The installed XML marks 'artisans' as hidden, but the live game places an Artisans
        # workshop in every town and the mod watch logs it. Keep it in the atlas so those rows ingest.
        if ((Get-XmlAttr $node 'isHidden') -ieq 'true' -and $id -ine 'artisans') { continue }
        $productions = New-Object System.Collections.Generic.List[object]
        foreach ($production in @($node.SelectNodes('Production'))) {
            $inputs = New-Object System.Collections.Generic.List[string]
            foreach ($input in @($production.SelectNodes('Inputs/Input'))) {
                $inputItem = Get-XmlAttr $input 'input_item'
                if (-not [string]::IsNullOrWhiteSpace($inputItem)) { $inputs.Add($inputItem) | Out-Null }
            }
            $outputs = New-Object System.Collections.Generic.List[object]
            foreach ($output in @($production.SelectNodes('Outputs/Output'))) {
                $category = (Get-XmlAttr $output 'output') -replace '^ItemCategory\.', ''
                $count = 1
                $countText = Get-XmlAttr $output 'output_count'
                if (-not [string]::IsNullOrWhiteSpace($countText)) {
                    if (-not [int]::TryParse($countText, [ref]$count)) { $count = 1 }
                }
                if (-not [string]::IsNullOrWhiteSpace($category)) {
                    $outputs.Add([ordered]@{ category = $category; count = $count }) | Out-Null
                }
            }
            $productions.Add([ordered]@{
                conversionSpeed = (Get-XmlAttr $production 'conversion_speed')
                inputs          = @($inputs.ToArray())
                outputs         = @($outputs.ToArray())
            }) | Out-Null
        }
        $primaryInputs = New-Object System.Collections.Generic.List[string]
        foreach ($production in $productions) {
            foreach ($inputItem in @($production.inputs)) {
                if (-not $primaryInputs.Contains($inputItem)) { $primaryInputs.Add($inputItem) | Out-Null }
            }
        }
        $equipmentCost = 0
        $equipmentText = Get-XmlAttr $node 'equipment_cost'
        if (-not [int]::TryParse($equipmentText, [ref]$equipmentCost)) { $equipmentCost = 0 }
        $frequency = 0.0
        $frequencyText = Get-XmlAttr $node 'frequency'
        if (-not [double]::TryParse($frequencyText, [System.Globalization.NumberStyles]::Float, $invariant, [ref]$frequency)) { $frequency = 0 }
        $types.Add([ordered]@{
            id               = $id
            name             = (Remove-LocTag (Get-XmlAttr $node 'name'))
            equipmentCost    = $equipmentCost
            frequency        = $frequency
            primaryInputs    = @($primaryInputs.ToArray())
            productions      = @($productions.ToArray())
            pricedOutputBaseValue = $null
            inputBaseValues  = [ordered]@{}
        }) | Out-Null
    }
    return @($types.ToArray())
}

function Read-TbgGoodsBaseValues {
    param([string]$Root)
    $itemDir = [IO.Path]::Combine($Root, 'Modules', 'SandBoxCore', 'ModuleData', 'items')
    $goods = [ordered]@{}
    if (-not (Test-Path -LiteralPath $itemDir -PathType Container)) { return $goods }
    foreach ($file in @(Get-ChildItem -LiteralPath $itemDir -Filter '*.xml' -File | Sort-Object Name)) {
        [xml]$document = Get-Content -LiteralPath $file.FullName -Raw
        foreach ($item in @($document.DocumentElement.SelectNodes("//Item[@Type='Goods']"))) {
            $category = Get-XmlAttr $item 'item_category'
            if ([string]::IsNullOrWhiteSpace($category)) { continue }
            $value = 0.0
            if (-not [double]::TryParse((Get-XmlAttr $item 'value'), [System.Globalization.NumberStyles]::Float, $invariant, [ref]$value)) { continue }
            if (-not $goods.Contains($category) -or $value -gt [double]$goods[$category]) {
                $goods[$category] = $value
            }
        }
    }
    return $goods
}

function Get-WorkshopPricedOutputValue {
    param($Workshop, $Goods)
    $best = $null
    foreach ($production in @(Get-Prop $Workshop 'productions')) {
        $total = 0.0
        $allKnown = $true
        foreach ($output in @(Get-Prop $production 'outputs')) {
            $category = [string](Get-Prop $output 'category')
            $count = [double](Get-Prop $output 'count')
            if (-not $Goods.Contains($category)) { $allKnown = $false; break }
            $total += ([double]$Goods[$category] * $count)
        }
        if ($allKnown -and ($null -eq $best -or $total -gt $best)) { $best = $total }
    }
    return $best
}

function Build-TbgWorkshopAtlas {
    param([string]$Root)
    $settlementsPath = [IO.Path]::Combine($Root, 'Modules', 'SandBox', 'ModuleData', 'settlements.xml')
    if (-not (Test-Path -LiteralPath $settlementsPath -PathType Leaf)) {
        throw "Settlement catalog not found: $settlementsPath"
    }
    $goods = Read-TbgGoodsBaseValues -Root $Root
    $workshops = Read-TbgWorkshopTypes -Root $Root
    foreach ($workshop in $workshops) {
        $priced = Get-WorkshopPricedOutputValue -Workshop $workshop -Goods $goods
        $workshop.pricedOutputBaseValue = $priced
        foreach ($inputItem in @($workshop.primaryInputs)) {
            $base = $null
            if ($goods.Contains($inputItem)) { $base = [double]$goods[$inputItem] }
            $workshop.inputBaseValues[$inputItem] = $base
        }
    }

    [xml]$settlementsDoc = Get-Content -LiteralPath $settlementsPath -Raw
    $towns = New-Object System.Collections.Generic.List[object]
    $villages = New-Object System.Collections.Generic.List[object]
    foreach ($settlement in @($settlementsDoc.DocumentElement.SelectNodes('Settlement'))) {
        $components = $settlement.SelectSingleNode('Components')
        if ($null -eq $components) { continue }
        $settlementId = Get-XmlAttr $settlement 'id'
        $displayName = Remove-LocTag (Get-XmlAttr $settlement 'name')
        if ([string]::IsNullOrWhiteSpace($displayName)) { $displayName = $settlementId }
        $posX = 0.0; $posY = 0.0
        [void][double]::TryParse((Get-XmlAttr $settlement 'posX'), [System.Globalization.NumberStyles]::Float, $invariant, [ref]$posX)
        [void][double]::TryParse((Get-XmlAttr $settlement 'posY'), [System.Globalization.NumberStyles]::Float, $invariant, [ref]$posY)
        $culture = (Get-XmlAttr $settlement 'culture') -replace '^Culture\.', ''
        $xmlOwner = (Get-XmlAttr $settlement 'owner') -replace '^Faction\.', ''
        $townNode = $components.SelectSingleNode('Town')
        $villageNode = $components.SelectSingleNode('Village')
        if ($null -ne $townNode -and (Get-XmlAttr $townNode 'is_castle') -ine 'true') {
            $prosperity = 0
            [void][int]::TryParse((Get-XmlAttr $townNode 'prosperity'), [ref]$prosperity)
            $towns.Add([ordered]@{
                id          = $settlementId
                name        = $displayName
                culture     = $culture
                xmlOwner    = $xmlOwner
                prosperity  = $prosperity
                posX        = $posX
                posY        = $posY
                boundVillages = @()
                supply      = [ordered]@{}
                strongestLocalInputs = @()
            }) | Out-Null
        } elseif ($null -ne $villageNode) {
            $type = (Get-XmlAttr $villageNode 'village_type') -replace '^VillageType\.', ''
            $mapped = $null
            if ($villageTypeToInput.Contains($type)) { $mapped = [string]$villageTypeToInput[$type] }
            $hearth = 0
            [void][int]::TryParse((Get-XmlAttr $villageNode 'hearth'), [ref]$hearth)
            $bound = (Get-XmlAttr $villageNode 'bound') -replace '^Settlement\.', ''
            $villages.Add([pscustomobject]@{
                id           = $settlementId
                name         = $displayName
                type         = $type
                mappedInput  = $mapped
                hearth       = $hearth
                bound        = $bound
                posX         = $posX
                posY         = $posY
            }) | Out-Null
        }
    }

    $allInputs = New-Object System.Collections.Generic.List[string]
    foreach ($workshop in $workshops) {
        foreach ($inputItem in @($workshop.primaryInputs)) {
            if (-not $allInputs.Contains($inputItem)) { $allInputs.Add($inputItem) | Out-Null }
        }
    }
    $sortedInputs = @($allInputs.ToArray() | Sort-Object)

    foreach ($town in $towns) {
        $boundList = New-Object System.Collections.Generic.List[object]
        foreach ($village in @($villages | Where-Object { $_.bound -eq $town.id } | Sort-Object name)) {
            $dx = [double]$town.posX - [double]$village.posX
            $dy = [double]$town.posY - [double]$village.posY
            $distance = [Math]::Round([Math]::Sqrt(($dx * $dx) + ($dy * $dy)), 1)
            $boundList.Add([ordered]@{
                id          = $village.id
                name        = $village.name
                type        = $village.type
                input       = $village.mappedInput
                hearth      = $village.hearth
                distance    = $distance
            }) | Out-Null
        }
        $town.boundVillages = @($boundList.ToArray())

        $supply = [ordered]@{}
        foreach ($inputName in $sortedInputs) {
            $sources = @($villages | Where-Object { $_.mappedInput -eq $inputName })
            if ($sources.Count -eq 0) {
                $supply[$inputName] = $null
                continue
            }
            $nearest = [double]::MaxValue
            $nearbyCount = 0
            $weighted = 0.0
            $boundMatches = 0
            foreach ($source in $sources) {
                $dx = [double]$town.posX - [double]$source.posX
                $dy = [double]$town.posY - [double]$source.posY
                $distance = [Math]::Sqrt(($dx * $dx) + ($dy * $dy))
                if ($distance -lt $nearest) { $nearest = $distance }
                if ($distance -le $supplyRadius) {
                    $nearbyCount++
                    $weighted += ([double]$source.hearth / (1.0 + ($distance / $supplyDistanceScale)))
                }
                if ($source.bound -eq $town.id) { $boundMatches++ }
            }
            $supply[$inputName] = [ordered]@{
                nearestDistance        = [Math]::Round($nearest, 1)
                nearbyVillages         = $nearbyCount
                nearbyWeightedHearth   = [Math]::Round($weighted, 1)
                boundMatches           = $boundMatches
            }
        }
        $town.supply = $supply

        $strong = New-Object System.Collections.Generic.List[object]
        foreach ($inputName in $sortedInputs) {
            $entry = Get-Prop $supply $inputName
            if ($null -eq $entry) { continue }
            $score = [double](Get-Prop $entry 'nearbyWeightedHearth')
            if ($score -le 0) { continue }
            $strong.Add([pscustomobject]@{ input = $inputName; score = $score }) | Out-Null
        }
        $town.strongestLocalInputs = @($strong | Sort-Object @{ Expression = 'score'; Descending = $true }, input | Select-Object -First 3 | ForEach-Object { $_.input })
    }

    $townArray = @($towns.ToArray() | Sort-Object name)
    $atlas = [ordered]@{
        schema        = 'tbg.workshop-economy-atlas/v1'
        ruleId        = $ruleId
        generatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
        sources       = @(
            'Modules/SandBox/ModuleData/spworkshops.xml',
            'Modules/SandBox/ModuleData/settlements.xml',
            'Modules/SandBoxCore/ModuleData/items/*.xml'
        )
        semantics     = [ordered]@{
            townCount            = $townArray.Count
            villageCount         = $villages.Count
            workshopTypeCount    = $workshops.Count
            distanceUnit         = 'map_coordinate_units_Euclidean'
            supplyRadius         = $supplyRadius
            supplyWeight         = 'hearth/(1+distance/20)'
            villageTypeToInput   = $villageTypeToInput
            note                 = 'Static installed-XML baseline. It is not a live workshop inventory, not current campaign ownership, and not observed profit. XML owner/culture are scenario defaults, not current campaign state.'
        }
        goodsBaseValues = $goods
        workshopTypes = @($workshops)
        towns = $townArray
    }
    return $atlas
}

function Get-AtlasTown {
    param($Atlas, [string]$NameOrId)
    $query = $NameOrId.Trim().ToLowerInvariant()
    foreach ($town in @(Get-Prop $Atlas 'towns')) {
        if (([string](Get-Prop $town 'name')).ToLowerInvariant() -eq $query -or ([string](Get-Prop $town 'id')).ToLowerInvariant() -eq $query) {
            return $town
        }
    }
    return $null
}

function Get-AtlasWorkshop {
    param($Atlas, [string]$NameOrId)
    $query = $NameOrId.Trim().ToLowerInvariant()
    foreach ($workshop in @(Get-Prop $Atlas 'workshopTypes')) {
        if (([string](Get-Prop $workshop 'id')).ToLowerInvariant() -eq $query -or ([string](Get-Prop $workshop 'name')).ToLowerInvariant() -eq $query) {
            return $workshop
        }
    }
    return $null
}

function Get-StaticCandidates {
    param($Atlas)
    $townList = @(Get-Prop $Atlas 'towns')
    $workshops = @(Get-Prop $Atlas 'workshopTypes')
    $inputMax = @{}
    foreach ($workshop in $workshops) {
        foreach ($inputName in @(Get-Prop $workshop 'primaryInputs')) {
            if ($inputMax.ContainsKey($inputName)) { continue }
            $maxValue = 0.0
            foreach ($town in $townList) {
                $entry = Get-Prop (Get-Prop $town 'supply') $inputName
                if ($null -ne $entry) {
                    $score = [double](Get-Prop $entry 'nearbyWeightedHearth')
                    if ($score -gt $maxValue) { $maxValue = $score }
                }
            }
            $inputMax[$inputName] = $maxValue
        }
    }
    $maxProsperity = 1.0
    foreach ($town in $townList) {
        $prosperity = [double](Get-Prop $town 'prosperity')
        if ($prosperity -gt $maxProsperity) { $maxProsperity = $prosperity }
    }

    $results = New-Object System.Collections.Generic.List[object]
    foreach ($workshop in $workshops) {
        $inputs = @(Get-Prop $workshop 'primaryInputs')
        $rows = New-Object System.Collections.Generic.List[object]
        foreach ($town in $townList) {
            $supplyNorms = New-Object System.Collections.Generic.List[double]
            $worstNearest = 0.0
            $boundMatches = 0
            foreach ($inputName in $inputs) {
                $entry = Get-Prop (Get-Prop $town 'supply') $inputName
                if ($null -eq $entry) {
                    $supplyNorms.Add(0.0) | Out-Null
                    continue
                }
                $maxValue = [double]$inputMax[$inputName]
                $score = [double](Get-Prop $entry 'nearbyWeightedHearth')
                if ($maxValue -gt 0) { $supplyNorms.Add([Math]::Min(1.0, $score / $maxValue)) | Out-Null } else { $supplyNorms.Add(0.0) | Out-Null }
                $nearest = [double](Get-Prop $entry 'nearestDistance')
                if ($nearest -gt $worstNearest) { $worstNearest = $nearest }
                $boundMatches += [int](Get-Prop $entry 'boundMatches')
            }
            $bottleneck = 0.0
            if ($supplyNorms.Count -gt 0) {
                $bottleneck = 1.0
                foreach ($norm in $supplyNorms) { if ($norm -lt $bottleneck) { $bottleneck = $norm } }
            }
            $prosperityNorm = [double](Get-Prop $town 'prosperity') / $maxProsperity
            $priority = 100.0 * ((0.75 * $bottleneck) + (0.25 * $prosperityNorm))
            $rows.Add([pscustomobject]@{
                townName         = [string](Get-Prop $town 'name')
                townId           = [string](Get-Prop $town 'id')
                prosperity       = [int](Get-Prop $town 'prosperity')
                priorityIndex    = [Math]::Round($priority, 1)
                supplyIndex      = [Math]::Round(100.0 * $bottleneck, 1)
                worstNearest     = [Math]::Round($worstNearest, 1)
                boundMatches     = $boundMatches
                pricedOutputBaseValue = Get-Prop $workshop 'pricedOutputBaseValue'
            }) | Out-Null
        }
        $top = @($rows | Sort-Object @{ Expression = 'priorityIndex'; Descending = $true }, @{ Expression = 'worstNearest'; Descending = $false }, @{ Expression = 'prosperity'; Descending = $true } | Select-Object -First 5)
        $results.Add([pscustomobject]@{
            workshopId   = [string](Get-Prop $workshop 'id')
            workshopName = [string](Get-Prop $workshop 'name')
            inputs       = $inputs
            pricedOutputBaseValue = Get-Prop $workshop 'pricedOutputBaseValue'
            topTowns     = $top
        }) | Out-Null
    }
    return @($results.ToArray())
}

function Write-AtlasMarkdown {
    param($Atlas, [string]$Path)
    $sources = @(Get-Prop $Atlas 'sources')
    $semantics = Get-Prop $Atlas 'semantics'
    $workshops = @(Get-Prop $Atlas 'workshopTypes')
    $towns = @(Get-Prop $Atlas 'towns')
    $inputMax = @{}
    foreach ($workshop in $workshops) {
        foreach ($inputName in @(Get-Prop $workshop 'primaryInputs')) {
            if ($inputMax.ContainsKey($inputName)) { continue }
            $maxValue = 0.0
            foreach ($town in $towns) {
                $entry = Get-Prop (Get-Prop $town 'supply') $inputName
                if ($null -ne $entry) {
                    $score = [double](Get-Prop $entry 'nearbyWeightedHearth')
                    if ($score -gt $maxValue) { $maxValue = $score }
                }
            }
            $inputMax[$inputName] = $maxValue
        }
    }
    $allInputs = @($inputMax.Keys | Sort-Object)

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# Bannerlord workshop economy atlas')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Static installed-XML baseline generated by `scripts/tbg/Invoke-TbgWorkshopEconomy.ps1` (rule `TBG-WORKSHOP-ECONOMY-001`).')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('- Generated UTC: `' + [string](Get-Prop $Atlas 'generatedAtUtc') + '`')
    [void]$sb.AppendLine('- Towns: `' + [string](Get-Prop $semantics 'townCount') + '`; villages: `' + [string](Get-Prop $semantics 'villageCount') + '`; workshop types (including hidden `artisans`): `' + [string](Get-Prop $semantics 'workshopTypeCount') + '`')
    [void]$sb.AppendLine('- Sources: ' + (($sources | ForEach-Object { '`' + $_ + '`' }) -join ', '))
    [void]$sb.AppendLine('- Supply model: Euclidean map-coordinate distance; nearby radius `40` units; weighted local supply `sum(hearth / (1 + distance/20))`. This is a proximity/flow proxy, not measured travel time or live stock.')
    [void]$sb.AppendLine('- **Proof boundary:** this atlas does not list which workshops currently exist in a live town, does not record current campaign ownership, and does not claim observed profit. Record those in the ledger after observing the game.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Workshop recipes (static XML)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Workshop id | Name | Equipment cost | Inputs | Priced output base value | Production lines (speed: inputs -> outputs) |')
    [void]$sb.AppendLine('|---|---|---:|---|---:|---|')
    foreach ($workshop in $workshops) {
        $lineTexts = New-Object System.Collections.Generic.List[string]
        foreach ($production in @(Get-Prop $workshop 'productions')) {
            $inputsText = @(Get-Prop $production 'inputs') -join '+'
            if ([string]::IsNullOrWhiteSpace($inputsText)) { $inputsText = '(none)' }
            $outputsText = (@(Get-Prop $production 'outputs') | ForEach-Object { [string](Get-Prop $_ 'category') + 'x' + [string](Get-Prop $_ 'count') }) -join '+'
            $lineTexts.Add([string](Get-Prop $production 'conversionSpeed') + ': ' + $inputsText + ' -> ' + $outputsText) | Out-Null
        }
        $priced = Get-Prop $workshop 'pricedOutputBaseValue'
        $pricedText = if ($null -eq $priced) { 'unpriced' } else { [string]$priced }
        [void]$sb.AppendLine('| `' + [string](Get-Prop $workshop 'id') + '` | ' + [string](Get-Prop $workshop 'name') + ' | ' + [string](Get-Prop $workshop 'equipmentCost') + ' | ' + (@(Get-Prop $workshop 'primaryInputs') -join ', ') + ' | ' + $pricedText + ' | ' + ($lineTexts -join '; ') + ' |')
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('`Priced output base value` is the sum of output item counts x installed item base value for the best fully priced production line. Blank/unpriced lines need live profit observations; base value is not actual sale profit.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Raw-material proximity leaders (static supply proxy)')
    [void]$sb.AppendLine('')
    foreach ($inputName in $allInputs) {
        $ranked = New-Object System.Collections.Generic.List[object]
        foreach ($town in $towns) {
            $entry = Get-Prop (Get-Prop $town 'supply') $inputName
            if ($null -eq $entry) { continue }
            $ranked.Add([pscustomobject]@{
                town = [string](Get-Prop $town 'name')
                score = [double](Get-Prop $entry 'nearbyWeightedHearth')
                nearby = [int](Get-Prop $entry 'nearbyVillages')
                nearest = [double](Get-Prop $entry 'nearestDistance')
                bound = [int](Get-Prop $entry 'boundMatches')
            }) | Out-Null
        }
        $top = @($ranked | Sort-Object @{ Expression = 'score'; Descending = $true }, @{ Expression = 'nearest'; Descending = $false } | Select-Object -First 5)
        $parts = @($top | ForEach-Object { $_.town + ' (' + $_.score + '; ' + $_.nearby + ' nearby; nearest ' + $_.nearest + '; bound ' + $_.bound + ')' })
        [void]$sb.AppendLine('- **' + $inputName + '**: ' + ($parts -join '; '))
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Town and village atlas')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Town | Culture (XML default) | Prosperity (XML) | Bound villages (type -> input; distance) | Strongest nearby raw inputs |')
    [void]$sb.AppendLine('|---|---|---:|---|---|')
    foreach ($town in $towns) {
        $boundTexts = New-Object System.Collections.Generic.List[string]
        foreach ($village in @(Get-Prop $town 'boundVillages')) {
            $inputName = [string](Get-Prop $village 'input')
            if ([string]::IsNullOrWhiteSpace($inputName)) { $inputName = 'none' }
            $boundTexts.Add([string](Get-Prop $village 'name') + ' (' + [string](Get-Prop $village 'type') + ' -> ' + $inputName + '; ' + [string](Get-Prop $village 'distance') + ')') | Out-Null
        }
        if ($boundTexts.Count -eq 0) { $boundTexts.Add('(none in XML)') | Out-Null }
        $strong = @(Get-Prop $town 'strongestLocalInputs')
        [void]$sb.AppendLine('| ' + [string](Get-Prop $town 'name') + ' | ' + [string](Get-Prop $town 'culture') + ' | ' + [string](Get-Prop $town 'prosperity') + ' | ' + ($boundTexts -join '; ') + ' | ' + ($strong -join ', ') + ' |')
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('XML culture/owner/prosperity are the installed scenario baseline. Use live observations for current ownership and war status.')
    Write-TbgUtf8NoBom -Path $Path -Text $sb.ToString()
}

function Read-TbgLedger {
    param([string]$Path)
    $rows = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    foreach ($line in @(Get-Content -LiteralPath $Path)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try {
            $parsed = $line | ConvertFrom-Json
        } catch {
            throw "Ledger has an invalid JSON line: $line"
        }
        $rows.Add($parsed) | Out-Null
    }
    return @($rows.ToArray())
}

function ConvertTo-NormalizedObservation {
    param($Raw, $Atlas)
    if ($null -eq $Raw) { throw 'Observation is empty.' }
    $townInput = [string](Get-Prop $Raw 'town')
    $businessInput = [string](Get-Prop $Raw 'business')
    if ([string]::IsNullOrWhiteSpace($townInput) -or [string]::IsNullOrWhiteSpace($businessInput)) {
        throw 'Observation requires town and business.'
    }
    $town = Get-AtlasTown -Atlas $Atlas -NameOrId $townInput
    if ($null -eq $town) { throw "Unknown town '$townInput'. Use a town name or id from the atlas." }
    $workshop = Get-AtlasWorkshop -Atlas $Atlas -NameOrId $businessInput
    if ($null -eq $workshop) { throw "Unknown business '$businessInput'. Use a workshop id or name from the atlas." }

    $iterationRaw = Get-Prop $Raw 'iteration'
    $iterationValue = 0
    if ($null -eq $iterationRaw -or -not [int]::TryParse([string]$iterationRaw, [ref]$iterationValue) -or $iterationValue -lt 1) {
        throw 'Observation requires iteration >= 1.'
    }
    $sourceText = [string](Get-Prop $Raw 'source')
    if ([string]::IsNullOrWhiteSpace($sourceText)) { throw 'Observation requires source.' }
    if ($allowedSources -notcontains $sourceText) {
        throw "Unknown source '$sourceText'. Allowed: $($allowedSources -join ', ')."
    }
    $warText = [string](Get-Prop $Raw 'warState')
    if ([string]::IsNullOrWhiteSpace($warText)) { $warText = 'unknown' }
    if ($allowedWarStates -notcontains $warText) {
        throw "Unknown warState '$warText'. Allowed: $($allowedWarStates -join ', ')."
    }
    $profit = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'profitPerDay')) -FieldName 'profitPerDay' -AllowNegative $true
    $profitSince = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'profitSinceLastObservation')) -FieldName 'profitSinceLastObservation' -AllowNegative $true
    $outputQty = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'outputQuantity')) -FieldName 'outputQuantity'
    $outputValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'outputValueSold')) -FieldName 'outputValueSold'
    $sales = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'salesCount')) -FieldName 'salesCount'
    $inputPriceValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'inputPrice')) -FieldName 'inputPrice'
    $outputPriceValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'outputPrice')) -FieldName 'outputPrice'
    $campaignDayValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'campaignDay')) -FieldName 'campaignDay'
    $prosperityValue = ConvertTo-IntOrNull -Text ([string](Get-Prop $Raw 'prosperity')) -FieldName 'prosperity'
    $ownerRelationValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'ownerRelation')) -FieldName 'ownerRelation' -AllowNegative $true
    $capitalValue = ConvertTo-IntOrNull -Text ([string](Get-Prop $Raw 'capital')) -FieldName 'capital'
    $initialCapitalValue = ConvertTo-IntOrNull -Text ([string](Get-Prop $Raw 'initialCapital')) -FieldName 'initialCapital'
    $profitMadeValue = ConvertTo-IntOrNull -Text ([string](Get-Prop $Raw 'profitMade')) -FieldName 'profitMade'
    $expensePerDayValue = ConvertTo-IntOrNull -Text ([string](Get-Prop $Raw 'expensePerDay')) -FieldName 'expensePerDay'
    $lastRunCampaignDayValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'lastRunCampaignDay')) -FieldName 'lastRunCampaignDay'
    $discovery = [bool](Get-Prop $Raw 'discoveryOnly')
    $hasEconomics = ($null -ne $profit) -or ($null -ne $profitSince) -or ($null -ne $outputQty) -or ($null -ne $outputValue) -or ($null -ne $sales)
    if (-not $hasEconomics -and -not $discovery) {
        throw "Observation for $($town.name) / $($workshop.name) iteration $iterationValue has no economics fields. Supply at least one of profitPerDay, profitSinceLastObservation, outputQuantity, outputValueSold, salesCount, or set discoveryOnly=true."
    }
    $observedAt = [string](Get-Prop $Raw 'observedAtUtc')
    if ([string]::IsNullOrWhiteSpace($observedAt)) { $observedAt = (Get-Date).ToUniversalTime().ToString('o') }
    $elapsedValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $Raw 'elapsedDays')) -FieldName 'elapsedDays'
    $playerAtWarValue = $null
    $playerAtWarRaw = Get-Prop $Raw 'playerAtWar'
    if ($null -ne $playerAtWarRaw -and [string]$playerAtWarRaw -ne '') {
        $playerAtWarValue = [bool]$playerAtWarRaw
    }
    $warKingdomCountValue = ConvertTo-IntOrNull -Text ([string](Get-Prop $Raw 'warKingdomCount')) -FieldName 'warKingdomCount'
    $ownedRaw = Get-Prop $Raw 'ownedByPlayer'
    $ownedValue = $null
    if ($null -ne $ownedRaw) { $ownedValue = [bool]$ownedRaw }
    return [ordered]@{
        schema                       = $schemaObservation
        iteration                    = $iterationValue
        town                         = [string](Get-Prop $town 'name')
        townId                       = [string](Get-Prop $town 'id')
        business                     = [string](Get-Prop $workshop 'name')
        businessId                   = [string](Get-Prop $workshop 'id')
        observedAtUtc                = $observedAt
        campaignDay                  = $campaignDayValue
        profitPerDay                 = $profit
        profitSinceLastObservation   = $profitSince
        outputQuantity               = $outputQty
        outputValueSold              = $outputValue
        salesCount                   = $sales
        inputItem                    = [string](Get-Prop $Raw 'inputItem')
        inputPrice                   = $inputPriceValue
        outputItem                   = [string](Get-Prop $Raw 'outputItem')
        outputPrice                  = $outputPriceValue
        warState                     = $warText
        playerAtWar                  = $playerAtWarValue
        warKingdomCount              = $warKingdomCountValue
        warNotes                     = [string](Get-Prop $Raw 'warNotes')
        owner                        = [string](Get-Prop $Raw 'owner')
        ownerClan                    = [string](Get-Prop $Raw 'ownerClan')
        ownerRelation                = $ownerRelationValue
        capital                      = $capitalValue
        initialCapital               = $initialCapitalValue
        profitMade                   = $profitMadeValue
        expensePerDay                = $expensePerDayValue
        lastRunCampaignDay           = $lastRunCampaignDayValue
        prosperity                   = $prosperityValue
        discoveryOnly                = $discovery
        source                       = $sourceText
        observationId                = [string](Get-Prop $Raw 'observationId')
        ownedByPlayer                = $ownedValue
        elapsedDays                  = $elapsedValue
        notes                        = [string](Get-Prop $Raw 'notes')
    }
}

function Append-TbgObservation {
    param([string]$Path, $Observation)
    $parent = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    $json = ($Observation | ConvertTo-Json -Compress -Depth 8)
    [IO.File]::AppendAllText($Path, $json + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-ObservationInputs {
    param([string]$RecordPath)
    $list = New-Object System.Collections.Generic.List[object]
    if (-not [string]::IsNullOrWhiteSpace($RecordPath)) {
        if (-not (Test-Path -LiteralPath $RecordPath -PathType Leaf)) {
            throw "RecordPath not found: $RecordPath"
        }
        $parsed = Get-Content -LiteralPath $RecordPath -Raw | ConvertFrom-Json
        $batch = Get-Prop $parsed 'observations'
        if ($null -ne $batch) {
            foreach ($item in @($batch)) { $list.Add($item) | Out-Null }
        } elseif ($parsed -is [System.Array]) {
            foreach ($item in @($parsed)) { $list.Add($item) | Out-Null }
        } else {
            $list.Add($parsed) | Out-Null
        }
        return @($list.ToArray())
    }
    if ([string]::IsNullOrWhiteSpace($Town) -or [string]::IsNullOrWhiteSpace($Business)) {
        throw 'Record mode needs -RecordPath, or -Town, -Business, and iteration/economics fields.'
    }
    $raw = [ordered]@{
        iteration                  = $Iteration
        town                       = $Town
        business                   = $Business
        profitPerDay               = $ProfitPerDay
        profitSinceLastObservation = $ProfitSinceLastObservation
        outputQuantity             = $OutputQuantity
        outputValueSold            = $OutputValueSold
        salesCount                 = $SalesCount
        inputItem                  = $InputItem
        inputPrice                 = $InputPrice
        outputItem                 = $OutputItem
        outputPrice                = $OutputPrice
        campaignDay                = $CampaignDay
        warState                   = $WarState
        warNotes                   = $WarNotes
        owner                      = $Owner
        prosperity                 = $Prosperity
        source                     = $Source
        observedAtUtc              = $ObservedAtUtc
        notes                      = $Notes
        discoveryOnly              = [bool]$DiscoveryOnly
    }
    $list.Add([pscustomobject]$raw) | Out-Null
    return @($list.ToArray())
}

function Read-TbgWatchObservations {
    param([string]$LogPath, [string]$JsonPath)
    $rows = New-Object System.Collections.Generic.List[object]
    if (-not [string]::IsNullOrWhiteSpace($LogPath) -and (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
        foreach ($line in @(Get-Content -LiteralPath $LogPath)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try {
                $parsed = $line | ConvertFrom-Json
            } catch {
                throw "Watch log has an invalid JSON line: $line"
            }
            $rows.Add($parsed) | Out-Null
        }
        return [pscustomobject]@{ Rows = @($rows.ToArray()); SourceKind = 'log' }
    }
    if (-not [string]::IsNullOrWhiteSpace($JsonPath) -and (Test-Path -LiteralPath $JsonPath -PathType Leaf)) {
        $parsed = Get-Content -LiteralPath $JsonPath -Raw | ConvertFrom-Json
        $schema = [string](Get-Prop $parsed 'schema')
        if ($schema -ne 'tbg.workshop-profit-watch/v1') {
            throw "Watch report has unexpected schema '$schema'."
        }
        $list = Get-Prop $parsed 'recentObservations'
        if ($null -eq $list) { $list = Get-Prop $parsed 'latest' }
        foreach ($item in @($list)) { $rows.Add($item) | Out-Null }
        return [pscustomobject]@{ Rows = @($rows.ToArray()); SourceKind = 'report' }
    }
    throw "Mod workshop watch input not found. Expected log '$LogPath' or report '$JsonPath'. Play with the latest BlacksmithGuild build, or pass -WatchLogPath."
}

function Get-LiveSummary {
    param($Atlas, $Rows)
    $numeric = New-Object System.Collections.Generic.List[object]
    $discovery = New-Object System.Collections.Generic.List[object]
    foreach ($row in @($Rows)) {
        if ([bool](Get-Prop $row 'discoveryOnly')) { $discovery.Add($row) | Out-Null } else { $numeric.Add($row) | Out-Null }
    }
    $groups = @{}
    foreach ($row in @($numeric.ToArray())) {
        $key = ([string](Get-Prop $row 'town')).ToLowerInvariant() + '|' + ([string](Get-Prop $row 'businessId')).ToLowerInvariant()
        if (-not $groups.ContainsKey($key)) { $groups[$key] = New-Object System.Collections.Generic.List[object] }
        $groups[$key].Add($row) | Out-Null
    }
    $summaries = New-Object System.Collections.Generic.List[object]
    foreach ($key in @($groups.Keys | Sort-Object)) {
        $group = @($groups[$key].ToArray())
        $first = $group[0]
        $townName = [string](Get-Prop $first 'town')
        $businessId = [string](Get-Prop $first 'businessId')
        $businessName = [string](Get-Prop $first 'business')
        $iterations = @($group | ForEach-Object { [int](Get-Prop $_ 'iteration') } | Sort-Object -Unique)
        $profits = @($group | ForEach-Object { Get-Prop $_ 'profitPerDay' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $latestProfit = $null
        if ($profits.Count -gt 0) { $latestProfit = $profits[$profits.Count - 1] }
        $salesValues = @($group | ForEach-Object { Get-Prop $_ 'salesCount' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $quantities = @($group | ForEach-Object { Get-Prop $_ 'outputQuantity' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $outputPrices = @($group | ForEach-Object { Get-Prop $_ 'outputPrice' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $warRows = @($group | Where-Object { $state = [string](Get-Prop $_ 'warState'); $state -ne 'none' -and $state -ne 'unknown' -and -not [string]::IsNullOrWhiteSpace($state) })
        $nonWarProfits = @($group | Where-Object { $state = [string](Get-Prop $_ 'warState'); $state -eq 'none' -or $state -eq 'unknown' -or [string]::IsNullOrWhiteSpace($state) } | ForEach-Object { Get-Prop $_ 'profitPerDay' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $warProfits = @($warRows | ForEach-Object { Get-Prop $_ 'profitPerDay' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $profitDeltas = @($group | ForEach-Object { Get-Prop $_ 'profitSinceLastObservation' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $elapsedValues = @($group | ForEach-Object { Get-Prop $_ 'elapsedDays' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $latestRow = $group[$group.Count - 1]
        $latestOwner = [string](Get-Prop $latestRow 'owner')
        $latestOwnedRaw = Get-Prop $latestRow 'ownedByPlayer'
        $latestOwned = $null
        if ($null -ne $latestOwnedRaw) { $latestOwned = [bool]$latestOwnedRaw }
        $totalProfitDelta = $null
        if ($profitDeltas.Count -gt 0) { $totalProfitDelta = [Math]::Round((@($profitDeltas) | Measure-Object -Sum).Sum, 1) }
        $observedDays = $null
        if ($elapsedValues.Count -gt 0) { $observedDays = [Math]::Round((@($elapsedValues) | Measure-Object -Sum).Sum, 1) }
        $sourceValues = @($group | ForEach-Object { [string](Get-Prop $_ 'source') } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)
        $avg = { param($arr) if (@($arr).Count -eq 0) { $null } else { [Math]::Round((@($arr) | Measure-Object -Average).Average, 1) } }
        $avgNonWar = & $avg $nonWarProfits
        $avgWar = & $avg $warProfits
        $warDelta = $null
        if ($null -ne $avgNonWar -and $null -ne $avgWar) { $warDelta = [Math]::Round($avgWar - $avgNonWar, 1) }
        $summaries.Add([pscustomobject]@{
            townName             = $townName
            businessId           = $businessId
            businessName         = $businessName
            observationCount     = $group.Count
            iterationCount       = $iterations.Count
            iterations           = @($iterations)
            ready                = ($iterations.Count -ge 3)
            avgProfitPerDay      = & $avg $profits
            latestProfitPerDay   = $latestProfit
            avgSalesCount        = & $avg $salesValues
            latestSalesCount     = if ($salesValues.Count -gt 0) { $salesValues[$salesValues.Count - 1] } else { $null }
            avgOutputQuantity    = & $avg $quantities
            avgOutputPrice       = & $avg $outputPrices
            warObservations      = $warRows.Count
            warStates            = @($warRows | ForEach-Object { [string](Get-Prop $_ 'warState') } | Sort-Object -Unique)
            avgProfitNonWar      = $avgNonWar
            avgProfitWar         = $avgWar
            warProfitDelta       = $warDelta
            latestOwner          = $latestOwner
            ownedByPlayer        = $latestOwned
            observedDays         = $observedDays
            totalProfitDelta     = $totalProfitDelta
            sources              = @($sourceValues)
        }) | Out-Null
    }
    $ready = @($summaries.ToArray() | Where-Object { $_.ready } | Sort-Object @{ Expression = { if ($null -eq $_.avgProfitPerDay) { [double]::MinValue } else { $_.avgProfitPerDay } }; Descending = $true }, @{ Expression = 'avgSalesCount'; Descending = $true }, townName)
    $provisional = @($summaries.ToArray() | Where-Object { -not $_.ready } | Sort-Object @{ Expression = { if ($null -eq $_.avgProfitPerDay) { [double]::MinValue } else { $_.avgProfitPerDay } }; Descending = $true }, townName)
    return [pscustomobject]@{
        numericRows   = @($numeric.ToArray())
        discoveryRows = @($discovery.ToArray())
        summaries     = @($summaries.ToArray())
        ready         = $ready
        provisional   = $provisional
    }
}

function Format-Nullable {
    param($Value, [string]$Suffix = '')
    if ($null -eq $Value) { return '-' }
    return ([string]$Value + $Suffix)
}

function Write-ReportMarkdown {
    param($Atlas, $Summary, [string]$Path, [string]$LedgerPath, [string]$TrendsPath = '')
    $semantics = Get-Prop $Atlas 'semantics'
    $candidates = Get-StaticCandidates -Atlas $Atlas
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# Bannerlord workshop profitability report')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Generated by `scripts/tbg/Invoke-TbgWorkshopEconomy.ps1` (rule `TBG-WORKSHOP-ECONOMY-001`). Ledger: `' + $LedgerPath + '`.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Observation status')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('- Output-observation rows: `' + [string]$Summary.numericRows.Count + '`')
    [void]$sb.AppendLine('- Discovery-only rows: `' + [string]$Summary.discoveryRows.Count + '`')
    $modRowCount = @($Summary.numericRows + $Summary.discoveryRows | Where-Object { [string](Get-Prop $_ 'source') -eq 'mod_export' }).Count
    [void]$sb.AppendLine('- Mod-export rows (automatic mod watch): `' + [string]$modRowCount + '`')
    [void]$sb.AppendLine('- Businesses with 3+ output iterations (ranking-ready): `' + [string]$Summary.ready.Count + '`')
    [void]$sb.AppendLine('- Businesses with 1-2 output iterations (provisional): `' + [string]$Summary.provisional.Count + '`')
    [void]$sb.AppendLine('- Static towns in atlas: `' + [string](Get-Prop $semantics 'townCount') + '`; village supply points: `' + [string](Get-Prop $semantics 'villageCount') + '`')
    [void]$sb.AppendLine('')
    if ($Summary.numericRows.Count -eq 0) {
        [void]$sb.AppendLine('**No live output iterations have been recorded yet.** The atlas below is the static cycle-0 baseline (installed XML), not live workshop profit and not the current workshop inventory of each town. Record three distinct output iterations per town/business before calling a business most profitable.')
    } else {
        [void]$sb.AppendLine('Only businesses with at least 3 distinct recorded output iterations are ranked as confirmed. Profit is the primary sort; sales count, output quantity, price, and war context are shown alongside it.')
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Confirmed rankings (3+ distinct output iterations)')
    [void]$sb.AppendLine('')
    if ($Summary.ready.Count -eq 0) {
        [void]$sb.AppendLine('_None yet._')
    } else {
        [void]$sb.AppendLine('| Rank | Town | Business | Iterations | Avg profit/day | Latest profit/day | Avg sales count | Avg output qty | Avg output price | War observations | War profit delta |')
        [void]$sb.AppendLine('|---:|---|---|---:|---:|---:|---:|---:|---:|---:|---:|')
        $rank = 0
        foreach ($item in $Summary.ready) {
            $rank++
            [void]$sb.AppendLine('| ' + $rank + ' | ' + $item.townName + ' | ' + $item.businessName + ' | ' + $item.iterationCount + ' | ' + (Format-Nullable $item.avgProfitPerDay) + ' | ' + (Format-Nullable $item.latestProfitPerDay) + ' | ' + (Format-Nullable $item.avgSalesCount) + ' | ' + (Format-Nullable $item.avgOutputQuantity) + ' | ' + (Format-Nullable $item.avgOutputPrice) + ' | ' + $item.warObservations + ' | ' + (Format-Nullable $item.warProfitDelta) + ' |')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Provisional businesses (1-2 distinct output iterations)')
    [void]$sb.AppendLine('')
    if ($Summary.provisional.Count -eq 0) {
        [void]$sb.AppendLine('_None yet._')
    } else {
        [void]$sb.AppendLine('| Town | Business | Iterations recorded | Avg profit/day | Latest profit/day | Avg sales count | War observations |')
        [void]$sb.AppendLine('|---|---|---|---:|---:|---:|---:|')
        foreach ($item in $Summary.provisional) {
            [void]$sb.AppendLine('| ' + $item.townName + ' | ' + $item.businessName + ' | ' + (@($item.iterations) -join ', ') + ' | ' + (Format-Nullable $item.avgProfitPerDay) + ' | ' + (Format-Nullable $item.latestProfitPerDay) + ' | ' + (Format-Nullable $item.avgSalesCount) + ' | ' + $item.warObservations + ' |')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Live profitability by business (mod-observed deltas)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Profit/day here comes from mod-observed deltas: signed capital change between two observations of the same town + workshop type divided by elapsed campaign days, so losses show as negative values. `Player-owned = no` are purchase candidates; `Player-owned = yes` shows how an owned workshop is actually performing. Confidence `provisional` means fewer than 3 distinct delta observations; `confirmed` means 3 or more. Rows come from `WorkshopEconomy.cmd -Mode ingest`.')
    [void]$sb.AppendLine('')
    $liveItems = @($Summary.summaries | Sort-Object @{ Expression = { if ($null -eq $_.avgProfitPerDay) { [double]::MinValue } else { $_.avgProfitPerDay } }; Descending = $true }, townName, businessName)
    if ($liveItems.Count -eq 0) {
        [void]$sb.AppendLine('_None yet. Run the latest mod build, visit towns or own a workshop, then run `WorkshopEconomy.cmd -Mode ingest`._')
    } else {
        [void]$sb.AppendLine('| Rank | Town | Business | Owner | Player-owned | Confidence | Distinct observations | Days observed | Avg profit/day | Latest profit/day | Total profit delta | Source |')
        [void]$sb.AppendLine('|---:|---|---|---|---|---|---:|---:|---:|---:|---:|---|')
        $liveRank = 0
        foreach ($item in $liveItems) {
            $liveRank++
            $ownedText = if ($null -eq $item.ownedByPlayer) { '-' } elseif ($item.ownedByPlayer) { 'yes' } else { 'no' }
            $confidenceText = if ($item.ready) { 'confirmed (3+)' } else { 'provisional (' + [string]$item.iterationCount + ')' }
            $ownerText = if ([string]::IsNullOrWhiteSpace([string]$item.latestOwner)) { '-' } else { [string]$item.latestOwner }
            [void]$sb.AppendLine('| ' + $liveRank + ' | ' + $item.townName + ' | ' + $item.businessName + ' | ' + $ownerText + ' | ' + $ownedText + ' | ' + $confidenceText + ' | ' + $item.iterationCount + ' | ' + (Format-Nullable $item.observedDays) + ' | ' + (Format-Nullable $item.avgProfitPerDay) + ' | ' + (Format-Nullable $item.latestProfitPerDay) + ' | ' + (Format-Nullable $item.totalProfitDelta) + ' | ' + (@($item.sources) -join ', ') + ' |')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Live workshop inventory (latest snapshot per town and business)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Latest mod-observed state for every town and workshop read from `Town.AllTowns` without travel. `Profit/day` is the measured change between snapshots; `Profit made` is the game running total. `Owner relation` is the owner hero relation to the player. The installed game API has no workshop level property, so `Town prosperity` is shown as the available settlement-level indicator.')
    [void]$sb.AppendLine('')
    $latestByKey = @{}
    foreach ($row in @($Summary.discoveryRows + $Summary.numericRows)) {
        $key = ([string](Get-Prop $row 'town')) + '|' + ([string](Get-Prop $row 'businessId'))
        $latestByKey[$key] = $row
    }
    $inventoryRows = @($latestByKey.Values | Sort-Object @{ Expression = { [string](Get-Prop $_ 'town') } }, @{ Expression = { [string](Get-Prop $_ 'business') } })
    if ($inventoryRows.Count -eq 0) {
        [void]$sb.AppendLine('_No live workshops recorded yet. Play with the latest build or run `WorkshopProfitSnapshotNow`._')
    } else {
        [void]$sb.AppendLine('| Town | Business | Owner | Relation | Owner clan | Player-owned | Town prosperity | Capital | Profit made | Expense/day | Profit/day | Campaign day | Source |')
        [void]$sb.AppendLine('|---|---|---|---:|---|---|---:|---:|---:|---:|---:|---:|---|')
        foreach ($row in $inventoryRows) {
            $ownedRaw = Get-Prop $row 'ownedByPlayer'
            $ownedText = if ($null -eq $ownedRaw) { '-' } elseif ([bool]$ownedRaw) { 'yes' } else { 'no' }
            $ownerClanText = [string](Get-Prop $row 'ownerClan')
            if ([string]::IsNullOrWhiteSpace($ownerClanText)) { $ownerClanText = '-' }
            $relation = Format-Nullable (Get-Prop $row 'ownerRelation')
            $prosperity = Format-Nullable (Get-Prop $row 'prosperity')
            $capital = Format-Nullable (Get-Prop $row 'capital')
            $profitMade = Format-Nullable (Get-Prop $row 'profitMade')
            $expense = Format-Nullable (Get-Prop $row 'expensePerDay')
            $profitDay = Format-Nullable (Get-Prop $row 'profitPerDay')
            $campaignDay = Format-Nullable (Get-Prop $row 'campaignDay')
            $ownerText = [string](Get-Prop $row 'owner')
            if ([string]::IsNullOrWhiteSpace($ownerText)) { $ownerText = '-' }
            [void]$sb.AppendLine('| ' + [string](Get-Prop $row 'town') + ' | ' + [string](Get-Prop $row 'business') + ' | ' + $ownerText + ' | ' + $relation + ' | ' + $ownerClanText + ' | ' + $ownedText + ' | ' + $prosperity + ' | ' + $capital + ' | ' + $profitMade + ' | ' + $expense + ' | ' + $profitDay + ' | ' + $campaignDay + ' | ' + [string](Get-Prop $row 'source') + ' |')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Observed businesses by town')
    [void]$sb.AppendLine('')
    if ($Summary.numericRows.Count -eq 0 -and $Summary.discoveryRows.Count -eq 0) {
        [void]$sb.AppendLine('_No businesses recorded from the live campaign yet. Record each town visit to build the per-town workshop list._')
    } else {
        $byTown = @{}
        foreach ($row in @($Summary.numericRows + $Summary.discoveryRows)) {
            $townName = [string](Get-Prop $row 'town')
            if (-not $byTown.ContainsKey($townName)) { $byTown[$townName] = New-Object System.Collections.Generic.List[string] }
            $entry = [string](Get-Prop $row 'business')
            if (-not $byTown[$townName].Contains($entry)) { $byTown[$townName].Add($entry) | Out-Null }
        }
        [void]$sb.AppendLine('| Town | Businesses observed |')
        [void]$sb.AppendLine('|---|---|')
        foreach ($townName in @($byTown.Keys | Sort-Object)) {
            [void]$sb.AppendLine('| ' + $townName + ' | ' + (@($byTown[$townName].ToArray() | Sort-Object) -join ', ') + ' |')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Warfare interruption watch')
    [void]$sb.AppendLine('')
    $warItems = @($Summary.summaries | Where-Object { $_.warObservations -gt 0 } | Sort-Object townName, businessName)
    if ($warItems.Count -eq 0) {
        [void]$sb.AppendLine('_No war/disruption observations recorded yet. Use the `warState` field when a town is raided, besieged, occupied, cut off, or a village is hostile; the report compares war vs non-war profit when both exist._')
    } else {
        [void]$sb.AppendLine('| Town | Business | War observations | War states | Avg profit (non-war) | Avg profit (war) | Delta |')
        [void]$sb.AppendLine('|---|---|---:|---|---:|---:|---:|')
        foreach ($item in $warItems) {
            [void]$sb.AppendLine('| ' + $item.townName + ' | ' + $item.businessName + ' | ' + $item.warObservations + ' | ' + (@($item.warStates) -join ', ') + ' | ' + (Format-Nullable $item.avgProfitNonWar) + ' | ' + (Format-Nullable $item.avgProfitWar) + ' | ' + (Format-Nullable $item.warProfitDelta) + ' |')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Static cycle-0 baseline: candidate towns by workshop')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Heuristic static priority: `100 * (0.75 * local input supply index + 0.25 * prosperity index)`, where the input supply index is the bottleneck (minimum) normalized local supply across the workshop inputs. It uses only installed XML. **This does not prove a workshop of that type exists in that town, and it is not observed profit.** Use it to choose which towns to inspect first.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Workshop | Inputs | Priced output base value | Top candidate towns (static priority; supply idx; worst nearest distance; bound matches; prosperity) |')
    [void]$sb.AppendLine('|---|---|---:|---|')
    foreach ($item in $candidates) {
        $townTexts = @($item.topTowns | ForEach-Object { $_.townName + ' (' + $_.priorityIndex + '; ' + $_.supplyIndex + '; ' + $_.worstNearest + '; ' + $_.boundMatches + '; ' + $_.prosperity + ')' })
        $pricedText = if ($null -eq $item.pricedOutputBaseValue) { 'unpriced' } else { [string]$item.pricedOutputBaseValue }
        [void]$sb.AppendLine('| ' + $item.workshopName + ' (`' + $item.workshopId + '`) | ' + (@($item.inputs) -join ', ') + ' | ' + $pricedText + ' | ' + ($townTexts -join '; ') + ' |')
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Goods price trend (live market)')
    [void]$sb.AppendLine('')
    if ([string]::IsNullOrWhiteSpace($TrendsPath) -or -not (Test-Path -LiteralPath $TrendsPath -PathType Leaf)) {
        [void]$sb.AppendLine('_No goods price trend state yet. The latest mod build writes `BlacksmithGuild_GoodsPriceLog.jsonl`; run `WorkshopEconomy.cmd -Mode ingest`._')
    } else {
        $trendsState = Get-Content -LiteralPath $TrendsPath -Raw | ConvertFrom-Json
        $phase = Get-Prop $trendsState 'phase'
        $trendStatus = Get-Prop $trendsState 'observationStatus'
        $trendItems = @((Get-Prop $trendsState 'items') | Where-Object { $null -ne $_.priceChangePct } | Sort-Object @{ Expression = { [double]$_.priceChangePct }; Descending = $true })
        $phasePrice = if ($null -eq $phase.priceChangePct) { '-' } else { ([double]$phase.priceChangePct).ToString('0.##', $invariant) + '%' }
        $phaseStock = if ($null -eq $phase.stockChangePct) { '-' } else { ([double]$phase.stockChangePct).ToString('0.##', $invariant) + '%' }
        [void]$sb.AppendLine('- Phase: **' + [string]$phase.label + '** — ' + [string]$phase.summary)
        [void]$sb.AppendLine('- Average price change: `' + $phasePrice + '`; total stock change: `' + $phaseStock + '` over `' + [string]$phase.evaluatedItems + '` evaluated goods')
        [void]$sb.AppendLine('- Price ledger rows: `' + [string]$trendStatus.ledgerRows + '`; goods: `' + [string]$trendStatus.itemCount + '`; towns: `' + [string]$trendStatus.townCount + '`. Full trend state: `docs/evidence/economy/goods-price-trends.json`; report: `docs/evidence/economy/goods-price-report.md`.')
        [void]$sb.AppendLine('')
        if ($trendItems.Count -gt 0) {
            [void]$sb.AppendLine('| Good | Avg buy | Price change | Stock change | Total stock | Stocked towns | Trend | Scarcity |')
            [void]$sb.AppendLine('|---|---:|---:|---:|---:|---|---|---|')
            foreach ($item in @($trendItems | Select-Object -First 10)) {
                $avgBuy = if ($null -eq $item.latestAvgBuyPrice) { '-' } else { ([double]$item.latestAvgBuyPrice).ToString('0.##', $invariant) }
                $pc = if ($null -eq $item.priceChangePct) { '-' } else { ([double]$item.priceChangePct).ToString('0.##', $invariant) + '%' }
                $sc = if ($null -eq $item.stockChangePct) { '-' } else { ([double]$item.stockChangePct).ToString('0.##', $invariant) + '%' }
                [void]$sb.AppendLine('| ' + [string]$item.name + ' (`' + [string]$item.id + '`) | ' + $avgBuy + ' | ' + $pc + ' | ' + $sc + ' | ' + [string]$item.latestTotalStock + ' | ' + [string]$item.townsStocked + '/' + [string]$item.townsObserved + ' | ' + [string]$item.trend + ' | ' + [string]$item.scarcity + ' |')
            }
            [void]$sb.AppendLine('')
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Three-iteration observation protocol')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Automatic path: the latest mod build writes `BlacksmithGuild_WorkshopProfitLog.jsonl` (one row per observed workshop) and `BlacksmithGuild_WorkshopProfitWatch.json` in the game root. It samples all workshops in every town when the map becomes ready, on each daily tick, and on manual `WorkshopProfitSnapshotNow`; town entry also samples that town. Run `WorkshopEconomy.cmd -Mode ingest` to append new rows to the ledger and refresh this report. The first observation of a workshop is a baseline (discovery row with `source=mod_export`); each later observation records `capitalDelta`, `profitDelta`, and `elapsedDays`, and the ingest computes signed `profitPerDay`. Unknown towns or workshop types from the watch log are skipped and counted, never fabricated. Duplicate observation ids are skipped on re-run.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('1. On a snapshot or daily tick, the mod records all businesses in every town as discovery rows; `owner`, `ownerRelation`, `warState`, `prosperity`, capital, profit made, expense, and current owner clan are recorded automatically without travel.')
    [void]$sb.AppendLine('2. At three distinct output cycles (for example after 3 different visits/output cycles, not 3 rows from the same instant), the watch log supplies `iteration` 1, 2, and 3. Manual rows can still include `profitPerDay`, `profitSinceLastObservation`, `outputQuantity`, `outputValueSold`, `salesCount`, `inputPrice`, and `outputPrice` as far as the game shows them.')
    [void]$sb.AppendLine('3. `warState` is `active_war` when the town kingdom is at war with any other kingdom OR the player is at war with the town. It is `none` when neither is true, and `unknown` when the mod cannot evaluate it. `playerAtWar` records the player-war case as an extra signal, and `warKingdomCount` counts the other kingdoms at war with the town kingdom.')
    [void]$sb.AppendLine('4. Re-run `WorkshopEconomy.cmd -Mode ingest` (or `-Mode report`) after each cycle. A business is ranked as confirmed only after 3 distinct iterations.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Example record:')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('```powershell')
    [void]$sb.AppendLine('./WorkshopEconomy.cmd -Mode record -Town Sanala -Business Brewery -Iteration 1 -ProfitPerDay 180 -OutputQuantity 12 -SalesCount 2 -OutputPrice 50 -WarState none -Source operator_observation')
    [void]$sb.AppendLine('```')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Proof ceiling: static XML analysis plus mod-exported or operator-recorded observations. Mod-export rows are raw game value deltas from the stated build; they are not independent live automation proof and the report is not a game-side guarantee.')
    Write-TbgUtf8NoBom -Path $Path -Text $sb.ToString()
}

function Write-TbgEconomyStateJson {
    param($Atlas, $Rows, [string]$Path)
    $allRows = @($Rows)
    $groups = @{}
    $warStateCounts = [ordered]@{}
    $warAffected = New-Object System.Collections.Generic.List[string]
    $playerWarAffected = New-Object System.Collections.Generic.List[string]
    $latestCampaignDay = $null
    $latestObservedAtUtc = ''
    foreach ($row in $allRows) {
        $warText = [string](Get-Prop $row 'warState')
        if ([string]::IsNullOrWhiteSpace($warText)) { $warText = 'unknown' }
        if (-not $warStateCounts.Contains($warText)) { $warStateCounts[$warText] = 0 }
        $warStateCounts[$warText] = [int]$warStateCounts[$warText] + 1
        $dayValue = Get-Prop $row 'campaignDay'
        if ($null -ne $dayValue) {
            if ($null -eq $latestCampaignDay -or [double]$dayValue -gt [double]$latestCampaignDay) { $latestCampaignDay = [double]$dayValue }
        }
        $observed = [string](Get-Prop $row 'observedAtUtc')
        if ($observed -gt $latestObservedAtUtc) { $latestObservedAtUtc = $observed }
        $townName = [string](Get-Prop $row 'town')
        $businessName = [string](Get-Prop $row 'business')
        $businessId = [string](Get-Prop $row 'businessId')
        if ([string]::IsNullOrWhiteSpace($businessId)) {
            $workshop = Get-AtlasWorkshop -Atlas $Atlas -NameOrId $businessName
            if ($null -ne $workshop) { $businessId = [string](Get-Prop $workshop 'id') }
        }
        if ([string]::IsNullOrWhiteSpace($townName) -or [string]::IsNullOrWhiteSpace($businessId)) { continue }
        $key = $townName.ToLowerInvariant() + '|' + $businessId.ToLowerInvariant()
        if (-not $groups.ContainsKey($key)) { $groups[$key] = New-Object System.Collections.Generic.List[object] }
        $groups[$key].Add($row) | Out-Null
        if ($warText -ne 'none' -and $warText -ne 'unknown' -and $warText -ne '') {
            $idText = $townName + '|' + $businessId
            if (-not $warAffected.Contains($idText)) { $warAffected.Add($idText) | Out-Null }
        }
        $rowPlayerAtWar = Get-Prop $row 'playerAtWar'
        if ($null -ne $rowPlayerAtWar -and [bool]$rowPlayerAtWar) {
            $idText = $townName + '|' + $businessId
            if (-not $playerWarAffected.Contains($idText)) { $playerWarAffected.Add($idText) | Out-Null }
        }
    }

    $businessList = New-Object System.Collections.Generic.List[object]
    foreach ($key in @($groups.Keys)) {
        $group = @($groups[$key].ToArray())
        $ordered = @($group | Sort-Object @{ Expression = { $v = Get-Prop $_ 'campaignDay'; if ($null -eq $v) { [double]::MinValue } else { [double]$v } } }, @{ Expression = { [string](Get-Prop $_ 'observedAtUtc') } })
        $first = $ordered[0]
        $latest = $ordered[$ordered.Count - 1]
        # War context follows the newest sample by observed time, so a campaign-day rollback
        # (loading an older save) does not hide a newer war-state reading.
        $latestByTime = @($group | Sort-Object @{ Expression = { ConvertTo-ObservedSortTicks (Get-Prop $_ 'observedAtUtc') } }, @{ Expression = { $v = Get-Prop $_ 'campaignDay'; if ($null -eq $v) { [double]::MinValue } else { [double]$v } } })[-1]
        $numeric = @($ordered | Where-Object { -not [bool](Get-Prop $_ 'discoveryOnly') })
        $discovery = @($ordered | Where-Object { [bool](Get-Prop $_ 'discoveryOnly') })
        $iterations = @($numeric | ForEach-Object { $iv = Get-Prop $_ 'iteration'; if ($null -eq $iv) { 0 } else { [int]$iv } } | Sort-Object -Unique)
        $days = 0.0
        $totalDelta = 0.0
        foreach ($n in $numeric) {
            $el = Get-Prop $n 'elapsedDays'
            if ($null -ne $el) { $days += [double]$el }
            $delta = Get-Prop $n 'profitSinceLastObservation'
            if ($null -ne $delta) { $totalDelta += [double]$delta }
        }
        $profits = @($numeric | ForEach-Object { Get-Prop $_ 'profitPerDay' } | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        $avgProfit = $null
        if ($profits.Count -gt 0) { $avgProfit = [Math]::Round((@($profits) | Measure-Object -Average).Average, 1) }
        $latestProfit = $null
        if ($profits.Count -gt 0) { $latestProfit = $profits[$profits.Count - 1] }
        $netPerDay = $null
        if ($numeric.Count -gt 0 -and $days -gt 0) { $netPerDay = [Math]::Round($totalDelta / $days, 1) }
        $townName = [string](Get-Prop $first 'town')
        $townId = [string](Get-Prop $first 'townId')
        if ([string]::IsNullOrWhiteSpace($townId)) {
            $atlasTown = Get-AtlasTown -Atlas $Atlas -NameOrId $townName
            if ($null -ne $atlasTown) { $townId = [string](Get-Prop $atlasTown 'id') }
        }
        $businessId = [string](Get-Prop $first 'businessId')
        if ([string]::IsNullOrWhiteSpace($businessId)) {
            $workshop = Get-AtlasWorkshop -Atlas $Atlas -NameOrId ([string](Get-Prop $first 'business'))
            if ($null -ne $workshop) { $businessId = [string](Get-Prop $workshop 'id') }
        }
        $ownedRaw = Get-Prop $latest 'ownedByPlayer'
        $ownedValue = $null
        if ($null -ne $ownedRaw) { $ownedValue = [bool]$ownedRaw }
        $confidence = 'none'
        if ($iterations.Count -ge 3) { $confidence = 'confirmed' } elseif ($iterations.Count -ge 1) { $confidence = 'provisional' }
        $businessList.Add([ordered]@{
            id                       = $townName + '|' + $businessId
            town                     = $townName
            townId                   = $townId
            business                 = [string](Get-Prop $first 'business')
            businessId               = $businessId
            owner                    = [string](Get-Prop $latest 'owner')
            ownerClan                = [string](Get-Prop $latest 'ownerClan')
            ownerRelation            = Get-Prop $latest 'ownerRelation'
            ownedByPlayer            = $ownedValue
            prosperity               = Get-Prop $latest 'prosperity'
            warState                 = [string](Get-Prop $latestByTime 'warState')
            playerAtWar              = Get-Prop $latestByTime 'playerAtWar'
            warKingdomCount          = Get-Prop $latestByTime 'warKingdomCount'
            firstCampaignDay         = Get-Prop $first 'campaignDay'
            latestCampaignDay        = Get-Prop $latest 'campaignDay'
            firstCapital             = Get-Prop $first 'capital'
            latestCapital            = Get-Prop $latest 'capital'
            cumulativeProfitMade     = Get-Prop $latest 'profitMade'
            expensePerDay            = Get-Prop $latest 'expensePerDay'
            observationCount         = $group.Count
            discoveryCount           = $discovery.Count
            numericCount             = $numeric.Count
            iterationCount           = $iterations.Count
            iterations               = @($iterations)
            daysObserved             = [Math]::Round($days, 4)
            totalCapitalDelta        = [Math]::Round($totalDelta, 1)
            netPerDayWeighted        = $netPerDay
            avgSampleProfitPerDay    = $avgProfit
            latestSampleProfitPerDay = $latestProfit
            confidence               = $confidence
        }) | Out-Null
    }
    $sortedBusinesses = @($businessList.ToArray() | Sort-Object @{ Expression = { ([string]$_['id']).ToLowerInvariant() } })

    $townMap = @{}
    foreach ($b in $sortedBusinesses) {
        $townKey = [string]$b['town']
        if (-not $townMap.ContainsKey($townKey)) { $townMap[$townKey] = New-Object System.Collections.Generic.List[object] }
        $townMap[$townKey].Add($b) | Out-Null
    }
    $townList = New-Object System.Collections.Generic.List[object]
    foreach ($townName in @($townMap.Keys | Sort-Object)) {
        $items = @($townMap[$townName].ToArray())
        $candidateSum = 0.0
        $ownedSum = 0.0
        $candCount = 0
        $ownedCount = 0
        $bestId = $null
        $bestNet = $null
        $prosperityVal = $null
        foreach ($item in $items) {
            if ($null -eq $prosperityVal -and $null -ne $item['prosperity']) { $prosperityVal = $item['prosperity'] }
            $ownedNow = ($null -ne $item['ownedByPlayer'] -and [bool]$item['ownedByPlayer'])
            if ($ownedNow) {
                $ownedCount++
                if ($null -ne $item['netPerDayWeighted']) { $ownedSum += [double]$item['netPerDayWeighted'] }
            } else {
                $candCount++
                if ($null -ne $item['netPerDayWeighted']) {
                    $netValue = [double]$item['netPerDayWeighted']
                    $candidateSum += $netValue
                    if ($null -eq $bestNet -or $netValue -gt [double]$bestNet) { $bestNet = $netValue; $bestId = [string]$item['id'] }
                }
            }
        }
        $townList.Add([ordered]@{
            id                             = [string]$items[0]['townId']
            name                           = $townName
            prosperity                     = $prosperityVal
            businessCount                  = $items.Count
            purchaseCandidateCount         = $candCount
            ownedBusinessCount             = $ownedCount
            purchaseCandidateNetPerDaySum  = [Math]::Round($candidateSum, 1)
            ownedNetPerDaySum              = [Math]::Round($ownedSum, 1)
            bestPurchaseCandidateId        = $bestId
            bestPurchaseCandidateNetPerDay = $bestNet
        }) | Out-Null
    }

    $semanticsAtlas = Get-Prop $Atlas 'semantics'
    $numericAll = @($allRows | Where-Object { -not [bool](Get-Prop $_ 'discoveryOnly') })
    $discoveryAll = @($allRows | Where-Object { [bool](Get-Prop $_ 'discoveryOnly') })
    $modAll = @($allRows | Where-Object { [string](Get-Prop $_ 'source') -eq 'mod_export' })
    $confirmedCount = @($sortedBusinesses | Where-Object { [string]$_['confidence'] -eq 'confirmed' }).Count
    $provisionalCount = @($sortedBusinesses | Where-Object { [string]$_['confidence'] -eq 'provisional' }).Count
    $state = [ordered]@{
        schema       = 'tbg.workshop-economy-state/v1'
        ruleId       = $ruleId
        contract     = '.tbg/workflows/workshop-economy.contract.json'
        schemaFile   = '.tbg/workflows/workshop-economy-state.schema.json'
        sourceFiles  = [ordered]@{
            atlas  = 'docs/evidence/economy/workshop-economy-atlas.json'
            ledger = 'docs/evidence/economy/workshop-profit-ledger.jsonl'
            report = 'docs/evidence/economy/workshop-profitability-report.md'
        }
        latestCampaignDay   = $latestCampaignDay
        latestObservedAtUtc = $latestObservedAtUtc
        observationStatus   = [ordered]@{
            ledgerRows            = $allRows.Count
            numericRows           = $numericAll.Count
            discoveryRows         = $discoveryAll.Count
            modExportRows         = $modAll.Count
            businessesConfirmed   = $confirmedCount
            businessesProvisional = $provisionalCount
            townsInAtlas          = Get-Prop $semanticsAtlas 'townCount'
            villageSupplyPoints   = Get-Prop $semanticsAtlas 'villageCount'
            workshopTypesInAtlas  = Get-Prop $semanticsAtlas 'workshopTypeCount'
        }
        semantics = [ordered]@{
            netPerDayWeighted      = 'Total measured capitalDelta divided by total elapsed campaign days across numeric observations. Use this for profit over time.'
            avgSampleProfitPerDay  = 'Unweighted mean of per-observation profitPerDay. Short intervals can make it noisy.'
            capitalDelta           = 'Signed capital change between two snapshots of the same town and workshop; negative values are losses.'
            incomeAndExpense       = 'expensePerDay accrues every campaign day. Workshop income arrives in lump sums when the workshop produces and sells. A short window can show a loss while a full campaign month nets positive. Compare totalCapitalDelta over a full month.'
            confidence             = 'confirmed when a business has 3 or more distinct numeric iterations; provisional when it has 1 or 2; none when it has only discovery rows.'
            warState               = 'Mod-derived war state from the newest sample by observed time: active_war when the town kingdom is at war with any other kingdom or the player faction is at war with the town, otherwise none; unknown when the mod cannot evaluate it.'
            playerAtWar            = 'Extra signal: true when the player faction (kingdom or independent clan) is at war with the town faction. A subset of active_war rows.'
            warKingdomCount        = 'Number of other kingdoms at war with the town kingdom at the latest sample. Zero when the town has no kingdom or is at peace.'
            deterministic          = 'Derived only from the atlas and ledger. No wall-clock timestamp. The same ledger produces the same bytes.'
        }
        businesses = @($sortedBusinesses)
        towns      = @($townList.ToArray())
        warfare    = [ordered]@{
            stateCounts                 = $warStateCounts
            warAffectedBusinessIds      = @($warAffected.ToArray() | Sort-Object)
            playerWarAffectedBusinessIds = @($playerWarAffected.ToArray() | Sort-Object)
        }
    }
    $json = $state | ConvertTo-Json -Depth 12
    Write-TbgUtf8NoBom -Path $Path -Text ($json + [Environment]::NewLine)
}

function Resolve-DefaultPaths {
    if ([string]::IsNullOrWhiteSpace($AtlasPath)) { $script:AtlasPath = [IO.Path]::Combine($repoRoot, 'docs', 'evidence', 'economy', 'workshop-economy-atlas.json') }
    if ([string]::IsNullOrWhiteSpace($AtlasMarkdownPath)) { $script:AtlasMarkdownPath = [IO.Path]::Combine($repoRoot, 'docs', 'evidence', 'economy', 'workshop-economy-atlas.md') }
    if ([string]::IsNullOrWhiteSpace($LedgerPath)) { $script:LedgerPath = [IO.Path]::Combine($repoRoot, 'docs', 'evidence', 'economy', 'workshop-profit-ledger.jsonl') }
    if ([string]::IsNullOrWhiteSpace($ReportPath)) { $script:ReportPath = [IO.Path]::Combine($repoRoot, 'docs', 'evidence', 'economy', 'workshop-profitability-report.md') }
    if ([string]::IsNullOrWhiteSpace($StatePath)) { $script:StatePath = [IO.Path]::Combine((Split-Path -Parent $ReportPath), 'workshop-economy-state.json') }
    if ([string]::IsNullOrWhiteSpace($GoodsPriceLedgerPath)) { $script:GoodsPriceLedgerPath = [IO.Path]::Combine((Split-Path -Parent $LedgerPath), 'goods-price-ledger.jsonl') }
    if ([string]::IsNullOrWhiteSpace($GoodsPriceTrendsPath)) { $script:GoodsPriceTrendsPath = [IO.Path]::Combine((Split-Path -Parent $LedgerPath), 'goods-price-trends.json') }
    if ([string]::IsNullOrWhiteSpace($GoodsPriceReportPath)) { $script:GoodsPriceReportPath = [IO.Path]::Combine((Split-Path -Parent $ReportPath), 'goods-price-report.md') }
}
Resolve-DefaultPaths

$needsAtlas = ($Mode -eq 'atlas') -or ($Mode -eq 'rebuild')
if (-not $needsAtlas -and -not (Test-Path -LiteralPath $AtlasPath -PathType Leaf)) { $needsAtlas = $true }

if ($needsAtlas) {
    $root = Resolve-TbgGameRoot -ExplicitRoot $GameRoot
    $atlas = Build-TbgWorkshopAtlas -Root $root
    $atlasJson = $atlas | ConvertTo-Json -Depth 14
    Write-TbgUtf8NoBom -Path $AtlasPath -Text ($atlasJson + [Environment]::NewLine)
    Write-AtlasMarkdown -Atlas $atlas -Path $AtlasMarkdownPath
    if (-not (Test-Path -LiteralPath $LedgerPath -PathType Leaf)) {
        $ledgerParent = Split-Path -Parent $LedgerPath
        if (-not [string]::IsNullOrWhiteSpace($ledgerParent) -and -not (Test-Path -LiteralPath $ledgerParent -PathType Container)) { New-Item -ItemType Directory -Force -Path $ledgerParent | Out-Null }
        [IO.File]::WriteAllText($LedgerPath, '', (New-Object System.Text.UTF8Encoding($false)))
    }
    if ($Mode -eq 'atlas') {
        $sem = Get-Prop $atlas 'semantics'
        Write-Host "TBG workshop atlas written (rule $ruleId):"
        Write-Host "  towns: $(Get-Prop $sem 'townCount'); villages: $(Get-Prop $sem 'villageCount'); workshop types: $(Get-Prop $sem 'workshopTypeCount')"
        Write-Host "  JSON: $AtlasPath"
        Write-Host "  Markdown: $AtlasMarkdownPath"
        return
    }
    if ($Mode -eq 'rebuild') {
        Write-Host "TBG workshop atlas rebuilt (rule $ruleId): $AtlasPath"
    }
}

$atlasObject = Get-Content -LiteralPath $AtlasPath -Raw | ConvertFrom-Json

if ($Mode -eq 'record') {
    $inputs = @(Get-ObservationInputs -RecordPath $RecordPath)
    $written = 0
    foreach ($raw in $inputs) {
        $observation = ConvertTo-NormalizedObservation -Raw $raw -Atlas $atlasObject
        Append-TbgObservation -Path $LedgerPath -Observation $observation
        $written++
        Write-Host ("Recorded iteration {0}: {1} / {2} | profitPerDay={3} | salesCount={4} | warState={5}" -f $observation.iteration, $observation.town, $observation.business, (Format-Nullable $observation.profitPerDay), (Format-Nullable $observation.salesCount), $observation.warState)
    }
    Write-Host "TBG workshop ledger appended $written row(s): $LedgerPath"
    return
}

$watchLogPathWasExplicit = -not [string]::IsNullOrWhiteSpace($WatchLogPath)
if ($Mode -eq 'ingest') {
    if ([string]::IsNullOrWhiteSpace($WatchLogPath)) {
        $root = Resolve-TbgGameRoot -ExplicitRoot $GameRoot
        $script:WatchLogPath = [IO.Path]::Combine($root, 'BlacksmithGuild_WorkshopProfitLog.jsonl')
        if ([string]::IsNullOrWhiteSpace($WatchJsonPath)) {
            $script:WatchJsonPath = [IO.Path]::Combine($root, 'BlacksmithGuild_WorkshopProfitWatch.json')
        }
    }

    $watchData = Read-TbgWatchObservations -LogPath $WatchLogPath -JsonPath $WatchJsonPath
    $existingRows = @(Read-TbgLedger -Path $LedgerPath)
    $existingIds = @{}
    $numericCounts = @{}
    foreach ($row in $existingRows) {
        $oid = [string](Get-Prop $row 'observationId')
        if (-not [string]::IsNullOrWhiteSpace($oid)) { $existingIds[$oid] = $true }
        if (-not [bool](Get-Prop $row 'discoveryOnly')) {
            $k = ([string](Get-Prop $row 'town')).ToLowerInvariant() + '|' + ([string](Get-Prop $row 'businessId')).ToLowerInvariant()
            if (-not $numericCounts.ContainsKey($k)) { $numericCounts[$k] = 0 }
            $numericCounts[$k] = [int]$numericCounts[$k] + 1
        }
    }

    $appended = 0
    $skippedDuplicate = 0
    $skippedUnknown = 0
    $baselineCount = 0
    $numericIngested = 0
    foreach ($obs in @($watchData.Rows)) {
        $schemaText = [string](Get-Prop $obs 'schema')
        if ($schemaText -ne 'tbg.workshop-profit-observation/v1') {
            throw "Watch row has unexpected schema '$schemaText'. Expected tbg.workshop-profit-observation/v1."
        }
        $oid = [string](Get-Prop $obs 'observationId')
        if ([string]::IsNullOrWhiteSpace($oid)) { throw 'Watch observation is missing observationId.' }
        if ($existingIds.ContainsKey($oid)) { $skippedDuplicate++; continue }

        $townInput = [string](Get-Prop $obs 'town')
        if ([string]::IsNullOrWhiteSpace($townInput)) { $townInput = [string](Get-Prop $obs 'settlementId') }
        $businessInput = [string](Get-Prop $obs 'business')
        if ([string]::IsNullOrWhiteSpace($businessInput)) { $businessInput = [string](Get-Prop $obs 'workshopTypeId') }
        $atlasTown = Get-AtlasTown -Atlas $atlasObject -NameOrId $townInput
        if ($null -eq $atlasTown) { $atlasTown = Get-AtlasTown -Atlas $atlasObject -NameOrId ([string](Get-Prop $obs 'settlementId')) }
        $workshop = Get-AtlasWorkshop -Atlas $atlasObject -NameOrId $businessInput
        if ($null -eq $workshop) { $workshop = Get-AtlasWorkshop -Atlas $atlasObject -NameOrId ([string](Get-Prop $obs 'workshopTypeId')) }
        if ($null -eq $atlasTown -or $null -eq $workshop) { $skippedUnknown++; continue }

        $hasBaseline = [bool](Get-Prop $obs 'hasBaseline')
        $elapsedValue = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $obs 'elapsedDays')) -FieldName 'elapsedDays'
        $capitalDelta = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $obs 'capitalDelta')) -FieldName 'capitalDelta' -AllowNegative $true
        $profitDelta = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $obs 'profitDelta')) -FieldName 'profitDelta' -AllowNegative $true
        $capitalPerDay = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $obs 'capitalPerDay')) -FieldName 'capitalPerDay' -AllowNegative $true
        $profitPerDayWatch = ConvertTo-DoubleOrNull -Text ([string](Get-Prop $obs 'profitPerDay')) -FieldName 'profitPerDay' -AllowNegative $true
        $discovery = -not $hasBaseline
        $profitPerDayValue = $null
        $profitSinceValue = $null
        if ($hasBaseline) {
            if ($null -eq $elapsedValue -or $elapsedValue -le 0) {
                throw "Watch observation '$oid' has hasBaseline=true but elapsedDays is missing or not greater than 0."
            }
            if ($null -eq $capitalDelta -and $null -eq $profitDelta) {
                throw "Watch observation '$oid' has hasBaseline=true but no profitDelta or capitalDelta."
            }
            if ($null -ne $capitalPerDay) { $profitPerDayValue = $capitalPerDay }
            elseif ($null -ne $capitalDelta) { $profitPerDayValue = [Math]::Round($capitalDelta / $elapsedValue, 1) }
            elseif ($null -ne $profitPerDayWatch) { $profitPerDayValue = $profitPerDayWatch }
            else { $profitPerDayValue = [Math]::Round($profitDelta / $elapsedValue, 1) }
            if ($null -ne $capitalDelta) { $profitSinceValue = $capitalDelta } elseif ($null -ne $profitDelta) { $profitSinceValue = $profitDelta }
        }

        $key = ([string](Get-Prop $atlasTown 'name')).ToLowerInvariant() + '|' + ([string](Get-Prop $workshop 'id')).ToLowerInvariant()
        $iterationValue = 1
        if ($hasBaseline) {
            if (-not $numericCounts.ContainsKey($key)) { $numericCounts[$key] = 0 }
            $numericCounts[$key] = [int]$numericCounts[$key] + 1
            $iterationValue = [int]$numericCounts[$key]
            $numericIngested++
        } else {
            $baselineCount++
        }

        $raw = [ordered]@{
            iteration                  = $iterationValue
            town                       = [string](Get-Prop $atlasTown 'name')
            business                   = [string](Get-Prop $workshop 'name')
            profitPerDay               = $profitPerDayValue
            profitSinceLastObservation = $profitSinceValue
            campaignDay                = Get-Prop $obs 'campaignDay'
            warState                   = [string](Get-Prop $obs 'warState')
            playerAtWar                = Get-Prop $obs 'playerAtWar'
            warKingdomCount            = Get-Prop $obs 'warKingdomCount'
            owner                      = [string](Get-Prop $obs 'owner')
            ownerClan                  = [string](Get-Prop $obs 'ownerClan')
            ownerRelation              = Get-Prop $obs 'ownerRelation'
            capital                    = Get-Prop $obs 'capital'
            initialCapital             = Get-Prop $obs 'initialCapital'
            profitMade                 = Get-Prop $obs 'profitMade'
            expensePerDay              = Get-Prop $obs 'expensePerDay'
            lastRunCampaignDay         = Get-Prop $obs 'lastRunCampaignDay'
            prosperity                 = Get-Prop $obs 'prosperity'
            source                     = 'mod_export'
            observedAtUtc              = [string](Get-Prop $obs 'observedAtUtc')
            notes                      = ("mod watch trigger={0}; elapsedDays={1}; capitalDelta={2}; profitDelta={3}; baselineReason={4}" -f [string](Get-Prop $obs 'trigger'), (Format-Nullable $elapsedValue), (Format-Nullable $capitalDelta), (Format-Nullable $profitDelta), [string](Get-Prop $obs 'baselineReason'))
            discoveryOnly              = [bool]$discovery
            observationId              = $oid
            ownedByPlayer              = Get-Prop $obs 'ownedByPlayer'
            elapsedDays                = $elapsedValue
        }
        $observation = ConvertTo-NormalizedObservation -Raw ([pscustomobject]$raw) -Atlas $atlasObject
        Append-TbgObservation -Path $LedgerPath -Observation $observation
        $existingIds[$oid] = $true
        $appended++
    }

    Write-Host ("TBG workshop watch ingest (rule {0}): source={1} rows={2} appended={3} numeric={4} baselines={5} duplicateSkipped={6} unknownSkipped={7}" -f $ruleId, $watchData.SourceKind, @($watchData.Rows).Count, $appended, $numericIngested, $baselineCount, $skippedDuplicate, $skippedUnknown)
}

# Goods price trend ingest/report (rule TBG-GOODS-PRICE-TREND-001).
$priceScript = Join-Path $PSScriptRoot 'Invoke-TbgGoodsPriceTrend.ps1'
if (($Mode -eq 'ingest' -or $Mode -eq 'report' -or $Mode -eq 'rebuild') -and (Test-Path -LiteralPath $priceScript -PathType Leaf)) {
    $priceMode = 'report'
    if ($Mode -eq 'ingest' -and (-not $watchLogPathWasExplicit -or -not [string]::IsNullOrWhiteSpace($GoodsPriceLogPath))) { $priceMode = 'ingest' }
    $priceShell = (Get-Process -Id $PID).Path
    $priceArgs = @('-NoProfile')
    if ($priceShell -match 'powershell\.exe$') { $priceArgs += @('-ExecutionPolicy', 'Bypass') }
    $priceArgs += @('-File', $priceScript, '-Mode', $priceMode, '-LedgerPath', $GoodsPriceLedgerPath, '-StatePath', $GoodsPriceTrendsPath, '-ReportPath', $GoodsPriceReportPath)
    if ($priceMode -eq 'ingest') {
        if (-not [string]::IsNullOrWhiteSpace($GoodsPriceLogPath)) { $priceArgs += @('-PriceLogPath', $GoodsPriceLogPath) }
        elseif (-not [string]::IsNullOrWhiteSpace($GameRoot)) { $priceArgs += @('-GameRoot', $GameRoot) }
        if (-not $watchLogPathWasExplicit) { $priceArgs += '-AllowMissing' }
    }
    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $priceShell @priceArgs | ForEach-Object { Write-Host $_ }
        $priceExit = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
    if ($priceExit -ne 0) { throw "Goods price trend step failed with exit code $priceExit (rule TBG-GOODS-PRICE-TREND-001)." }
}

$ledgerRows = @(Read-TbgLedger -Path $LedgerPath)
$summary = Get-LiveSummary -Atlas $atlasObject -Rows $ledgerRows
$ledgerDisplayPath = $LedgerPath.Replace('\', '/')
if ($ledgerDisplayPath.StartsWith($repoRoot.Replace('\', '/'), [System.StringComparison]::OrdinalIgnoreCase)) {
    $ledgerDisplayPath = $ledgerDisplayPath.Substring($repoRoot.Replace('\', '/').Length).TrimStart('/')
}
Write-ReportMarkdown -Atlas $atlasObject -Summary $summary -Path $ReportPath -LedgerPath $ledgerDisplayPath -TrendsPath $GoodsPriceTrendsPath
Write-TbgEconomyStateJson -Atlas $atlasObject -Rows $ledgerRows -Path $StatePath

if ($Mode -eq 'report') {
    $sem = Get-Prop $atlasObject 'semantics'
    Write-Host "TBG workshop profitability report (rule $ruleId):"
    Write-Host ("  rows={0} numeric={1} discovery={2} ready(3+)= {3} provisional={4}" -f $ledgerRows.Count, $summary.numericRows.Count, $summary.discoveryRows.Count, $summary.ready.Count, $summary.provisional.Count)
    Write-Host ("  towns in atlas={0}; villages={1}; static baseline only - not live profit" -f (Get-Prop $sem 'townCount'), (Get-Prop $sem 'villageCount'))
    if ($summary.ready.Count -gt 0) {
        Write-Host '  Confirmed rankings (avg profit/day):'
        $rank = 0
        foreach ($item in @($summary.ready | Select-Object -First 10)) {
            $rank++
            Write-Host ("    {0}. {1} / {2}: avgProfit={3}, latest={4}, avgSales={5}, iterations={6}, warObs={7}, warDelta={8}" -f $rank, $item.townName, $item.businessName, (Format-Nullable $item.avgProfitPerDay), (Format-Nullable $item.latestProfitPerDay), (Format-Nullable $item.avgSalesCount), $item.iterationCount, $item.warObservations, (Format-Nullable $item.warProfitDelta))
        }
    } elseif ($summary.provisional.Count -gt 0) {
        Write-Host '  Provisional only (needs 3 distinct iterations):'
        foreach ($item in @($summary.provisional | Select-Object -First 10)) {
            Write-Host ("    {0} / {1}: iterations={2}, avgProfit={3}, avgSales={4}" -f $item.townName, $item.businessName, $item.iterationCount, (Format-Nullable $item.avgProfitPerDay), (Format-Nullable $item.avgSalesCount))
        }
    } else {
        Write-Host '  No live output iterations recorded yet. Static cycle-0 baseline follows in the report.'
    }
    $candidates = @(Get-StaticCandidates -Atlas $atlasObject | Where-Object { $null -ne $_.pricedOutputBaseValue } | Sort-Object @{ Expression = 'pricedOutputBaseValue'; Descending = $true })
    if ($candidates.Count -gt 0) {
        Write-Host '  Static candidate leaders (priced-output workshops; hypothesis only):'
        foreach ($item in @($candidates | Select-Object -First 5)) {
            $names = @($item.topTowns | Select-Object -First 2 | ForEach-Object { $_.townName })
            Write-Host ("    {0}: {1} (base output value {2})" -f $item.workshopName, ($names -join ', '), $item.pricedOutputBaseValue)
        }
    }
    Write-Host "  Report: $ReportPath"
    Write-Host "  Atlas:  $AtlasPath"
}

if ($Mode -eq 'ingest') {
    Write-Host "TBG workshop report refreshed after ingest (rule $ruleId): $ReportPath"
    $live = @($summary.summaries | Where-Object { @($_.sources) -contains 'mod_export' } | Sort-Object @{ Expression = { if ($null -eq $_.avgProfitPerDay) { [double]::MinValue } else { $_.avgProfitPerDay } }; Descending = $true }, townName, businessName)
    if ($live.Count -gt 0) {
        Write-Host '  Live mod-observed businesses (profit/day from deltas):'
        foreach ($item in @($live | Select-Object -First 15)) {
            $ownedText = if ($null -eq $item.ownedByPlayer) { '?' } elseif ($item.ownedByPlayer) { 'player' } else { 'other' }
            Write-Host ("    {0} / {1} [{2}]: obs={3}, days={4}, avgProfitPerDay={5}, latest={6}, totalDelta={7}" -f $item.townName, $item.businessName, $ownedText, $item.iterationCount, (Format-Nullable $item.observedDays), (Format-Nullable $item.avgProfitPerDay), (Format-Nullable $item.latestProfitPerDay), (Format-Nullable $item.totalProfitDelta))
        }
    }
}

if ($Mode -eq 'rebuild') {
    Write-Host "TBG workshop report rebuilt (rule $ruleId): $ReportPath"
}
