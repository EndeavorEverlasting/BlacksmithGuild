param(
    [switch]$ForceKill,
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

# Operator stop for Forge / launcher UI automation.
# Soft stop never closes Bannerlord. Force kill is a human-only emergency action:
# it requires an interactive console, 3000 ms operator input idle, and typed confirmation.
$ErrorActionPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'governor-operator-common.ps1')
. (Join-Path $PSScriptRoot 'tbg\TbgSessionGuard.ps1')

. (Join-Path $PSScriptRoot 'write-launch-log.ps1') -Message "ForgeStop: invoked forceKill=$($ForceKill.IsPresent)"

if ($ForceKill) {
    if ([Console]::IsInputRedirected -or -not [Environment]::UserInteractive) {
        Write-Host 'HOLD_OPERATOR_CONFIRMATION_REQUIRED - force kill requires an interactive human operator console; automation cannot force-kill Bannerlord.' -ForegroundColor Red
        exit 2
    }
    $idle = Get-TbgOperatorIdleMs
    if ($null -eq $idle -or [long]$idle -lt 3000) {
        $shown = if ($null -eq $idle) { 'unobserved' } else { "$idle ms" }
        Write-Host "HOLD_OPERATOR_NOT_IDLE - operator input idle is $shown; wait for at least 3000 ms of continuous idle before force kill." -ForegroundColor Red
        exit 2
    }
    Write-Host ''
    Write-Host 'WARNING: force kill ends Bannerlord immediately and may discard unsaved campaign progress.' -ForegroundColor Red
    Write-Host 'Save in the game first. Normal stop: use ForgeStop.cmd soft; it never closes the game.' -ForegroundColor Yellow
    $phrase = Read-Host 'Type exactly: FORCE KILL BANNERLORD - I CONFIRMED SAVE OR LOSS'
    if ($phrase -cne 'FORCE KILL BANNERLORD - I CONFIRMED SAVE OR LOSS') {
        Write-Host 'Cancelled: force kill confirmation did not match. No process was killed.' -ForegroundColor Yellow
        exit 2
    }
}

Write-GovernorStopSentinel -RepoRoot $RepoRoot -Reason 'operator invoked ForgeStop' | Out-Null

try {
    . (Join-Path $PSScriptRoot 'bannerlord-paths.ps1')
    . (Join-Path $PSScriptRoot 'forge-status.ps1')
    $bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
    $assistToggle = [ordered]@{
        enabled = $false
        requestedBy = 'forge_stop'
        reason = 'operator invoked ForgeStop'
        updatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    } | ConvertTo-Json -Depth 4
    foreach ($togglePath in @(
            (Join-Path $bannerlordRoot 'BlacksmithGuild_AssistToggle.json'),
            (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_AssistToggle.json')
        )) {
        Set-Content -LiteralPath $togglePath -Value $assistToggle -Encoding UTF8
    }
    foreach ($cmd in @('PauseCampaignGovernorAutomation', 'AbortCohesionMoveNow', 'AbortMapTradeRouteNow', 'AbortAutonomousGuildLoopNow')) {
        try { Send-ForgeCommand -CommandName $cmd -BannerlordRoot $bannerlordRoot | Out-Null } catch { }
    }
} catch { }

$callerPid = $PID
$killed = @()

if ($ForceKill) {
    foreach ($name in @('Bannerlord', 'TaleWorlds.MountAndBlade.Launcher')) {
        Get-Process -Name $name -ErrorAction SilentlyContinue | ForEach-Object {
            Stop-Process -Id $_.Id -Force
            $killed += "$name (PID $($_.Id))"
            . (Join-Path $PSScriptRoot 'write-launch-log.ps1') -Message "ForgeStop: human-confirmed force killed $name PID $($_.Id)"
        }
    }
}

Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" | Where-Object {
    $_.ProcessId -ne $callerPid -and
    $_.CommandLine -match 'run-governor-disposable-smoke|ensure-dev-save|invoke-forge-launch-operator|launcher-auto-nav|ForgeWatch|ForgeContinue|ForgeReboot|run-reboot-iteration|run-autonomous-assist-session'
} | ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force
    $killed += "shell PID $($_.ProcessId)"
    . (Join-Path $PSScriptRoot 'write-launch-log.ps1') -Message "ForgeStop: killed forge shell PID $($_.ProcessId)"
}

if ($killed.Count -eq 0) {
    Write-Host 'ForgeStop: stop sentinel written; no matching automation processes found.' -ForegroundColor Yellow
} else {
    Write-Host 'ForgeStop: terminated:' -ForegroundColor Green
    $killed | ForEach-Object { Write-Host "  $_" }
}

Write-Host ''
Write-Host 'Audit trail: see BlacksmithGuild_Launch.log lines tagged ForgeStop: or UIA:' -ForegroundColor DarkGray
Write-Host 'Soft stop never closes the game. Force kill is human-only with interactive typed confirmation and 3s idle.' -ForegroundColor DarkGray
