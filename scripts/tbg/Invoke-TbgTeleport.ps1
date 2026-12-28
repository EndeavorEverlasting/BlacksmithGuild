# TBG teleport helper: move the player party instantly to a town, castle, or village.
# Uses the hidden TBG console backend by default (no RGL console popup, no reload).
param(
    [Parameter(Position = 0)][string]$To = '',
    [switch]$List,
    [switch]$Back,
    [switch]$Cursor,
    [switch]$ProbeCursor,
    [switch]$SkipSaveBackup,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgNativeConsoleTransport.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$resultFileName = 'BlacksmithGuild_TeleportResult.json'
$listFileName = 'BlacksmithGuild_Settlements.json'
$cursorTargetFileName = 'BlacksmithGuild_CursorTarget.json'

function Get-TbgTeleportStatus {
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

function Assert-TbgTeleportSurface {
    $status = Get-TbgTeleportStatus
    if (-not [bool]$status.mainHeroReady) {
        throw 'Bannerlord has no ready main hero. Load a campaign, then rerun. The game stays open; nothing was sent.'
    }

    $stateName = ''
    $surface = ''
    $missionActive = $false
    $conversationActive = $false
    $battleActive = $false
    $tradeActive = $false
    $craftingActive = $false
    if ($status.PSObject.Properties.Name -contains 'stateMachine' -and $status.stateMachine) {
        $state = $status.stateMachine
        if ($state.PSObject.Properties.Name -contains 'activeStateName') { $stateName = [string]$state.activeStateName }
        if ($state.PSObject.Properties.Name -contains 'gameplaySurface') { $surface = [string]$state.gameplaySurface }
        if ($state.PSObject.Properties.Name -contains 'isMissionActive') { $missionActive = ($state.isMissionActive -eq $true) }
        if ($state.PSObject.Properties.Name -contains 'isConversation') { $conversationActive = ($state.isConversation -eq $true) }
        if ($state.PSObject.Properties.Name -contains 'isBattle') { $battleActive = ($state.isBattle -eq $true) }
        if ($state.PSObject.Properties.Name -contains 'isTrading') { $tradeActive = ($state.isTrading -eq $true) }
        if ($state.PSObject.Properties.Name -contains 'isSmithing') { $craftingActive = ($state.isSmithing -eq $true) }
    }
    if ($surface -eq '' -and $status.PSObject.Properties.Name -contains 'session' -and $status.session -and
        $status.session.PSObject.Properties.Name -contains 'readinessSurface') {
        $surface = [string]$status.session.readinessSurface
    }

    $blockedSurface = $surface -in @('dialogue', 'conversation', 'battle', 'mission', 'trade', 'barter', 'crafting', 'smithing')
    $blockedState = $stateName -in @('ConversationState', 'BattleState', 'MissionState', 'TradeState', 'BarterState', 'CraftingState', 'SmithingState')
    if ($missionActive -or $conversationActive -or $battleActive -or $tradeActive -or $craftingActive -or $blockedSurface -or $blockedState) {
        throw "Bannerlord is in a mission, conversation, battle, trade, or crafting screen ($stateName). Leave it and return to the campaign map or a campaign menu, then rerun. The game stays open; nothing was sent."
    }

    $safeStates = @('MapState', 'CharacterDeveloperState', 'InventoryState', 'PartyState', 'QuestsState', 'ClanState', 'KingdomState')
    if ($stateName -in $safeStates) { return }
    if ($surface -in @('map_surface', 'campaign_map', 'settlement_menu')) { return }
    throw "Bannerlord is on $stateName, which is not a safe campaign screen. Return to the campaign map or open a campaign menu, then rerun. The game stays open; nothing was sent."
}

function Get-TbgTeleportArtifactPath {
    param([string]$FileName)
    $candidates = @(
        (Join-Path $bannerlordRoot $FileName),
        (Join-Path (Get-BannerlordDocsRoot) $FileName)
    )
    return Find-NewestExistingPath -Candidates $candidates -Preferred (Join-Path $bannerlordRoot $FileName)
}

function Backup-TbgSavesBeforeTeleport {
    if ($SkipSaveBackup) {
        Write-Host 'Save backup skipped (-SkipSaveBackup). Quick-save or autosave can still overwrite your saves.' -ForegroundColor Yellow
        return
    }

    $gameSaves = Join-Path $env:USERPROFILE 'Documents\Mount and Blade II Bannerlord\Game Saves'
    $backupRoot = Join-Path $env:USERPROFILE 'Documents\Mount and Blade II Bannerlord\BlacksmithGuild_SaveBackups'
    $manifestPath = Join-Path $backupRoot 'backup-manifest.json'
    if (-not (Test-Path -LiteralPath $gameSaves -PathType Container)) {
        throw "Save backup blocked: Game Saves folder not found at $gameSaves. Nothing was sent."
    }

    $saves = @(Get-ChildItem -LiteralPath $gameSaves -Filter '*.sav' -File -ErrorAction Stop)
    if ($saves.Count -eq 0) {
        throw 'Save backup blocked: no .sav files found to verify. Nothing was sent.'
    }

    try {
        . (Join-Path $repoRoot 'scripts\backup-saves.ps1')
        $ErrorActionPreference = 'Stop'
        $counts = Invoke-IncrementalSaveBackup
    }
    catch {
        throw "Save backup failed: $($_.Exception.Message). Nothing was sent. Fix the backup or rerun with -SkipSaveBackup to accept the risk."
    }

    if ($null -eq $counts -or [int]$counts.failed -gt 0) {
        throw 'Save backup failed; nothing was sent. Fix the backup or rerun with -SkipSaveBackup to accept the risk.'
    }

    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Save backup verification failed: manifest not found at $manifestPath. Nothing was sent."
    }

    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    }
    catch {
        throw "Save backup verification failed: manifest is unreadable. $($_.Exception.Message). Nothing was sent."
    }

    foreach ($sav in $saves) {
        $property = $manifest.files.PSObject.Properties[$sav.Name]
        if ($null -eq $property) {
            throw "Save backup verification failed: no manifest entry for '$($sav.Name)'. Nothing was sent."
        }
        $latest = [string]$property.Value.latestBackupPath
        if ([string]::IsNullOrWhiteSpace($latest) -or -not (Test-Path -LiteralPath $latest -PathType Leaf)) {
            throw "Save backup verification failed: backup file missing for '$($sav.Name)'. Nothing was sent."
        }
        $expectedHash = [string]$property.Value.sha256
        $sourceHash = (Get-FileHash -LiteralPath $sav.FullName -Algorithm SHA256).Hash
        $backupHash = (Get-FileHash -LiteralPath $latest -Algorithm SHA256).Hash
        if ([string]::IsNullOrWhiteSpace($expectedHash) -or $sourceHash -ne $expectedHash -or $backupHash -ne $expectedHash) {
            throw "Save backup verification failed: hash mismatch for '$($sav.Name)'. Nothing was sent."
        }
    }

    Write-Host ("Save backup verified before teleport: backedUp={0} skipped={1} savedFiles={2}" -f $counts.backedUp, $counts.skipped, $saves.Count) -ForegroundColor Cyan
    Write-Host "Backup root: $backupRoot"
}

function Show-TbgTeleportResult {
    $resultPath = Get-TbgTeleportArtifactPath -FileName $resultFileName
    if (-not $resultPath -or -not (Test-Path -LiteralPath $resultPath)) {
        return
    }
    try {
        $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
        Write-Host ("Teleport result: status={0} target={1} ({2})" -f $result.status, $result.targetName, $result.targetId) -ForegroundColor Green
        Write-Host ("  detail: {0}" -f $result.detail)
        Write-Host "Report: $resultPath" -ForegroundColor Cyan
    }
    catch {
        Write-Host "Could not read teleport result: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

function Show-TbgCursorTarget {
    $cursorPath = Get-TbgTeleportArtifactPath -FileName $cursorTargetFileName
    if (-not $cursorPath -or -not (Test-Path -LiteralPath $cursorPath)) {
        Write-Host "Cursor target report not found: $cursorTargetFileName" -ForegroundColor Yellow
        return
    }
    try {
        $report = Get-Content -LiteralPath $cursorPath -Raw | ConvertFrom-Json
        $color = if ([string]$report.status -eq 'Ok') { 'Green' } else { 'Yellow' }
        Write-Host ("Cursor target: status={0} kind={1} traversable={2} target={3} ({4})" -f $report.status, $report.kind, $report.traversable, $report.targetName, $report.targetId) -ForegroundColor $color
        Write-Host ("  detail: {0}" -f $report.detail)
        Write-Host "Report: $cursorPath" -ForegroundColor Cyan
    }
    catch {
        Write-Host "Could not read cursor target report: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

$modeCount = 0
foreach ($flag in @($List, $Back, $Cursor, $ProbeCursor)) { if ($flag) { $modeCount++ } }
if ($modeCount -gt 1) {
    throw 'Use only one of -List, -Back, -Cursor, or -ProbeCursor.'
}
if ($ProbeCursor -and -not [string]::IsNullOrWhiteSpace($To)) {
    throw 'Use -ProbeCursor alone; it takes no target.'
}

Assert-TbgTeleportSurface

if ($ProbeCursor) {
    if ($DryRun) {
        Write-Host 'DryRun: would run tbg.cursor_target through the hidden TBG console backend (read-only; nothing sent).'
        return
    }
    $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'cursor_target'
    $null = Send-TbgNativeConsoleBackend -Commands @('tbg.cursor_target') -Source 'Invoke-TbgTeleport.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot
    Show-TbgCursorTarget
    return
}

if ($Cursor -and -not [string]::IsNullOrWhiteSpace($To)) {
    throw 'Use -Cursor alone or -To alone, not both.'
}

if ($List) {
    if ($DryRun) {
        Write-Host 'DryRun: would run tbg.teleport_list through the hidden TBG console backend.'
        return
    }
    $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'teleport_list'
    $null = Send-TbgNativeConsoleBackend -Commands @('tbg.teleport_list') -Source 'Invoke-TbgTeleport.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot
    $listPath = Get-TbgTeleportArtifactPath -FileName $listFileName
    if (-not $listPath -or -not (Test-Path -LiteralPath $listPath)) {
        throw "Teleport target list not found: $listFileName"
    }
    $report = Get-Content -LiteralPath $listPath -Raw | ConvertFrom-Json
    Write-Host ("Teleport targets: {0}" -f $report.count) -ForegroundColor Green
    foreach ($entry in @($report.settlements)) {
        Write-Host ("  {0,-12} {1,-34} {2}" -f $entry.type, $entry.name, $entry.id)
    }
    Write-Host "Report: $listPath" -ForegroundColor Cyan
    return
}

if ($Cursor) {
    if ($DryRun) {
        Write-Host 'DryRun: would send hidden TBG console command: tbg.teleport_cursor (nothing sent).'
        return
    }
    Backup-TbgSavesBeforeTeleport
    $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'teleport_cursor'
    $null = Send-TbgNativeConsoleBackend -Commands @('tbg.teleport_cursor') -Source 'Invoke-TbgTeleport.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot
    Show-TbgTeleportResult
    Write-Host 'Save impact: yes - moved the player party on the campaign map.'
    Write-Host 'Quick-save and autosave will store the new position. To undo before saving, run Teleport-Tbg.cmd -Back.'
    Write-Host 'Save in game to keep the new position.'
    return
}

$target = $To.Trim()
if ($Back -and -not [string]::IsNullOrWhiteSpace($target)) {
    throw 'Use -Back or -To, not both.'
}
if (-not $Back -and [string]::IsNullOrWhiteSpace($target)) {
    throw 'Specify a settlement or hero name or id. Example: Teleport-Tbg.cmd -To "Sargot" or -To "Manteos". Run Teleport-Tbg.cmd -List to see settlements, or -Back to undo the last teleport.'
}

if ($DryRun) {
    if ($Back) {
        Write-Host 'DryRun: would send hidden TBG console command: tbg.teleport_back (nothing sent).'
    }
    else {
        Write-Host "DryRun: would send hidden TBG console command: tbg.teleport_to $target (nothing sent)."
    }
    return
}

Backup-TbgSavesBeforeTeleport

if ($Back) {
    $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'teleport_back'
    $null = Send-TbgNativeConsoleBackend -Commands @('tbg.teleport_back') -Source 'Invoke-TbgTeleport.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot
    Show-TbgTeleportResult
    Write-Host 'Return snapshot consumed. Save in game to keep the restored position.'
    return
}

$null = Wait-TbgOperatorIdleForGameEffect -Purpose 'teleport'
$null = Send-TbgNativeConsoleBackend -Commands @("tbg.teleport_to $target") -Source 'Invoke-TbgTeleport.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot
Show-TbgTeleportResult

Write-Host 'Save impact: yes - moved the player party on the campaign map.'
Write-Host 'Quick-save and autosave will store the new position. To undo before saving, run Teleport-Tbg.cmd -Back.'
Write-Host 'Save in game to keep the new position.'
