# Static validator for the blacksmithing-stamina contract, the public stamina algorithm,
# and the single Smithing.cmd entry point. Read-only: no game, process, save or network mutation.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$OutputPath = 'artifacts/latest/blacksmithing-stamina/blacksmithing-stamina.result.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
if (-not [IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath = Join-Path $RepoRoot $OutputPath
}

$failures = [System.Collections.Generic.List[string]]::new()
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }
function Get-Text([string]$RelativePath) {
    $path = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Add-Failure "missing file $RelativePath"; return $null }
    return Get-Content -LiteralPath $path -Raw
}
function Require-Match([string]$Label, [AllowNull()][string]$Text, [string]$Pattern) {
    if ($null -eq $Text) { return }
    if ($Text -match $Pattern) { Add-Pass $Label } else { Add-Failure "$Label missing $Pattern" }
}

$contractRaw = Get-Text '.tbg/workflows/blacksmithing-stamina.contract.json'
$contract = $null
if ($null -ne $contractRaw) {
    try { $contract = $contractRaw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure 'invalid JSON .tbg/workflows/blacksmithing-stamina.contract.json' }
}
$loop = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingStaminaLoopService.cs'
$algorithm = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingAlgorithm.cs'
$service = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingService.cs'
$resupply = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingResupplyService.cs'
$models = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingModels.cs'
$config = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingConfig.cs'
$cmd = Get-Text 'Smithing.cmd'
$entry = Get-Text 'scripts/tbg/Invoke-TbgSmithing.ps1'
$doc = Get-Text 'docs/conventions/blacksmithing-algorithm.md'
$interop = Get-Text 'scripts/tbg/TbgInterop.ps1'
$execContract = Get-Text '.tbg/workflows/execution-entry-points.contract.json'
$masterContract = Get-Text '.tbg/workflows/interoperability-enforcement.contract.json'
$aAuthorship = Get-Text 'src/BlacksmithGuild/Forge/BlacksmithItemAuthorshipService.cs'
$aPatches = Get-Text 'src/BlacksmithGuild/Forge/BlacksmithItemAuthorshipPatches.cs'
$submodule = Get-Text 'src/BlacksmithGuild/SubModule.cs'

if ($contract) {
    if ([string]$contract.schema -eq 'tbg.blacksmithing-stamina.contract.v1') { Add-Pass 'contract schema' } else { Add-Failure 'contract schema' }
    if ([string]$contract.singleEntryPoint.command -eq 'Smithing.cmd' -and [string]$contract.singleEntryPoint.script -eq 'scripts/tbg/Invoke-TbgSmithing.ps1' -and [string]$contract.singleEntryPoint.primitive -eq 'BLACKSMITHING_LOOP') { Add-Pass 'contract binds single entry point to Smithing.cmd' } else { Add-Failure 'contract binds single entry point to Smithing.cmd' }
    $waitIds = @($contract.staminaRules.waitStop | ForEach-Object { $_.id })
    if ($waitIds -contains 'reached_full' -and $waitIds -contains 'mission_return') { Add-Pass 'contract defines reached_full and mission_return wait stops' } else { Add-Failure 'contract defines reached_full and mission_return wait stops' }
    if ($contract.smeltRules.resupplyWhenOutOfSmeltables -eq $true -and $contract.smeltRules.resupplyPolicy.resupplyGoldFloor -eq 1000 -and $contract.smeltRules.resupplyPolicy.resupplyMaxWeaponsPerTown -eq 12) { Add-Pass 'contract defines resupply policy' } else { Add-Failure 'contract defines resupply policy' }
}

# Loop algorithm source anchors.
Require-Match 'loop stops wait at max stamina' $loop 'hero\.Stamina >= hero\.MaxStamina'
Require-Match 'loop tags reached_full wait stop' $loop '"reached_full"'
Require-Match 'loop tags mission_return wait stop' $loop '"mission_return"'
Require-Match 'loop tracks wait-start roster' $loop '_waitRosterNames'
Require-Match 'loop predicts hours to full stamina' $loop 'ComputeHoursToFull'
Require-Match 'loop has Resupply phase' $loop 'LoopPhase\.Resupply'
Require-Match 'loop starts resupply travel' $loop 'TryStartResupply'
Require-Match 'loop throttles resupply travel by real time' $loop 'ResupplyMinTravelIntervalSeconds'
Require-Match 'loop checks resupply cooldown' $loop 'ResupplyCooldownElapsed'
Require-Match 'loop resupply needs a smith who can act' $loop 'canAct\s*\r?\n\s*&& ResupplyCooldownElapsed\(now\)'
Require-Match 'loop buys during resupply' $loop 'TryBuyBestWeapons'
Require-Match 'loop ignores skipped smelt targets' $loop 'IsSmeltTargetSkipped'

# Teleport travel and item authorship.
Require-Match 'loop tries teleport travel first' $loop 'TeleportService\.TryTeleportTo'
Require-Match 'loop falls back to auto travel' $loop 'AutoTravelService\.TryStartTravelToSettlement'
Require-Match 'loop has teleport arrival tick' $loop 'TickLoopTeleportArrival'
Require-Match 'loop tracks teleport travel flag' $loop '_travelByTeleport'
Require-Match 'loop records travels in report' $loop '\\"travels\\"'
Require-Match 'loop report includes authorship block' $loop 'BlacksmithItemAuthorshipService\.WriteReport'
Require-Match 'authorship embeds maker in title' $aAuthorship 'TitleAuthorshipPhrase = \" forged by \"'
Require-Match 'authorship embeds hero smithing level in title' $aAuthorship 'TitleLevelPrefix = \" \(Smithing \"'
Require-Match 'authorship builds title with skill level' $aAuthorship 'BuildAuthoredTitle\(baseTitle, heroName, skill\)'
Require-Match 'authorship records ItemQuality' $aAuthorship 'ItemQuality'
Require-Match 'authorship writes durable ledger' $aAuthorship 'BlacksmithGuild_BlacksmithItemAuthorshipLog\.jsonl'
Require-Match 'authorship summarizes quality over time' $aAuthorship 'qualityOverTime'
Require-Match 'authorship computes quality trend' $aAuthorship 'qualityTrend'
Require-Match 'authorship scans crafted inventory' $aAuthorship 'craftedInInventory'
Require-Match 'authorship patch hooks crafted weapon creator' $aPatches 'CreateCraftedWeaponInternal'
Require-Match 'authorship patch calls apply' $aPatches 'ApplyAuthorship'
Require-Match 'submodule applies authorship patch' $submodule 'BlacksmithItemAuthorshipPatches\.TryApply'

# Smelt ordering and skip.
Require-Match 'algorithm smelts highest value first' $algorithm 'OrderByDescending\(o => o\.Value\)'
Require-Match 'models expose weapon value on smelt option' $models 'public int Value \{ get; set; \}'
Require-Match 'config reads resupplyWhenNoSmeltables' $config 'resupplyWhenNoSmeltables'
Require-Match 'config reads resupplyGoldFloor' $config 'resupplyGoldFloor'
Require-Match 'config reads resupplyMaxWeaponsPerTown' $config 'resupplyMaxWeaponsPerTown'
Require-Match 'service skips failed smelt targets' $service 'SkippedSmeltItemIds'
Require-Match 'algorithm refines hardwood into charcoal continuously' $algorithm 'RefineCharcoal'
Require-Match 'models expose refineHardwoodToCharcoal policy' $models 'RefineHardwoodToCharcoal'
Require-Match 'config reads refineHardwoodToCharcoal' $config 'refineHardwoodToCharcoal'
Require-Match 'loop resupplies first when no smeltables exist' $loop 'HasResupplyCandidate'
$orderService = Get-Text 'src/BlacksmithGuild/Forge/CraftingOrderService.cs'
Require-Match 'order service inspects orders' $orderService 'InspectCraftingOrdersNow'
Require-Match 'order service completes dagger order' $orderService 'CompleteDaggerOrderNow'
Require-Match 'order service searches design with piece combos' $orderService 'FindBestDesign'
Require-Match 'order service tunes scales within slider bounds' $orderService 'MinScalePercent = 60'
Require-Match 'order service crafts through native order path' $orderService 'CreateCraftedWeaponInCraftingOrderMode'
Require-Match 'order service researches dagger parts' $orderService 'ResearchDaggerPartsNow'
Require-Match 'order service crafts research daggers in free-build mode' $orderService 'CreateCraftedWeaponInFreeBuildMode'
Require-Match 'order service smelts research daggers with native smelt' $orderService 'DoSmelting'
Require-Match 'order service records newly unlocked dagger parts' $orderService 'RecordNewUnlocks'
Require-Match 'order service exposes loop research hook' $orderService 'TryRunLoopDaggerResearch'
Require-Match 'loop runs dagger research before normal work' $loop 'TryRunLoopDaggerResearch'
Require-Match 'order service delivers through native complete order' $orderService 'CompleteOrder'
Require-Match 'order service reads gang leader dagger quest' $orderService 'GangLeaderNeedsSpecialWeapons'
Require-Match 'order service uses teleport travel first' $orderService 'TeleportService\.TryTeleportTo'
Require-Match 'order service registered in command registry' (Get-Text 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs') 'CraftingOrderService\.CompleteDaggerOrderCommand'
Require-Match 'order service tick wired in submodule' $submodule 'CraftingOrderService\.OnRealtimeTick'
Require-Match 'service exposes skipped smelt check' $service 'IsSmeltTargetSkipped'

# Design and naming doctrine (sliders, part choice, pre-Done semantic naming).
$designContractRaw = Get-Text '.tbg/workflows/blacksmithing-design-doctrine.contract.json'
$designContract = $null
if ($null -ne $designContractRaw) {
    try { $designContract = $designContractRaw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure 'invalid JSON .tbg/workflows/blacksmithing-design-doctrine.contract.json' }
}
if ($designContract) {
    if ([string]$designContract.schema -eq 'tbg.blacksmithing-design-doctrine.contract.v1') { Add-Pass 'design doctrine contract schema' } else { Add-Failure 'design doctrine contract schema' }
    if ([string]$designContract.singleEntryPoint.command -eq 'Smithing.cmd' -and [string]$designContract.singleEntryPoint.action -eq 'doctrine' -and $designContract.singleEntryPoint.readOnly -eq $true) { Add-Pass 'design doctrine binds single entry point Smithing.cmd doctrine' } else { Add-Failure 'design doctrine binds single entry point Smithing.cmd doctrine' }
    $videoNames = @($designContract.provenance.recordedVideos | ForEach-Object { [string]$_.file })
    if ($videoNames -contains 'Screen Recording 2026-12-29 211413.mp4' -and $videoNames -contains 'Screen Recording 2026-12-29 213448.mp4') { Add-Pass 'design doctrine records both provenance videos' } else { Add-Failure 'design doctrine records both provenance videos' }
    if ([string]$designContract.namingRules.beforeDone -match 'BEFORE' -and [string]$designContract.namingRules.orderFormat -match '\[Order\]') { Add-Pass 'design doctrine states naming before Done' } else { Add-Failure 'design doctrine states naming before Done' }
    if ([string]$designContract.designRules.selectBestByStatsNotNewest -match 'not always the best') { Add-Pass 'design doctrine states newest part is not always best' } else { Add-Failure 'design doctrine states newest part is not always best' }
    if ([string]$designContract.designRules.unlockWithNewestParts -match 'Research') { Add-Pass 'design doctrine states newest parts unlock parts' } else { Add-Failure 'design doctrine states newest parts unlock parts' }
}
$designSource = Get-Text 'src/BlacksmithGuild/Forge/ForgeDesignDoctrine.cs'
Require-Match 'design doctrine builds semantic order title' $designSource 'BuildSemanticOrderTitle'
Require-Match 'design doctrine builds semantic research title' $designSource 'BuildSemanticResearchTitle'
Require-Match 'design doctrine tags order titles' $designSource 'OrderTitleTag = "Order"'
Require-Match 'design doctrine tags research titles' $designSource 'ResearchTitleTag = "Research"'
Require-Match 'design doctrine emits stat chips' $designSource 'BuildStatChip'
Require-Match 'design doctrine emits pieces label' $designSource 'PartsLabel = "Pieces"'
Require-Match 'order service ranks pieces by order contribution' $orderService 'OrderPieceContribution'
Require-Match 'order service keeps older parts in candidate set' $orderService 'MaxPiecesPerSlot = 10'
Require-Match 'order service sweeps slider in fine steps' $orderService 'ScaleStep = 5'
Require-Match 'order service sets semantic title before crafting' $orderService 'new TextObject\(semanticTitle\)'
Require-Match 'order service applies semantic design name before craft' $orderService 'new WeaponDesign\(template, semanticName'
Require-Match 'order service builds per-stat title chips' $orderService 'BuildOrderStatChips'
Require-Match 'order service research title semantic' $orderService 'ForgeDesignDoctrine\.BuildSemanticResearchTitle'
Require-Match 'order service reports semanticTitle' $orderService '\\"semanticTitle\\"'
Require-Match 'entry script maps doctrine action' $entry "'doctrine' \{ Show-SmithingDoctrine \}"
Require-Match 'entry script reads design doctrine contract' $entry 'blacksmithing-design-doctrine\.contract\.json'
Require-Match 'stamina contract actions include doctrine' $contractRaw '"doctrine": "read \.tbg/workflows/blacksmithing-design-doctrine\.contract\.json'
$designDoc = Get-Text 'docs/conventions/blacksmithing-design-doctrine.md'
Require-Match 'design doc states newest part is not always best' $designDoc 'newest part is not always the best'
Require-Match 'design doc states naming before Done' $designDoc 'before pressing Done'
Require-Match 'design doc names the Weapon Crafted dialog field' $designDoc 'Weapon Crafted!'
Require-Match 'design doc records first video file' $designDoc 'Screen Recording 2026-12-29 211413\.mp4'
Require-Match 'design doc records second video file' $designDoc 'Screen Recording 2026-12-29 213448\.mp4'
Require-Match 'algorithm doc references design doctrine' $doc 'blacksmithing-design-doctrine\.md'
Require-Match 'live computer use doc references design doctrine' (Get-Text 'docs/conventions/live-game-computer-use.md') 'blacksmithing-design-doctrine\.md'

# Resupply service.
Require-Match 'resupply enumerates town weapons' $resupply 'EnumerateOffers'
Require-Match 'resupply buys most expensive first' $resupply 'OrderByDescending\(offer => offer\.Price\)'
Require-Match 'resupply respects gold floor' $resupply 'ResupplyGoldFloor'
Require-Match 'resupply uses map trade buy' $resupply 'TryExecuteBuy'

# Single entry point and gate.
Require-Match 'Smithing.cmd calls the smithing script' $cmd 'Invoke-TbgSmithing\.ps1'
Require-Match 'Smithing.cmd uses pwsh' $cmd 'pwsh -NoProfile -ExecutionPolicy Bypass'
Require-Match 'entry script names Smithing.cmd' $entry "\`$EntryPoint = 'Smithing\.cmd'"
Require-Match 'entry script passes gate lifecycle' $entry "lifecycle  = 'blacksmithing-stamina'"
Require-Match 'entry script passes gate primitive' $entry 'primitive  = \$Primitive'
Require-Match 'entry script calls interop gate' $entry 'Invoke-TbgInteropGate\.ps1'
Require-Match 'entry script maps start action' $entry "'start' \{ Send-SmithingCommand -CommandName 'RunBlacksmithingLoopNow'"
Require-Match 'entry script maps abort action' $entry "'abort' \{ Send-SmithingCommand -CommandName 'AbortBlacksmithingLoopNow'"
Require-Match 'entry script maps status action' $entry "'status' \{ Show-SmithingStatus \}"
Require-Match 'entry script maps authorship action' $entry "'authorship' \{ Show-SmithingAuthorship \}"
Require-Match 'entry script maps orders action' $entry "'orders' \{ Show-SmithingOrders \}"
Require-Match 'entry script maps complete-order action' $entry "'complete-order' \{ Send-SmithingCommand -CommandName 'CompleteDaggerOrderNow'"
Require-Match 'entry script maps research action' $entry "'research' \{ Send-SmithingCommand -CommandName 'ResearchDaggerPartsNow'"
Require-Match 'entry script maps unlock-parts action' $entry "'unlock-parts' \{ Send-SmithingCommand -CommandName 'ResearchDaggerPartsNow'"
Require-Match 'entry script checks gate allowed' $entry '\$decision\.allowed -ne \$true'

# Interop gate and contracts.
Require-Match 'gate lifecycle blacksmithing-stamina registered' $interop "'blacksmithing-stamina' = @\{ kind = 'host-entry'"
Require-Match 'gate primitive BLACKSMITHING_LOOP registered' $interop "'FORGE_STOP_FORCE',\s*'BLACKSMITHING_LOOP'"
Require-Match 'gate holds wrong smithing entry point' $interop 'HOLD_SMITHING_ENTRYPOINT_REQUIRED'
Require-Match 'execution contract registers smithing-entry' $execContract '"command": "Smithing\.cmd"'
Require-Match 'master contract registers blacksmithing-stamina lifecycle' $masterContract '"id": "blacksmithing-stamina"'
Require-Match 'master contract declares singleSmithingEntryPoint' $masterContract 'singleSmithingEntryPoint'

# Doc.
Require-Match 'doc states spend before wait' $doc 'Spend every usable point of stamina down to the lock before waiting'
Require-Match 'doc states stop wait at 100%' $doc '100% stamina'
Require-Match 'doc states mission return interrupt' $doc 'mission_return'
Require-Match 'doc states expensive weapons first' $doc 'highest-value'
Require-Match 'doc states resupply travel and buy' $doc 'Resupply'
Require-Match 'doc states single entry point' $doc 'Smithing\.cmd'
Require-Match 'doc states authorship title rule' $doc 'forged by <Hero Name> \(Smithing <level>\)'
Require-Match 'doc states quality over time' $doc 'qualityOverTime'
Require-Match 'doc states teleport travel first' $doc 'TeleportService\.TryTeleportTo'
if ($contract) {
    if ($contract.authorshipRules -and $contract.travelRules -and $contract.singleEntryPoint.actions.authorship) { Add-Pass 'contract defines authorship and teleport travel rules' } else { Add-Failure 'contract defines authorship and teleport travel rules' }
    $completeOrderAction = $contract.singleEntryPoint.actions.PSObject.Properties['complete-order']
    if ($contract.gruntRules -and $contract.orderRules -and $null -ne $completeOrderAction) { Add-Pass 'contract defines grunt, order and complete-order rules' } else { Add-Failure 'contract defines grunt, order and complete-order rules' }
    if ($contract.operatorYieldRules -and $contract.operatorYieldRules.neverReenterWaitOnOperatorAction -eq $true -and $contract.operatorYieldRules.neverForceTownMenu -eq $true -and $contract.operatorYieldRules.abortAlwaysStopsWait -eq $true) { Add-Pass 'contract defines operator yield rules' } else { Add-Failure 'contract defines operator yield rules' }
    if ($contract.smithyHeroParityRule -and $contract.smithyHeroParityRule.helper -eq 'CompanionSmithingQueueService.GetSmithyAvailableHeroes') { Add-Pass 'contract defines smithy hero parity rule' } else { Add-Failure 'contract defines smithy hero parity rule' }
}
$loopSource = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingStaminaLoopService.cs'
$queueSource = Get-Text 'src/BlacksmithGuild/Forge/CompanionSmithingQueueService.cs'
$stateSource = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingStateBuilder.cs'
Require-Match 'loop uses the smithy hero list helper' $loopSource 'GetSmithyAvailableHeroes'
Require-Match 'state builder uses the smithy hero list helper' $stateSource 'GetSmithyAvailableHeroes'
Require-Match 'queue helper queries the native smithy hero list' $queueSource 'GetAvailableHeroesForCrafting'
$ensureWaitBody = [regex]::Match($loopSource, 'private static bool EnsureWaitRunning.*?private static void StopSettlementWait', 'Singleline').Value
if ($ensureWaitBody -and $ensureWaitBody -notmatch 'SwitchToMenu') { Add-Pass 'loop never re-enters the wait menu after the operator closed it' } else { Add-Failure 'loop never re-enters the wait menu after the operator closed it' }
Require-Match 'wait interrupted by operator yields instead of fighting' $loopSource 'operator took over: " \+ waitDetail \+ "; waiting stopped and loop yielded'
Require-Match 'loop never switches to town menu over an operator screen' $loopSource 'loop yielded and stopped'
Require-Match 'abort always stops town wait and fast-forward' $loopSource 'no loop active; town wait and fast-forward stopped'
$docYield = Get-Text 'docs/conventions/blacksmithing-algorithm.md'
Require-Match 'doc states operator yield rule' $docYield 'Operator-first: never fight the operator'

$result = [ordered]@{
    schema     = 'tbg.blacksmithing-stamina.result.v1'
    verdict    = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
    passes     = $passes
    failures   = @($failures)
    checkedUtc = (Get-Date).ToUniversalTime().ToString('o')
}
$dir = Split-Path -Parent $OutputPath
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[IO.File]::WriteAllText($OutputPath, (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("{0} ({1} passed, {2} failed)" -f $result.verdict, $passes, $failures.Count)
if ($failures.Count -gt 0) { exit 1 }
exit 0
