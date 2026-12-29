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
#   4. verifies a FRESH save created for this close request: a fresh operator save, or the mod
#      auto-save PrepareReloadCloseNow saves TBG_AI_AUTHORED_Reload_<time>, verifies it, and
#      clean-quits via Utilities.QuitGame(); a stale save on disk or a reload-save artifact from
#      an earlier request never proves the close (fresh-save-only: hold, never close on it);
#   5. otherwise closes the game window gracefully (WM_CLOSE) only after the save is verified
#      stable; never Alt+F4 or a process kill;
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
    closePolicy  = [ordered]@{ requiresAuthorization = $false; idleThresholdMs = 3000; goalSetGate = $false; aiAuthoredSaveFallback = $true; saveVerified = $true; freshSaveRequired = $true; staleSaveFallbackAllowed = $false; freshSaveReason = '' }
    preflight    = [ordered]@{ gameRunning = $false; gameRunningAtStart = $false; launcherPid = $null; operatorIdleMs = $null; modSelected = $false; activity = '' }
    save         = [ordered]@{ verified = $false; saveName = ''; saveFileName = ''; saveBytes = 0; saveLastWriteUtc = $null; saveSha256 = ''; operatorSaveReused = $false; aiSaveCreated = $false; source = ''; thresholdUtc = $null; modArtifactPresent = $false; modAckResult = ''; closeMethod = ''; gameExited = $false }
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

function Get-NextInboxSequence {
    $max = 0
    foreach ($p in @((Join-Path $bannerlordRoot 'BlacksmithGuild_CommandAck.json'), (Join-Path $bannerlordRoot 'BlacksmithGuild_CommandInbox.json'))) {
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            try {
                $j = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                $s = Get-Prop $j 'sequence'
                if ($null -ne $s -and [int]$s -gt $max) { $max = [int]$s }
            }
            catch { }
        }
    }
    return $max + 1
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
    # Fresh-only: accepts a save written inside the fresh window (a fresh operator save or a
    # TBG_AI_AUTHORED_ save created for this close request). A stale save is never a verified
    # save: return $null so the lifecycle holds instead of closing the game on old progress.
    param([datetime]$ThresholdUtc)
    $savesRoot = Join-Path (Get-BannerlordDocsRoot) 'Game Saves'
    $freshFile = Get-TbgFreshSaveFile -SavesRoot $savesRoot -ThresholdUtc $ThresholdUtc -NowUtc ([datetime]::UtcNow)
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

function Send-PrepareReloadCloseNow {
    # Ask the mod to save TBG_AI_AUTHORED_Reload_<time>, verify it, and clean-quit via
    # Utilities.QuitGame(). Any reload-save artifact from an earlier request is deleted first.
    # An artifact counts only when this close request asked for it AND its save file on disk is
    # fresh (write time after request start, bytes, sha256). No fresh save means verified=$false
    # and ForgeReload holds without closing; a stale artifact or stale save is never reused.
    param([datetime]$RequestStartUtc = [datetime]::UtcNow)
    try {
        $reloadSave = Join-Path $bannerlordRoot 'BlacksmithGuild_ReloadSave.json'
        if (Test-Path -LiteralPath $reloadSave -PathType Leaf) {
            Remove-Item -LiteralPath $reloadSave -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $reloadSave -PathType Leaf) {
            return [pscustomobject]@{ sent = $false; verified = $false; artifact = $null; ack = 'stale_reload_artifact_not_cleared' }
        }
        $ackPath = Join-Path $bannerlordRoot 'BlacksmithGuild_CommandAck.json'
        if (Test-Path -LiteralPath $ackPath -PathType Leaf) {
            Remove-Item -LiteralPath $ackPath -Force -ErrorAction SilentlyContinue
        }
        $inboxPath = Join-Path $bannerlordRoot 'BlacksmithGuild_CommandInbox.json'
        $sequence = Get-NextInboxSequence
        $now = [datetime]::UtcNow.ToString('o')
        $inbox = [ordered]@{
            sequence = $sequence
            command = 'PrepareReloadCloseNow'
            source = 'forge-reload'
            requestedUtc = $now
        }
        [IO.File]::WriteAllText($inboxPath, (($inbox | ConvertTo-Json -Depth 4) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
        $deadline = (Get-Date).AddSeconds([Math]::Max(5, $ModAckTimeoutSec))
        $lastReason = 'timeout'
        while ((Get-Date) -lt $deadline) {
            if (Test-Path -LiteralPath $reloadSave -PathType Leaf) {
                try {
                    $artifact = Get-Content -LiteralPath $reloadSave -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    $artifactVerified = ((Get-Prop $artifact 'verified') -eq $true)
                    $saveFileName = [string](Get-Prop $artifact 'saveFileName')
                    $savePath = Get-ReloadArtifactSavePath -SaveFileName $saveFileName
                    $evidence = Test-TbgReloadSaveEvidence `
                        -SaveFilePath ([string]$savePath) `
                        -ArtifactVerified $artifactVerified `
                        -ArtifactRequestedUtc (Get-Prop $artifact 'requestedUtc') `
                        -ArtifactSaveLastWriteUtc (Get-Prop $artifact 'saveLastWriteUtc') `
                        -ArtifactSaveBytes ([long](Get-Prop $artifact 'saveBytes')) `
                        -ArtifactSaveSha256 ([string](Get-Prop $artifact 'saveSha256')) `
                        -RequestStartUtc $RequestStartUtc `
                        -NowUtc ([datetime]::UtcNow)
                    if ($evidence.ok) {
                        return [pscustomobject]@{ sent = $true; verified = $true; artifact = $artifact; ack = 'verified'; reason = $evidence.reason }
                    }
                    $lastReason = 'artifact_rejected:' + $evidence.reason
                    if ($artifactVerified -and $evidence.reason -eq 'save_file_missing') {
                        Start-Sleep -Milliseconds 500
                        continue
                    }
                    if ($artifactVerified) {
                        return [pscustomobject]@{ sent = $true; verified = $false; artifact = $artifact; ack = $lastReason }
                    }
                }
                catch { }
            }
            if (Test-Path -LiteralPath $ackPath -PathType Leaf) {
                try {
                    $ack = Get-Content -LiteralPath $ackPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    if ([int](Get-Prop $ack 'sequence') -eq $sequence) { return [pscustomobject]@{ sent = $true; verified = $false; artifact = $null; ack = [string](Get-Prop $ack 'result') } }
                }
                catch { }
            }
            Start-Sleep -Milliseconds 500
        }
        return [pscustomobject]@{ sent = $true; verified = $false; artifact = $null; ack = $lastReason }
    }
    catch { return [pscustomobject]@{ sent = $false; verified = $false; artifact = $null; ack = $_.Exception.Message } }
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

# Save-verified close rule (all lifecycles): 3000 ms operator input idle, a safe game
# screen, and a verified save (fresh operator save or TBG_AI_AUTHORED_Reload_* mod
# auto-save fallback). No human authorization file and no goal-set gate.
$result.closeGate.state = 'PENDING'

if ($gameRunning) {
    $thresholdUtc = [datetime]::UtcNow.AddSeconds(-[Math]::Max(0, $OperatorSaveGraceSec))
    if (-not [string]::IsNullOrWhiteSpace($OperatorSavedSinceUtc)) {
        try { $thresholdUtc = [datetimeoffset]::Parse($OperatorSavedSinceUtc).UtcDateTime }
        catch {
            Add-ReloadStep -Name 'save-close' -Status 'HOLD' -Message ("invalid -OperatorSavedSinceUtc: {0}" -f $OperatorSavedSinceUtc)
            Complete-ForgeReload -Verdict 'HOLD_INVALID_REQUEST' -ExitCode 1 -NextCommand '.\ForgeReload.cmd'
        }
    }
    $result.save.thresholdUtc = $thresholdUtc.ToString('o')

    if ($DryRun) {
        Add-ReloadStep -Name 'planned-save-verified-close' -Status 'SKIPPED_DRY_RUN' -Message 'require 3000 ms operator idle and safe activity, verify a fresh save or the TBG_AI_AUTHORED_Reload_* mod auto-save, then close cleanly (Utilities.QuitGame or WM_CLOSE)'
        Add-ReloadStep -Name 'planned-build-install-launch' -Status 'SKIPPED_DRY_RUN' -Message 'ForgeContinue.cmd (build Release + install + CONTINUE launch)'
        Complete-ForgeReload -Verdict 'DRY_RUN_ALLOWED' -ExitCode 0 -NextCommand '.\ForgeReload.cmd'
    }

    $closeIdleReady = $false
    $closeIdleDetail = ''
    try {
        $closeIdleMs = Wait-TbgOperatorIdleForGameEffect -MinIdleMs 3000 -TimeoutMs ([Math]::Max(0, $IdleTimeoutSec * 1000)) -Purpose 'forge_reload_save_close'
        $closeIdleReady = $true
        $result.preflight.operatorIdleMs = [long]$closeIdleMs
    }
    catch { $closeIdleDetail = $_.Exception.Message }
    if (-not $closeIdleReady) {
        Add-ReloadStep -Name 'save-close' -Status 'HOLD' -Message ("operator idle check failed: {0}" -f $closeIdleDetail)
        Complete-ForgeReload -Verdict 'HOLD_OPERATOR_NOT_IDLE' -ExitCode 2 -NextCommand 'Stop using keyboard and mouse for 3 seconds, then run .\ForgeReload.cmd'
    }

    $safeCheck = Get-LiveActivitySafe
    $safeDeadline = (Get-Date).AddSeconds([Math]::Max(0, $WaitForSafeSec))
    while (-not $safeCheck.safe -and (Get-Date) -lt $safeDeadline) {
        Start-Sleep -Milliseconds 2000
        $safeCheck = Get-LiveActivitySafe
    }
    $result.preflight.activity = [string]$safeCheck.activity.activity
    if (-not $safeCheck.safe) {
        $holdReason = if ($safeCheck.activity.observed -ne $true) { 'HOLD_GAME_CONTEXT_REQUIRED' } else { 'HOLD_OPERATOR_IN_PROGRESS' }
        Add-ReloadStep -Name 'save-close-activity' -Status 'HOLD' -Message ("{0}: activity={1} {2}" -f $holdReason, $safeCheck.activity.activity, $safeCheck.activity.reason)
        Complete-ForgeReload -Verdict $holdReason -ExitCode 2 -NextCommand 'Finish the battle, dialogue, trade, or crafting, then run .\ForgeReload.cmd'
    }
    Add-ReloadStep -Name 'save-close-activity' -Status 'PASS' -Message ("activity={0} safe" -f $safeCheck.activity.activity)

    # Fresh-save-only contract: a save is verified only when written for THIS close request.
    # A fresh operator save wins. If none is fresh, ask the mod to auto-save
    # TBG_AI_AUTHORED_Reload_* and clean-quit (PrepareReloadCloseNow). Older builds or a failed
    # auto-save never fall back to a stale save on disk: the lifecycle holds and keeps the game.
    $saveFile = Get-VerifiedSaveCandidate -ThresholdUtc $thresholdUtc
    $modAutoSaveUsed = $false
    if ($null -eq $saveFile -or -not $saveFile.fresh) {
        # The close must pass the interop gate SAVE_VERIFIED_CLOSE decision first. The mod
        # command below saves, verifies the TBG_AI_AUTHORED_Reload_* file, and then quits.
        $modCloseGate = Get-ForgeReloadCloseGateDecision -OperatorSaved $true -OperatorIdle $true
        $result.closeGate.state = [string](Get-Prop $modCloseGate 'state')
        $result.closeGate.allowed = [bool](Get-Prop $modCloseGate 'allowed')
        if (-not $result.closeGate.allowed) {
            Add-ReloadStep -Name 'save-verified-close-decision' -Status 'HOLD' -Message $result.closeGate.state
            Complete-ForgeReload -Verdict $result.closeGate.state -ExitCode 2 -NextCommand '.\ForgeReload.cmd'
        }
        Add-ReloadStep -Name 'save-verified-close-decision' -Status 'PASS' -Message $result.closeGate.state
        Add-ReloadStep -Name 'mod-auto-save' -Status 'REQUESTED' -Message 'asking the mod to save TBG_AI_AUTHORED_Reload_* and clean-quit via Utilities.QuitGame'
        $closeRequestStartUtc = [datetime]::UtcNow
        $autoSave = Send-PrepareReloadCloseNow -RequestStartUtc $closeRequestStartUtc
        $result.save.modAckResult = [string]$autoSave.ack
        $result.closePolicy.freshSaveReason = [string]$autoSave.ack
        if ($autoSave.verified -eq $true) {
            $artifact = $autoSave.artifact
            $result.save.saveName = [string](Get-Prop $artifact 'saveName')
            $result.save.saveFileName = [string](Get-Prop $artifact 'saveFileName')
            $result.save.saveBytes = [long](Get-Prop $artifact 'saveBytes')
            $result.save.saveLastWriteUtc = [string](Get-Prop $artifact 'saveLastWriteUtc')
            $result.save.saveSha256 = [string](Get-Prop $artifact 'saveSha256')
            $result.save.source = 'mod-auto-save'
            $result.save.aiSaveCreated = $true
            $result.save.operatorSaveReused = $false
            $result.save.verified = $true
            $result.save.closeMethod = 'mod_clean_quit_Utilities_QuitGame'
            $modAutoSaveUsed = $true
            $savedVerified = $true
            $exited = Wait-GameExit -TimeoutSec $SaveCloseTimeoutSec
            $result.save.gameExited = $exited
            if (-not $exited) {
                Complete-ForgeReload -Verdict 'HOLD_CLOSE_NOT_CONFIRMED' -ExitCode 2 -NextCommand 'Wait for the game to exit, then run .\ForgeReload.cmd'
            }
            $result.preflight.gameRunning = $false
            Add-ReloadStep -Name 'save-verified' -Status 'PASS' -Message ("mod auto-save verified: {0} bytes={1}" -f $result.save.saveName, $result.save.saveBytes)
            Add-ReloadStep -Name 'save-verified-close' -Status 'PASS' -Message $result.save.closeMethod
        }
        else {
            Add-ReloadStep -Name 'mod-auto-save' -Status 'FALLBACK' -Message ("mod did not produce a fresh verified auto-save ({0}); checking only for a fresh save on disk (never a stale save)" -f $autoSave.ack)
            $saveFile = Get-VerifiedSaveCandidate -ThresholdUtc $thresholdUtc
        }
    }

    if (-not $modAutoSaveUsed) {
        if ($null -eq $saveFile -or -not $saveFile.fresh) {
            Add-ReloadStep -Name 'save-verified' -Status 'HOLD' -Message 'no fresh save for this close request on disk; stale saves never satisfy the close'
            Complete-ForgeReload -Verdict 'HOLD_RELOAD_SAVE_REQUIRED' -ExitCode 2 -NextCommand 'Save the campaign in the game while idle, then run .\ForgeReload.cmd'
        }
        Start-Sleep -Milliseconds 1200
        $fiNow = Get-Item -LiteralPath $saveFile.path -ErrorAction SilentlyContinue
        if ($null -eq $fiNow -or [long]$fiNow.Length -ne $saveFile.bytes -or $fiNow.LastWriteTimeUtc -ne $saveFile.lastWriteUtc) {
            Add-ReloadStep -Name 'save-verified' -Status 'HOLD' -Message 'save file changed while verifying; re-run after the save finishes'
            Complete-ForgeReload -Verdict 'HOLD_SAVE_NOT_VERIFIED' -ExitCode 2 -NextCommand 'Wait for the save to finish, then run .\ForgeReload.cmd'
        }
        if ((Get-FileSha256Lower $saveFile.path) -ne [string]$saveFile.sha256) {
            Add-ReloadStep -Name 'save-verified' -Status 'HOLD' -Message 'save file hash changed while verifying; re-run after the save finishes'
            Complete-ForgeReload -Verdict 'HOLD_SAVE_NOT_VERIFIED' -ExitCode 2 -NextCommand 'Wait for the save to finish, then run .\ForgeReload.cmd'
        }
        $freshNow = [boolean]($fiNow.LastWriteTimeUtc -ge ([datetime]::UtcNow.AddSeconds(-[Math]::Max(0, $OperatorSaveGraceSec))))
        if (-not $freshNow) {
            Add-ReloadStep -Name 'save-verified' -Status 'HOLD' -Message 'save is no longer fresh at close time; stale saves never satisfy the close'
            Complete-ForgeReload -Verdict 'HOLD_RELOAD_SAVE_REQUIRED' -ExitCode 2 -NextCommand 'Save the campaign in the game while idle, then run .\ForgeReload.cmd'
        }
        $result.save.saveName = $saveFile.name
        $result.save.saveFileName = [IO.Path]::GetFileName($saveFile.path)
        $result.save.saveBytes = [long]$saveFile.bytes
        $result.save.saveLastWriteUtc = $saveFile.lastWriteUtc.ToString('o')
        $result.save.saveSha256 = [string]$saveFile.sha256
        $result.save.operatorSaveReused = (-not [bool]$saveFile.aiAuthored)
        $result.save.aiSaveCreated = [bool]$saveFile.aiAuthored
        $result.save.source = if ($saveFile.aiAuthored) { 'ai-authored-save-on-disk' } else { 'operator-save-on-disk' }
        $result.save.modAckResult = 'not_used'
        $result.save.verified = $true
        $savedVerified = $true
        Add-ReloadStep -Name 'save-verified' -Status 'PASS' -Message ("save verified on disk: {0} source={1} bytes={2} lastWriteUtc={3}" -f $result.save.saveName, $result.save.source, $result.save.saveBytes, $result.save.saveLastWriteUtc)

        $reIdleReady = $false
        try {
            $null = Wait-TbgOperatorIdleForGameEffect -MinIdleMs 3000 -TimeoutMs ([Math]::Max(0, $IdleTimeoutSec * 1000)) -Purpose 'forge_reload_verified_close'
            $reIdleReady = $true
        }
        catch { }
        if (-not $reIdleReady) {
            Complete-ForgeReload -Verdict 'HOLD_OPERATOR_NOT_IDLE' -ExitCode 2 -NextCommand 'Stop using keyboard and mouse for 3 seconds, then run .\ForgeReload.cmd'
        }
        $safeBeforeClose = Get-LiveActivitySafe
        if (-not $safeBeforeClose.safe) {
            $holdReason = if ($safeBeforeClose.activity.observed -ne $true) { 'HOLD_GAME_CONTEXT_REQUIRED' } else { 'HOLD_OPERATOR_IN_PROGRESS' }
            Complete-ForgeReload -Verdict $holdReason -ExitCode 2 -NextCommand 'Finish the battle, dialogue, trade, or crafting, then run .\ForgeReload.cmd'
        }

        # Single decision authority for the save-verified close: verified save, 3000 ms idle,
        # and safe game activity. No authorization file and no goal-set gate.
        $approvedClose = Get-TbgOperatorApprovedCloseDecision -RepoRoot $repoRoot -OperatorSaved ([bool]$savedVerified) -OperatorIdle $reIdleReady -ActivitySafe ([bool]$safeBeforeClose.safe) -SaveVerified ([bool]$result.save.verified)
        if (-not $approvedClose.allowed) {
            Add-ReloadStep -Name 'save-verified-close-decision' -Status 'HOLD' -Message ("{0}: {1}" -f $approvedClose.state, $approvedClose.reason)
            Complete-ForgeReload -Verdict ([string]$approvedClose.state) -ExitCode ([int]$approvedClose.exitCode) -NextCommand '.\ForgeReload.cmd'
        }
        $closeGateDecision = Get-ForgeReloadCloseGateDecision -OperatorSaved ([bool]$savedVerified) -OperatorIdle $reIdleReady
        $result.closeGate.state = [string](Get-Prop $closeGateDecision 'state')
        $result.closeGate.allowed = [bool](Get-Prop $closeGateDecision 'allowed')
        if (-not $result.closeGate.allowed) {
            Add-ReloadStep -Name 'save-verified-close-decision' -Status 'HOLD' -Message $result.closeGate.state
            Complete-ForgeReload -Verdict $result.closeGate.state -ExitCode 2 -NextCommand '.\ForgeReload.cmd'
        }
        Add-ReloadStep -Name 'save-verified-close-decision' -Status 'PASS' -Message $result.closeGate.state
        # Final coalescence check: every close condition must still hold at the moment of close.
        $finalIdleMs = $null
        try { $finalIdleMs = Get-TbgOperatorIdleMs } catch { $finalIdleMs = $null }
        $finalActivity = Get-LiveActivitySafe
        if ($null -eq $finalIdleMs -or [long]$finalIdleMs -lt 3000 -or -not $finalActivity.safe) {
            $finalVerdict = if (-not $finalActivity.safe -and $finalActivity.activity.observed -eq $true) { 'HOLD_OPERATOR_IN_PROGRESS' } else { 'HOLD_OPERATOR_NOT_IDLE' }
            Add-ReloadStep -Name 'save-verified-close-recheck' -Status 'HOLD' -Message ("$finalVerdict at close time (idleMs=$finalIdleMs)")
            Complete-ForgeReload -Verdict $finalVerdict -ExitCode 2 -NextCommand '.\ForgeReload.cmd'
        }
        Add-ReloadStep -Name 'save-verified-close-recheck' -Status 'PASS' -Message ("idleMs=$finalIdleMs activity=$($finalActivity.activity.activity)")
        $closeDetail = Stop-VerifiedGameWindow
        Add-ReloadStep -Name 'save-verified-close-request' -Status 'SENT' -Message $closeDetail
        $exited = Wait-GameExit -TimeoutSec $SaveCloseTimeoutSec
        $result.save.gameExited = $exited
        if ($exited) {
            $result.save.closeMethod = 'verified_save_window_close_WM_CLOSE'
            $result.preflight.gameRunning = $false
            Add-ReloadStep -Name 'save-verified-close' -Status 'PASS' -Message $result.save.closeMethod
        }
        else {
            Add-ReloadStep -Name 'save-verified-close' -Status 'HOLD' -Message 'window close did not exit the game; no kill was attempted'
            Complete-ForgeReload -Verdict 'HOLD_CLOSE_NOT_CONFIRMED' -ExitCode 2 -NextCommand 'Wait for the game to exit, then run .\ForgeReload.cmd'
        }
    }
}

if (-not $gameRunning) {
    # A prior invocation may have saved and cleanly closed the game before the relaunch step
    # finished. Reuse that verified mod reload-save artifact as the save-verified proof for the
    # restart gate so the relaunch can continue without saving twice.
    $reloadArtifactPath = Join-Path $bannerlordRoot 'BlacksmithGuild_ReloadSave.json'
    if (Test-Path -LiteralPath $reloadArtifactPath -PathType Leaf) {
        try {
            $reloadArtifact = Get-Content -LiteralPath $reloadArtifactPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            if ((Get-Prop $reloadArtifact 'verified') -eq $true) {
                $artifactFileName = [string](Get-Prop $reloadArtifact 'saveFileName')
                $savesRoot = Join-Path (Get-BannerlordDocsRoot) 'Game Saves'
                $artifactSavePath = @(
                    (Join-Path $savesRoot $artifactFileName),
                    (Join-Path $savesRoot ('Native\' + $artifactFileName))
                ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
                if ($artifactSavePath) {
                    $artifactFile = Get-Item -LiteralPath $artifactSavePath
                    $artifactAgeSec = ([datetime]::UtcNow - $artifactFile.LastWriteTimeUtc).TotalSeconds
                    $artifactWriteUtc = ConvertTo-TbgUtcDateTime (Get-Prop $reloadArtifact 'saveLastWriteUtc')
                    $artifactRequestedUtc = ConvertTo-TbgUtcDateTime (Get-Prop $reloadArtifact 'requestedUtc')
                    $artifactFileAgeSec = ([datetime]::UtcNow - (Get-Item -LiteralPath $reloadArtifactPath).LastWriteTimeUtc).TotalSeconds
                    $artifactShaOk = ((Get-FileSha256Lower $artifactSavePath) -eq ([string](Get-Prop $reloadArtifact 'saveSha256')).ToLowerInvariant())
                    $artifactTimestampOk = ($null -ne $artifactWriteUtc -and [Math]::Abs(($artifactFile.LastWriteTimeUtc - $artifactWriteUtc.Value).TotalSeconds) -le 2)
                    if ($artifactFile.Length -gt 0 -and $artifactAgeSec -ge 0 -and $artifactAgeSec -le [Math]::Max(60, $OperatorSaveGraceSec) -and $artifactFileAgeSec -ge 0 -and $artifactFileAgeSec -le [Math]::Max(60, $OperatorSaveGraceSec) -and $null -ne $artifactRequestedUtc -and $artifactShaOk -and $artifactTimestampOk) {
                        $savedVerified = $true
                        $result.save.verified = $true
                        $result.save.source = 'verified-reload-save-artifact'
                        $result.save.saveName = [string](Get-Prop $reloadArtifact 'saveName')
                        $result.save.saveFileName = $artifactFileName
                        $result.save.saveBytes = [long]$artifactFile.Length
                        $result.save.saveLastWriteUtc = $artifactFile.LastWriteTimeUtc.ToString('o')
                        $result.save.saveSha256 = [string](Get-Prop $reloadArtifact 'saveSha256')
                        $result.save.aiSaveCreated = [bool](Get-Prop $reloadArtifact 'aiSaveCreated')
                        $result.save.operatorSaveReused = [bool](Get-Prop $reloadArtifact 'operatorSaveReused')
                        $result.save.closeMethod = 'mod_clean_quit_Utilities_QuitGame'
                        $result.save.gameExited = $true
                        Add-ReloadStep -Name 'save-verified' -Status 'PASS' -Message ("reused verified reload save artifact: {0} bytes={1} ageSec={2:0}" -f $result.save.saveName, $result.save.saveBytes, $artifactAgeSec)
                    }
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

$idleReady = $false
$idleDetail = ''
try {
    $idleMs = Wait-TbgOperatorIdleForGameEffect -MinIdleMs 3000 -TimeoutMs ([Math]::Max(0, $IdleTimeoutSec * 1000)) -Purpose 'forge_reload_preflight'
    $idleReady = $true
    $result.preflight.operatorIdleMs = [long]$idleMs
}
catch {
    $idleDetail = $_.Exception.Message
    $idleMs = Get-TbgOperatorIdleMs
    if ($null -ne $idleMs) { $result.preflight.operatorIdleMs = [long]$idleMs }
}
if (-not $idleReady) {
    Add-ReloadStep -Name 'preflight' -Status 'HOLD' -Message ("operator idle check failed: {0}" -f $idleDetail)
    Complete-ForgeReload -Verdict 'HOLD_OPERATOR_NOT_IDLE' -ExitCode 2 -NextCommand 'Stop using keyboard and mouse for 3 seconds, then run .\ForgeReload.cmd '
}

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
