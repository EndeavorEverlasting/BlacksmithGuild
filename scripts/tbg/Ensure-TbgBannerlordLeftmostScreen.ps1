# Ensure the Bannerlord window lives on the leftmost display (all lifecycles).
# Called by the registered launch lifecycles (ForgeContinue.cmd, ForgeReload.cmd, Forge.cmd)
# after the game window exists. Never closes, kills, or relaunches the game.
[CmdletBinding()]
param(
    [switch]$RestoreOperatorFocus,
    [int]$WaitSec = 0,
    [string]$ReportPath = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'TbgBannerlordDisplay.ps1')
if (-not $ReportPath) {
    $bannerlordRoot = $null
    try {
        . (Join-Path $PSScriptRoot '..\bannerlord-paths.ps1')
        $bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot (Join-Path $PSScriptRoot '..\..')
    }
    catch { $bannerlordRoot = $null }
    if ($bannerlordRoot) { $ReportPath = Join-Path $bannerlordRoot 'BlacksmithGuild_DisplayCoexistence.json' }
}
$result = Set-TbgBannerlordWindowOnLeftmostScreen -RestoreOperatorFocus:$RestoreOperatorFocus -WaitSec $WaitSec -ReportPath ([string]$ReportPath)
$result | ConvertTo-Json -Depth 6
exit 0
