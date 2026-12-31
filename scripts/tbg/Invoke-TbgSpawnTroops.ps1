# TBG deterministic troop spawner (rule TBG-TROOP-SPAWN-001).
# Resolves friendly troop names/aliases against installed Bannerlord XML, then reuses
# Invoke-TbgTrainer.ps1 for the gated hidden native console backend (use -ShowConsole to force RGL). Soldier/Gangster troops use
# `campaign.add_troops`; bandit-occupation troops use `campaign.add_prisoner` because the
# installed game rejects Bandit occupation in add_troops with
# "Troup occupation should be Soldier or Gangster to add party". Recruit prisoner looters in the Party screen.
param(
    [string[]]$Troops = @(),
    [string]$Troop = '',
    [int]$Count = 0,
    [string]$Culture = '',
    [switch]$List,
    [switch]$DryRun,
    [switch]$Legacy,
    [switch]$ShowConsole,
    [switch]$RestoreFocus,
    [string]$CatalogRoot = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ruleId = 'TBG-TROOP-SPAWN-001'
$minAmount = 1
$maxPerRequest = 10000
$maxTotal = 10000

# Friendly aliases use normalized keys: lowercase ASCII letters/digits only.
$script:TbgTroopAliases = @{
    'looter'                  = 'looter'
    'looters'                 = 'looter'
    'banditlooter'            = 'looter'
    'banditlooters'           = 'looter'
    'battanianarcher'         = 'battanian_fian_champion'
    'battanianarchers'        = 'battanian_fian_champion'
    'britannianarcher'        = 'battanian_fian_champion'
    'britannianarchers'       = 'battanian_fian_champion'
    'britisharcher'           = 'battanian_fian_champion'
    'britisharchers'          = 'battanian_fian_champion'
    'battanianbestarcher'     = 'battanian_fian_champion'
    'battanianbestarchers'    = 'battanian_fian_champion'
    'battanianelitearcher'    = 'battanian_fian_champion'
    'battanianelitearchers'   = 'battanian_fian_champion'
    'fianchampion'            = 'battanian_fian_champion'
    'khuzaitbest'             = 'khuzait_khans_guard'
    'khuzaitbesttroop'        = 'khuzait_khans_guard'
    'khuzaitbesttroops'       = 'khuzait_khans_guard'
    'khuzaitelite'            = 'khuzait_khans_guard'
    'khuzaitelitetroops'      = 'khuzait_khans_guard'
    'khansguard'              = 'khuzait_khans_guard'
    'khuzaitkhansguard'       = 'khuzait_khans_guard'
}

function ConvertTo-TbgTroopKey {
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $value = $Text.ToLowerInvariant()
    $value = $value -replace '\{=[^}]*\}', ''
    return ($value -replace '[^a-z0-9]', '')
}

function Resolve-TbgTroopCatalogRoot {
    param([string]$ExplicitRoot)
    if (-not [string]::IsNullOrWhiteSpace($ExplicitRoot)) {
        if (-not (Test-Path -LiteralPath $ExplicitRoot -PathType Container)) {
            throw "CatalogRoot not found: $ExplicitRoot"
        }
        return (Resolve-Path -LiteralPath $ExplicitRoot).Path
    }

    . (Join-Path $repoRoot 'scripts/bannerlord-paths.ps1')
    return (Get-BannerlordRootFromRepo -RepoRoot $repoRoot)
}

function Get-TbgTroopCatalog {
    param([string]$Root)
    $sources = @(
        [pscustomobject]@{ Path = [IO.Path]::Combine($Root, 'Modules', 'SandBoxCore', 'ModuleData', 'spnpccharacters.xml'); Bandit = $false }
        [pscustomobject]@{ Path = [IO.Path]::Combine($Root, 'Modules', 'SandBox', 'ModuleData', 'bandits.xml'); Bandit = $true }
    )

    $items = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($source in $sources) {
        if (-not (Test-Path -LiteralPath $source.Path -PathType Leaf)) { continue }
        [xml]$document = Get-Content -LiteralPath $source.Path -Raw
        $nodes = @()
        if ($null -ne $document.NPCCharacters -and $null -ne $document.NPCCharacters.NPCCharacter) {
            $nodes = @($document.NPCCharacters.NPCCharacter)
        }
        foreach ($npc in $nodes) {
            $id = [string]$npc.GetAttribute('id')
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            if ($id -like 'tournament_template_*') { continue }
            $occupation = [string]$npc.GetAttribute('occupation')
            if (-not $source.Bandit -and $occupation -ne 'Soldier') { continue }
            $key = $id.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true

            $displayName = [string]$npc.GetAttribute('name')
            $displayName = $displayName -replace '^\{=[^}]*\}', ''
            if ([string]::IsNullOrWhiteSpace($displayName)) { $displayName = $id }
            $culture = [string]$npc.GetAttribute('culture')
            if ($culture -match '\.') { $culture = $culture.Split('.')[-1] }
            if ([string]::IsNullOrWhiteSpace($culture)) { $culture = if ($source.Bandit) { 'bandit' } else { 'unknown' } }
            $isBandit = [bool]($source.Bandit -or $culture -match 'bandit|looter')
            $levelText = [string]$npc.GetAttribute('level')
            $level = 0
            if (-not [int]::TryParse($levelText, [ref]$level)) { $level = 0 }

            $items.Add([pscustomobject]@{
                id      = $id
                name    = $displayName
                culture = $culture.ToLowerInvariant()
                level   = $level
                bandit  = $isBandit
                source  = [System.IO.Path]::GetFileName($source.Path)
                key     = $key
                nameKey = (ConvertTo-TbgTroopKey -Text $displayName)
            }) | Out-Null
        }
    }

    if ($items.Count -eq 0) {
        throw "No troop catalog entries found under '$Root'. Expected SandBoxCore/ModuleData/spnpccharacters.xml and/or SandBox/ModuleData/bandits.xml."
    }
    return @($items.ToArray())
}

function Resolve-TbgTroop {
    param([object[]]$Catalog, [string]$Query)
    $trimmed = $Query.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed)) { throw 'Troop name is empty.' }

    $exactId = @($Catalog | Where-Object { $_.id -ieq $trimmed })
    if ($exactId.Count -eq 1) { return $exactId[0] }

    $key = ConvertTo-TbgTroopKey -Text $trimmed
    if ([string]::IsNullOrWhiteSpace($key)) { throw "Troop name '$Query' has no letters or digits." }

    if ($script:TbgTroopAliases.ContainsKey($key)) {
        $aliasId = $script:TbgTroopAliases[$key]
        $aliasMatch = @($Catalog | Where-Object { $_.id -ieq $aliasId })
        if ($aliasMatch.Count -eq 1) { return $aliasMatch[0] }
        throw "Alias '$Query' points to '$aliasId', but that troop is not present in the installed catalog."
    }

    $named = @($Catalog | Where-Object { $_.key -eq $key -or $_.nameKey -eq $key -or (ConvertTo-TbgTroopKey -Text $_.id) -eq $key })
    if ($named.Count -eq 1) { return $named[0] }
    if ($named.Count -gt 1) {
        $ids = ($named | ForEach-Object { $_.id } | Sort-Object) -join ', '
        throw "Ambiguous troop '$Query'; matches: $ids. Use an exact troop id."
    }

    $partial = @($Catalog | Where-Object { $_.key.Contains($key) -or $_.nameKey.Contains($key) })
    if ($partial.Count -eq 1) { return $partial[0] }
    if ($partial.Count -gt 1) {
        $ids = ($partial | ForEach-Object { $_.id } | Sort-Object | Select-Object -First 12) -join ', '
        throw "Ambiguous troop '$Query'; matches include: $ids. Use an exact troop id or -List."
    }

    throw "Unknown troop '$Query'. Run Spawn-TbgTroops.cmd -List (optionally -Culture battania|khuzait|bandit) to see valid troops."
}

$catalogRoot = Resolve-TbgTroopCatalogRoot -ExplicitRoot $CatalogRoot
$catalog = Get-TbgTroopCatalog -Root $catalogRoot

if ($List) {
    $filtered = @($catalog)
    if (-not [string]::IsNullOrWhiteSpace($Culture)) {
        $cultureKey = ConvertTo-TbgTroopKey -Text $Culture
        $filtered = @($filtered | Where-Object {
            $_.culture -eq $cultureKey -or
            (ConvertTo-TbgTroopKey -Text $_.id).Contains($cultureKey) -or
            $_.nameKey.Contains($cultureKey)
        })
    }
    if ($filtered.Count -eq 0) {
        throw "No troops matched culture filter '$Culture'."
    }
    Write-Host "TBG troop catalog (rule $ruleId; source: $catalogRoot)"
    Write-Host ('{0,-38} {1,-36} {2,-10} {3,5}  {4}' -f 'TroopId', 'Name', 'Culture', 'Level', 'Type')
    foreach ($item in @($filtered | Sort-Object culture, name, id)) {
        $type = if ($item.bandit) { 'bandit' } else { 'troop' }
        Write-Host ('{0,-38} {1,-36} {2,-10} {3,5}  {4}' -f $item.id, $item.name, $item.culture, $item.level, $type)
    }
    Write-Host ''
    Write-Host 'Friendly aliases: looters, battanian archers/britannian archers, khuzait best troops/khans guard.'
    Write-Host 'Example: Spawn-TbgTroops.cmd -Troops "looters | 20" -DryRun'
    return
}

$rawEntries = New-Object System.Collections.Generic.List[string]
foreach ($entry in @($Troops)) {
    if ([string]::IsNullOrWhiteSpace($entry)) { continue }
    foreach ($piece in ($entry -split '[;,]')) {
        if (-not [string]::IsNullOrWhiteSpace($piece)) { $rawEntries.Add($piece.Trim()) | Out-Null }
    }
}
if (-not [string]::IsNullOrWhiteSpace($Troop)) {
    if ($Count -lt $minAmount) { throw '-Troop requires -Count greater than 0. Example: -Troop "looters" -Count 20' }
    $rawEntries.Add("$Troop | $Count") | Out-Null
}
if ($rawEntries.Count -eq 0) {
    throw 'Specify at least one troop. Example: Spawn-TbgTroops.cmd -Troops "looters | 20" -DryRun'
}

$planned = New-Object System.Collections.Generic.List[object]
$plannedById = @{}
foreach ($raw in $rawEntries) {
    $match = [regex]::Match($raw, '^\s*(.+?)\s*(?:\||=)\s*(\d{1,7})\s*$')
    if (-not $match.Success) {
        throw "Invalid troop entry '$raw'. Use TroopNameOrId | Count (for example: looters | 20)."
    }
    $query = $match.Groups[1].Value.Trim()
    $amount = 0
    if (-not [int]::TryParse($match.Groups[2].Value, [ref]$amount) -or $amount -lt $minAmount -or $amount -gt $maxPerRequest) {
        throw "Troop count for '$query' must be $minAmount..$maxPerRequest (got '$($match.Groups[2].Value)')."
    }
    $resolved = Resolve-TbgTroop -Catalog $catalog -Query $query
    $idKey = $resolved.id.ToLowerInvariant()
    if ($plannedById.ContainsKey($idKey)) {
        $plannedById[$idKey].count += $amount
    } else {
        $plan = [pscustomobject]@{
            query  = $query
            id     = $resolved.id
            name   = $resolved.name
            culture = $resolved.culture
            level  = $resolved.level
            bandit = $resolved.bandit
            count  = $amount
        }
        $plannedById[$idKey] = $plan
        $planned.Add($plan) | Out-Null
    }
}

$total = 0
foreach ($plan in $planned) {
    if ($plan.count -gt $maxPerRequest) {
        throw "Combined count for $($plan.id) is $($plan.count); maximum per call is $maxPerRequest."
    }
    $total += $plan.count
}
if ($total -gt $maxTotal) {
    throw "Total troop count $total exceeds maximum $maxTotal per call."
}

$addEntries = New-Object System.Collections.Generic.List[string]
$prisonerEntries = New-Object System.Collections.Generic.List[string]
$nativeEntries = New-Object System.Collections.Generic.List[string]
Write-Host "TBG troop spawn plan (rule $ruleId):"
foreach ($plan in $planned) {
    $species = if ($plan.bandit) { 'bandit' } else { 'troop' }
    $destination = if ($plan.bandit) { ' [prisoner roster]' } else { '' }
    Write-Host ("  '{0}' -> {1} | {2} | {3}, level {4}, {5} | +{6}{7}" -f $plan.query, $plan.id, $plan.name, $plan.culture, $plan.level, $species, $plan.count, $destination)
    $entry = "$($plan.id) | $($plan.count)"
    $nativeEntries.Add("$($plan.id) $($plan.count)") | Out-Null
    if ($plan.bandit) { $prisonerEntries.Add($entry) | Out-Null } else { $addEntries.Add($entry) | Out-Null }
}

if ($DryRun) {
    Write-Host 'DryRun: preferred native console command (in-game, after the mod reloads the new build; nothing sent):'
    foreach ($native in $nativeEntries) { Write-Host "  tbg.spawn_troops $native" }
    Write-Host 'DryRun: legacy / fallback native dev console commands (nothing sent):'
    foreach ($native in $addEntries) { Write-Host "  campaign.add_troops $native" }
    foreach ($native in $prisonerEntries) { Write-Host "  campaign.add_prisoner $native" }
    if ($prisonerEntries.Count -gt 0) { Write-Host '  Note: bandit occupation is rejected by campaign.add_troops; prisoner entries must be recruited in the Party screen.' }
    return
}

if ($prisonerEntries.Count -gt 0) {
    Write-Host 'Bandit occupation: the game rejects Bandit in campaign.add_troops, so these are added as PRISONERS; recruit them in the Party screen before handover.' -ForegroundColor Yellow
}

$trainerPath = Join-Path $repoRoot 'scripts/tbg/Invoke-TbgTrainer.ps1'

# Strangler pattern: prefer the deterministic tbg.spawn_troops native command through the
# hidden backend. The old campaign.add_troops/add_prisoner route stays runnable as the
# fallback until the running mod build includes tbg.spawn_troops and the cutover is certified.
if (-not $Legacy -and -not $ShowConsole) {
    $nativeForward = @{ SpawnTroops = [string[]]$nativeEntries.ToArray() }
    try {
        & $trainerPath @nativeForward
        exit $LASTEXITCODE
    }
    catch {
        $nativeError = $_.Exception.Message
        if ($nativeError -notmatch "tbg\.spawn_troops.*(not recognized|not found|not allowed|not whitelisted)|(not recognized|not found|not allowed|not whitelisted).*tbg\.spawn_troops") {
            throw
        }
        Write-Host 'tbg.spawn_troops is not present in the running mod build; using the legacy campaign.add_troops / campaign.add_prisoner path (Strangler fallback).' -ForegroundColor Yellow
    }
}

$forward = @{}
if ($addEntries.Count -gt 0) { $forward['AddTroops'] = [string[]]$addEntries.ToArray() }
if ($prisonerEntries.Count -gt 0) { $forward['AddPrisoners'] = [string[]]$prisonerEntries.ToArray() }
if ($ShowConsole) { $forward['ShowConsole'] = $true }
if ($RestoreFocus) { $forward['RestoreFocus'] = $true }
& $trainerPath @forward
exit $LASTEXITCODE
