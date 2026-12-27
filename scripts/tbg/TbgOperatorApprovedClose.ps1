# Operator-approved close library (restart-reload lifecycle).
# A close is allowed only after the human operator saves in game and creates a fresh,
# single-use restart authorization through Authorize-TbgRestart.cmd. The close itself is
# always a graceful window close (CloseMainWindow / WM_CLOSE), never Alt+F4 or a kill.
# ForgeReload.cmd owns the full save-verified close and reload flow and calls these helpers.

if (-not (Get-Command Test-TbgOperatorRestartAuthorization -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'TbgRestartAuthorization.ps1')
}

function Get-TbgOperatorApprovedCloseDecision {
    param(
        [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
        [bool]$GoalIncludesRestart = $false,
        [bool]$OperatorSaved = $false,
        [bool]$OperatorIdle = $false,
        [bool]$ActivitySafe = $false,
        [bool]$SaveVerified = $false
    )
    $auth = Test-TbgOperatorRestartAuthorization -RepoRoot $RepoRoot
    $decision = [ordered]@{
        schema             = 'tbg.operator-approved-close.decision/v1'
        state              = ''
        allowed            = $false
        exitCode           = 2
        reason             = ''
        authorizationValid = [bool]$auth.valid
        authorizationState = [string]$auth.state
        authorizationId    = [string]$auth.id
        expiresAtUtc       = $auth.expiresAtUtc
    }
    if (-not $GoalIncludesRestart) {
        $decision.state = 'HOLD_RESTART_NOT_AUTHORIZED'
        $decision.reason = 'goal set does not include restart with latest mods'
        return [pscustomobject]$decision
    }
    if (-not $auth.valid) {
        $decision.state = 'HOLD_RESTART_NOT_AUTHORIZED'
        $decision.reason = [string]$auth.reason
        return [pscustomobject]$decision
    }
    if (-not $OperatorIdle) {
        $decision.state = 'HOLD_OPERATOR_NOT_IDLE'
        $decision.reason = 'operator input idle is below 3000 ms'
        return [pscustomobject]$decision
    }
    if (-not $OperatorSaved -or -not $SaveVerified) {
        $decision.state = 'HOLD_RELOAD_SAVE_REQUIRED'
        $decision.reason = 'no fresh non-AI-authored operator save verified on disk'
        return [pscustomobject]$decision
    }
    if (-not $ActivitySafe) {
        $decision.state = 'HOLD_OPERATOR_IN_PROGRESS'
        $decision.reason = 'game activity is not safe for a close'
        return [pscustomobject]$decision
    }
    $decision.state = 'ALLOW_OPERATOR_APPROVED_CLOSE'
    $decision.allowed = $true
    $decision.exitCode = 0
    $decision.reason = 'fresh operator restart authorization, operator save, idle, and safe activity verified'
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
