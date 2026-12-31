# TBG hideout pin helper: pin a newly revealed hideout through the hidden TBG console
# backend. Pin-only: it calls the native VisualTrackerManager registration used by the
# hideout nameplate and never untracks or unpins any marker.
param(
    [Parameter(Position = 0)][string]$Hideout = '',
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$entryPoint = 'Pin-Hideout.cmd'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgNativeConsoleTransport.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$receiptPath = Join-Path $bannerlordRoot 'BlacksmithGuild_HideoutPin.json'
$target = $Hideout.Trim()
$consoleCommand = if ([string]::IsNullOrWhiteSpace($target)) { 'tbg.pin_hideout' } else { "tbg.pin_hideout $target" }

if ($DryRun) {
    Write-Host "DryRun: would run the interop gate (lifecycle=hideout-pinning, primitive=HIDEOUT_PIN, entry=$entryPoint), then send hidden TBG console command: $consoleCommand (nothing sent)."
    return
}

function Invoke-InteropGateForHideoutPin {
    $gateScript = Join-Path $PSScriptRoot 'Invoke-TbgInteropGate.ps1'
    $request = [ordered]@{
        schema     = 'tbg.interop-gate.request/v1'
        lifecycle  = 'hideout-pinning'
        primitive  = 'HIDEOUT_PIN'
        entryPoint = $entryPoint
        gameRunning = $true
    } | ConvertTo-Json -Depth 4 -Compress
    $output = & pwsh -NoProfile -ExecutionPolicy Bypass -File $gateScript -RequestJson $request 2>&1
    $gateExit = $LASTEXITCODE
    $raw = ($output | Out-String).Trim()
    if ([string]::IsNullOrWhiteSpace($raw)) {
        [Console]::Error.WriteLine("Pin-Hideout.cmd: interop gate returned no decision (exit $gateExit).")
        exit 2
    }
    try {
        $decision = $raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        [Console]::Error.WriteLine("Pin-Hideout.cmd: interop gate decision could not be parsed: $raw")
        exit 2
    }
    if ($gateExit -ne 0) {
        Write-Output $raw
        exit $gateExit
    }
    if ($decision.allowed -ne $true) {
        Write-Output ("Pin-Hideout.cmd: gate yield state={0}; no command sent. Re-run after the operator is idle 3000 ms and the campaign map is active." -f [string]$decision.state)
        exit 0
    }
    return $decision
}

$null = Invoke-InteropGateForHideoutPin

if (Test-Path -LiteralPath $receiptPath -PathType Leaf) {
    Remove-Item -LiteralPath $receiptPath -Force -ErrorAction SilentlyContinue
}

$null = Send-TbgNativeConsoleBackend -Commands @($consoleCommand) -Source 'Invoke-TbgHideoutPin.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot

if (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf)) {
    throw "Hideout pin receipt not found: $receiptPath"
}

$receipt = Get-Content -LiteralPath $receiptPath -Raw | ConvertFrom-Json
$color = if (@('Ok', 'AlreadyPinned') -contains [string]$receipt.status) { 'Green' } else { 'Yellow' }
Write-Host ("Hideout pin: status={0} target={1} ({2}) tracked={3}" -f $receipt.status, $receipt.targetName, $receipt.targetId, $receipt.nowTracked) -ForegroundColor $color
Write-Host ("  detail: {0}" -f $receipt.detail)
Write-Host "Report: $receiptPath" -ForegroundColor Cyan
if (@('Ok', 'AlreadyPinned') -notcontains [string]$receipt.status) {
    exit 2
}
Write-Host 'Save impact: yes - adds a pin marker to the campaign map. Save in game to keep it. It never unpins.'
exit 0
