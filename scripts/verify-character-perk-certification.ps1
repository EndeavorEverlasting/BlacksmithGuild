# Checks an observed hero snapshot against the codified archetype perk preferences.
# Read-only: never starts, stops, or touches Bannerlord.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ObservedPath,
    [string]$Archetype = 'AseraiTradeSmithCommander',
    [string]$Skill = 'Steward',
    [int]$TargetLevel = 25,
    [string]$RepoRoot = '',
    [string]$OutputPath = ''
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = Split-Path -Parent $PSScriptRoot
}
. (Join-Path $PSScriptRoot 'character-perk-preferences.ps1')

if (-not (Test-Path -LiteralPath $ObservedPath -PathType Leaf)) {
    throw "Observed snapshot not found: $ObservedPath"
}
$policy = Get-TbgCharacterPerkPreferencePolicy -RepoRoot $RepoRoot
$observed = [IO.File]::ReadAllText($ObservedPath) | ConvertFrom-Json
$result = Test-TbgCharacterPerkCertificationObserved -Policy $policy -Observed $observed -Archetype $Archetype -Skill $Skill -TargetLevel $TargetLevel
$result | Add-Member -NotePropertyName observedPath -NotePropertyValue $ObservedPath -Force
$result | Add-Member -NotePropertyName checkedAtUtc -NotePropertyValue ((Get-Date).ToUniversalTime().ToString('o')) -Force

$json = ($result | ConvertTo-Json -Depth 10) -replace "`r`n", "`n"
if (-not [string]::IsNullOrWhiteSpace($OutputPath)) {
    $dir = Split-Path -Parent $OutputPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllText($OutputPath, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
}
Write-Output $json
if (-not $result.pass) { exit 1 }
exit 0
