# Save-verified close library (all lifecycles).
# A close is allowed when the operator is idle for 3000 ms, the game is on a safe screen,
# and a save is verified on disk (a fresh operator save or a TBG_AI_AUTHORED_ save such as
# the mod auto-save TBG_AI_AUTHORED_Reload_*). There is no human authorization file and no
# goal-set gate. The close itself is always clean: the mod's Utilities.QuitGame when the
# mod auto-save path runs, or a graceful window close (WM_CLOSE). Never Alt+F4 or a kill.
# ForgeReload.cmd owns the full save-verified close and reload flow and calls these helpers.

function Get-TbgOperatorApprovedCloseDecision {
    param(
        [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
        [bool]$GoalIncludesRestart = $false,
        [bool]$OperatorSaved = $false,
        [bool]$OperatorIdle = $false,
        [bool]$ActivitySafe = $false,
        [bool]$SaveVerified = $false
    )
    $decision = [ordered]@{
        schema      = 'tbg.save-verified-close.decision/v1'
        state       = ''
        allowed     = $false
        exitCode    = 2
        reason      = ''
        requiresAuthFile = $false
        idleThresholdMs  = 3000
    }
    if (-not $ActivitySafe) {
        $decision.state = 'HOLD_OPERATOR_IN_PROGRESS'
        $decision.reason = 'game activity is not safe for a close'
        return [pscustomobject]$decision
    }
    if (-not $OperatorIdle) {
        $decision.state = 'HOLD_OPERATOR_NOT_IDLE'
        $decision.reason = 'operator input idle is below 3000 ms'
        return [pscustomobject]$decision
    }
    if (-not $OperatorSaved -or -not $SaveVerified) {
        $decision.state = 'HOLD_RELOAD_SAVE_REQUIRED'
        $decision.reason = 'no verified save on disk (operator save or TBG_AI_AUTHORED_Reload_* auto-save)'
        return [pscustomobject]$decision
    }
    $decision.state = 'ALLOW_OPERATOR_APPROVED_CLOSE'
    $decision.allowed = $true
    $decision.exitCode = 0
    $decision.reason = 'verified save, 3000 ms operator idle, and safe activity; no authorization file or goal gate needed'
    return [pscustomobject]$decision
}

function Close-TbgOperatorApprovedGameWindow {
    param(
        [string[]]$ProcessNames = @('Bannerlord', 'TaleWorlds.MountAndBlade.Launcher')
    )
    $details = @()
    foreach ($name in $ProcessNames) {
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

function Wait-TbgOperatorApprovedGameExit {
    param(
        [int]$TimeoutSec = 90,
        [scriptblock]$IsRunning
    )
    if ($null -eq $IsRunning) { return $false }
    $deadline = (Get-Date).AddSeconds([Math]::Max(5, $TimeoutSec))
    while ((Get-Date) -lt $deadline) {
        if (-not (& $IsRunning)) { return $true }
        Start-Sleep -Milliseconds 1000
    }
    return (-not (& $IsRunning))
}
