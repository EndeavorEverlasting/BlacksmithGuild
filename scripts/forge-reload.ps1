#!/usr/bin/env pwsh
# Deterministic reload-latest lifecycle (Strangler replacement for manual agent orchestration).
#
# Save-verified close and reload of the latest mod build.
#
# If the game is running:
#   1. waits for 3000 ms of operator input idle and checks the close gate
#      (lifecycle restart-reload, primitive SAVE_VERIFIED_CLOSE, entry ForgeReload.cmd);
#   2. yields with HOLD_OPERATOR_IN_PROGRESS while game status is battle, mission, dialogue,
#      trade, crafting, inventory, or unknown;
#   3. requires a fresh operator restart authorization created only by the human operator
#      through Authorize-TbgRestart.cmd; -GoalIncludesRestart alone never authorizes a restart;
#   4. verifies a fresh operator save on disk (non-AI-authored) and never asks the mod to
#      create an AI-authored save for the close;
#   5. closes the game window gracefully (WM_CLOSE) only after the save is verified stable;
#      never Alt+F4 or a process kill;
#   6. consumes the single-use authorization, checks the restart gate (primitive RELOAD_MODS),
#      runs ForgeContinue.cmd (build Release, install, CONTINUE launch), verifies installed DLL
#      == built DLL and fresh campaign-ready status;
#   7. writes a result artifact and a chained lifecycle provenance record.
#
# Usage (the operator first runs Authorize-TbgRestart.cmd and saves in the game):
#   ForgeReload.cmd -OperatorSaved -GoalIncludesRestart
#   ForgeReload.cmd -OperatorSaved -GoalIncludesRestart -DryRun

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
    restartAuthorization = [ordered]@{ required = $true; valid = $false; state = ''; id = ''; expiresAtUtc = $null; reason = ''; consumed = $false }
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

function Get-SaveCloseGateDecision {
    param([bool]$OperatorIdle, [bool]$OperatorSavedNow, [string]$EntryPoint = 'ForgeReload.cmd')
    $req = ([ordered]@{
        schema      = 'tbg.interop-gate.request/v1'
        lifecycle   = 'restart-reload'
        primitive   = 'SAVE_VERIFIED_CLOSE'
        entryPoint  = $EntryPoint
        gameRunning = $true
        goalSet     = [ordered]@{
            operatorSaved         = $OperatorSavedNow
            operatorIdle          = $OperatorIdle
            restartWithLatestMods = [bool]$GoalIncludesRestart
        }
    } | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
    return Get-TbgInteropGateDecision $req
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

function Get-FreshOperatorSaveFile {
    param([datetime]$ThresholdUtc)
    $savesRoot = Join-Path (Get-BannerlordDocsRoot) 'Game Saves'
    if (-not (Test-Path -LiteralPath $savesRoot -PathType Container)) { return $null }
    try {
        $candidate = @(Get-ChildItem -LiteralPath $savesRoot -Filter '*.sav' -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notlike 'TBG_AI_AUTHORED_*' } |
            Where-Object { $_.LastWriteTimeUtc -ge $ThresholdUtc -and $_.LastWriteTimeUtc -le [datetime]::UtcNow.AddSeconds(60) -and $_.Length -gt 0 } |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -First 1)
        if ($candidate.Count -eq 0) { return $null }
        $file = $candidate[0]
        return [pscustomobject]@{
            path = $file.FullName
            name = [IO.Path]::GetFileNameWithoutExtension($file.Name)
            bytes = [long]$file.Length
            lastWriteUtc = $file.LastWriteTimeUtc
            sha256 = (Get-FileSha256Lower $file.FullName)
        }
    }
    catch { return $null }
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
    $details = @()
    foreach ($name in @('Bannerlord', 'TaleWorlds.MountAndBlade.Launcher')) {
        foreach ($proc in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            try {
                if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
                    $ok = $proc.CloseMainWindow()
                    $details += ("{0} PID {1} CloseMainWindow={2}" -f $proc.ProcessName, $proc.Id, $ok)
                }
            }
            catch {
                $details += ("{0} close failed: {1}" -f $name, $_.Exception.Message)
            }
        }
    }
    return ($details -join '; ')
}

function Wait-GameExit {
    param([int]$TimeoutSec)
    $deadline = (Get-Date).AddSeconds([Math]::Max(5, $TimeoutSec))
    while ((Get-Date) -lt $deadline) {
        $s = Get-GameRunningState
        if (-not $s.running) { return $true }
        Start-Sleep -Milliseconds 1000
    }
    $s = Get-GameRunningState
    return (-not $s.running)
}

$state = Get-GameRunningState
$launcherPid = $state.launcherPid
$gameRunning = [bool]$state.running
$result.preflight.gameRunning = $gameRunning
$result.preflight.gameRunningAtStart = $gameRunning
$result.preflight.launcherPid = $launcherPid
$savedVerified = [bool]$OperatorSaved

# Operator restart authorization is a fresh single-use artifact written only by the human
# operator through Authorize-TbgRestart.cmd. -GoalIncludesRestart is only a claim that
# restart is in the goal set; it does not authorize anything by itself.
$restartAuth = Test-TbgOperatorRestartAuthorization -RepoRoot $repoRoot
$result.restartAuthorization.valid = [bool]$restartAuth.valid
$result.restartAuthorization.state = [string]$restartAuth.state
$result.restartAuthorization.id = [string]$restartAuth.id
$result.restartAuthorization.expiresAtUtc = $restartAuth.expiresAtUtc
$result.restartAuthorization.reason = [string]$restartAuth.reason
if (-not $GoalIncludesRestart -or -not $restartAuth.valid) {
    Add-ReloadStep -Name 'restart-authorization' -Status 'HOLD' -Message ("goalIncludesRestart={0} authorized={1} reason={2}" -f [bool]$GoalIncludesRestart, [bool]$restartAuth.valid, $restartAuth.reason)
    Complete-ForgeReload -Verdict 'HOLD_RESTART_NOT_AUTHORIZED' -ExitCode 2 -NextCommand 'Ask the operator to save in the game and run .\Authorize-TbgRestart.cmd, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
}
Add-ReloadStep -Name 'restart-authorization' -Status 'PASS' -Message ("operator restart authorization id={0} expiresAtUtc={1}" -f $restartAuth.id, $restartAuth.expiresAtUtc)

if ($gameRunning) {
    $thresholdUtc = [datetime]::UtcNow.AddSeconds(-[Math]::Max(0, $OperatorSaveGraceSec))
    if (-not [string]::IsNullOrWhiteSpace($OperatorSavedSinceUtc)) {
        try { $thresholdUtc = [datetimeoffset]::Parse($OperatorSavedSinceUtc).UtcDateTime }
        catch {
            Add-ReloadStep -Name 'save-close' -Status 'HOLD' -Message ("invalid -OperatorSavedSinceUtc: {0}" -f $OperatorSavedSinceUtc)
            Complete-ForgeReload -Verdict 'HOLD_INVALID_REQUEST' -ExitCode 1 -NextCommand '.\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
        }
    }
    $result.save.thresholdUtc = $thresholdUtc.ToString('o')

    if ($DryRun) {
        Add-ReloadStep -Name 'planned-restart-authorization' -Status 'SKIPPED_DRY_RUN' -Message ("authorization id={0} would be consumed once the close proceeds" -f $restartAuth.id)
        Add-ReloadStep -Name 'planned-save-verified-close' -Status 'SKIPPED_DRY_RUN' -Message 'verify a fresh operator save on disk (non-AI-authored), require 3000 ms operator idle and safe activity, then close the game window gracefully (WM_CLOSE)'
        Add-ReloadStep -Name 'planned-build-install-launch' -Status 'SKIPPED_DRY_RUN' -Message 'ForgeContinue.cmd (build Release + install + CONTINUE launch)'
        Complete-ForgeReload -Verdict 'DRY_RUN_ALLOWED' -ExitCode 0 -NextCommand '.\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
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
        Complete-ForgeReload -Verdict 'HOLD_OPERATOR_NOT_IDLE' -ExitCode 2 -NextCommand 'Stop using keyboard and mouse for 3 seconds, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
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
        Complete-ForgeReload -Verdict $holdReason -ExitCode 2 -NextCommand 'Finish the battle, dialogue, trade, or crafting, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
    Add-ReloadStep -Name 'save-close-activity' -Status 'PASS' -Message ("activity={0} safe" -f $safeCheck.activity.activity)

    # The operator must have saved in game. An AI-authored save is never accepted as the basis
    # for closing, and ForgeReload never asks the mod to create one.
    $saveFile = Get-FreshOperatorSaveFile -ThresholdUtc $thresholdUtc
    if ($null -eq $saveFile) {
        Add-ReloadStep -Name 'save-verified' -Status 'HOLD' -Message 'no fresh operator save on disk (AI-authored saves are not accepted)'
        Complete-ForgeReload -Verdict 'HOLD_RELOAD_SAVE_REQUIRED' -ExitCode 2 -NextCommand 'Save the campaign in the game (Save menu), then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
    Start-Sleep -Milliseconds 1200
    $fiNow = Get-Item -LiteralPath $saveFile.path -ErrorAction SilentlyContinue
    if ($null -eq $fiNow -or [long]$fiNow.Length -ne $saveFile.bytes -or $fiNow.LastWriteTimeUtc -ne $saveFile.lastWriteUtc) {
        Add-ReloadStep -Name 'save-verified' -Status 'HOLD' -Message 'save file changed while verifying; re-run after the save finishes'
        Complete-ForgeReload -Verdict 'HOLD_SAVE_NOT_VERIFIED' -ExitCode 2 -NextCommand 'Wait for the save to finish, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
    $result.save.saveName = $saveFile.name
    $result.save.saveFileName = [IO.Path]::GetFileName($saveFile.path)
    $result.save.saveBytes = [long]$saveFile.bytes
    $result.save.saveLastWriteUtc = $saveFile.lastWriteUtc.ToString('o')
    $result.save.saveSha256 = [string]$saveFile.sha256
    $result.save.operatorSaveReused = $true
    $result.save.aiSaveCreated = $false
    $result.save.source = 'operator-save-on-disk'
    $result.save.modAckResult = 'not_used'
    $result.save.verified = $true
    $savedVerified = $true
    Add-ReloadStep -Name 'save-verified' -Status 'PASS' -Message ("operator save verified on disk: {0} bytes={1} lastWriteUtc={2}" -f $result.save.saveName, $result.save.saveBytes, $result.save.saveLastWriteUtc)

    $closeGateDecision = Get-SaveCloseGateDecision -OperatorIdle $closeIdleReady -OperatorSavedNow $true
    $result.closeGate.state = [string](Get-Prop $closeGateDecision 'state')
    $result.closeGate.allowed = [bool](Get-Prop $closeGateDecision 'allowed')
    if (-not $result.closeGate.allowed) {
        Add-ReloadStep -Name 'save-close-gate' -Status 'HOLD' -Message $result.closeGate.state
        Complete-ForgeReload -Verdict $result.closeGate.state -ExitCode 2 -NextCommand 'Ask the operator to run .\Authorize-TbgRestart.cmd after saving, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
    Add-ReloadStep -Name 'save-close-gate' -Status 'PASS' -Message $result.closeGate.state

    $reIdleReady = $false
    try {
        $null = Wait-TbgOperatorIdleForGameEffect -MinIdleMs 3000 -TimeoutMs ([Math]::Max(0, $IdleTimeoutSec * 1000)) -Purpose 'forge_reload_verified_close'
        $reIdleReady = $true
    }
    catch { }
    if (-not $reIdleReady) {
        Complete-ForgeReload -Verdict 'HOLD_OPERATOR_NOT_IDLE' -ExitCode 2 -NextCommand 'Stop using keyboard and mouse for 3 seconds, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
    $safeBeforeClose = Get-LiveActivitySafe
    if (-not $safeBeforeClose.safe) {
        $holdReason = if ($safeBeforeClose.activity.observed -ne $true) { 'HOLD_GAME_CONTEXT_REQUIRED' } else { 'HOLD_OPERATOR_IN_PROGRESS' }
        Complete-ForgeReload -Verdict $holdReason -ExitCode 2 -NextCommand 'Finish the battle, dialogue, trade, or crafting, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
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
        Complete-ForgeReload -Verdict 'HOLD_CLOSE_NOT_CONFIRMED' -ExitCode 2 -NextCommand 'Close the game window yourself, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
}

$modSelected = Test-RestartModSelected
$result.preflight.modSelected = $modSelected
if (-not $modSelected) {
    Add-ReloadStep -Name 'preflight' -Status 'HOLD' -Message 'BLOCKED_MOD_NOT_ENABLED'
    Complete-ForgeReload -Verdict 'HOLD_MOD_NOT_ENABLED' -ExitCode 2 -NextCommand 'Enable The Blacksmith Guild once in the launcher Mods tab, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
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
    Complete-ForgeReload -Verdict 'HOLD_OPERATOR_NOT_IDLE' -ExitCode 2 -NextCommand 'Stop using keyboard and mouse for 3 seconds, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
}

$gateRequest = ([ordered]@{
        schema      = 'tbg.interop-gate.request/v1'
        lifecycle   = 'restart-reload'
        primitive   = 'RELOAD_MODS'
        entryPoint  = 'ForgeContinue.cmd'
        gameRunning = $false
        goalSet     = [ordered]@{
            operatorSaved         = [bool]$savedVerified
            operatorIdle          = [bool]$idleReady
            restartWithLatestMods = [bool]$GoalIncludesRestart
        }
    } | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
$gateDecision = Get-TbgInteropGateDecision $gateRequest
$result.gate.state = [string](Get-Prop $gateDecision 'state')
$result.gate.allowed = [bool](Get-Prop $gateDecision 'allowed')

if (-not $result.gate.allowed) {
    Add-ReloadStep -Name 'gate' -Status 'HOLD' -Message $result.gate.state
    Complete-ForgeReload -Verdict $result.gate.state -ExitCode 2 -NextCommand '.\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
}
Add-ReloadStep -Name 'gate' -Status 'PASS' -Message $result.gate.state

if ($DryRun) {
    Add-ReloadStep -Name 'planned-build-install-launch' -Status 'SKIPPED_DRY_RUN' -Message 'ForgeContinue.cmd (build Release + install + CONTINUE launch)'
    Add-ReloadStep -Name 'planned-verify' -Status 'SKIPPED_DRY_RUN' -Message 'DLL hash equality + fresh campaign-ready status'
    Complete-ForgeReload -Verdict 'DRY_RUN_ALLOWED' -ExitCode 0 -NextCommand '.\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
}

if (-not $DryRun) {
    $consumed = Invoke-TbgConsumeOperatorRestartAuthorization -Id ([string]$restartAuth.id)
    $result.restartAuthorization.consumed = [bool]$consumed
    Add-ReloadStep -Name 'restart-authorization-consume' -Status $(if ($consumed) { 'PASS' } else { 'HOLD' }) -Message ("single-use authorization id={0} consumed={1}" -f $restartAuth.id, $consumed)
    if (-not $consumed) {
        Complete-ForgeReload -Verdict 'HOLD_RESTART_NOT_AUTHORIZED' -ExitCode 2 -NextCommand 'Ask the operator to run .\Authorize-TbgRestart.cmd again, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
    }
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
    Complete-ForgeReload -Verdict 'FAIL_RELOAD_READBACK' -ExitCode 1 -NextCommand 'Inspect artifacts/latest/forge-reload/forge-continue-output.txt and BlacksmithGuild_Launch.log, then run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart again'
}
