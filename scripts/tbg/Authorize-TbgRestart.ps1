# Human-only. Create a short-lived operator restart authorization for ForgeReload.cmd.
# Agents must never run this command, and must never create, change, or delete the
# authorization file. Without a fresh authorization, ForgeReload.cmd holds with
# HOLD_RESTART_NOT_AUTHORIZED and does not close or restart the game.

[CmdletBinding()]
param(
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [int]$TtlMinutes = 15
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'TbgRestartAuthorization.ps1')
. (Join-Path $PSScriptRoot 'TbgSessionGuard.ps1')

if ([Console]::IsInputRedirected -or -not [Environment]::UserInteractive) {
    Write-Host 'HOLD_OPERATOR_CONFIRMATION_REQUIRED - restart authorization requires an interactive human operator console; automation cannot authorize a restart or close.' -ForegroundColor Red
    exit 2
}
$idle = Get-TbgOperatorIdleMs
if ($null -eq $idle -or [long]$idle -lt 3000) {
    $shown = if ($null -eq $idle) { 'unobserved' } else { "$idle ms" }
    Write-Host "HOLD_OPERATOR_NOT_IDLE - operator input idle is $shown; wait for at least 3000 ms of continuous idle." -ForegroundColor Red
    exit 2
}

Write-Host ''
Write-Host 'This authorizes ForgeReload.cmd to close Bannerlord, rebuild and install the mod, and reload the campaign.' -ForegroundColor Yellow
Write-Host 'Save the campaign in the game first. ForgeReload.cmd still requires a fresh operator save on disk and 3000 ms of operator idle.' -ForegroundColor Yellow
Write-Host "The authorization is single-use and expires in $TtlMinutes minutes." -ForegroundColor Yellow
$phrase = Read-Host 'Type exactly: AUTHORIZE RESTART AND RELOAD'
if ($phrase -cne 'AUTHORIZE RESTART AND RELOAD') {
    Write-Host 'Cancelled: restart authorization phrase did not match. No authorization was written.' -ForegroundColor Yellow
    exit 2
}
$auth = New-TbgOperatorRestartAuthorization -RepoRoot $RepoRoot -TtlMinutes $TtlMinutes
Write-Host ("Restart authorization written: id={0} expiresAtUtc={1}" -f $auth.id, $auth.expiresAtUtc) -ForegroundColor Green
Write-Host 'Next: run .\ForgeReload.cmd -OperatorSaved -GoalIncludesRestart'
exit 0
