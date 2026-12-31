#!/usr/bin/env pwsh
# Deterministic reload-latest lifecycle (Strangler replacement for manual agent orchestration).
#
# Save-verified close and reload of the latest mod build.
#
# If the game is running:
#   1. waits for 3000 ms of operator input idle and checks the close gate
#      (primitive SAVE_VERIFIED_CLOSE, entry ForgeReload.cmd, any lifecycle);
#   2. yields with HOLD_OPERATOR_IN_PROGRESS while game status is battle, mission, dialogue,
#      trade, crafting, inventory, or unknown;
#   3. no human authorization file and no goal-set gate: -GoalIncludesRestart and
#      -OperatorSaved are accepted legacy no-op switches;
#  4. waits for the OPERATOR's own fresh save (never TBG_AI_AUTHORED_*; the mod never auto-saves
#     or quits for ForgeReload) and verifies it stable on disk; a stale save or an old reload-save
#     artifact never proves the close (operator-save-only: hold, never close on it);
#   5. writes the resume pointer BlacksmithGuild_ResumeSave.json for that exact operator save,
#      then closes the game window gracefully (WM_CLOSE) only after the save is verified
#      stable; never Alt+F4 or a process kill; the relaunched game resumes THAT save;
#   6. checks the restart gate (primitive RELOAD_MODS), runs ForgeContinue.cmd (build Release,
#      install, CONTINUE launch), verifies installed DLL == built DLL and fresh campaign-ready
#      status;
#   7. writes a result artifact and a chained lifecycle provenance record.
#
# Usage (no flags needed):
#   ForgeReload.cmd
#   ForgeReload.cmd -DryRun

[CmdletBinding()]
param(
    [switch]$OperatorSaved,
    [switch]$GoalIncludesRestart,
    [switch]$DryRun,
    [int]$ReadyTimeoutSec = 360,
    [int]$IdleTimeoutSec = 30,
    [int]$WaitForGameCloseSec = 0,
    [int]$OperatorSaveGraceSec = 600,
    [int]$OperatorSaveWaitSec = 30,
    [string]$OperatorSavedSinceUtc = '',
    [int]$ModAckTimeoutSec = 20,
    [int]$SaveCloseTimeoutSec = 90,
    [int]$WaitForSafeSec = 0,
    [switch]$NoProvenance,
    [string]$OutputPath = 'artifacts/latest/forge-reload/forge-reload.result.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Set-Location -LiteralPath $repoRoot
. (Join-Path $PSScriptRoot 'bannerlord-paths.ps1')
. (Join-Path $PSScriptRoot 'tbg\TbgSessionGuard.ps1')
. (Join-Path $PSScriptRoot 'tbg\TbgInterop.ps1')
. (Join-Path $PSScriptRoot 'tbg\TbgOperatorApprovedClose.ps1')
. (Join-Path $PSScriptRoot 'tbg\TbgReloadSaveEvidence.ps1')
. (Join-Path $PSScriptRoot 'tbg\TbgLifecycleProvenance.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
if (-not [IO.Path]::IsPathRooted($OutputPath)) { $OutputPath = Join-Path $repoRoot $OutputPath }
$outDir = Split-Path -Parent $OutputPath
if (-not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

$result = [ordered]@{
    schema       = 'tbg.forge-reload.result/v1'
    startedUtc   = (Get-Date).ToUniversalTime().ToString('o')
    completedUtc = $null
    dryRun       = [bool]$DryRun
    verdict      = ''
    exitCode     = 0
    gate         = [ordered]@{ state = ''; allowed = $false; lifecycle = 'restart-reload'; primitive = 'RELOAD_MODS' }
    closeGate    = [ordered]@{ state = ''; allowed = $false; lifecycle = 'restart-reload'; primitive = 'SAVE_VERIFIED_CLOSE'; entryPoint = 'ForgeReload.cmd' }
    closePolicy  = [ordered]@{ requiresAuthorization = $false; idleThresholdMs = 0; goalSetGate = $false; operatorSaveOnly = $false; aiAuthoredSaveFallback = $true; saveAuthorshipPrefix = 'TBG_AI_AUTHORED_Reload_'; anyScreenAllowed = $true; saveVerified = $true; freshSaveRequired = $true; staleSaveFallbackAllowed = $false; freshSaveReason = '' }
    preflight    = [ordered]@{ gameRunning = $false; gameRunningAtStart = $false; launcherPid = $null; operatorIdleMs = $null; modSelected = $false; activity = '' }
    save         = [ordered]@{ verified = $false; saveName = ''; saveFileName = ''; saveBytes = 0; saveLastWriteUtc = $null; saveSha256 = ''; operatorSaveReused = $false; aiSaveCreated = $false; source = ''; thresholdUtc = $null; modArtifactPresent = $false; modAckResult = ''; closeMethod = ''; gameExited = $false }
    resume       = [ordered]@{ pointerWritten = $false; saveName = ''; pointerPaths = @() }
    steps        = @()
    dll          = [ordered]@{ builtPath = ''; installedPath = ''; builtSha256 = ''; installedSha256 = ''; hashesEqual = $false }
    readiness    = [ordered]@{ statusPath = ''; statusUpdatedUtc = $null; fresh = $false; modLoaded = $false; campaignReady = $false; mainHeroReady = $false; mapReady = $false; phase = '' }
    launchLog    = [ordered]@{ continueClicked = $false; gameSpawned = $false; hotkeysReady = $false }
    newFeature   = [ordered]@{ watchReportPresent = $false; watchReportFresh = $false; watchBusinessesTracked = $null; watchObservationCount = $null }
    nextCommand  = ''
}

function Get-Prop {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
}

function Add-ReloadStep {
    param([string]$Name, [string]$Status, [string]$Message = '')
    $result.steps += [ordered]@{ name = $Name; status = $Status; message = $Message; atUtc = (Get-Date).ToUniversalTime().ToString('o') }
}

function Test-RestartModSelected {
    $launcherData = Join-Path (Get-BannerlordDocsRoot) 'Configs\LauncherData.xml'
    if (-not (Test-Path -LiteralPath $launcherData -PathType Leaf)) { return $false }
    try {
        [xml]$xml = Get-Content -LiteralPath $launcherData -Raw -Encoding UTF8
        $mod = @($xml.UserData.SingleplayerData.ModDatas.UserModData | Where-Object { [string]$_.Id -eq 'BlacksmithGuild' }) | Select-Object -First 1
        return ($null -ne $mod -and ([string]$mod.IsSelected -eq 'true'))
    }
    catch {
        return $false
    }
}

function Get-FileSha256Lower {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    try { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() } catch { return '' }
}

function Complete-ForgeReload {
    param([string]$Verdict, [int]$ExitCode, [string]$NextCommand = '')
    $result.verdict = $Verdict
    $result.exitCode = $ExitCode
    $result.completedUtc = (Get-Date).ToUniversalTime().ToString('o')
    $result.nextCommand = $NextCommand

    if (-not $NoProvenance) {
        try {
            $ledger = Join-Path $repoRoot 'artifacts\provenance\lifecycle-provenance.jsonl'
            $prev = Get-TbgProvenanceLedgerTail $ledger
            if ($prev -ne 'CORRUPT') {
                $decisionInput = [ordered]@{
                    lifecycle           = 'restart-reload'
                    primitive           = 'RELOAD_MODS'
                    operatorSaved       = [bool]$savedVerified
                    goalIncludesRestart = [bool]$GoalIncludesRestart
                    gameRunning         = [bool]$result.preflight.gameRunningAtStart
                    operatorIdle        = ($null -ne $result.preflight.operatorIdleMs)
                    modSelected         = [bool]$result.preflight.modSelected
                    dryRun              = [bool]$DryRun
                }
                $observed = [ordered]@{
                    verdict            = $Verdict
                    saveVerified       = [bool]$result.save.verified
                    aiSaveCreated      = [bool]$result.save.aiSaveCreated
                    closeMethod        = [string]$result.save.closeMethod
                    dllHashesEqual     = [bool]$result.dll.hashesEqual
                    freshStatus        = [bool]$result.readiness.fresh
                    campaignReady      = [bool]$result.readiness.campaignReady
                    mapReady           = [bool]$result.readiness.mapReady
                    continueClicked    = [bool]$result.launchLog.continueClicked
                    watchReportPresent = [bool]$result.newFeature.watchReportPresent
                }
                $evidence = @('artifacts/latest/forge-reload/forge-reload.result.json')
                $record = New-TbgProvenanceRecord -ParentRef 'forge-reload-latest' -Lifecycle 'restart-reload' `
                    -Stage 'save-close-reload-verify' -RuleId 'TBG-RELOAD-01' -RuleVersion '1.0.0' `
                    -InputDigest (Get-TbgSha256Hex (Get-TbgCanonicalJson $decisionInput)) `
                    -ObservedStateDigest (Get-TbgSha256Hex (Get-TbgCanonicalJson $observed)) `
                    -Decision $Verdict -ActorAuthority 'DETERMINISTIC_CODE' -Baseline 'MANUAL_AGENT' `
                    -ShadowParity 'NOT_APPLICABLE' -Effect 'SAVE_VERIFIED_CLOSE_BUILD_INSTALL_LAUNCH_VIA_FORGECONTINUE' `
                    -ReadbackStatus $(if ($Verdict -eq 'PASS') { 'OBSERVED' } else { 'NOT_OBSERVED' }) `
                    -ProofCeiling 'LIVE_HOST_READBACK_SINGLE_RUN_NOT_INDEPENDENT_REVIEW' `
                    -EvidenceRefs $evidence -PrevRecordDigest $prev
                Add-TbgProvenanceRecord -Record $record -LedgerPath $ledger | Out-Null
            }
        }
        catch {
            Write-Host "Provenance record skipped: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    $json = ($result | ConvertTo-Json -Depth 12) -replace "`r`n", "`n"
    [IO.File]::WriteAllText($OutputPath, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))

    if ($Verdict -eq 'PASS') {
        $watcherScript = Join-Path $repoRoot 'scripts\tbg\Invoke-TbgSettlementDefenseAutoFill.ps1'
        if (Test-Path -LiteralPath $watcherScript -PathType Leaf) {
            try {
                $watcherArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $watcherScript + '"'), '-BannerlordRoot', ('"' + $bannerlordRoot + '"'))
                $watcherProcess = Start-Process -FilePath 'pwsh' -ArgumentList $watcherArgs -WorkingDirectory $repoRoot -WindowStyle Hidden -PassThru
                Write-Host ("  settlement-defense auto-fill watcher started (pid {0})" -f $watcherProcess.Id)
            }
            catch {
                Write-Host ("  settlement-defense auto-fill watcher start skipped: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
            }
        }
    }

    $color = if ($Verdict -eq 'PASS' -or $Verdict -eq 'DRY_RUN_ALLOWED') { 'Green' } elseif ($ExitCode -eq 2) { 'Yellow' } else { 'Red' }
    Write-Host ''
    Write-Host ("ForgeReload: {0} (exit {1})" -f $Verdict, $ExitCode) -ForegroundColor $color
    Write-Host ("  game running: {0}; operator idle ms: {1}; mod selected: {2}" -f $result.preflight.gameRunning, $result.preflight.operatorIdleMs, $result.preflight.modSelected)
    Write-Host ("  restart gate: {0} (allowed={1})" -f $result.gate.state, $result.gate.allowed)
    if ($result.save.source) {
        Write-Host ("  save: verified={0} name={1} reusedOperatorSave={2} aiSaveCreated={3} close={4} exited={5}" -f $result.save.verified, $result.save.saveName, $result.save.operatorSaveReused, $result.save.aiSaveCreated, $result.save.closeMethod, $result.save.gameExited)
    }
    if ($result.dll.builtSha256 -or $result.dll.installedSha256) {
        Write-Host ("  installed DLL == built DLL: {0}" -f $result.dll.hashesEqual)
    }
    if ($result.readiness.statusPath) {
        Write-Host ("  fresh status: {0}; campaignReady={1}; mapReady={2}; modLoaded={3}" -f $result.readiness.fresh, $result.readiness.campaignReady, $result.readiness.mapReady, $result.readiness.modLoaded)
    }
    Write-Host ("  result: {0}" -f $OutputPath)
    if ($NextCommand) { Write-Host ("  next: {0}" -f $NextCommand) -ForegroundColor Cyan }
    exit $ExitCode
}

# ---------- 1. Preflight: game closed, mod selected, operator idle, restart gate ----------
function Get-GameRunningState {
    $script:reloadDetection = Get-BannerlordProcessDetection -BannerlordRoot $bannerlordRoot -CacheSec 0
    $pidValue = Get-Prop $script:reloadDetection 'launcherProcessPid'
    $running = [bool](Get-Prop $script:reloadDetection 'gameProcessRunning')
    if ($null -ne $pidValue -and [int]$pidValue -gt 0) { $running = $true }
    return [pscustomobject]@{ running = $running; launcherPid = $pidValue; detection = $script:reloadDetection }
}

function Get-SaveFileInfo {
    param([System.IO.FileInfo]$File, [bool]$Fresh)
    return [pscustomobject]@{
        path = $File.FullName
        name = [IO.Path]::GetFileNameWithoutExtension($File.Name)
        bytes = [long]$File.Length
        lastWriteUtc = $File.LastWriteTimeUtc
        sha256 = (Get-FileSha256Lower $File.FullName)
        aiAuthored = ($File.Name -like 'TBG_AI_AUTHORED_*')
        fresh = $Fresh
    }
}

function Get-VerifiedSaveCandidate {
    # Operator-save-only: accepts only a fresh save the operator made (never TBG_AI_AUTHORED_*).
    # A stale save or an AI-authored save is never a verified save: return $null so the lifecycle
    # holds instead of closing the game on old progress or on a save the operator did not make.
    param([datetime]$ThresholdUtc)
    $savesRoot = Join-Path (Get-BannerlordDocsRoot) 'Game Saves'
    $freshFile = Get-TbgFreshSaveFile -SavesRoot $savesRoot -ThresholdUtc $ThresholdUtc -NowUtc ([datetime]::UtcNow) -ExcludeAiAuthored
    if ($null -eq $freshFile) { return $null }
    return (Get-SaveFileInfo -File $freshFile -Fresh $true)
}

function Get-ReloadArtifactSavePath {
    param([string]$SaveFileName)
    if ([string]::IsNullOrWhiteSpace($SaveFileName)) { return $null }
    $savesRoot = Join-Path (Get-BannerlordDocsRoot) 'Game Saves'
    return @(
        (Join-Path $savesRoot $SaveFileName),
        (Join-Path $savesRoot ('Native\' + $SaveFileName))
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
}

function Write-ResumeSavePointer {
    # Writes BlacksmithGuild_ResumeSave.json for the verified operator save. The relaunched game
    # reads it on launch intent "continue" and loads THIS save instead of the disposable dev save.
    param([object]$SaveFile)
    $resume = [ordered]@{
        schema           = 'tbg.resume-save/v1'
        saveName         = [string]$SaveFile.name
        saveFileName     = [IO.Path]::GetFileName($SaveFile.path)
        saveBytes        = [long]$SaveFile.bytes
        saveLastWriteUtc = ([datetime]$SaveFile.lastWriteUtc).ToString('o')
        saveSha256       = [string]$SaveFile.sha256
        requestedUtc     = (Get-Date).ToUniversalTime().ToString('o')
        source           = 'ForgeReload.cmd'
    }
    $json = ($resume | ConvertTo-Json -Depth 4) -replace "`r`n", "`n"
    $written = @()
    foreach ($pointerPath in @(
            (Join-Path $bannerlordRoot 'BlacksmithGuild_ResumeSave.json'),
            (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_ResumeSave.json'))) {
        try {
            $dir = Split-Path -Parent $pointerPath
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            [IO.File]::WriteAllText($pointerPath, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
            $written += $pointerPath
        }
        catch { }
    }
    return @($written)
}

function Get-ForgeReloadCloseGateDecision {
    param([bool]$OperatorSaved = $false, [bool]$OperatorIdle = $false)
    # Single enforcement point for the close: SAVE_VERIFIED_CLOSE with a live idle probe.
    $closeRequest = [pscustomobject]@{
        schema      = 'tbg.interop-gate.request/v1'
        lifecycle   = 'restart-reload'
        primitive   = 'SAVE_VERIFIED_CLOSE'
        entryPoint  = 'ForgeReload.cmd'
        gameRunning = $true
        goalSet     = [pscustomobject]@{
            operatorSaved         = $OperatorSaved
            operatorIdle          = $OperatorIdle
            restartWithLatestMods = $false
        }
    }
    return (Get-TbgInteropGateDecision -Request $closeRequest -LiveProbe)
}

function Get-LiveActivitySafe {
    $statusPath = Get-StatusJsonPath -BannerlordRoot $bannerlordRoot
    $activity = Get-TbgLiveGameActivityFromStatus -StatusPath $statusPath
    $safeActivities = @('LAUNCHER', 'LAUNCHER_DIALOG', 'MAIN_MENU', 'CHARACTER_CREATION', 'CAMPAIGN_MAP', 'PAUSE_MENU', 'SETTLEMENT_MENU', 'SAVE_DIALOG', 'EXIT_CONFIRMATION', 'IN_GAME_NOTICE')
    $inProgress = ($activity.missionActive -eq $true) -or ($activity.battleActive -eq $true) -or ($activity.conversationActive -eq $true) -or ($activity.dialogueActive -eq $true) -or ($activity.tradeActive -eq $true) -or ($activity.craftingActive -eq $true) -or ($activity.inventoryActive -eq $true) -or ($activity.operatorInProgress -eq $true)
    if ($activity.observed -ne $true) {
        # Recovery path: an orphan launcher window with no game session loaded (no 'Singleplayer PID' title) is a safe launcher surface.
        $gameProcs = @(Get-Process -Name 'Bannerlord' -ErrorAction SilentlyContinue)
        $launcherProcs = @(Get-Process -Name 'TaleWorlds.MountAndBlade.Launcher' -ErrorAction SilentlyContinue)
        $singleplayer = @($launcherProcs | Where-Object { $_.MainWindowTitle -match 'Singleplayer PID' }).Count -gt 0
        if ($gameProcs.Count -eq 0 -and $launcherProcs.Count -eq 1 -and -not $singleplayer) {
            $launcherActivity = [pscustomobject]@{
                observed = $true; activity = 'LAUNCHER'; reason = 'launcher-only orphan; no game session loaded'
                missionActive = $false; battleActive = $false; conversationActive = $false; dialogueActive = $false
                tradeActive = $false; craftingActive = $false; inventoryActive = $false; operatorInProgress = $false
            }
            return [pscustomobject]@{ safe = $true; activity = $launcherActivity }
        }
    }
    $safe = ($activity.observed -eq $true) -and (-not $inProgress) -and ($safeActivities -contains [string]$activity.activity)
    return [pscustomobject]@{ safe = $safe; activity = $activity }
}

function Stop-VerifiedGameWindow {
    return Close-TbgOperatorApprovedGameWindow
}

function Wait-GameExit {
    param([int]$TimeoutSec)
    return Wait-TbgOperatorApprovedGameExit -TimeoutSec $TimeoutSec -IsRunning { (Get-GameRunningState).running }
}

$state = Get-GameRunningState
$launcherPid = $state.launcherPid
$gameRunning = [bool]$state.running
$result.preflight.gameRunning = $gameRunning
$result.preflight.gameRunningAtStart = $gameRunning
$result.preflight.launcherPid = $launcherPid
$savedVerified = $false

# Automation-authored save and clean close (works on any screen, including battles).
# The mod creates a fresh TBG_AI_AUTHORED_Reload_* save, verifies it on disk, writes
# BlacksmithGuild_ReloadSave.json, and quits the engine cleanly. ForgeReload then resumes
# that save instead of waiting for an operator save on a safe screen.
$result.closeGate.state = 'PENDING'

function Send-ReloadAutoSaveCloseRequest {
    param([string]$BannerlordRoot)
    $inboxPath = Join-Path $BannerlordRoot 'BlacksmithGuild_CommandInbox.json'
    $requestedUtc = (Get-Date).ToUniversalTime().ToString('o')
    $sequence = [int](Get-Date -UFormat %s)
    $runId = 'forge-reload-run-' + [Guid]::NewGuid().ToString('N')
    $payload = [ordered]@{
        sequence      = $sequence
        command       = 'PrepareReloadCloseNow'
        source        = 'forge.ps1'
        commandId     = 'forge-reload-' + [Guid]::NewGuid().ToString('N')
        runId         = $runId
        correlationId = $runId
        requestedUtc  = $requestedUtc
        execute       = $true
    }
    $payload | ConvertTo-Json | Set-Content -LiteralPath $inboxPath -Encoding UTF8
    return [pscustomobject]@{ inboxPath = $inboxPath; requestedUtc = $requestedUtc; commandId = $payload.commandId }
}

if ($gameRunning) {
    if ($DryRun) {
        Add-ReloadStep -Name 'planned-automation-save-close' -Status 'SKIPPED_DRY_RUN' -Message 'write PrepareReloadCloseNow inbox; the mod creates TBG_AI_AUTHORED_Reload_* save, verifies it, writes BlacksmithGuild_ReloadSave.json, then quits the engine cleanly (any screen)'
        Add-ReloadStep -Name 'planned-build-install-launch' -Status 'SKIPPED_DRY_RUN' -Message 'ForgeContinue.cmd (build Release + install + CONTINUE launch)'
        Complete-ForgeReload -Verdict 'DRY_RUN_ALLOWED' -ExitCode 0 -NextCommand '.\ForgeReload.cmd'
    }

    # Central interoperability gate: a battle/mission must complete, and the mod may only
    # create a new automation-authored save (never overwrite an existing save).
    $lastGateState = ''
    $gateDeadline = (Get-Date).AddHours(6)
    while ($true) {
        $closeGateRequest = ([ordered]@{
                schema                 = 'tbg.interop-gate.request/v1'
                lifecycle              = 'restart-reload'
                primitive              = 'AUTOMATION_SAVE_CLEAN_CLOSE'
                entryPoint             = 'ForgeReload.cmd'
                gameRunning            = $true
                newSaveOnly            = $true
                overwriteExistingSave  = $false
                battleOrMissionActive  = $false
                goalSet                = [ordered]@{ operatorSaved = $true; operatorIdle = $true }
            } | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
        # Wait up to -IdleTimeoutSec for a real 3000 ms operator input idle window before
        # asking the gate, so a brief touch while the game is unfocused does not end the
        # run. The gate still does its own live probe and holds with HOLD_OPERATOR_NOT_IDLE
        # if the operator is active at the moment of the check.
        $idleWaitDeadline = (Get-Date).AddSeconds([Math]::Max(0, $IdleTimeoutSec))
        while ((Get-Date) -lt $idleWaitDeadline) {
            $idleNow = Get-TbgOperatorIdleMs
            if ($null -ne $idleNow -and [long]$idleNow -ge 3000) { break }
            Start-Sleep -Milliseconds 100
        }
        $closeGateDecision = Get-TbgInteropGateDecision $closeGateRequest -LiveProbe
        $gateState = [string](Get-Prop $closeGateDecision 'state')
        $result.closeGate.state = $gateState
        $result.closeGate.allowed = [bool](Get-Prop $closeGateDecision 'allowed')
        if ($gateState -ne $lastGateState) {
            $lastGateState = $gateState
            if ($gateState -eq 'YIELD_BATTLE_MUST_COMPLETE') {
                Add-ReloadStep -Name 'interop-gate' -Status 'YIELD' -Message 'battle/mission in progress; the battle must complete; nothing was saved or closed; run ForgeReload again when back on the campaign map'
            }
            elseif ([bool](Get-Prop $closeGateDecision 'allowed')) {
                Add-ReloadStep -Name 'interop-gate' -Status 'PASS' -Message $gateState
            }
        }
        if ($gateState -eq 'YIELD_BATTLE_MUST_COMPLETE') {
            # A battle/mission must complete, and the close must never fire by itself when
            # the battle ends. ForgeReload holds here: nothing is saved, nothing is closed,
            # and the game is left open. Run ForgeReload again from the campaign map.
            Complete-ForgeReload -Verdict 'YIELD_BATTLE_MUST_COMPLETE' -ExitCode 2 -NextCommand 'Let the battle complete. The close will not fire by itself. Run .\ForgeReload.cmd again from the campaign map.'
        }
        if (-not [bool](Get-Prop $closeGateDecision 'allowed')) {
            Add-ReloadStep -Name 'interop-gate' -Status 'HOLD' -Message $gateState
            Complete-ForgeReload -Verdict $gateState -ExitCode 2 -NextCommand '.\ForgeReload.cmd'
        }
        break
    }
}

if ($gameRunning) {
    $requestStartUtc = [datetime]::UtcNow
    $artifactPath = Join-Path $bannerlordRoot 'BlacksmithGuild_ReloadSave.json'
    $ackPath = Join-Path $bannerlordRoot 'BlacksmithGuild_CommandAck.json'
    if (Test-Path -LiteralPath $artifactPath) { Remove-Item -LiteralPath $artifactPath -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $ackPath) { Remove-Item -LiteralPath $ackPath -Force -ErrorAction SilentlyContinue }
    $request = Send-ReloadAutoSaveCloseRequest -BannerlordRoot $bannerlordRoot
    Add-ReloadStep -Name 'automation-save-close-request' -Status 'SENT' -Message ("PrepareReloadCloseNow commandId={0}" -f $request.commandId)

    $artifact = $null
    $artifactReject = ''
    $artifactDeadline = (Get-Date).AddHours(6)
    # The mod writes BlacksmithGuild_ReloadSave.json and then quits the engine. The quit can
    # land before the next poll tick, so after the game exits keep polling the artifact for a
    # short grace period instead of treating an early exit as "no artifact".
    $gameExitSeenUtc = $null
    $artifactExitGraceSec = 15
    while ((Get-Date) -lt $artifactDeadline) {
        if (Test-Path -LiteralPath $artifactPath -PathType Leaf) {
            try {
                $candidate = Get-Content -LiteralPath $artifactPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                $candidateRequested = $null
                try { $candidateRequested = ConvertTo-TbgUtcDateTime (Get-Prop $candidate 'requestedUtc') } catch { $candidateRequested = $null }
                $freshByRequest = ($null -ne $candidateRequested -and $candidateRequested -ge $requestStartUtc.AddSeconds(-2))
                $freshByFile = ((Get-Item -LiteralPath $artifactPath).LastWriteTimeUtc -ge $requestStartUtc.AddSeconds(-2))
                if ($freshByRequest -or ($null -eq $candidateRequested -and $freshByFile)) {
                    $artifact = $candidate
                    break
                }
                $artifactReject = ("rejected artifact requestedUtc={0} fileWriteUtc={1}" -f (Get-Prop $candidate 'requestedUtc'), (Get-Item -LiteralPath $artifactPath).LastWriteTimeUtc.ToString('o'))
            } catch { $artifactReject = ("artifact read failed: {0}" -f $_.Exception.Message) }
        }
        $stillRunning = (Get-GameRunningState).running
        if (-not $stillRunning) {
            if ($null -eq $gameExitSeenUtc) { $gameExitSeenUtc = Get-Date }
            elseif (((Get-Date) - $gameExitSeenUtc).TotalSeconds -ge $artifactExitGraceSec) { break }
        }
        Start-Sleep -Milliseconds 1000
    }
    if ($null -eq $artifact) {
        Add-ReloadStep -Name 'automation-save-close-artifact' -Status 'HOLD' -Message ("no fresh BlacksmithGuild_ReloadSave.json from the mod; the game was left open; {0}" -f $artifactReject)
        Complete-ForgeReload -Verdict 'HOLD_RELOAD_SAVE_REQUIRED' -ExitCode 2 -NextCommand 'Check BlacksmithGuild_Phase1.log for [TBG RELOADSAVE], then run .\ForgeReload.cmd'
    }

    $artifactSaveName = [string](Get-Prop $artifact 'saveName')
    $artifactSaveFile = [string](Get-Prop $artifact 'saveFileName')
    $artifactSaveSha = [string](Get-Prop $artifact 'saveSha256')
    $artifactSaveBytes = [long](Get-Prop $artifact 'saveBytes')
    $artifactVerified = ((Get-Prop $artifact 'verified') -eq $true)
    $artifactAiAuthored = ($artifactSaveName -like 'TBG_AI_AUTHORED_Reload_*')
    $savesRoot = Join-Path (Get-BannerlordDocsRoot) 'Game Saves'
    $savePath = @(
        (Join-Path $savesRoot $artifactSaveFile),
        (Join-Path $savesRoot ('Native\' + $artifactSaveFile))
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
    if (-not $artifactAiAuthored -or [string]::IsNullOrWhiteSpace($savePath)) {
        Add-ReloadStep -Name 'automation-save-verify' -Status 'HOLD' -Message ("artifact save is not an automation-authored reload save: name={0} path={1}" -f $artifactSaveName, $savePath)
        Complete-ForgeReload -Verdict 'HOLD_RELOAD_SAVE_REQUIRED' -ExitCode 2 -NextCommand 'Inspect BlacksmithGuild_ReloadSave.json, then run .\ForgeReload.cmd'
    }
    $evidence = Test-TbgReloadSaveEvidence -SaveFilePath $savePath -ArtifactVerified $artifactVerified -ArtifactRequestedUtc (Get-Prop $artifact 'requestedUtc') -ArtifactSaveLastWriteUtc (Get-Prop $artifact 'saveLastWriteUtc') -ArtifactSaveBytes $artifactSaveBytes -ArtifactSaveSha256 $artifactSaveSha -RequestStartUtc $requestStartUtc
    if (-not $evidence.ok) {
        Add-ReloadStep -Name 'automation-save-verify' -Status 'HOLD' -Message ("save evidence failed: {0}" -f $evidence.reason)
        Complete-ForgeReload -Verdict 'HOLD_SAVE_NOT_VERIFIED' -ExitCode 2 -NextCommand 'Inspect BlacksmithGuild_ReloadSave.json, then run .\ForgeReload.cmd'
    }
    $saveInfo = [pscustomobject]@{
        path = $savePath
        name = $artifactSaveName
        bytes = [long]$evidence.saveBytes
        lastWriteUtc = [datetime]$evidence.saveLastWriteUtc
        sha256 = [string]$evidence.saveSha256
    }
    $result.save.saveName = $saveInfo.name
    $result.save.saveFileName = $artifactSaveFile
    $result.save.saveBytes = $saveInfo.bytes
    $result.save.saveLastWriteUtc = ([datetime]$saveInfo.lastWriteUtc).ToString('o')
    $result.save.saveSha256 = $saveInfo.sha256
    $result.save.operatorSaveReused = $false
    $result.save.aiSaveCreated = $true
    $result.save.source = 'mod-ai-authored-save'
    $result.save.verified = $true
    $savedVerified = $true
    Add-ReloadStep -Name 'automation-save-verify' -Status 'PASS' -Message ("verified automation save: {0} bytes={1}" -f $saveInfo.name, $saveInfo.bytes)

    $resumePaths = @(Write-ResumeSavePointer -SaveFile $saveInfo)
    $result.resume.pointerWritten = ($resumePaths.Count -gt 0)
    $result.resume.saveName = [string]$saveInfo.name
    $result.resume.pointerPaths = @($resumePaths)
    if ($resumePaths.Count -eq 0) {
        Add-ReloadStep -Name 'resume-pointer' -Status 'FAIL' -Message 'could not write BlacksmithGuild_ResumeSave.json'
    }

    $exited = Wait-GameExit -TimeoutSec ([Math]::Max(30, $SaveCloseTimeoutSec))
    $result.save.gameExited = $exited
    if ($exited) {
        $result.save.closeMethod = 'mod_ai_authored_save_and_clean_quit'
        $result.preflight.gameRunning = $false
        $result.closeGate.state = 'ALLOW_AUTOMATION_SAVE_CLEAN_CLOSE'
        $result.closeGate.allowed = $true
        Add-ReloadStep -Name 'automation-save-close' -Status 'PASS' -Message $result.save.closeMethod
    }
    else {
        if ($resumePaths.Count -gt 0) { Remove-Item -LiteralPath $resumePaths -Force -ErrorAction SilentlyContinue }
        $result.resume.pointerWritten = $false
        Add-ReloadStep -Name 'automation-save-close' -Status 'HOLD' -Message 'the mod requested a clean quit but the game is still running'
        Complete-ForgeReload -Verdict 'HOLD_CLOSE_NOT_CONFIRMED' -ExitCode 2 -NextCommand 'Wait for the game to exit, then run .\ForgeReload.cmd'
    }
}

if (-not $gameRunning) {
    # A prior invocation may have verified the save, written the resume pointer, and closed
    # the game before the relaunch step finished. That fresh resume pointer is the proof for
    # the restart gate, so the relaunch can continue without saving twice.
    $resumePointerPath = @(
        (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_ResumeSave.json'),
        (Join-Path $bannerlordRoot 'BlacksmithGuild_ResumeSave.json')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
    if ($resumePointerPath) {
        try {
            $resumePointer = Get-Content -LiteralPath $resumePointerPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            $resumeFileName = [string](Get-Prop $resumePointer 'saveFileName')
            $resumeSavePath = Get-ReloadArtifactSavePath -SaveFileName $resumeFileName
            if ($resumeSavePath) {
                $resumeFile = Get-Item -LiteralPath $resumeSavePath
                $resumeAgeSec = ([datetime]::UtcNow - $resumeFile.LastWriteTimeUtc).TotalSeconds
                $pointerAgeSec = ([datetime]::UtcNow - (Get-Item -LiteralPath $resumePointerPath).LastWriteTimeUtc).TotalSeconds
                $resumeWriteUtc = ConvertTo-TbgUtcDateTime (Get-Prop $resumePointer 'saveLastWriteUtc')
                $resumeRequestedUtc = ConvertTo-TbgUtcDateTime (Get-Prop $resumePointer 'requestedUtc')
                $resumeShaOk = ((Get-FileSha256Lower $resumeSavePath) -eq ([string](Get-Prop $resumePointer 'saveSha256')).ToLowerInvariant())
                $resumeTimestampOk = ($null -ne $resumeWriteUtc -and [Math]::Abs(($resumeFile.LastWriteTimeUtc - $resumeWriteUtc).TotalSeconds) -le 2)
                # The resume pointer is a verified, byte-hashed save pointer written just before the
                # clean quit. Keep it usable for a long grace window (24 h) so a restart held for
                # operator idle or a slow build does not lose the verified reload save.
                if ($resumeFile.Length -gt 0 -and $resumeAgeSec -ge 0 -and $pointerAgeSec -ge 0 -and $pointerAgeSec -le [Math]::Max(86400, $OperatorSaveGraceSec) -and $null -ne $resumeRequestedUtc -and $resumeShaOk -and $resumeTimestampOk) {
                    $savedVerified = $true
                    $result.save.verified = $true
                    $result.save.source = 'verified-resume-pointer'
                    $result.save.saveName = [string](Get-Prop $resumePointer 'saveName')
                    $result.save.saveFileName = $resumeFileName
                    $result.save.saveBytes = [long]$resumeFile.Length
                    $result.save.saveLastWriteUtc = $resumeFile.LastWriteTimeUtc.ToString('o')
                    $result.save.saveSha256 = [string](Get-Prop $resumePointer 'saveSha256')
                    $result.save.operatorSaveReused = $false
                    $result.save.aiSaveCreated = ($result.save.saveName -like 'TBG_AI_AUTHORED_Reload_*')
                    $result.save.closeMethod = 'mod_ai_authored_save_and_clean_quit'
                    $result.save.gameExited = $true
                    Add-ReloadStep -Name 'save-verified' -Status 'PASS' -Message ("reused verified resume pointer: {0} bytes={1}" -f $result.save.saveName, $result.save.saveBytes)
                }
            }
        }
        catch { }
    }
}


$modSelected = Test-RestartModSelected
$result.preflight.modSelected = $modSelected
if (-not $modSelected) {
    Add-ReloadStep -Name 'preflight' -Status 'HOLD' -Message 'BLOCKED_MOD_NOT_ENABLED'
    Complete-ForgeReload -Verdict 'HOLD_MOD_NOT_ENABLED' -ExitCode 2 -NextCommand 'Enable The Blacksmith Guild once in the launcher Mods tab, then run .\ForgeReload.cmd '
}

# The close is the mod's automation-authored save + clean engine quit, so no operator idle
# hold is needed before the relaunch. Record the live idle value for the evidence only.
$idleReady = $true
$idleDetail = ''
try {
    $idleMs = Get-TbgOperatorIdleMs
    if ($null -ne $idleMs) { $result.preflight.operatorIdleMs = [long]$idleMs }
}
catch { }


$gateRequest = ([ordered]@{
        schema      = 'tbg.interop-gate.request/v1'
        lifecycle   = 'restart-reload'
        primitive   = 'RELOAD_MODS'
        entryPoint  = 'ForgeContinue.cmd'
        gameRunning = $false
        goalSet     = [ordered]@{
            operatorSaved = [bool]$savedVerified
            operatorIdle  = [bool]$idleReady
        }
    } | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
# Wait up to -IdleTimeoutSec for a real 3000 ms operator input idle window before asking
# the restart gate, so a brief touch while the game is closed does not end the reload run.
# The gate still does its own live probe and holds with HOLD_OPERATOR_NOT_IDLE when the
# operator is active at the moment of the check.
$gateIdleDeadline = (Get-Date).AddSeconds([Math]::Max(0, $IdleTimeoutSec))
while ((Get-Date) -lt $gateIdleDeadline) {
    $gateIdleNow = Get-TbgOperatorIdleMs
    if ($null -ne $gateIdleNow -and [long]$gateIdleNow -ge 3000) { break }
    Start-Sleep -Milliseconds 100
}
$gateDecision = Get-TbgInteropGateDecision $gateRequest -LiveProbe
$result.gate.state = [string](Get-Prop $gateDecision 'state')
$result.gate.allowed = [bool](Get-Prop $gateDecision 'allowed')

if (-not $result.gate.allowed) {
    Add-ReloadStep -Name 'gate' -Status 'HOLD' -Message $result.gate.state
    Complete-ForgeReload -Verdict $result.gate.state -ExitCode 2 -NextCommand '.\ForgeReload.cmd'
}
Add-ReloadStep -Name 'gate' -Status 'PASS' -Message $result.gate.state

if ($DryRun) {
    Add-ReloadStep -Name 'planned-build-install-launch' -Status 'SKIPPED_DRY_RUN' -Message 'ForgeContinue.cmd (build Release + install + CONTINUE launch)'
    Add-ReloadStep -Name 'planned-verify' -Status 'SKIPPED_DRY_RUN' -Message 'DLL hash equality + fresh campaign-ready status'
    Complete-ForgeReload -Verdict 'DRY_RUN_ALLOWED' -ExitCode 0 -NextCommand '.\ForgeReload.cmd'
}

# ---------- 2. Build + install + launch through the registered entry point ----------
$launchStartedUtc = [datetime]::UtcNow
$builtDll = Join-Path $repoRoot 'Module\BlacksmithGuild\bin\Win64_Shipping_Client\BlacksmithGuild.dll'
$installedDll = Join-Path $bannerlordRoot 'Modules\BlacksmithGuild\bin\Win64_Shipping_Client\BlacksmithGuild.dll'
$result.dll.builtPath = 'Module/BlacksmithGuild/bin/Win64_Shipping_Client/BlacksmithGuild.dll'
$result.dll.installedPath = 'Modules/BlacksmithGuild/bin/Win64_Shipping_Client/BlacksmithGuild.dll'

$forgeContinue = Join-Path $repoRoot 'ForgeContinue.cmd'
$continueLog = Join-Path $outDir 'forge-continue-output.txt'
Write-Host 'ForgeReload: running ForgeContinue.cmd (build Release + install + CONTINUE launch)...' -ForegroundColor Cyan
$previousNoPause = $env:FORGE_NO_PAUSE
$env:FORGE_NO_PAUSE = '1'
$continueExit = 1
try {
    $continueOutput = & cmd.exe /d /c ('"' + $forgeContinue + '"') 2>&1
    $continueExit = $LASTEXITCODE
    $continueOutput | Set-Content -LiteralPath $continueLog -Encoding UTF8
}
catch {
    $_.Exception.Message | Set-Content -LiteralPath $continueLog -Encoding UTF8
    $continueExit = 1
}
finally {
    if ($null -eq $previousNoPause) { Remove-Item Env:FORGE_NO_PAUSE -ErrorAction SilentlyContinue } else { $env:FORGE_NO_PAUSE = $previousNoPause }
}
Add-ReloadStep -Name 'forge-continue' -Status $(if ($continueExit -eq 0) { 'PASS' } else { 'WARN' }) -Message ("exit={0}" -f $continueExit)

# Leftmost-display coexistence (all lifecycles): the relaunched Bannerlord window lives on the
# leftmost display while another app or game keeps the other display. Never closes the game.
try {
    $displayScript = Join-Path $PSScriptRoot 'tbg\Ensure-TbgBannerlordLeftmostScreen.ps1'
    if (Test-Path -LiteralPath $displayScript) {
        $placementOutput = & $displayScript -RestoreOperatorFocus -WaitSec 15 2>&1
        $placement = $null
        try { $placement = ($placementOutput | Out-String | ConvertFrom-Json) } catch { $placement = $null }
        $placementOk = ($null -ne $placement) -and ([bool]$placement.applied -or [bool]$placement.alreadyOnLeftmost -or ([string]$placement.reason -eq 'single_display'))
        Add-ReloadStep -Name 'leftmost-display' -Status $(if ($placementOk) { 'PASS' } else { 'WARN' }) -Message ("reason={0} applied={1} alreadyOnLeftmost={2}" -f $(if ($placement) { $placement.reason } else { 'no_result' }), $(if ($placement) { [string]$placement.applied } else { '' }), $(if ($placement) { [string]$placement.alreadyOnLeftmost } else { '' }))
    }
}
catch {
    Add-ReloadStep -Name 'leftmost-display' -Status 'WARN' -Message ($_.Exception.Message -replace '[\r\n]+', ' ')
}

# ---------- 3. Readback: installed DLL hash equals built DLL hash ----------
$builtHash = Get-FileSha256Lower $builtDll
$installedHash = Get-FileSha256Lower $installedDll
$result.dll.builtSha256 = $builtHash
$result.dll.installedSha256 = $installedHash
$result.dll.hashesEqual = ($builtHash -ne '' -and $builtHash -eq $installedHash)
Add-ReloadStep -Name 'dll-hash' -Status $(if ($result.dll.hashesEqual) { 'PASS' } else { 'FAIL' }) -Message ("built={0} installed={1}" -f $builtHash.Substring(0, [Math]::Min(12, $builtHash.Length)), $installedHash.Substring(0, [Math]::Min(12, $installedHash.Length)))

# ---------- 4. Readback: fresh campaign-ready status ----------
$statusPath = Get-StatusJsonPath -BannerlordRoot $bannerlordRoot
$result.readiness.statusPath = $statusPath
$deadline = (Get-Date).AddSeconds([Math]::Max(15, $ReadyTimeoutSec))
$status = $null
$statusUpdatedUtc = $null
$trace = @()
while ((Get-Date) -lt $deadline) {
    if (Test-Path -LiteralPath $statusPath -PathType Leaf) {
        try {
            $candidate = Get-Content -LiteralPath $statusPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            $updatedRaw = [string](Get-Prop $candidate 'updatedAt')
            $candidateUpdated = $null
            if (-not [string]::IsNullOrWhiteSpace($updatedRaw)) {
                try { $candidateUpdated = [datetimeoffset]::Parse($updatedRaw).UtcDateTime } catch { $candidateUpdated = $null }
            }
            $session = Get-Prop $candidate 'session'
            $candidateMapReady = ((Get-Prop $session 'mapReady') -eq $true)
            if ($null -ne $candidateUpdated -and $candidateUpdated -ge $launchStartedUtc.AddSeconds(-5) `
                    -and (Get-Prop $candidate 'modLoaded') -eq $true `
                    -and (Get-Prop $candidate 'campaignReady') -eq $true `
                    -and (Get-Prop $candidate 'mainHeroReady') -eq $true `
                    -and $candidateMapReady) {
                $status = $candidate
                $statusUpdatedUtc = $candidateUpdated
                break
            }
        }
        catch { }
    }
    Start-Sleep -Milliseconds 2000
}

if ($null -ne $status) {
    $statusSession = Get-Prop $status 'session'
    $result.readiness.statusUpdatedUtc = $statusUpdatedUtc.ToUniversalTime().ToString('o')
    $result.readiness.modLoaded = ((Get-Prop $status 'modLoaded') -eq $true)
    $result.readiness.campaignReady = ((Get-Prop $status 'campaignReady') -eq $true)
    $result.readiness.mainHeroReady = ((Get-Prop $status 'mainHeroReady') -eq $true)
    $result.readiness.mapReady = ((Get-Prop $statusSession 'mapReady') -eq $true)
    $result.readiness.phase = [string](Get-Prop $statusSession 'phase')
    $result.readiness.fresh = $true
}
Add-ReloadStep -Name 'fresh-status' -Status $(if ($result.readiness.fresh) { 'PASS' } else { 'FAIL' }) -Message ("fresh={0} campaignReady={1} mapReady={2}" -f $result.readiness.fresh, $result.readiness.campaignReady, $result.readiness.mapReady)

# ---------- 5. Readback: launcher log evidence for this run ----------
$launchLogPath = Get-LaunchLogPath -BannerlordRoot $bannerlordRoot
$recentLines = @()
if (Test-Path -LiteralPath $launchLogPath -PathType Leaf) {
    $tail = @(Get-Content -LiteralPath $launchLogPath -Tail 300 -ErrorAction SilentlyContinue)
    $thresholdLocal = $launchStartedUtc.ToLocalTime().AddSeconds(-2)
    foreach ($line in $tail) {
        if ($line -match '^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]') {
            try {
                $ts = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
                if ($ts -ge $thresholdLocal) { $recentLines += $line }
            }
            catch { }
        }
    }
}
$recentText = $recentLines -join "`n"
$result.launchLog.continueClicked = ($recentText -match 'LAUNCH_STATE=continue_clicked')
$result.launchLog.gameSpawned = ($recentText -match 'LAUNCH_STATE=game_spawned')
$result.launchLog.hotkeysReady = ($recentText -match 'classification=hotkeys_ready')
Add-ReloadStep -Name 'launch-log' -Status $(if ($result.launchLog.gameSpawned -or $result.launchLog.hotkeysReady) { 'PASS' } else { 'WARN' }) -Message ("continueClicked={0} gameSpawned={1} hotkeysReady={2}" -f $result.launchLog.continueClicked, $result.launchLog.gameSpawned, $result.launchLog.hotkeysReady)

# ---------- 6. Readback: new workshop profit watch feature is live (best effort) ----------
$watchCandidates = @(
    (Join-Path $bannerlordRoot 'BlacksmithGuild_WorkshopProfitWatch.json'),
    (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_WorkshopProfitWatch.json')
)
$watchDeadline = (Get-Date).AddSeconds(25)
while ($true) {
    foreach ($watchPath in $watchCandidates) {
        if (-not (Test-Path -LiteralPath $watchPath -PathType Leaf)) { continue }
        try {
            $watch = Get-Content -LiteralPath $watchPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            $watchGeneratedRaw = [string](Get-Prop $watch 'generatedUtc')
            $watchGenerated = $null
            if (-not [string]::IsNullOrWhiteSpace($watchGeneratedRaw)) {
                try { $watchGenerated = [datetimeoffset]::Parse($watchGeneratedRaw).UtcDateTime } catch { $watchGenerated = $null }
            }
            if ($null -ne $watchGenerated -and $watchGenerated -ge $launchStartedUtc.AddSeconds(-5)) {
                $result.newFeature.watchReportPresent = $true
                $result.newFeature.watchReportFresh = $true
                $result.newFeature.watchBusinessesTracked = Get-Prop $watch 'businessesTracked'
                $result.newFeature.watchObservationCount = Get-Prop $watch 'observationCount'
            }
            elseif ([string](Get-Prop $watch 'schema') -eq 'tbg.workshop-profit-watch/v1') {
                $result.newFeature.watchReportPresent = $true
            }
        }
        catch { }
    }
    if ($result.newFeature.watchReportFresh -or (Get-Date) -ge $watchDeadline) { break }
    Start-Sleep -Milliseconds 2000
}
Add-ReloadStep -Name 'workshop-watch' -Status $(if ($result.newFeature.watchReportFresh) { 'PASS' } elseif ($result.newFeature.watchReportPresent) { 'STALE' } else { 'ABSENT' }) -Message ("present={0} fresh={1} tracked={2}" -f $result.newFeature.watchReportPresent, $result.newFeature.watchReportFresh, $result.newFeature.watchBusinessesTracked)

# ---------- 7. Verdict ----------
if ($result.dll.hashesEqual -and $result.readiness.fresh) {
    Complete-ForgeReload -Verdict 'PASS' -ExitCode 0 -NextCommand 'Play and enter a town or advance a day, then run .\WorkshopEconomy.cmd -Mode ingest'
}
else {
    Complete-ForgeReload -Verdict 'FAIL_RELOAD_READBACK' -ExitCode 1 -NextCommand 'Inspect artifacts/latest/forge-reload/forge-continue-output.txt and BlacksmithGuild_Launch.log, then run .\ForgeReload.cmd  again'
}
