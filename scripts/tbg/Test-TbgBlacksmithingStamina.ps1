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

# Natural map travel consent and item authorship.
Require-Match 'loop requests auto-travel consent' $loop 'AutoTravelConsentService\.RequestAutoTravel'
Require-Match 'loop has travel consent phase' $loop 'LoopPhase\.TravelConsent'
Require-Match 'loop starts native map auto travel after consent' $loop 'TryStartMapAutoTravel'
Require-Match 'loop waits for natural travel after decline' $loop 'EnterNaturalTravelWait'
if ($loop -match 'TeleportService|TickLoopTeleportArrival|_travelByTeleport') { Add-Failure 'loop contains teleport travel' } else { Add-Pass 'loop has no teleport travel' }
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
Require-Match 'order service uses native map auto travel' $orderService 'AutoTravelService\.TryStartTravelToSettlement'
if ($orderService -match 'TeleportService') { Add-Failure 'order service contains teleport travel' } else { Add-Pass 'order service has no teleport travel' }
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
Require-Match 'resupply prioritizes research-focus template' $resupply 'OrderByDescending\(offer => focusTemplateId'
Require-Match 'resupply buys most expensive first' $resupply 'ThenByDescending\(offer => offer\.Price\)'
Require-Match 'resupply reads research focus template' $resupply 'GetResearchFocusTemplateId'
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
Require-Match 'doc states natural travel default and consent' $doc 'Auto-travel consent: setting on \(default off\)'
if ($contract) {
    if ($contract.authorshipRules -and $contract.travelRules -and $contract.travelRules.teleportAllowed -eq $false -and $contract.singleEntryPoint.actions.authorship) { Add-Pass 'contract defines authorship and natural travel consent rules' } else { Add-Failure 'contract defines authorship and natural travel consent rules' }
    $completeOrderAction = $contract.singleEntryPoint.actions.PSObject.Properties['complete-order']
    if ($contract.gruntRules -and $contract.orderRules -and $null -ne $completeOrderAction) { Add-Pass 'contract defines grunt, order and complete-order rules' } else { Add-Failure 'contract defines grunt, order and complete-order rules' }
    if ($contract.operatorYieldRules -and $contract.operatorYieldRules.neverReenterWaitOnOperatorAction -eq $true -and $contract.operatorYieldRules.neverForceTownMenu -eq $true -and $contract.operatorYieldRules.abortAlwaysStopsWait -eq $true -and $contract.operatorYieldRules.pauseOnOperatorInput -eq $true) { Add-Pass 'contract defines operator yield rules' } else { Add-Failure 'contract defines operator yield rules' }
    if ($contract.operatorYieldRules -and $contract.operatorYieldRules.pauseAutomationClockOnOperatorInput -eq $true -and @($contract.operatorYieldRules.sourceAnchors) -contains 'PauseAutomationClockForOperator') { Add-Pass 'contract defines operator pause clock stop' } else { Add-Failure 'contract defines operator pause clock stop' }
    if ($contract.smithyHeroParityRule -and $contract.smithyHeroParityRule.helper -eq 'CompanionSmithingQueueService.GetSmithyAvailableHeroes') { Add-Pass 'contract defines smithy hero parity rule' } else { Add-Failure 'contract defines smithy hero parity rule' }
}
$loopSource = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingStaminaLoopService.cs'
$operatorMode = Get-Text 'src/BlacksmithGuild/DevTools/OperatorModeService.cs'
$queueSource = Get-Text 'src/BlacksmithGuild/Forge/CompanionSmithingQueueService.cs'
$stateSource = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingStateBuilder.cs'
Require-Match 'loop uses the smithy hero list helper' $loopSource 'GetSmithyAvailableHeroes'
Require-Match 'state builder uses the smithy hero list helper' $stateSource 'GetSmithyAvailableHeroes'
Require-Match 'queue helper queries the native smithy hero list' $queueSource 'GetAvailableHeroesForCrafting'
$ensureWaitBody = [regex]::Match($loopSource, 'private static bool EnsureWaitRunning.*?private static void StopSettlementWait', 'Singleline').Value
if ($ensureWaitBody -and $ensureWaitBody -notmatch 'SwitchToMenu') { Add-Pass 'loop never re-enters the wait menu after the operator closed it' } else { Add-Failure 'loop never re-enters the wait menu after the operator closed it' }
Require-Match 'wait interrupted by operator pauses instead of fighting' $loopSource 'wait interrupted: " \+ \(waitDetail \?\? "operator input"\)'
Require-Match 'loop pauses on operator input' $loopSource 'PauseLoopForOperator\("operator input active; paused and waiting for idle"\)'
Require-Match 'loop resumes after operator idle' $loopSource 'ResumeLoopAfterOperator'
$clockHelperSource = Get-Text 'src/BlacksmithGuild/DevTools/ClockResumeHelper.cs'
Require-Match 'clock helper skips resume during operator input' $clockHelperSource 'reason=operator_input_active'
Require-Match 'clock helper pauses automation fast-forward for operator' $clockHelperSource 'PauseAutomationClockForOperator'
Require-Match 'loop stops automation fast-forward when operator pauses' $loopSource 'CampaignClockResumeHelper\.PauseAutomationClockForOperator'
Require-Match 'operator mode service has tandem mode' $operatorMode 'LifecycleMode\.Tandem'
Require-Match 'operator mode service defaults to tandem' $operatorMode '_mode = LifecycleMode\.Tandem'
Require-Match 'operator mode service exposes auto traverse gate' $operatorMode 'AutoTraverseAllowed => Mode == LifecycleMode\.AutoTraverse && !GameForeground && AutoTravelConsentService\.Enabled'
Require-Match 'operator mode service migrates legacy bare auto to tandem' $operatorMode 'explicitAutoTraverse'
Require-Match 'operator mode service writes explicit auto opt-in' $operatorMode 'explicitAutoTraverse.*mode == LifecycleMode\.AutoTraverse'
Require-Match 'operator mode service exposes operator driven travel gate' $operatorMode 'OperatorDrivenTravel => Mode == LifecycleMode\.Tandem \|\| GameForeground'
Require-Match 'loop uses operator driven travel gate' $loopSource 'OperatorModeService\.IsOperatorDrivenTravel\(\)'
Require-Match 'loop has tandem wait tick' $loopSource 'TickTandemWait'
Require-Match 'abort always stops town wait and fast-forward' $loopSource 'no loop active; town wait and fast-forward stopped'
$docYield = Get-Text 'docs/conventions/blacksmithing-algorithm.md'
Require-Match 'doc states operator yield rule' $docYield 'Operator-first: never fight the operator'
$operatorMode = Get-Text 'src/BlacksmithGuild/DevTools/OperatorModeService.cs'
Require-Match 'shared operator mode service reads system idle' $operatorMode 'GetLastInputInfo'
Require-Match 'shared operator mode service exposes native console toggle' $operatorMode 'CommandLineArgumentFunction\(NativeConsoleCommand, "tbg"\)'
Require-Match 'shared operator mode service writes mode file' $operatorMode 'BlacksmithGuild_LifecycleMode\.json'
Require-Match 'entry script supports mode action' (Get-Text 'scripts/tbg/Invoke-TbgSmithing.ps1') "'mode' \{ Set-SmithingLifecycleMode \}"
if ($contract) {
    if ($contract.lifecycleModeRules -and $contract.lifecycleModeRules.pauseOnOperatorInput -eq $true -and [int]$contract.lifecycleModeRules.resumeOnIdleMs -eq 3000 -and [string]$contract.lifecycleModeRules.sharedService -eq 'OperatorModeService' -and [string]$contract.lifecycleModeRules.defaultMode -eq 'tandem' -and [string]$contract.lifecycleModeRules.operatorTravelRule -match 'auto-travel setting' -and $contract.lifecycleModeRules.modes.auto -and $contract.lifecycleModeRules.modes.tandem) { Add-Pass 'contract defines two lifecycle modes and pause rule' } else { Add-Failure 'contract defines two lifecycle modes and pause rule' }
    $modeAction = $contract.singleEntryPoint.actions.PSObject.Properties['mode']
    if ($null -ne $modeAction -and [string]$contract.singleEntryPoint.nativeConsoleLifecycleMode -match 'tbg\.lifecycle_mode') { Add-Pass 'contract exposes lifecycle mode toggle' } else { Add-Failure 'contract exposes lifecycle mode toggle' }
    $autoTravelAction = $contract.singleEntryPoint.actions.PSObject.Properties['auto-travel']
    if ($contract.autoTravelConsentRule -and $contract.autoTravelConsentRule.defaultEnabled -eq $false -and $contract.travelRules.defaultAutoTravelEnabled -eq $false -and [string]$contract.autoTravelConsentRule.settingFile -eq 'BlacksmithGuild_AutoTravel.json' -and [string]$contract.autoTravelConsentRule.promptSound -eq 'event:/ui/notification/trait_change' -and $null -ne $autoTravelAction -and [string]$contract.singleEntryPoint.nativeConsoleAutoTravel -match 'tbg\.auto_travel') { Add-Pass 'contract defines auto-travel consent setting and center prompt' } else { Add-Failure 'contract defines auto-travel consent setting and center prompt' }
}
$consentSource = Get-Text 'src/BlacksmithGuild/DevTools/AutoTravelConsentService.cs'
Require-Match 'auto-travel consent service loads setting' $consentSource 'BlacksmithGuild_AutoTravel\.json'
Require-Match 'auto-travel consent default disabled' $consentSource '_enabled = false'
if ($consentSource -notmatch '_enabled = true') { Add-Pass 'auto-travel consent has no default-on initializer' } else { Add-Failure 'auto-travel consent still defaults on' }
Require-Match 'auto-travel consent missing setting fails safe off' $consentSource '_enabled = false;\s*_enabledLoaded = true'
Require-Match 'auto-travel consent uses center inquiry' $consentSource 'ShowMultiSelectionInquiry'
Require-Match 'auto-travel consent uses trait change sound' $consentSource 'event:/ui/notification/trait_change'
Require-Match 'auto-travel consent handles answer' $consentSource 'AnswerPendingInquiry'
Require-Match 'auto-travel consent exposes native toggle' $consentSource 'CommandLineArgumentFunction\(NativeConsoleCommand, "tbg"\)'
Require-Match 'entry script supports auto-travel action' (Get-Text 'scripts/tbg/Invoke-TbgSmithing.ps1') "'auto-travel' \{ Set-SmithingAutoTravel \}"
$hotkeys = Get-Text 'src/BlacksmithGuild/DevTools/DevHotkeyHandler.cs'
if ($hotkeys -match 'TryAutoTravelAnswerHotkey' -and $hotkeys -match '_autoTravelYWasDown') { Add-Pass 'hotkeys answer auto-travel prompt Y/N' } else { Add-Failure 'hotkeys answer auto-travel prompt Y/N' }

$mapNotifications = Get-Text 'src/BlacksmithGuild/DevTools/TbgMapNotificationService.cs'
$granularActivity = Get-Text 'src/BlacksmithGuild/DevTools/Reporting/GranularActivityService.cs'
$hotkeys = Get-Text 'src/BlacksmithGuild/DevTools/DevHotkeyHandler.cs'
Require-Match 'map notifications expose native clear-all console command' $mapNotifications 'CommandLineArgumentFunction\("notifications", "tbg"\)'
Require-Match 'map notifications call native RemoveAllNotifications' $mapNotifications 'RemoveAllNotifications'
Require-Match 'map notifications support TBG-only clear' $mapNotifications 'ClearMapNotifications\(bool tbgOnly\)'
Require-Match 'map notifications cap visible TBG notices' $mapNotifications 'MaxVisibleTbgNotifications = 6'
Require-Match 'map notifications suppress duplicates' $mapNotifications 'DuplicateWindowSeconds'
Require-Match 'map notifications use neutral default icon' $mapNotifications 'DefaultIconStyle = "armycreation"'
Require-Match 'map notifications use neutral default sound' $mapNotifications 'DefaultSoundEventPath = "event:/ui/notification/army_created"'
if ($mapNotifications -notmatch '"newborn"' -and $mapNotifications -notmatch 'child_born') { Add-Pass 'map notifications never use newborn icon or child_born sound' } else { Add-Failure 'map notifications never use newborn icon or child_born sound' }
if ($granularActivity -notmatch '"newborn"' -and $granularActivity -notmatch 'child_born') { Add-Pass 'granular activity never uses newborn icon or child_born sound' } else { Add-Failure 'granular activity never uses newborn icon or child_born sound' }
if ($loopSource -notmatch '"newborn"' -and $loopSource -notmatch 'child_born') { Add-Pass 'loop never uses newborn icon or child_born sound' } else { Add-Failure 'loop never uses newborn icon or child_born sound' }
Require-Match 'granular activity filters significant in-game notices' $granularActivity 'ShouldShowInGameNotice'
Require-Match 'granular activity keeps Party Rescue notices' $granularActivity '"Party Rescue"'
Require-Match 'granular activity keeps Named Ladder forged notices' $granularActivity '"Named Ladder"'
Require-Match 'granular activity keeps trace granularity' $granularActivity 'GuildLog\.EnqueueFileLine\(path, SerializeEvent\(item\)'
Require-Match 'granular activity drops routine Blacksmithing forged notices' $granularActivity 'return action == "resolved" \|\| action == "helper_lost" \|\| action == "timeout"'
$blacksmithing = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingService.cs'
if ($blacksmithing -notmatch 'GranularActivityService\.Notify') { Add-Pass 'forge loop does not send a map notice on every run' } else { Add-Failure 'forge loop does not send a map notice on every run' }
Require-Match 'war response asks auto-travel consent even in tandem' (Get-Text 'src/BlacksmithGuild/DevTools/WarResponseService.cs') 'AutoTravelConsentService\.RequestAutoTravel'
Require-Match 'map trade uses auto traverse gate' (Get-Text 'src/BlacksmithGuild/MapTrade/MapTradeAutonomousService.cs') 'OperatorModeService\.IsAutoTraverseAllowed\(\)'
Require-Match 'auto travel requires consent for every service route' (Get-Text 'src/BlacksmithGuild/DevTools/AutoTravelService.cs') 'var autonomousRequest = IsAutonomousSelector\(selector\);\s*if \(!operatorApproved\)'
Require-Match 'map trade movement driver uses auto travel consent gate' (Get-Text 'src/BlacksmithGuild/MapTrade/MapTradeVisibleMovementDriver.cs') 'AutoTravelService\.TryStartTravelToSettlement'
Require-Match 'cohesion movement asks auto travel consent' (Get-Text 'src/BlacksmithGuild/Cohesion/CohesionExecutionDriver.cs') 'AutoTravelConsentService\.RequestAutoTravel'
if ((Get-Text 'src/BlacksmithGuild/DevTools/DevToolsConfig.cs') -match 'MapTradeAutonomousMode = false' -and (Get-Text 'src/BlacksmithGuild/DevTools/DevToolsConfig.cs') -match 'GuildLoopAutonomousMode = false') { Add-Pass 'autonomous map trade and guild loop engines default off' } else { Add-Failure 'autonomous map trade and guild loop engines still default on' }
Require-Match 'auto travel pauses autonomous routes for operator' (Get-Text 'src/BlacksmithGuild/DevTools/AutoTravelService.cs') 'IsRoutePausedForOperator\(\)'
$autoTravelClockSource = Get-Text 'src/BlacksmithGuild/DevTools/AutoTravelService.cs'
Require-Match 'auto travel holds party and pauses clock on operator input' $autoTravelClockSource 'PauseAutomationClockForOperator\("AutoTravelService.OnRealtimeTick"'
Require-Match 'auto travel stops fast-forward on campaign tick hold' $autoTravelClockSource 'PauseAutomationClockForOperator\("AutoTravelService.OnCampaignTick"'
Require-Match 'auto travel realtime tick checks operator input before clock resume' $autoTravelClockSource 'if \(OperatorModeService\.IsOperatorInputActive\(\) \|\| IsRoutePausedForOperator\(\)\)'
Require-Match 'auto travel cancels route for operator' (Get-Text 'src/BlacksmithGuild/DevTools/AutoTravelService.cs') 'CancelRouteForOperator'
Require-Match 'clear-all notification hotkey is wired' $hotkeys 'TryClearNotificationsHotkey\(InputKey\.U'
Require-Match 'clear-all notification hotkey label is Ctrl+Alt+U' $hotkeys 'Ctrl\+Alt\+U'
if ($contract) {
    if ($contract.notificationGovernance -and $contract.notificationGovernance.rightSideOnlySignificant -eq $true -and [int]$contract.notificationGovernance.maxVisibleTbgNotifications -eq 6 -and [string]$contract.notificationGovernance.defaultIconStyle -eq 'armycreation' -and [string]$contract.notificationGovernance.defaultSoundEventPath -eq 'event:/ui/notification/army_created' -and [string]$contract.notificationGovernance.clearAllCommand -match 'tbg\.notifications clear' -and [string]$contract.notificationGovernance.clearAllHotkey -eq 'Ctrl+Alt+U' -and [string]$contract.notificationGovernance.nativeClearMethod -match 'RemoveAllNotifications') { Add-Pass 'contract defines notification governance and clear-all' } else { Add-Failure 'contract defines notification governance and clear-all' }
}
$rescueSource = Get-Text 'src/BlacksmithGuild/DevTools/PartyRescueService.cs'
Require-Match 'rescue high-risk prompt uses native center inquiry' $rescueSource 'MultiSelectionInquiryData'
Require-Match 'rescue high-risk prompt calls ShowMultiSelectionInquiry' $rescueSource 'MBInformationManager\.ShowMultiSelectionInquiry'
Require-Match 'rescue high-risk prompt uses trait-change sound' $rescueSource 'event:/ui/notification/trait_change'
Require-Match 'rescue high-risk loss threshold is defined' $rescueSource 'HighRiskLossChanceThreshold = 0.60f'
Require-Match 'rescue inquiry offers send [Y] and decline [N] choices' $rescueSource 'Send .* \[Y\]'
Require-Match 'rescue inquiry decline choice has [N] hotkey' $rescueSource 'Leave them to their fate  \[N\]'
Require-Match 'rescue inquiry answers can come from hotkeys' $rescueSource 'AnswerPendingInquiry\(bool approve, string source\)'
Require-Match 'rescue hotkey Y approves inquiry' $hotkeys 'TryPartyRescueAnswerHotkey\(InputKey\.Y, approve: true'
Require-Match 'rescue hotkey N declines inquiry' $hotkeys 'TryPartyRescueAnswerHotkey\(InputKey\.N, approve: false'
Require-Match 'rescue report records center prompt and hotkeys' $rescueSource 'promptHotkeys'
if ($contract) {
    if ($contract.highRiskRescueChoiceRule -and [double]$contract.highRiskRescueChoiceRule.lossChanceThreshold -ge 0.6 -and [string]$contract.highRiskRescueChoiceRule.promptSurface -eq 'center_screen_multi_selection_inquiry' -and [string]$contract.highRiskRescueChoiceRule.hotkeys -match 'Y=send,N=decline') { Add-Pass 'contract defines high-risk rescue center inquiry and hotkeys' } else { Add-Failure 'contract defines high-risk rescue center inquiry and hotkeys' }
}

# Hostile settlement exclusion (governance, all lifecycles).
$hostileGuard = Get-Text 'src/BlacksmithGuild/DevTools/HostileSettlementGuard.cs'
$autoTravelSource = Get-Text 'src/BlacksmithGuild/DevTools/AutoTravelService.cs'
$interopDoc = Get-Text 'docs/conventions/interoperability-enforcement.md'
Require-Match 'hostile guard defines IsHostileToPlayer' $hostileGuard 'IsHostileToPlayer'
Require-Match 'hostile guard uses faction war state' $hostileGuard 'IsAtWarAgainstFaction'
Require-Match 'loop skips hostile towns in travel target choice' $loop 'HostileSettlementGuard\.IsHostileToPlayer\(settlement\)'
Require-Match 'loop handles hostile gate menu town_outside' $loop 'TownOutsideMenuId'
Require-Match 'loop leaves town_outside gate instead of aborting' $loop 'gate travel from'
Require-Match 'order service skips hostile order towns' $orderService 'HostileSettlementGuard\.IsHostileToPlayer'
Require-Match 'order service refuses hostile order travel' $orderService 'hostile \(faction at war with you\); no town options there'
Require-Match 'auto travel blocks hostile destinations' $autoTravelSource 'HostileSettlementGuard\.IsHostileToPlayer\(destination\)'
Require-Match 'resupply offers empty in hostile towns' $resupply 'HostileSettlementGuard\.IsHostileToPlayer\(settlement\)'
Require-Match 'doc states hostile town governance' $doc 'Hostile towns are never lifecycle targets'
Require-Match 'interop doc states hostile settlement exclusion' $interopDoc 'Hostile settlement exclusion'
Require-Match 'agents contract states hostile settlement governance' (Get-Text 'AGENTS.md') 'Hostile settlement governance'
if ($contract) {
    if ($contract.hostileSettlementRule -and [string]$contract.hostileSettlementRule.hostileMenuId -eq 'town_outside' -and @($contract.hostileSettlementRule.skipHostileTownsIn).Count -ge 5) { Add-Pass 'contract defines hostile settlement rule' } else { Add-Failure 'contract defines hostile settlement rule' }
}

# Coded loop continuation (Strangler) and order completion in the loop.
$autopilot = Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingAutopilotService.cs'
Require-Match 'autopilot schema' $autopilot 'tbg\.blacksmithing-autopilot/v1'
Require-Match 'autopilot report file' $autopilot 'BlacksmithGuild_BlacksmithingAutopilot\.json'
Require-Match 'autopilot reads system input idle' $autopilot 'GetLastInputInfo'
Require-Match 'autopilot reads foreground window' $autopilot 'GetForegroundWindow'
Require-Match 'autopilot focus idle threshold 3000 ms' $autopilot 'OperatorIdleThresholdMs = 3000'
Require-Match 'autopilot safe surface settle 4000 ms' $autopilot 'SafeSurfaceSettleMs = 4000'
Require-Match 'autopilot complete cooldown 10 min' $autopilot 'CompleteCooldownMs = 600000'
Require-Match 'autopilot arms on loop start' $autopilot 'public static void OnLoopStarted'
Require-Match 'autopilot disarms on explicit abort' $autopilot 'public static void OnManualAbort'
Require-Match 'autopilot records loop finish' $autopilot 'public static void OnLoopFinished'
Require-Match 'autopilot restarts loop in code' $autopilot 'StartLoopNow\(source: AutopilotSource\)'
Require-Match 'autopilot checks safe surface' $autopilot 'IsSafeSurface'
Require-Match 'autopilot allows hostile gate menu for gate leave' $autopilot 'town_outside'
Require-Match 'autopilot persists history' $autopilot 'AddHistory'
Require-Match 'autopilot reports block' $autopilot 'BuildReportJson'
Require-Match 'loop arms autopilot on start' $loop 'BlacksmithingAutopilotService\.OnLoopStarted\(source\)'
Require-Match 'loop disarms autopilot on explicit abort' $loop 'BlacksmithingAutopilotService\.OnManualAbort\(source\)'
Require-Match 'loop reports finish to autopilot' $loop 'BlacksmithingAutopilotService\.OnLoopFinished\(status, detail\)'
Require-Match 'loop report carries autopilot block' $loop 'BlacksmithingAutopilotService\.BuildReportJson\(\)'
Require-Match 'submodule drives autopilot tick' $submodule 'BlacksmithingAutopilotService\.OnRealtimeTick'
Require-Match 'loop completes dagger order in code' $loop 'TryRunLoopOrderCompletion'
Require-Match 'loop travels to order town' $loop 'GetLoopOrderTown'
Require-Match 'loop has order travel helper' $loop 'TryStartOrderTravel'
Require-Match 'order service exposes loop completion hook' $orderService 'TryRunLoopOrderCompletion'
Require-Match 'order service exposes loop order town' $orderService 'GetLoopOrderTown'
Require-Match 'order service loop completion delivers order' $orderService 'WriteReport\("loop-complete"'
Require-Match 'order service accepts special weapon order in town' $orderService 'TryAcceptSpecialWeaponOrderInTown'
Require-Match 'order service starts issue quest through native manager' $orderService 'StartIssueQuest'
Require-Match 'order service runs native quest accept consequences' $orderService 'QuestAcceptedConsequences'
Require-Match 'loop accepts special weapon order in code' $loop 'TryAcceptSpecialWeaponOrderInTown'
Require-Match 'order service detects completed dagger quest handover' $orderService 'IsDaggerQuestReadyForTurnIn'
Require-Match 'order service completes dagger quest handover in code' $orderService 'TryCompleteDaggerQuestTurnIn'
Require-Match 'order service invokes native quest success' $orderService 'SucceedQuest'
Require-Match 'order service writes quest turn-in report' $orderService 'WriteReport\("quest-turn-in"'
Require-Match 'order service loop order town returns handover town' $orderService 'dagger quest handover in '
Require-Match 'entry status prints autopilot block' $entry "autopilot      = Get-ReportValue \`$report 'autopilot'"
Require-Match 'doc states armed autopilot' $doc 'Armed autopilot'
Require-Match 'doc states continuation across reload' $doc 'reload and resume'
Require-Match 'doc states loop order completion' $doc 'Order completion in the loop'
Require-Match 'doc states special weapon order pickup and handover' $doc 'Special Weapon Order pickup and handover in the loop'
Require-Match 'agents contract states loop continuation is coded' (Get-Text 'AGENTS.md') 'Loop continuation is coded'
if ($contract) {
    if ($contract.continuationRules -and $contract.continuationRules.resumesAfterReload -eq $true -and [int]$contract.continuationRules.safeSurfaceSettleMs -eq 4000 -and [int]$contract.continuationRules.operatorIdleThresholdMs -eq 3000 -and [string]$contract.continuationRules.armedFlagFile -eq 'BlacksmithGuild_BlacksmithingAutopilot.json' -and [string]$contract.continuationRules.disarmsOn -match 'AbortBlacksmithingLoopNow') { Add-Pass 'contract defines coded continuation rules' } else { Add-Failure 'contract defines coded continuation rules' }
    if ([string]$contract.orderRules.loopCompletion -match 'TryRunLoopOrderCompletion' -and @($contract.orderRules.sourceAnchors) -contains 'TryStartOrderTravel') { Add-Pass 'contract defines loop order completion' } else { Add-Failure 'contract defines loop order completion' }
    if ([string]$contract.orderRules.daggerMission -match 'SucceedQuest' -and @($contract.orderRules.sourceAnchors) -contains 'TryCompleteDaggerQuestTurnIn') { Add-Pass 'contract defines special weapon order handover' } else { Add-Failure 'contract defines special weapon order handover' }
    if ([string]$contract.orderRules.daggerMission -match 'StartIssueQuest' -and @($contract.orderRules.sourceAnchors) -contains 'TryAcceptSpecialWeaponOrderInTown') { Add-Pass 'contract defines special weapon order pickup' } else { Add-Failure 'contract defines special weapon order pickup' }
    if ($contract.tradingRules -and $contract.tradingRules.profitOnly -eq $true -and [string]$contract.tradingRules.redBand -match 'HighProfit' -and [string]$contract.tradingRules.townFunds -match 'face value') { Add-Pass 'contract defines native red-price profit-only trading rules' } else { Add-Failure 'contract defines native red-price profit-only trading rules' }
    if ($contract.namedWeaponPriceLadderRules -and [int]$contract.namedWeaponPriceLadderRules.step -eq 10000 -and @($contract.namedWeaponPriceLadderRules.targets) -contains 5000 -and @($contract.namedWeaponPriceLadderRules.targets) -contains 10000 -and @($contract.namedWeaponPriceLadderRules.targets) -contains 20000 -and [string]$contract.namedWeaponPriceLadderRules.rule -match 'native sell quote fitting town gold') { Add-Pass 'contract defines named weapon price ladder' } else { Add-Failure 'contract defines named weapon price ladder' }
    if ($contract.weaponValuationRules -and [string]$contract.weaponValuationRules.settlementQuoteApi -match 'GetItemPrice' -and $contract.weaponValuationRules.advisorUsesSettlementSellPrice -eq $true -and $contract.weaponValuationRules.ladderTitleShowsBaseAndSellPrice -eq $true -and @($contract.weaponValuationRules.sourceAnchors) -contains 'ReadSettlementSellPrice' -and $contract.weaponValuationRules.comparisonShowsNativeWorthAndTownQuote -eq $true -and [string]$contract.weaponValuationRules.comparisonCommand -eq 'tbg.weapon_sell' -and [string]$contract.weaponValuationRules.comparisonReportFile -eq 'BlacksmithGuild_WeaponSellComparison.json') { Add-Pass 'contract defines weapon valuation and settlement sale price rules' } else { Add-Failure 'contract defines weapon valuation and settlement sale price rules' }
}

# Trading lifecycle in the town traversal loop: native red price only, profit-only, town funds at face value.
$tradePolicy = Get-Text 'src/BlacksmithGuild/MapTrade/TradeProfitColorPolicy.cs'
$townTrade = Get-Text 'src/BlacksmithGuild/MapTrade/TownTradeService.cs'
$tradeActions = Get-Text 'src/BlacksmithGuild/MapTrade/MapTradeTradeActionReflection.cs'
$ladder = Get-Text 'src/BlacksmithGuild/MapTrade/NamedWeaponPriceLadder.cs'
$valuation = Get-Text 'src/BlacksmithGuild/Forge/WeaponValuationService.cs'
$economics = Get-Text 'src/BlacksmithGuild/Forge/ForgeRecipeEconomics.cs'
$advisor = Get-Text 'src/BlacksmithGuild/ForgeAdvisor.cs'
$ladderService = Get-Text 'src/BlacksmithGuild/Forge/LadderWeaponForgeService.cs'
$valuationDoc = Get-Text 'docs/conventions/weapon-valuation-and-settlement-prices.md'
$scanner = Get-Text 'src/BlacksmithGuild/Forge/SmithingLootWeaponScanner.cs'
$smeltApi = Get-Text 'src/BlacksmithGuild/Forge/SmithingSmeltApi.cs'
$configSource = Get-Text 'src/BlacksmithGuild/DevTools/DevToolsConfig.cs'
Require-Match 'trade policy replicates native profit type rule' $tradePolicy 'GetProfitTypeFromDiff'
Require-Match 'trade policy high profit factor 0.8' $tradePolicy 'HighProfitFactor = 0\.8f'
Require-Match 'trade policy red is HighProfit only' $tradePolicy 'averageValue < currentValue \* HighProfitFactor'
Require-Match 'trade policy reads native average purchase price' $tradePolicy 'GetProjectedProfit'
Require-Match 'trade policy red check helper' $tradePolicy 'public static bool IsRedPrice'
Require-Match 'trade sell chokepoint blocks non-red' $tradeActions 'native price color is not red'
Require-Match 'trade sell invokes native sell action seller-first' $tradeActions 'TryInvokeSellItemsActionSell'
Require-Match 'trade sell reads town gold at face value' $tradeActions 'ReadTownGold'
Require-Match 'trade sell records proven sell iteration' $tradeActions 'RecordProvenTradeIteration\(result, "sell"\)'
Require-Match 'trade sell never exceeds town gold' $tradeActions 'town gold '
Require-Match 'town trade pass evaluates goods' $townTrade 'ItemTypeEnum\.Goods'
Require-Match 'town trade pass uses red price rule' $townTrade 'TradeProfitColorPolicy\.IsRedPrice'
Require-Match 'town trade pass sells through chokepoint' $townTrade 'MapTradeTradeActionReflection\.TryExecuteSell'
Require-Match 'town trade pass takes town gold before and after' $townTrade 'TownGoldBefore'
Require-Match 'loop runs town trade pass on town visit' $loop 'RunTownTradePassForVisit'
Require-Match 'loop trade pass helper calls trade service' $loop 'TownTradeService\.TryRunTownTradePass'
Require-Match 'loop report carries trade rule' $loop 'tradeRule'
Require-Match 'loop report lists trades' $loop '\\"trades\\"'
Require-Match 'ladder starts at 5k' $ladder 'FloorTarget = 5000'
Require-Match 'ladder second target 10k' $ladder 'SecondTarget = 10000'
Require-Match 'ladder steps by 10k from 20k' $ladder 'SteppedBaseTarget = 20000'
Require-Match 'ladder step 10k' $ladder 'Step = 10000'
Require-Match 'ladder selects target for town funds' $ladder 'SelectTargetForTownFunds'
Require-Match 'ladder selects red target' $ladder 'SelectRedTarget'
Require-Match 'ladder names weapons' $ladder 'WeaponName'
Require-Match 'valuation service reads native item value' $valuation 'ReadNativeValue'
Require-Match 'valuation service reads native town sell quote' $valuation 'GetItemPrice'
Require-Match 'valuation service has native baseline quote' $valuation 'ReadBaselineSellPrice'
Require-Match 'valuation service states non-trade penalty' $valuation '1\.5 \+ max\(0, tierf - 1\) \* 0\.25'
Require-Match 'recipe economics builds native preview item' $economics 'Crafting\.GenerateItem'
Require-Match 'recipe economics reads settlement sale quote' $economics 'WeaponValuationService\.Describe'
Require-Match 'forge advisor uses settlement sell price for net profit' $advisor 'EstimatedSellPrice'
Require-Match 'ladder title shows settlement sell quote' $ladder 'Sells '
Require-Match 'ladder service records crafted settlement sell price' $ladderService 'lastCraftedSellPrice'
Require-Match 'town trade gates ladder on actual sell quote' $townTrade 'sellPrice > townGold'
$comparison = Get-Text 'src/BlacksmithGuild/Forge/WeaponSellComparisonService.cs'
Require-Match 'comparison service exposes native console command' $comparison 'CommandLineArgumentFunction\("weapon_sell", "tbg"\)'
Require-Match 'comparison service reads every town quote' $comparison 'Town\.AllTowns'
Require-Match 'comparison service uses native settlement sell quote' $comparison 'ReadSettlementSellPrice'
Require-Match 'comparison service uses native worth' $comparison 'ReadNativeValue'
Require-Match 'comparison service records town gold and affordability' $comparison 'CanAfford'
Require-Match 'comparison service reports distance and hostile state' $comparison 'Distance'
Require-Match 'comparison service writes report file' $comparison 'BlacksmithGuild_WeaponSellComparison\.json'
Require-Match 'native console transport routes weapon comparison' (Get-Text 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs') 'WeaponSellComparisonService\.TryRunConsoleCommand'
Require-Match 'entry script maps weapon-sell action' $entry "'weapon-sell' \{ Invoke-SmithingWeaponSell \}"
Require-Match 'entry script sends tbg.weapon_sell' $entry 'tbg\.weapon_sell'
$highValueContract = Get-Text '.tbg/workflows/blacksmithing-high-value-specifications.contract.json'
Require-Match 'high value contract schema' $highValueContract 'tbg\.blacksmithing-high-value-specifications\.contract\.v1'
Require-Match 'entry script maps specs action' $entry "'specs' \{ Invoke-SmithingHighValueSpecs \}"
Require-Match 'entry script sends tbg.high_value_specs' $entry 'tbg\.high_value_specs'
Require-Match 'native console transport routes high value specs' (Get-Text 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs') 'HighValueSpecificationService\.TryRunConsoleCommand'
Require-Match 'order search reuses codified high value specs' (Get-Text 'src/BlacksmithGuild/Forge/CraftingOrderService.cs') 'HighValueSpecificationService\.BuildSeedCandidates'
Require-Match 'ladder search reuses codified high value specs' $ladderService 'HighValueSpecificationService\.BuildSeedCandidates'
Require-Match 'valuation doc describes comparison command' $valuationDoc 'tbg\.weapon_sell'
Require-Match 'valuation doc describes comparison report' $valuationDoc 'BlacksmithGuild_WeaponSellComparison\.json'
if ($townTrade -notmatch 'ladderTarget > townGold') { Add-Pass 'town trade never gates ladder on nominal base target' } else { Add-Failure 'town trade never gates ladder on nominal base target' }
Require-Match 'valuation doc states native value formula' $valuationDoc '2\.75\^clamp\(tierf'
Require-Match 'valuation doc states settlement sell formula' $valuationDoc 'floor\(Value \* BasePriceFactor / \(1 \+ TradePenalty\)\)'
Require-Match 'valuation doc states town price factor range' $valuationDoc '0\.8'
Require-Match 'valuation doc states weapon sell penalty' $valuationDoc '1\.5 \+ max\(0, tierf - 1\) \* 0\.25'

# Resupply buys every smeltable weapon incl. daggers, javelins and thrown/ranged column, all tiers.
Require-Match 'scanner accepts thrown/ranged column weapons' $scanner 'ItemTypeEnum\.Thrown'
Require-Match 'scanner guards smeltable weapon design' $scanner 'HasSmeltableWeaponDesign'
Require-Match 'smelt api guards weapon design before native smelt' $smeltApi 'HasSmeltableWeaponDesign'
Require-Match 'smelt tier bound covers all weapon tiers' $configSource 'SmithingSmeltMaxWeaponTier = 5'
Require-Match 'resupply reports template and item type' $resupply 'TemplateId = ReadTemplateId\(item\)'

# Research focus order: daggers -> pikes -> javelins -> two-handed weapons -> polearms -> rest.
$researchOrderMatch = [regex]::Match($orderService, 'ResearchTemplateOrder = new string\[\]\s*\{(?<body>.*?)\}', 'Singleline')
if ($researchOrderMatch.Success) {
    $ro = $researchOrderMatch.Groups['body'].Value
    $idxDagger = $ro.IndexOf('DaggerTemplateId')
    $idxPike = $ro.IndexOf('"Pike"')
    $idxJavelin = $ro.IndexOf('"Javelin"')
    $idx2HSword = $ro.IndexOf('"TwoHandedSword"')
    $idx2HAxe = $ro.IndexOf('"TwoHandedAxe"')
    $idx2HMace = $ro.IndexOf('"TwoHandedMace"')
    $idx2HPolearm = $ro.IndexOf('"TwoHandedPolearm"')
    $idxRest = $ro.IndexOf('"OneHandedSword"')
    if ($idxDagger -ge 0 -and $idxPike -gt $idxDagger -and $idxJavelin -gt $idxPike -and $idx2HSword -gt $idxJavelin -and $idx2HAxe -gt $idx2HSword -and $idx2HMace -gt $idx2HAxe -and $idx2HPolearm -gt $idx2HMace -and $idxRest -gt $idx2HPolearm) { Add-Pass 'research order daggers, pikes, javelins, two-handed, polearms, rest' } else { Add-Failure 'research order daggers, pikes, javelins, two-handed, polearms, rest' }
} else { Add-Failure 'research order list present' }
Require-Match 'order service exposes research focus template' $orderService 'GetResearchFocusTemplateId'

# Loop order completion uses any satisfiable friendly-town dagger order and the loop source.
Require-Match 'order service caches satisfiable dagger target' $orderService 'GetSatisfiableDaggerTarget'
Require-Match 'order service enumerates dagger order candidates' $orderService 'EnumerateDaggerOrderCandidates'
Require-Match 'order service loop completion uses loop source' $orderService 'WriteReport\("loop-complete", orderSource'
Require-Match 'order service research uses loop source' $orderService 'WriteReport\("loop-research", source'
Require-Match 'loop tracks order travel separately from resupply' $loop '_orderTravelActive'
Require-Match 'autopilot report signature factored' $autopilot 'ComputeSignature\(\)'
if ($autopilot -notmatch 'ReadInt\(' -and $autopilot -notmatch 'WriteReport\(force') { Add-Pass 'autopilot dead code removed' } else { Add-Failure 'autopilot dead code removed' }
Require-Match 'doc states trading lifecycle' $doc 'Trading lifecycle in the town traversal loop'
Require-Match 'doc states native red price rule' $doc 'HighProfit'
Require-Match 'doc states named weapon price ladder' $doc 'Named weapon price ladder'
Require-Match 'doc states resupply buys thrown column' $doc 'thrown/ranged column'
Require-Match 'doc states research focus order' $doc 'Pike'
Require-Match 'agents contract states trading is red-price only' (Get-Text 'AGENTS.md') 'Trading lifecycle'

# Strangler provenance: one in-game toggle for the whole life cycle; besieged towns are never targets.
$townGuard = Get-Text 'src/BlacksmithGuild/DevTools/TownTargetGuard.cs'
Require-Match 'town target guard checks siege state' $townGuard 'IsUnderSiege'
Require-Match 'town target guard checks siege event' $townGuard 'SiegeEvent'
Require-Match 'loop skips besieged towns' $loop 'TownTargetGuard\.IsBesieged'
Require-Match 'resupply skips besieged towns' $resupply 'TownTargetGuard\.IsBesieged'
Require-Match 'order service skips besieged towns' $orderService 'TownTargetGuard\.IsBesieged'
Require-Match 'loop throttles order travel' $loop 'OrderTravelCooldownElapsed'
Require-Match 'loop tracks last order travel time' $loop '_orderTravelLastUtc'
Require-Match 'town guard leaves siege arrival menu' $townGuard 'TryDismissSiegeArrivalMenu'
Require-Match 'town guard uses native leave option' $townGuard 'GetVirtualMenuOptionIsLeave'
Require-Match 'town guard picks defender side for war response' $townGuard 'TryChooseDefenderSide'
Require-Match 'loop leaves siege arrival menu in code' $loop 'LeaveSiegeArrivalMenuInLoop'
Require-Match 'loop checks siege arrival menu' $loop 'TownTargetGuard\.IsSiegeArrivalMenu'
Require-Match 'autopilot accepts siege arrival menu as safe surface' (Get-Text 'src/BlacksmithGuild/Smithing/BlacksmithingAutopilotService.cs') 'TownTargetGuard\.IsSiegeArrivalMenu'
Require-Match 'loop exposes native console toggle' $loop 'CommandLineArgumentFunction\("blacksmithing_loop", "tbg"\)'
Require-Match 'loop console toggle turns on' $loop 'StartLoopNow\(NativeConsoleToggleCommand\)'
Require-Match 'loop console toggle turns off' $loop 'AbortNow\(NativeConsoleToggleCommand\)'
Require-Match 'doc states native console toggle' $doc 'tbg\.blacksmithing_loop'
Require-Match 'doc states besieged town rule' $doc 'Besieged towns are never targets'
Require-Match 'town guard checks looted village state' $townGuard 'VillageStates\.Looted'
Require-Match 'town guard checks raided settlement state' $townGuard 'IsRaided'
Require-Match 'town guard checks looted village menu' $townGuard 'IsLootedVillageMenu'
Require-Match 'town guard leaves looted village menu' $townGuard 'TryDismissLootedVillageMenu'
Require-Match 'circuit skips looted villages' (Get-Text 'src/BlacksmithGuild/MapTrade/KingdomTradeCircuitService.cs') 'TownTargetGuard\.IsLootedOrRaided'
Require-Match 'loop blocks looted travel targets' $loop 'TownTargetGuard\.IsLootedOrRaided'
Require-Match 'loop leaves looted village menu in code' $loop 'LeaveLootedVillageMenuInLoop'
Require-Match 'loop checks looted village menu' $loop 'TownTargetGuard\.IsLootedVillageMenu'
Require-Match 'autopilot accepts looted village menu as safe surface' $autopilot 'TownTargetGuard\.IsLootedVillageMenu'
Require-Match 'auto travel blocks looted village destinations' $autoTravelSource 'TownTargetGuard\.IsLootedOrRaided'
Require-Match 'doc states looted village rule' $doc 'Looted villages are never targets'
Require-Match 'doc states strangler provenance' $doc 'Strangler provenance'
Require-Match 'taxonomy states strangler provenance' (Get-Text 'docs/conventions/strangler-decision-taxonomy.md') 'Strangler provenance'
Require-Match 'agents contract states in-game toggle' (Get-Text 'AGENTS.md') 'tbg\.blacksmithing_loop'
if ($contract) {
    if ($contract.lootedVillageRule -and [string]$contract.lootedVillageRule.menuId -eq 'village_looted' -and @($contract.lootedVillageRule.skipLootedVillagesIn).Count -ge 5) { Add-Pass 'contract defines looted village rule' } else { Add-Failure 'contract defines looted village rule' }
    if ($contract.lootedVillageRule.arrivalMenuHandling -and @($contract.lootedVillageRule.arrivalMenuHandling.leaveEnforcedIn).Count -ge 3) { Add-Pass 'contract defines looted village arrival menu handling' } else { Add-Failure 'contract defines looted village arrival menu handling' }
    if ($contract.besiegedTownRule -and [string]$contract.besiegedTownRule.siegeMenuId -eq 'join_siege_event' -and @($contract.besiegedTownRule.skipBesiegedTownsIn).Count -ge 5) { Add-Pass 'contract defines besieged town rule' } else { Add-Failure 'contract defines besieged town rule' }
    if ($contract.besiegedTownRule.arrivalMenuHandling -and @($contract.besiegedTownRule.arrivalMenuHandling.leaveEnforcedIn).Count -ge 3) { Add-Pass 'contract defines siege arrival menu handling' } else { Add-Failure 'contract defines siege arrival menu handling' }
    if ($contract.singleEntryPoint -and [string]$contract.singleEntryPoint.nativeConsoleToggle -match 'tbg\.blacksmithing_loop' -and [string]$contract.singleEntryPoint.hotkeyStart -eq 'Ctrl+Alt+J' -and [string]$contract.singleEntryPoint.hotkeyStop -eq 'Ctrl+Alt+K') { Add-Pass 'contract defines in-game loop toggle entry points' } else { Add-Failure 'contract defines in-game loop toggle entry points' }
    if ($contract.continuationRules -and $contract.continuationRules.toggles -and [string]$contract.continuationRules.toggles.nativeConsole -match 'tbg\.blacksmithing_loop') { Add-Pass 'contract defines continuation toggles' } else { Add-Failure 'contract defines continuation toggles' }
}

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
