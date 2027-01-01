# TBG trainer levers: hidden mod-side console backend for instant grants, or -ViaInbox for
# model/config levers (skill caps, learning rate, food, party size, inventory, perks).
# -ShowConsole explicitly forces the visible RGL transport for debugging.
param(
    [int]$Gold = 0,
    [int]$Influence = 0,
    [int]$Renown = 0,
    [int]$RenownTarget = -1,
    [int]$ClanTier = -1,
    [int]$AttributePoints = 0,
    [int]$FocusPoints = 0,
    [int]$AllSkills = 0,
    [string[]]$SkillLevels = @(),
    [string[]]$Attributes = @(),
    [string[]]$SettlementFood = @(),
    [string[]]$AddItem = @(),
    [string[]]$AddTroops = @(),
    [string[]]$AddPrisoners = @(),
    [string[]]$SpawnTroops = @(),
    [switch]$AutoGarrison,
    [switch]$ReplenishCavalry,
    [switch]$ReplenishAll,
    [switch]$HealParty,
    [switch]$CraftingMaterials,
    [switch]$UnlockCraftingPieces,
    [switch]$MakePregnant,
    [switch]$UnlockAllPerks,
    [int]$MaxSkillLevel = 0,
    [double]$LearningRateMultiplier = 0,
    [double]$FoodConsumptionMultiplier = -1,
    [double]$PregnancyChance = -1,
    [string]$PregnancyTargetName = '',
    [int]$BirthCount = 0,
    [switch]$BirthNow,
    [switch]$AutoBirth,
    [int]$PartySizeBonus = 0,
    [int]$InventoryCapacityBonus = 0,
    [int]$MaxAttribute = 0,
    [int]$MaxFocusPerSkill = 0,
    [switch]$DisableTrainer,
    [switch]$IncludeCompanions,
    [switch]$ViaInbox,
    [switch]$Status,
    [switch]$ShowConsole,
    [switch]$RestoreFocus,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgNativeConsoleTransport.ps1')
$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$configPath = Join-Path $bannerlordRoot 'BlacksmithGuild_Trainer.json'

$allSkillIds = @(
    'OneHanded', 'TwoHanded', 'Polearm', 'Bow', 'Crossbow', 'Throwing',
    'Riding', 'Athletics', 'Crafting', 'Scouting', 'Tactics', 'Roguery',
    'Charm', 'Leadership', 'Trade', 'Steward', 'Medicine', 'Engineering'
)

function Get-TbgSkillIdsForAll {
    param([string]$BannerlordRoot)
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($id in $allSkillIds) { $ids.Add($id) | Out-Null }

    $rulesPath = Join-Path $BannerlordRoot 'BlacksmithGuild_CharacterRules.json'
    if (Test-Path -LiteralPath $rulesPath) {
        try {
            $rules = Get-Content -LiteralPath $rulesPath -Raw | ConvertFrom-Json
            foreach ($skill in @($rules.skills)) {
                $id = [string]$skill.id
                if (-not [string]::IsNullOrWhiteSpace($id) -and -not ($ids -contains $id)) {
                    $ids.Add($id) | Out-Null
                }
            }
        }
        catch {
            Write-Host "Could not read skill list from $rulesPath : $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    return @($ids.ToArray())
}

function Assert-Range {
    param([double]$Value, [double]$Min, [double]$Max, [string]$Name)
    if ($Value -lt $Min -or $Value -gt $Max) {
        throw "$Name must be between $Min and $Max (got $Value)."
    }
}

function ConvertTo-CanonicalName {
    param([string]$Name, [string]$Kind)
    $key = (($Name -replace '[\s_-]', '')).ToLowerInvariant()
    if ($Kind -eq 'skill') {
        $map = @{
            onehanded = 'OneHanded'; twohanded = 'TwoHanded'; polearm = 'Polearm'; polearms = 'Polearm'
            bow = 'Bow'; crossbow = 'Crossbow'; throwing = 'Throwing'; riding = 'Riding'
            athletics = 'Athletics'; smithing = 'Crafting'; crafting = 'Crafting'
            scouting = 'Scouting'; tactics = 'Tactics'; roguery = 'Roguery'; charm = 'Charm'
            leadership = 'Leadership'; trade = 'Trade'; steward = 'Steward'; medicine = 'Medicine'
            engineering = 'Engineering'
        }
        if ($map.ContainsKey($key)) { return $map[$key] }
    }
    elseif ($Kind -eq 'attribute') {
        $map = @{
            vigor = 'Vigor'; control = 'Control'; endurance = 'Endurance'
            cunning = 'Cunning'; social = 'Social'; intelligence = 'Intelligence'
        }
        if ($map.ContainsKey($key)) { return $map[$key] }
    }

    return $Name.Trim()
}

function ConvertTo-OrderedMap {
    param($Object)
    $map = [ordered]@{}
    if ($null -eq $Object) { return $map }
    foreach ($property in $Object.PSObject.Properties) {
        $map[$property.Name] = [int]$property.Value
    }
    return $map
}

function Initialize-TbgNativeConsoleType {
    param([string]$RepoRoot)
    $consoleSource = Get-Content -LiteralPath (Join-Path $RepoRoot 'scripts/tbg/TbgNativeConsole.cs') -Raw
    if (-not ([System.Management.Automation.PSTypeName]'TbgTrainerConsole').Type) {
        Add-Type -TypeDefinition $consoleSource -ErrorAction Stop
    }
}

function Focus-TbgGameWindowForReceipt {
    param([string]$RepoRoot)
    Initialize-TbgNativeConsoleType -RepoRoot $RepoRoot
    $focusError = $null
    if (-not [TbgTrainerConsole]::FocusGame([ref]$focusError)) {
        Write-Host "Could not focus Bannerlord for the in-game receipt: $focusError" -ForegroundColor Yellow
        return $false
    }
    return $true
}

function Assert-TbgNativeConsoleSurface {
    param([string]$BannerlordRoot)
    $statusPath = Join-Path $BannerlordRoot 'BlacksmithGuild_Status.json'
    if (-not (Test-Path -LiteralPath $statusPath)) {
        Write-Host 'Status JSON not found; continuing without console-surface check.' -ForegroundColor Yellow
        return
    }

    try {
        $status = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    }
    catch {
        Write-Host "Could not read status JSON console surface: $($_.Exception.Message)" -ForegroundColor Yellow
        return
    }

    $surface = [string]$status.session.readinessSurface
    if (-not [string]::IsNullOrWhiteSpace($surface) -and $surface -eq 'map_surface') { return }

    $stateName = [string]$status.stateMachine.activeStateName
    $campaignReady = [bool]$status.campaignReady
    $mainHeroReady = [bool]$status.mainHeroReady
    $allowedStates = @('MapState', 'CharacterDeveloperState')
    if ($campaignReady -and $mainHeroReady -and ($allowedStates -contains $stateName)) { return }

    throw "Bannerlord is not on a console-safe campaign screen (state=$stateName, readinessSurface=$surface). Open the campaign map, settlement menu, or Character screen, then rerun. The game stays open; nothing was sent."
}

# Range checks.
Assert-Range $Gold 0 100000000 'Gold'
Assert-Range $Influence 0 1000000 'Influence'
Assert-Range $Renown 0 1000000 'Renown'
if ($PSBoundParameters.ContainsKey('RenownTarget')) { Assert-Range $RenownTarget 0 10000000 'RenownTarget' }
if ($PSBoundParameters.ContainsKey('ClanTier')) { Assert-Range $ClanTier 0 20 'ClanTier' }
if ($PSBoundParameters.ContainsKey('RenownTarget') -and $PSBoundParameters.ContainsKey('ClanTier')) {
    throw 'Use -RenownTarget or -ClanTier, not both in the same call.'
}
Assert-Range $AttributePoints 0 1000000 'AttributePoints'
Assert-Range $FocusPoints 0 1000000 'FocusPoints'
Assert-Range $AllSkills 0 1000 'AllSkills'
Assert-Range $MaxSkillLevel 0 1000 'MaxSkillLevel'
Assert-Range $PartySizeBonus 0 100000 'PartySizeBonus'
Assert-Range $InventoryCapacityBonus 0 10000000 'InventoryCapacityBonus'
Assert-Range $MaxAttribute 0 1000 'MaxAttribute'
Assert-Range $MaxFocusPerSkill 0 1000 'MaxFocusPerSkill'
if ($PSBoundParameters.ContainsKey('LearningRateMultiplier')) { Assert-Range $LearningRateMultiplier 0 1000 'LearningRateMultiplier' }
if ($PSBoundParameters.ContainsKey('FoodConsumptionMultiplier')) { Assert-Range $FoodConsumptionMultiplier 0 1000 'FoodConsumptionMultiplier' }
if ($PSBoundParameters.ContainsKey('PregnancyChance')) { Assert-Range $PregnancyChance 0 1000 'PregnancyChance' }
if ($PSBoundParameters.ContainsKey('BirthCount')) { Assert-Range $BirthCount 0 16 'BirthCount' }

$modelParamNames = @(
    'UnlockAllPerks', 'MaxSkillLevel', 'LearningRateMultiplier', 'FoodConsumptionMultiplier',
    'PregnancyChance', 'PregnancyTargetName', 'BirthCount', 'BirthNow', 'AutoBirth',
    'PartySizeBonus', 'InventoryCapacityBonus', 'MaxAttribute', 'MaxFocusPerSkill', 'Attributes', 'DisableTrainer', 'IncludeCompanions'
)
$hasModelParams = $false
foreach ($name in $modelParamNames) {
    if ($PSBoundParameters.ContainsKey($name)) { $hasModelParams = $true; break }
}

# Parse skill targets.
$skillTargets = [ordered]@{}
foreach ($entry in $SkillLevels) {
    foreach ($piece in ($entry -split '[,;]')) {
        if ([string]::IsNullOrWhiteSpace($piece)) { continue }
        $match = [regex]::Match($piece, '^\s*([^=:]+?)\s*[=:]\s*(-?\d+)\s*$')
        if (-not $match.Success) {
            throw "Invalid -SkillLevels entry '$piece'. Use Skill=Level, for example: -SkillLevels Trade=300,Crafting=300"
        }
        $skill = ConvertTo-CanonicalName -Name $match.Groups[1].Value -Kind 'skill'
        $level = [int]$match.Groups[2].Value
        if ($level -lt 1 -or $level -gt 1000) {
            throw "Skill target for $skill must be 1..1000 (got $level)."
        }
        $skillTargets[$skill] = $level
    }
}

if ($AllSkills -gt 0) {
    foreach ($skill in (Get-TbgSkillIdsForAll -BannerlordRoot $bannerlordRoot)) {
        if (-not $skillTargets.Contains($skill)) { $skillTargets[$skill] = $AllSkills }
    }
}

# Parse attribute targets.
$attributeTargets = [ordered]@{}
foreach ($entry in $Attributes) {
    foreach ($piece in ($entry -split '[,;]')) {
        if ([string]::IsNullOrWhiteSpace($piece)) { continue }
        $match = [regex]::Match($piece, '^\s*([^=:]+?)\s*[=:]\s*(-?\d+)\s*$')
        if (-not $match.Success) {
            throw "Invalid -Attributes entry '$piece'. Use Attribute=Level, for example: -Attributes Vigor=20,Endurance=20"
        }
        $attribute = ConvertTo-CanonicalName -Name $match.Groups[1].Value -Kind 'attribute'
        $level = [int]$match.Groups[2].Value
        if ($level -lt 1 -or $level -gt 1000) {
            throw "Attribute target for $attribute must be 1..1000 (got $level)."
        }
        $attributeTargets[$attribute] = $level
    }
}

# Parse settlement food entries.
$settlementFoodEntries = @()
foreach ($entry in $SettlementFood) {
    foreach ($piece in ($entry -split '[,;]')) {
        if ([string]::IsNullOrWhiteSpace($piece)) { continue }
        $match = [regex]::Match($piece, '^\s*([^=:]+?)\s*[=:]\s*(-?\d+(?:\.\d+)?)\s*$')
        if (-not $match.Success) {
            throw "Invalid -SettlementFood entry '$piece'. Use SettlementId=Value, for example: -SettlementFood town_A1=5000"
        }
        $settlement = $match.Groups[1].Value.Trim()
        $value = [double]$match.Groups[2].Value
        if ($value -lt 0) { throw "Settlement food for $settlement must be 0 or greater." }
        $settlementFoodEntries += [pscustomobject]@{ Name = $settlement; Value = $value }
    }
}

foreach ($entry in $AddItem) {
    if ([string]::IsNullOrWhiteSpace($entry) -or $entry -match "[\r\n]") {
        throw "Invalid -AddItem entry '$entry'. Use ItemId | ModifierId | Amount (for example: noble_horse_southern | null | 1)."
    }
}
foreach ($entry in $AddTroops) {
    if ([string]::IsNullOrWhiteSpace($entry) -or $entry -match "[\r\n]") {
        throw "Invalid -AddTroops entry '$entry'. Use TroopId | Number (for example: aserai_faris | 1)."
    }
}
foreach ($entry in $AddPrisoners) {
    if ([string]::IsNullOrWhiteSpace($entry) -or $entry -match "[\r\n]") {
        throw "Invalid -AddPrisoners entry '$entry'. Use TroopId | Number (for example: looter | 7)."
    }
}
foreach ($entry in $SpawnTroops) {
    $spawnMatch = [regex]::Match([string]$entry, '^\s*(.+?)\s+(\d{1,7})\s*$')
    if (-not $spawnMatch.Success) {
        throw "Invalid -SpawnTroops entry '$entry'. Use TroopNameOrId Count (for example: khuzait_khans_guard 500)."
    }
    $spawnCount = 0
    if (-not [int]::TryParse($spawnMatch.Groups[2].Value, [ref]$spawnCount) -or $spawnCount -lt 1 -or $spawnCount -gt 10000) {
        throw "Invalid -SpawnTroops count for '$entry'. Count must be 1..10000."
    }
}

$hasRenownTarget = $PSBoundParameters.ContainsKey('RenownTarget')
$hasClanTier = $PSBoundParameters.ContainsKey('ClanTier')
$hasClanTierLever = $hasRenownTarget -or $hasClanTier

$nativeActionPresent = ($Gold -gt 0) -or ($Influence -gt 0) -or ($Renown -gt 0) -or $hasClanTierLever -or
    ($AttributePoints -gt 0) -or ($FocusPoints -gt 0) -or ($skillTargets.Count -gt 0) -or
    ($settlementFoodEntries.Count -gt 0) -or ($AddItem.Count -gt 0) -or ($AddTroops.Count -gt 0) -or ($AddPrisoners.Count -gt 0) -or ($SpawnTroops.Count -gt 0) -or
    $AutoGarrison -or $ReplenishCavalry -or $ReplenishAll -or
    $HealParty -or $CraftingMaterials -or $UnlockCraftingPieces -or $MakePregnant

$leverBound = $false
foreach ($name in @(
    'Gold', 'Influence', 'Renown', 'RenownTarget', 'ClanTier', 'AttributePoints', 'FocusPoints', 'AllSkills', 'SkillLevels',
    'Attributes', 'SettlementFood', 'AddItem', 'AddTroops', 'AddPrisoners', 'SpawnTroops', 'AutoGarrison', 'ReplenishCavalry', 'ReplenishAll', 'HealParty', 'CraftingMaterials', 'UnlockCraftingPieces',
    'MakePregnant', 'PregnancyChance', 'PregnancyTargetName', 'BirthCount', 'BirthNow', 'AutoBirth',
    'UnlockAllPerks', 'MaxSkillLevel', 'LearningRateMultiplier', 'FoodConsumptionMultiplier',
    'PartySizeBonus', 'InventoryCapacityBonus', 'MaxAttribute', 'MaxFocusPerSkill', 'DisableTrainer', 'IncludeCompanions'
)) {
    if ($PSBoundParameters.ContainsKey($name)) { $leverBound = $true; break }
}

if ($Status) {
    if ($ViaInbox -or $leverBound) {
        throw 'Use -Status alone or with -DryRun; do not combine it with other trainer levers.'
    }
    if ($DryRun) {
        Write-Host 'DryRun: would run .\forge.ps1 -Command ShowTrainerLevers -Wait'
        exit 0
    }
    & (Join-Path $repoRoot 'forge.ps1') -Command ShowTrainerLevers -Wait
    exit $LASTEXITCODE
}

if (-not $ViaInbox) {
    if ($Status -and $ShowConsole) {
        throw '-ShowConsole only applies to the native console path; -Status does not send commands.'
    }
    if ($hasModelParams) {
        throw 'Model/stat/perk levers require -ViaInbox (BlacksmithGuild_Trainer.json + ApplyTrainerLevers). The native console path only handles gold, unspent points, skills up to 300, settlement food, healing, crafting materials/pieces, influence, renown, clan renown target, and clan tier.'
    }
    if ($ShowConsole -and $hasClanTierLever) {
        throw '-RenownTarget and -ClanTier run through the hidden TBG console backend only; do not combine them with -ShowConsole.'
    }
    if (-not $nativeActionPresent) {
        throw 'Specify a trainer lever. Examples: -AllSkills 250, -SkillLevels Trade=300, -Gold 1000000, -SettlementFood town_A1=5000, -HealParty, or use -ViaInbox for model levers. See Grant-TbgTrainer.cmd -DryRun for examples.'
    }

    foreach ($skill in $skillTargets.Keys) {
        if ($skillTargets[$skill] -gt 300) {
            throw "Native console set_skill_player caps skills at 300 (requested $skill=$($skillTargets[$skill])). Use -ViaInbox with -MaxSkillLevel $($skillTargets[$skill]) and -SkillLevels $skill=$($skillTargets[$skill]) after a mod reload that includes ApplyTrainerLevers."
        }
    }

    $commands = New-Object System.Collections.Generic.List[string]
    # Hidden TBG backend commands (tbg.*) run in-process and do not need cheat mode.
    # Troop spawns call campaign.add_troops / campaign.add_prisoner directly through the hidden
    # backend. The running game does not register config.cheat_mode in its managed command
    # registry, so prepending it would fail every spawn. Keep it only for the other levers.
    $needsCheatMode = ($Gold -gt 0) -or ($AttributePoints -gt 0) -or ($FocusPoints -gt 0) -or ($skillTargets.Count -gt 0) -or
        ($settlementFoodEntries.Count -gt 0) -or ($AddItem.Count -gt 0) -or
        $HealParty -or $CraftingMaterials -or $UnlockCraftingPieces -or $MakePregnant -or ($Influence -gt 0) -or ($Renown -gt 0)
    if ($needsCheatMode) { $commands.Add('config.cheat_mode 1') }
    if ($Gold -gt 0) { $commands.Add("campaign.add_gold_to_hero $Gold") }
    if ($AttributePoints -gt 0) { $commands.Add("campaign.add_attribute_points_to_hero $AttributePoints") }
    if ($FocusPoints -gt 0) { $commands.Add("campaign.add_focus_points_to_hero $FocusPoints") }
    foreach ($skill in $skillTargets.Keys) {
        $commands.Add("campaign.set_skill_player $skill | $($skillTargets[$skill])")
    }
    foreach ($entry in $settlementFoodEntries) {
        $valueText = $entry.Value.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)
        $commands.Add("campaign.set_food_of_settlement $($entry.Name) | $valueText")
    }
    foreach ($entry in $AddItem) { $commands.Add("campaign.add_item_to_player_party $entry") }
    foreach ($entry in $AddTroops) { $commands.Add("campaign.add_troops $entry") }
    foreach ($entry in $AddPrisoners) { $commands.Add("campaign.add_prisoner $entry") }
    foreach ($entry in $SpawnTroops) { $commands.Add("tbg.spawn_troops $($entry.Trim())") }
    if ($AutoGarrison) { $commands.Add('tbg.auto_garrison') }
    if ($ReplenishCavalry) { $commands.Add('tbg.replenish_cavalry') }
    if ($ReplenishAll) { $commands.Add('tbg.replenish_all') }
    if ($HealParty) { $commands.Add('campaign.heal_player_party') }
    if ($CraftingMaterials) { $commands.Add('campaign.add_crafting_materials') }
    if ($UnlockCraftingPieces) { $commands.Add('campaign.unlock_all_crafting_pieces') }
    if ($MakePregnant) { $commands.Add('campaign.make_pregnant') }
    if ($Influence -gt 0) { $commands.Add("campaign.add_influence $Influence") }
    if ($Renown -gt 0) { $commands.Add("campaign.add_renown_to_clan $Renown") }
    if ($hasRenownTarget) { $commands.Add("tbg.set_clan_renown $RenownTarget") }
    if ($hasClanTier) { $commands.Add("tbg.set_clan_tier $ClanTier") }

    if ($DryRun) {
        Write-Host 'DryRun: native commands for the hidden TBG console backend, nothing sent (add -ShowConsole to force the visible RGL console):'
        foreach ($command in $commands) { Write-Host "  $command" }
        exit 0
    }

    Assert-TbgNativeConsoleSurface -BannerlordRoot $bannerlordRoot
    $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'native_console_trainer'
    if ($ShowConsole) {
        Initialize-TbgNativeConsoleType -RepoRoot $repoRoot
        $restoreFocus = [bool]$RestoreFocus
        $errorText = $null
        if (-not [TbgTrainerConsole]::SendCommands([string[]]$commands.ToArray(), $restoreFocus, [ref]$errorText)) {
            throw $errorText
        }

        Write-Host "Sent $($commands.Count - 1) TBG console transport command(s) to Bannerlord." -ForegroundColor Green
        Write-Host 'Explicit -ShowConsole: the RGL console overlay was closed after the command. Receipts stay on the TBG console and in-game feed; the game stays open on its normal screen.' -ForegroundColor Cyan
        exit 0
    }

    $result = Send-TbgNativeConsoleBackend -Commands ([string[]]$commands.ToArray()) -Source 'Invoke-TbgTrainer.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot
    Write-Host "Sent $($result.executedCount) TBG console command(s) through the hidden backend to Bannerlord." -ForegroundColor Green
    Write-Host 'No RGL console overlay opened; focus was not stolen. Receipts stay on the TBG console and in-game feed; the game stays open on its normal screen.' -ForegroundColor Cyan
    exit 0
}

# ViaInbox path: merge config file and send ApplyTrainerLevers.
if ($ShowConsole) {
    throw '-ShowConsole only applies to the native console path; -ViaInbox uses the hidden mod inbox.'
}
if (-not $leverBound) {
    throw 'Specify at least one lever with -ViaInbox. Example: -AllSkills 500 -UnlockAllPerks -MaxSkillLevel 500 -ViaInbox'
}
if ($DisableTrainer) {
    foreach ($name in @(
        'Gold', 'Influence', 'Renown', 'RenownTarget', 'ClanTier', 'AttributePoints', 'FocusPoints', 'AllSkills', 'SkillLevels',
        'Attributes', 'SettlementFood', 'AddItem', 'AddTroops', 'AddPrisoners', 'AutoGarrison', 'ReplenishCavalry', 'ReplenishAll', 'HealParty', 'CraftingMaterials', 'UnlockCraftingPieces',
        'MakePregnant', 'PregnancyChance', 'PregnancyTargetName', 'BirthCount', 'BirthNow', 'AutoBirth',
        'UnlockAllPerks', 'MaxSkillLevel', 'LearningRateMultiplier', 'FoodConsumptionMultiplier',
        'PartySizeBonus', 'InventoryCapacityBonus', 'MaxAttribute', 'MaxFocusPerSkill', 'IncludeCompanions'
    )) {
        if ($PSBoundParameters.ContainsKey($name)) {
            throw '-DisableTrainer must be used alone (with -ViaInbox and optional -DryRun).'
        }
    }
}

$config = [ordered]@{
    enabled = $true
    maxAttribute = 10
    maxFocusPerSkill = 5
    maxSkillLevel = 330
    learningRateMultiplier = 1.0
    foodConsumptionMultiplier = 1.0
    pregnancyChanceMultiplier = 1.0
    pregnancyTargetName = ''
    multipleBirthCount = 0
    deliverBirthNow = $false
    autoBirth = $false
    partySizeBonus = 0
    inventoryCapacityBonus = 0
    gold = 0
    addAttributePoints = 0
    addFocusPoints = 0
    renownTarget = -1
    clanTier = -1
    unlockAllPerks = $false
    includeCompanions = $false
    attributeTargets = [ordered]@{}
    skillTargets = [ordered]@{}
}

if (Test-Path -LiteralPath $configPath) {
    try {
        $existing = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
        foreach ($name in @($config.Keys)) {
            $property = $existing.PSObject.Properties[$name]
            if ($null -eq $property) { continue }
            if ($name -eq 'attributeTargets' -or $name -eq 'skillTargets') {
                $config[$name] = ConvertTo-OrderedMap -Object $property.Value
            }
            else {
                $config[$name] = $property.Value
            }
        }
    }
    catch {
        throw "Existing trainer config could not be read ($configPath): $($_.Exception.Message). Fix or delete it, then rerun."
    }
}

if ($DisableTrainer) {
    $config.enabled = $false
    $config.maxAttribute = 10
    $config.maxFocusPerSkill = 5
    $config.maxSkillLevel = 330
    $config.learningRateMultiplier = 1.0
    $config.foodConsumptionMultiplier = 1.0
    $config.pregnancyChanceMultiplier = 1.0
    $config.pregnancyTargetName = ''
    $config.multipleBirthCount = 0
    $config.deliverBirthNow = $false
    $config.autoBirth = $false
    $config.partySizeBonus = 0
    $config.inventoryCapacityBonus = 0
    $config.gold = 0
    $config.addAttributePoints = 0
    $config.addFocusPoints = 0
    $config.renownTarget = -1
    $config.clanTier = -1
    $config.unlockAllPerks = $false
    $config.includeCompanions = $false
    $config.attributeTargets = [ordered]@{}
    $config.skillTargets = [ordered]@{}
}
else {
    $config.enabled = $true
    if ($PSBoundParameters.ContainsKey('MaxAttribute') -and $MaxAttribute -gt 0) { $config.maxAttribute = $MaxAttribute }
    if ($PSBoundParameters.ContainsKey('MaxFocusPerSkill') -and $MaxFocusPerSkill -gt 0) { $config.maxFocusPerSkill = $MaxFocusPerSkill }
    if ($PSBoundParameters.ContainsKey('MaxSkillLevel') -and $MaxSkillLevel -gt 0) { $config.maxSkillLevel = $MaxSkillLevel }
    if ($PSBoundParameters.ContainsKey('LearningRateMultiplier')) { $config.learningRateMultiplier = $LearningRateMultiplier }
    if ($PSBoundParameters.ContainsKey('FoodConsumptionMultiplier')) { $config.foodConsumptionMultiplier = $FoodConsumptionMultiplier }
    if ($PSBoundParameters.ContainsKey('PregnancyChance')) { $config.pregnancyChanceMultiplier = $PregnancyChance }
    if ($PSBoundParameters.ContainsKey('PregnancyTargetName')) { $config.pregnancyTargetName = $PregnancyTargetName } else { $config.pregnancyTargetName = '' }
    if ($PSBoundParameters.ContainsKey('BirthCount')) { $config.multipleBirthCount = $BirthCount }
    if ($PSBoundParameters.ContainsKey('BirthNow')) { $config.deliverBirthNow = [bool]$BirthNow } else { $config.deliverBirthNow = $false }
    if ($PSBoundParameters.ContainsKey('AutoBirth')) { $config.autoBirth = [bool]$AutoBirth } else { $config.autoBirth = $false }
    if ($PSBoundParameters.ContainsKey('PartySizeBonus')) { $config.partySizeBonus = $PartySizeBonus }
    if ($PSBoundParameters.ContainsKey('InventoryCapacityBonus')) { $config.inventoryCapacityBonus = $InventoryCapacityBonus }

    # One-shot additive grants are reset unless explicitly requested in this call.
    if ($PSBoundParameters.ContainsKey('Gold')) { $config.gold = $Gold } else { $config.gold = 0 }
    if ($PSBoundParameters.ContainsKey('RenownTarget')) { $config.renownTarget = $RenownTarget; $config.clanTier = -1 }
    elseif ($PSBoundParameters.ContainsKey('ClanTier')) { $config.clanTier = $ClanTier; $config.renownTarget = -1 }
    if ($PSBoundParameters.ContainsKey('AttributePoints')) { $config.addAttributePoints = $AttributePoints } else { $config.addAttributePoints = 0 }
    if ($PSBoundParameters.ContainsKey('FocusPoints')) { $config.addFocusPoints = $FocusPoints } else { $config.addFocusPoints = 0 }
    if ($PSBoundParameters.ContainsKey('UnlockAllPerks')) { $config.unlockAllPerks = [bool]$UnlockAllPerks } else { $config.unlockAllPerks = $false }
    if ($PSBoundParameters.ContainsKey('IncludeCompanions')) { $config.includeCompanions = [bool]$IncludeCompanions } else { $config.includeCompanions = $false }

    foreach ($attribute in $attributeTargets.Keys) {
        $config.attributeTargets[$attribute] = $attributeTargets[$attribute]
        if ([int]$config.maxAttribute -lt $attributeTargets[$attribute]) { $config.maxAttribute = $attributeTargets[$attribute] }
    }
    foreach ($skill in $skillTargets.Keys) {
        $config.skillTargets[$skill] = $skillTargets[$skill]
        if ([int]$config.maxSkillLevel -lt $skillTargets[$skill]) { $config.maxSkillLevel = $skillTargets[$skill] }
    }
}

$payloadJson = $config | ConvertTo-Json -Depth 5
if ($DryRun) {
    Write-Host "DryRun: would write $configPath"
    Write-Host $payloadJson
    Write-Host 'DryRun: would run .\forge.ps1 -Command ApplyTrainerLevers -Wait'
    exit 0
}

Assert-TbgNativeConsoleSurface -BannerlordRoot $bannerlordRoot
$payloadJson | Set-Content -LiteralPath $configPath -Encoding UTF8
Write-Host "Wrote trainer config: $configPath (enabled=$($config.enabled))" -ForegroundColor Green
Write-Host 'Sending ApplyTrainerLevers to the running mod file inbox (requires a campaign map and a reload with the trainer build).' -ForegroundColor Cyan
& (Join-Path $repoRoot 'forge.ps1') -Command ApplyTrainerLevers -Wait
$inboxExit = $LASTEXITCODE
if ($inboxExit -eq 0 -and -not $RestoreFocus) {
    try {
        $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'trainer_inbox_receipt_focus'
        if (Focus-TbgGameWindowForReceipt -RepoRoot $repoRoot) {
            Write-Host 'The in-game receipt is visible in Bannerlord and focus stays on the game. Use -RestoreFocus to return focus to your terminal.' -ForegroundColor Cyan
        }
    }
    catch {
        Write-Host "Skipped receipt focus: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
exit $inboxExit
