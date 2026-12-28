#!/usr/bin/env pwsh
# TBG interoperability gate CLI. Pure decision: never clicks, closes, launches, or mutates anything.
# Single enforcement point: by default the gate probes the real operator idle time and the
# live game activity itself and ignores caller-supplied idle/game-screen claims for game-session
# primitives. -UseSuppliedObservation is only for synthetic tests.
[CmdletBinding()]
param(
    [string]$RequestJson = '',
    [string]$RequestFile = '',
    [string]$OutputPath = '',
    [switch]$UseSuppliedObservation
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $PSScriptRoot 'TbgInterop.ps1')

function Write-GateDecision {
    param($Decision)
    $json = ($Decision | ConvertTo-Json -Depth 10) -replace "`r`n", "`n"
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) {
        $target = $OutputPath
        if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $RepoRoot $target }
        $dir = Split-Path -Parent $target
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllText($target, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    Write-Output $json
    exit ([int]$Decision.exitCode)
}

$raw = $RequestJson
if (-not [string]::IsNullOrWhiteSpace($RequestFile)) {
    $file = $RequestFile
    if (-not [IO.Path]::IsPathRooted($file)) { $file = Join-Path $RepoRoot $file }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Write-GateDecision (New-TbgInteropGateDecision '' '' 'HOLD_INVALID_REQUEST' 1 '' @("request file not found: $file"))
    }
    $raw = Get-Content -LiteralPath $file -Raw
}
if ([string]::IsNullOrWhiteSpace($raw)) {
    $raw = [Console]::In.ReadToEnd()
}
if ([string]::IsNullOrWhiteSpace($raw)) {
    Write-GateDecision (New-TbgInteropGateDecision '' '' 'HOLD_INVALID_REQUEST' 1 '' @('no request JSON supplied through -RequestJson, -RequestFile, or stdin'))
}
$request = $null
try {
    $request = $raw | ConvertFrom-Json -ErrorAction Stop
}
catch {
    Write-GateDecision (New-TbgInteropGateDecision '' '' 'HOLD_INVALID_REQUEST' 1 '' @("request JSON could not be parsed: $($_.Exception.Message)"))
}
Write-GateDecision (Get-TbgInteropGateDecision -Request $request -LiveProbe:(-not $UseSuppliedObservation))
