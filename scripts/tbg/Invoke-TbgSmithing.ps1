#!/usr/bin/env pwsh
# Single entry point for blacksmithing and blacksmith stamina management.
# Every agent, harness and lifecycle must go through Smithing.cmd (this script).
# Game-session effects pass the interop gate first (lifecycle blacksmithing-stamina,
# primitive BLACKSMITHING_LOOP, entryPoint Smithing.cmd).
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Action = 'start',
    [Parameter(Position = 1)][string]$Value = '',
    [switch]$NoWait,
    [int]$TimeoutSec = 60
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$EntryPoint = 'Smithing.cmd'

function Write-Usage {
    @(
        'Smithing.cmd - single entry point for blacksmithing and blacksmith stamina management',
        '',
        'Usage:',
        '  Smithing.cmd start     Start the blacksmithing stamina loop (RunBlacksmithingLoopNow)',
        '  Smithing.cmd abort     Abort the blacksmithing stamina loop (AbortBlacksmithingLoopNow)',
        '  Smithing.cmd status    Read the loop report (BlacksmithGuild_BlacksmithingLoop.json)',
        '  Smithing.cmd mode auto|tandem|toggle|status  Switch lifecycle mode: tandem (default)',
        '                         tandem is natural operator-driven travel; auto may request auto-travel',
        '  Smithing.cmd auto-travel on|off|toggle|status  Auto-travel setting (default off); every auto-travel trip still asks in the center prompt',
        '  Smithing.cmd plan      Plan blacksmithing steps (PlanBlacksmithingNow, read-only)',
        '  Smithing.cmd run       Run one bounded smithing pass (RunBlacksmithingNow)',
        '  Smithing.cmd measure   Measure stamina recovery in town (MeasureStaminaRegenNow)',
        '  Smithing.cmd authorship Read item authorship and hero quality of work (BlacksmithGuild_BlacksmithItemAuthorship.json)',
        '  Smithing.cmd orders    Inspect crafting orders and the gang leader dagger mission (InspectCraftingOrdersNow)',
        '  Smithing.cmd complete-order  Craft and deliver the best dagger for the gang leader order (CompleteDaggerOrderNow)',
        '  Smithing.cmd research  Craft daggers from the best unlocked parts and smelt them to unlock locked dagger parts (ResearchDaggerPartsNow)',
        '  Smithing.cmd ladder    Forge the next named weapon price ladder target (ForgeNamedLadderNow): 3k, 5k, 10k, 20k, 30k, +10k',
        '  Smithing.cmd weapon-sell [item]  Compare a crafted weapon native Worth and town sale quotes (read-only, tbg.weapon_sell)',
        '  Smithing.cmd specs [maxEvaluations] [topCount]  Sample every weapon template, piece combination and Size slider for the most expensive specifications (read-only, tbg.high_value_specs; writes BlacksmithGuild_HighValueSpecifications.json and updates the repo catalog)',
        '  Smithing.cmd circuit   Buy needed village/town trade circuit goods here (RunKingdomTradeCircuitNow)',
        '  Smithing.cmd caravans  Dispatch player caravans from owned safe towns deep in the kingdom (DispatchKingdomCaravansNow)',
        '  Smithing.cmd doctrine  Read the blacksmithing design and naming doctrine (sliders, part choice, pre-Done semantic naming)',
        '',
        'Loop rules (enforced in code):',
        '  - Currency management comes first: when no smeltable weapons exist, travel to the next',
        '    town and buy the most expensive affordable weapons (gold floor respected).',
        '  - Lowest-skill smiths do the grunt work: refine hardwood into charcoal (automatic',
        '    multi-click refinement) and smelt the most expensive weapons first; that levels them up.',
        '  - Spend every usable point of stamina down to the stamina lock before waiting.',
        '  - Wait until the earliest smith reaches 100% stamina; stop the wait at once.',
        '  - Lifecycle mode: tandem (default) auto-iterates at settlements the operator visits and',
        '    never auto-travels; natural map travel is the default. Auto mode may request auto-travel',
        '    only through the center trait-style prompt. Both modes pause on operator input and resume after 3000 ms idle.',
        '  - Stop the wait at once when a companion returns from a mission with usable stamina.',
        '  - No teleport. Auto-travel (native map travel) starts only when the auto-travel setting is on',
        '    (default off) and the operator answers yes to the center prompt; decline waits for natural travel.',
        '  - The newest unlocked parts research and unlock new parts; order crafting picks parts by order stats, not by newest.',
        '  - Every crafted weapon gets a semantic metadata title BEFORE the craft finishes (before Done), built by ForgeDesignDoctrine.',
        '  - Every smithed weapon title ends with " forged by <Hero Name> (Smithing <level>)".',
        '  - Each hero''s quality of work is logged over time in',
        '    BlacksmithGuild_BlacksmithItemAuthorshipLog.jsonl and summarized in the authorship report.',
        '  - All game-session effects pass Invoke-InteropGate.cmd first.',
        '',
        'Options: -NoWait (do not wait for command ACK), -TimeoutSec <n> (default 60)'
    ) -join "`n"
}

function Invoke-InteropGateForSmithing {
    param([string]$Primitive)
    $gateScript = Join-Path $PSScriptRoot 'Invoke-TbgInteropGate.ps1'
    $request = [ordered]@{
        schema     = 'tbg.interop-gate.request/v1'
        lifecycle  = 'blacksmithing-stamina'
        primitive  = $Primitive
        entryPoint = $EntryPoint
    } | ConvertTo-Json -Depth 4 -Compress
    $output = & pwsh -NoProfile -ExecutionPolicy Bypass -File $gateScript -RequestJson $request 2>&1
    $gateExit = $LASTEXITCODE
    $raw = ($output | Out-String).Trim()
    if ([string]::IsNullOrWhiteSpace($raw)) {
        [Console]::Error.WriteLine("Smithing.cmd: interop gate returned no decision (exit $gateExit).")
        exit 2
    }
    try {
        $decision = $raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        [Console]::Error.WriteLine("Smithing.cmd: interop gate decision could not be parsed: $raw")
        exit 2
    }
    if ($gateExit -ne 0) {
        Write-Output $raw
        exit $gateExit
    }
    if ($decision.allowed -ne $true) {
        Write-Output ("Smithing.cmd: gate yield state={0} yield={1}; no command sent. Re-run after the operator is idle 3000 ms." -f [string]$decision.state, [string]$decision.yield)
        exit 0
    }
    return $decision
}

function Send-SmithingCommand {
    param([string]$CommandName, [string]$Primitive)
    $configuration = Invoke-InteropGateForSmithing -Primitive $Primitive
    $forge = Join-Path $RepoRoot 'forge.ps1'
    $forgeArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $forge, '-Command', $CommandName, '-TimeoutSec', [string]$TimeoutSec)
    if (-not $NoWait) { $forgeArgs += '-Wait' }
    & pwsh @forgeArgs
    exit $LASTEXITCODE
}

function Set-SmithingLifecycleMode {
    . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
    $root = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $path = Join-Path $root 'BlacksmithGuild_LifecycleMode.json'
    $current = 'tandem'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            $existing = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -ErrorAction Stop
            $explicit = $false
            if ($null -ne $existing.PSObject.Properties['explicitAutoTraverse']) { $explicit = [bool]$existing.explicitAutoTraverse }
            if ([string]$existing.mode -eq 'auto' -and $explicit) { $current = 'auto' }
            else { $current = 'tandem' }
        } catch { }
    }
    $requested = $Value.Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($requested) -or $requested -eq 'status') {
        $rule = if ($current -eq 'tandem') {
            'tandem (default): natural operator-driven map travel; auto-iterate trade, resupply and smithing at settlements the operator visits; never auto-travel; pause on operator input and wait for idle'
        } else {
            'auto-traverse: requests auto-travel only through the center trait-style prompt, and only when the auto-travel setting is explicitly on (default off) and the operator answers yes; otherwise waits for natural operator travel; no teleport; pause on operator input and wait for idle'
        }
        [ordered]@{ report = $path; lifecycleMode = $current; modeRule = $rule } | ConvertTo-Json -Depth 4
        exit 0
    }
    if ($requested -eq 'toggle') {
        $requested = if ($current -eq 'tandem') { 'auto' } else { 'tandem' }
    }
    if ($requested -eq 'auto-traverse' -or $requested -eq 'auto_traverse' -or $requested -eq 'absent') { $requested = 'auto' }
    if ($requested -eq 'present') { $requested = 'tandem' }
    if ($requested -ne 'auto' -and $requested -ne 'tandem') {
        [Console]::Error.WriteLine("Smithing.cmd: unknown mode '$Value'. Use auto, tandem, toggle or status.")
        exit 1
    }
    $payload = [ordered]@{
        schema = 'tbg.lifecycle-mode/v1'
        mode = $requested
        explicitAutoTraverse = ($requested -eq 'auto')
        updatedUtc = [DateTime]::UtcNow.ToString('o')
    } | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($path, $payload + "`n", [Text.UTF8Encoding]::new($false))
    $rule = if ($requested -eq 'tandem') {
        'tandem (default): natural operator-driven map travel; auto-iterate trade, resupply and smithing at settlements the operator visits; never auto-travel; pause on operator input and wait for idle'
    } else {
        'auto-traverse: requests auto-travel only through the center trait-style prompt, and only when the auto-travel setting is explicitly on (default off) and the operator answers yes; otherwise waits for natural operator travel; no teleport; pause on operator input and wait for idle'
    }
    [ordered]@{ report = $path; lifecycleMode = $requested; modeRule = $rule } | ConvertTo-Json -Depth 4
    exit 0
}

function Set-SmithingAutoTravel {
    . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
    $root = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $path = Join-Path $root 'BlacksmithGuild_AutoTravel.json'
    $enabled = $false
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            $existing = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -ErrorAction Stop
            if ($null -ne $existing.PSObject.Properties['enabled']) { $enabled = [bool]$existing.enabled }
        } catch { }
    }
    $requested = $Value.Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($requested) -or $requested -eq 'status') {
        [ordered]@{
            report = $path
            autoTravelEnabled = $enabled
            defaultEnabled = $false
            rule = 'natural map travel is the default; auto-travel starts only when this setting is explicitly on (default off) and the operator answers yes to the center trait-style prompt; no teleport'
        } | ConvertTo-Json -Depth 4
        exit 0
    }
    if ($requested -eq 'toggle') {
        $enabled = -not $enabled
    } elseif ($requested -eq 'on' -or $requested -eq 'yes' -or $requested -eq 'true' -or $requested -eq '1') {
        $enabled = $true
    } elseif ($requested -eq 'off' -or $requested -eq 'no' -or $requested -eq 'false' -or $requested -eq '0') {
        $enabled = $false
    } else {
        [Console]::Error.WriteLine("Smithing.cmd: unknown auto-travel value '$Value'. Use on, off, toggle or status.")
        exit 1
    }
    $payload = [ordered]@{
        schema = 'tbg.auto-travel/v1'
        enabled = $enabled
        updatedUtc = [DateTime]::UtcNow.ToString('o')
    } | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($path, $payload + "`n", [Text.UTF8Encoding]::new($false))
    [ordered]@{
        report = $path
        autoTravelEnabled = $enabled
        rule = if ($enabled) {
            'on (explicit opt-in): auto-travel still asks in the center trait-style prompt and runs only after an affirmative answer; no teleport'
        } else {
            'off: all travel is natural/operator-driven; auto-travel requests are left to the operator'
        }
    } | ConvertTo-Json -Depth 4
    exit 0
}

function Show-SmithingStatus {
    . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
    $root = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $reportPath = Join-Path $root 'BlacksmithGuild_BlacksmithingLoop.json'
    if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
        Write-Output "No loop report found at $reportPath"
        exit 1
    }
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    function Get-ReportValue([object]$Obj, [string]$Name) {
        if ($null -eq $Obj) { return $null }
        $property = $Obj.PSObject.Properties[$Name]
        if ($null -eq $property) { return $null }
        return $property.Value
    }
    $resupplies = Get-ReportValue $report 'resupplies'
    $travels = Get-ReportValue $report 'travels'
    $authorship = Get-ReportValue $report 'authorship'
    [ordered]@{
        report         = $reportPath
        generatedUtc   = $report.generatedUtc
        status         = $report.status
        phase          = $report.phase
        lifecycleMode  = Get-ReportValue $report 'lifecycleMode'
        autoTravelConsent = Get-ReportValue $report 'autoTravelConsent'
        operatorPaused = Get-ReportValue $report 'operatorPaused'
        operatorPauseReason = Get-ReportValue $report 'operatorPauseReason'
        detail         = $report.detail
        settlement     = $report.settlement
        targetSettlement = $report.targetSettlement
        cycles         = $report.cycles
        totalActions   = $report.totalActions
        waitCount      = $report.waitCount
        lastRun        = $report.lastRun
        autopilot      = Get-ReportValue $report 'autopilot'
        resupplyCount  = if ($null -ne $resupplies) { @($resupplies).Count } else { 0 }
        travelCount    = if ($null -ne $travels) { @($travels).Count } else { 0 }
        authorship     = $authorship
    } | ConvertTo-Json -Depth 6
    exit 0
}

function Show-SmithingAuthorship {
    . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
    $root = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $reportPath = Join-Path $root 'BlacksmithGuild_BlacksmithItemAuthorship.json'
    if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
        Write-Output "No item authorship report found at $reportPath"
        exit 1
    }
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    [ordered]@{
        report            = $reportPath
        generatedUtc      = $report.generatedUtc
        patchApplied      = $report.patchApplied
        titleRule         = $report.titleRule
        ledgerFile        = $report.ledgerFile
        totalAuthoredItems = $report.totalAuthoredItems
        heroCount         = $report.heroCount
        heroes            = @($report.heroes | ForEach-Object {
            [ordered]@{
                hero               = $_.hero
                itemsCrafted       = $_.itemsCrafted
                latestQuality      = $_.latestQuality
                averageQualityRank = $_.averageQualityRank
                bestQuality        = $_.bestQuality
                qualityTrend       = $_.qualityTrend
                qualityRankDelta   = $_.qualityRankDelta
            }
        })
        craftedInInventory = @($report.craftedInInventory | ForEach-Object {
            [ordered]@{
                itemId            = $_.itemId
                itemTitle         = $_.itemTitle
                hasAuthorshipTitle = $_.hasAuthorshipTitle
                makerFromLedger   = $_.makerFromLedger
            }
        })
    } | ConvertTo-Json -Depth 6
    exit 0
}

function Invoke-SmithingWeaponSell {
    $null = Invoke-InteropGateForSmithing -Primitive 'READ_ONLY'
    . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
    . (Join-Path $PSScriptRoot 'TbgNativeConsoleTransport.ps1')
    $root = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $command = 'tbg.weapon_sell'
    if (-not [string]::IsNullOrWhiteSpace($Value)) { $command += ' ' + $Value.Trim() }
    try {
        $result = Send-TbgNativeConsoleBackend -Commands @($command) -Source 'Smithing.cmd weapon-sell' -BannerlordRoot $root -RepoRoot $RepoRoot -TimeoutSec $TimeoutSec -ResultGraceSec 15
        $printed = $false
        foreach ($entry in @($result.commands)) {
            if ($null -ne $entry -and -not [string]::IsNullOrWhiteSpace([string]$entry.output)) {
                Write-Output ([string]$entry.output)
                $printed = $true
            }
        }
        if (-not $printed) { Write-Output ([string]$result.detail) }
        exit 0
    }
    catch {
        [Console]::Error.WriteLine("Smithing.cmd: weapon-sell failed: $($_.Exception.Message)")
        exit 1
    }
}

function Invoke-SmithingHighValueSpecs {
    $null = Invoke-InteropGateForSmithing -Primitive 'READ_ONLY'
    . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
    . (Join-Path $PSScriptRoot 'TbgNativeConsoleTransport.ps1')
    $root = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $command = 'tbg.high_value_specs'
    if (-not [string]::IsNullOrWhiteSpace($Value)) { $command += ' ' + $Value.Trim() }
    $scanTimeout = [Math]::Max($TimeoutSec, 180)
    try {
        $result = Send-TbgNativeConsoleBackend -Commands @($command) -Source 'Smithing.cmd specs' -BannerlordRoot $root -RepoRoot $RepoRoot -TimeoutSec $scanTimeout -ResultGraceSec 20
        $printed = $false
        foreach ($entry in @($result.commands)) {
            if ($null -ne $entry -and -not [string]::IsNullOrWhiteSpace([string]$entry.output)) {
                Write-Output ([string]$entry.output)
                $printed = $true
            }
        }
        if (-not $printed) { Write-Output ([string]$result.detail) }
        $reportPath = Join-Path $root 'BlacksmithGuild_HighValueSpecifications.json'
        $repoCatalog = Join-Path $RepoRoot '.tbg/workflows/blacksmithing-high-value-specifications.catalog.json'
        if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
            Copy-Item -LiteralPath $reportPath -Destination $repoCatalog -Force
            Write-Output "Codified catalog updated: $repoCatalog"
        }
        exit 0
    }
    catch {
        [Console]::Error.WriteLine("Smithing.cmd: specs failed: $($_.Exception.Message)")
        exit 1
    }
}

function Show-SmithingDoctrine {
    $contractPath = Join-Path $RepoRoot '.tbg/workflows/blacksmithing-design-doctrine.contract.json'
    if (-not (Test-Path -LiteralPath $contractPath -PathType Leaf)) {
        Write-Output "No blacksmithing design doctrine found at $contractPath"
        exit 1
    }
    $contract = Get-Content -LiteralPath $contractPath -Raw | ConvertFrom-Json -ErrorAction Stop
    [ordered]@{
        contract         = $contractPath
        id               = $contract.id
        schema           = $contract.schema
        singleEntryPoint = $contract.singleEntryPoint
        designRules      = $contract.designRules
        namingRules      = $contract.namingRules
        uiComputerUseRules = $contract.uiComputerUseRules
        provenance       = $contract.provenance
        proofBoundary    = $contract.proofBoundary
    } | ConvertTo-Json -Depth 10
    exit 0
}

function Show-SmithingOrders {
    . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
    $root = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $reportPath = Join-Path $root 'BlacksmithGuild_CraftingOrders.json'
    if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
        Write-Output "No crafting orders report found at $reportPath"
        exit 1
    }
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    [ordered]@{
        report       = $reportPath
        generatedUtc = $report.generatedUtc
        mode         = $report.mode
        detail       = $report.detail
        daggerMission = $report.daggerMission
        orders       = @($report.orders | ForEach-Object {
            [ordered]@{
                town = $_.town
                template = $_.template
                owner = $_.owner
                occupation = $_.occupation
                isCustomQuestOrder = $_.isCustomQuestOrder
                orderDifficulty = $_.orderDifficulty
                baseGoldReward = $_.baseGoldReward
            }
        })
        deliveries   = @($report.deliveries | ForEach-Object {
            [ordered]@{
                town = $_.town
                client = $_.client
                title = $_.title
                smith = $_.smith
                smithLevel = $_.smithLevel
                satisfied = $_.satisfied
                rewardGold = $_.rewardGold
            }
        })
    } | ConvertTo-Json -Depth 6
    exit 0
}

$key = $Action.Trim().ToLowerInvariant()
switch ($key) {
    'start' { Send-SmithingCommand -CommandName 'RunBlacksmithingLoopNow' -Primitive 'BLACKSMITHING_LOOP' }
    'loop' { Send-SmithingCommand -CommandName 'RunBlacksmithingLoopNow' -Primitive 'BLACKSMITHING_LOOP' }
    'abort' { Send-SmithingCommand -CommandName 'AbortBlacksmithingLoopNow' -Primitive 'BLACKSMITHING_LOOP' }
    'stop' { Send-SmithingCommand -CommandName 'AbortBlacksmithingLoopNow' -Primitive 'BLACKSMITHING_LOOP' }
    'plan' { Send-SmithingCommand -CommandName 'PlanBlacksmithingNow' -Primitive 'READ_ONLY' }
    'run' { Send-SmithingCommand -CommandName 'RunBlacksmithingNow' -Primitive 'BLACKSMITHING_LOOP' }
    'measure' { Send-SmithingCommand -CommandName 'MeasureStaminaRegenNow' -Primitive 'BLACKSMITHING_LOOP' }
    'status' { Show-SmithingStatus }
    'mode' { Set-SmithingLifecycleMode }
    'auto-travel' { Set-SmithingAutoTravel }
    'autotravel' { Set-SmithingAutoTravel }
    'authorship' { Show-SmithingAuthorship }
    'orders' { Show-SmithingOrders }
    'order-inspect' { Send-SmithingCommand -CommandName 'InspectCraftingOrdersNow' -Primitive 'READ_ONLY' }
    'complete-order' { Send-SmithingCommand -CommandName 'CompleteDaggerOrderNow' -Primitive 'BLACKSMITHING_LOOP' }
    'dagger' { Send-SmithingCommand -CommandName 'CompleteDaggerOrderNow' -Primitive 'BLACKSMITHING_LOOP' }
    'research' { Send-SmithingCommand -CommandName 'ResearchDaggerPartsNow' -Primitive 'BLACKSMITHING_LOOP' }
    'unlock-parts' { Send-SmithingCommand -CommandName 'ResearchDaggerPartsNow' -Primitive 'BLACKSMITHING_LOOP' }
    'ladder' { Send-SmithingCommand -CommandName 'ForgeNamedLadderNow' -Primitive 'BLACKSMITHING_LOOP' }
    'weapon-sell' { Invoke-SmithingWeaponSell }
    'weaponsell' { Invoke-SmithingWeaponSell }
    'specs' { Invoke-SmithingHighValueSpecs }
    'high-value-specs' { Invoke-SmithingHighValueSpecs }
    'specifications' { Invoke-SmithingHighValueSpecs }
    'circuit' { Send-SmithingCommand -CommandName 'RunKingdomTradeCircuitNow' -Primitive 'BLACKSMITHING_LOOP' }
    'caravans' { Send-SmithingCommand -CommandName 'DispatchKingdomCaravansNow' -Primitive 'BLACKSMITHING_LOOP' }
    'doctrine' { Show-SmithingDoctrine }
    'design-doctrine' { Show-SmithingDoctrine }
    'help' { Write-Output (Write-Usage); exit 0 }
    '-h' { Write-Output (Write-Usage); exit 0 }
    '--help' { Write-Output (Write-Usage); exit 0 }
    default {
        [Console]::Error.WriteLine("Smithing.cmd: unknown action '$Action'. Run 'Smithing.cmd help'.")
        exit 1
    }
}
