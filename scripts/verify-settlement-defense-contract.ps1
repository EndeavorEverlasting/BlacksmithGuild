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

Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'tbg.replenish_cavalry'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'tbg.replenish_all'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'CommandLineFunctionality.CommandLineArgumentFunction("auto_garrison", "tbg")'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'CommandLineFunctionality.CommandLineArgumentFunction("replenish_cavalry", "tbg")'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'CommandLineFunctionality.CommandLineArgumentFunction("replenish_all", "tbg")'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'khuzait_khans_guard'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'CalculateGarrisonPartySizeLimit'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'settlement.Militia'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'GarrisonParty'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'AddToCounts'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'PartySizeLimit'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'BlacksmithGuild_SettlementDefense.json'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'OnSettlementOwnerChanged'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'OnDailyTick'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'SettlementDefenseService.IsDefenseCommand(name)'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'SettlementDefenseService.TryRunFromArguments(name, arguments'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'CampaignEvents.OnSettlementOwnerChangedEvent.AddNonSerializedListener'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'SettlementDefenseService.OnDailyTick()'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevToolsConfig.cs' -Pattern 'AutoGarrisonOwnedFiefs = true'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevToolsConfig.cs' -Pattern 'AutoReplenishCavalryOnConquest = true'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevToolsConfig.cs' -Pattern 'AutoReplenishCavalryOnDailyTick = false'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'OnPostReloadReady'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'OnCampaignTick'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'GetLastInputInfo'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'AddGarrisonParty'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'created garrison party'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'EnsureGarrisonParty'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'GarrisonPartyComponent.CreateGarrisonParty'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'attached existing garrison party'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/MapReadyHookFlags.cs' -Pattern 'SettlementDefense'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/CampaignMapReadyOrchestrator.cs' -Pattern 'SettlementDefense'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'SettlementDefenseService.OnCampaignTick'
Assert-Contains -Path 'src/BlacksmithGuild/SubModule.cs' -Pattern 'NextOperationHeartbeat'
Assert-Contains -Path 'scripts/tbg/TbgNativeConsoleTransport.ps1' -Pattern 'TimeoutSec = 60'
Assert-Contains -Path 'scripts/tbg/TbgNativeConsoleTransport.ps1' -Pattern 'Read-TbgConsoleResultFresh'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1' -Pattern 'Get-TbgAutoSafety'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1' -Pattern 'tbg.replenish_all'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1' -Pattern 'IdleMs = 3000'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1' -Pattern 'left-keep-menu-after-failure'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1' -Pattern 'failedSinceSuccess'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSettlementDefenseAutoFill.ps1' -Pattern 'Get-TbgAutoTriggerDecision'
Assert-Contains -Path 'scripts/tbg/Test-TbgSettlementDefenseAutoFillRetry.ps1' -Pattern 'returned-to-safe-after-unsafe'
Assert-Contains -Path 'scripts/forge-reload.ps1' -Pattern 'Invoke-TbgSettlementDefenseAutoFill.ps1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern '[switch]$AutoGarrison'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'tbg.replenish_cavalry'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'tbg.replenish_all'
Assert-Contains -Path 'Grant-TbgTrainer.cmd' -Pattern '-AutoGarrison'
Assert-Contains -Path 'docs/conventions/settlement-defense.md' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'tbg.auto_garrison'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'AutoGarrisonHotkeyCommand = "AutoGarrisonOwnedFiefs"'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevHotkeyHandler.cs' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevHotkeyHandler.cs' -Pattern 'Ctrl+Alt+E'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/BattleStartService.cs' -Pattern 'lead_assault'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/BattleStartService.cs' -Pattern 'StartBattleHotkey'
Assert-Contains -Path 'src/BlacksmithGuild/Deployment/AutoDeployFormationClasses.cs' -Pattern 'ExecuteBeginMission'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'PartySizeLimit'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/SettlementDefenseService.cs' -Pattern 'TrimGarrisonRoster'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevHotkeyHandler.cs' -Pattern 'SettlementDefenseService.AutoGarrisonHotkeyCommand'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'SettlementDefenseService.AutoGarrisonHotkeyCommand'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/CommandSurfaceService.cs' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandBus.cs' -Pattern 'case SettlementDefenseService.AutoGarrisonHotkeyCommand:'
Assert-Contains -Path 'docs/conventions/settlement-defense.md' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'README.md' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'docs/functionality-status.md' -Pattern 'Ctrl+Alt+A'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Ctrl+Alt+A'

$tokens = $null
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgTrainer.ps1'),
    [ref]$tokens,
    [ref]$errors)
Assert-True ($errors.Count -eq 0) 'trainer script parses without PowerShell syntax errors'

$validatorTokens = $null
$validatorErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $RepoRoot 'scripts/verify-settlement-defense-contract.ps1'),
    [ref]$validatorTokens,
    [ref]$validatorErrors)
Assert-True ($validatorErrors.Count -eq 0) 'validator parses without PowerShell syntax errors'

$contract = Get-Content -LiteralPath (Join-Path $RepoRoot '.tbg/workflows/settlement-defense.contract.json') -Raw | ConvertFrom-Json
Assert-True ([string]$contract.schema -eq 'tbg.settlement-defense/v1') 'contract schema'
Assert-True ([string]$contract.ruleId -eq 'TBG-SETTLEMENT-DEFENSE-001') 'contract rule id'
Assert-True ([string]$contract.mechanismClass -eq 'DETERMINISTIC_CODE') 'contract mechanism class'
Assert-True (@($contract.nativeConsoleCommands).Count -eq 3) 'contract native console command count'
Assert-True ([string]$contract.defaultTroop.id -eq 'khuzait_khans_guard') 'contract default troop id'
Assert-True ([string]$contract.resultFile -eq 'BlacksmithGuild_SettlementDefense.json') 'contract result file'
Assert-True (@($contract.invariants) -contains 'PARTY_ADD_ONLY_REMAINING_CAPACITY') 'contract party capacity invariant'
Assert-True (@($contract.invariants) -contains 'GARRISON_ADD_ONLY_DEFICIT') 'contract garrison deficit invariant'
Assert-True (@($contract.invariants) -contains 'GARRISON_FILLED_TO_FULL_LIMIT') 'contract full garrison invariant'
Assert-True (@($contract.invariants) -contains 'NEW_CAPTURE_GARRISON_PARTY_CREATED_IF_MISSING') 'contract new-capture garrison party invariant'
Assert-True (@($contract.invariants) -contains 'NEW_CAPTURE_GARRISON_PARTY_DIRECT_CREATION_FALLBACK') 'contract direct garrison creation fallback invariant'
Assert-True (@($contract.invariants) -contains 'WATCHER_RETRIES_AFTER_LEAVING_KEEP_MENU') 'contract watcher retry after keep menu invariant'
Assert-True ([string]$contract.garrisonRule.targetSource -match 'CalculateGarrisonPartySizeLimit') 'contract full garrison target source'
Assert-True ($contract.automaticHooks.defaultEnabled -eq $true) 'contract auto hooks enabled'
Assert-True ([string]$contract.automaticHooks.status -eq 'CODED_ENABLED') 'contract auto hooks coded enabled'
Assert-True ([int]$contract.transport.defaultTimeoutSec -ge 60) 'contract transport timeout is not the old 20s false timeout'
Assert-True (@($contract.invariants) -contains 'AUTO_FILL_POST_RELOAD_AND_CONQUEST_ON_SAFE_IDLE') 'contract auto fill safe-idle invariant'
Assert-True (@($contract.invariants) -contains 'STATUS_HEARTBEAT_FRESH_IN_SETTLEMENT_MENUS_AND_MISSIONS') 'contract fresh status heartbeat invariant'
Assert-True (@($contract.invariants) -contains 'MANUAL_NATIVE_COMMANDS_ALWAYS_AVAILABLE') 'contract manual commands invariant'

$shell = (Get-Process -Id $PID).Path
$trainerScript = Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgTrainer.ps1'
$fullArgs = @('-NoProfile')
if ($shell -match 'powershell\.exe$') { $fullArgs += @('-ExecutionPolicy', 'Bypass') }
$fullArgs += @('-File', $trainerScript, '-AutoGarrison', '-ReplenishCavalry', '-ReplenishAll', '-DryRun')
$previousErrorAction = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $output = & $shell @fullArgs 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
}
finally {
    $ErrorActionPreference = $previousErrorAction
}
Assert-True ($exitCode -eq 0) 'dry-run exits 0'
Assert-True ($output -match 'tbg\.auto_garrison') 'dry-run prints auto_garrison'
Assert-True ($output -match 'tbg\.replenish_cavalry') 'dry-run prints replenish_cavalry'
Assert-True ($output -match 'tbg\.replenish_all') 'dry-run prints replenish_all'
Assert-True ($output -notmatch 'Sent \d+ TBG console|through the hidden backend to Bannerlord') 'dry-run sends nothing'

Write-Host 'ALL SETTLEMENT-DEFENSE CHECKS PASSED' -ForegroundColor Green
