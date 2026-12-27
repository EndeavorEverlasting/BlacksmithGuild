param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('docs', 'static-review', 'patch', 'build', 'install', 'launch', 'live-cert', 'route-visible-start')]
    [string]$Intent,

    [switch]$StoppedGameConfirmed,

    [switch]$Json
)

$ErrorActionPreference = 'Stop'

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..')
Set-Location $repoRoot

$requiresInactiveGame = @{
    'docs' = $false
    'static-review' = $false
    'patch' = $true
    'build' = $true
    'install' = $true
    'launch' = $true
    'live-cert' = $true
    'route-visible-start' = $true
}

$requiredPreflight = @(
    'In Bannerlord: save the campaign (Save or Save As).',
    'Close Bannerlord yourself. ForgeStop.cmd soft never closes it; automation never kills a running game.',
    'If you are the human operator and must force-kill an emergency, run ForgeStop.cmd interactively: wait for 3s operator idle and type the exact confirmation phrase.',
    'Rerun this checker with -StoppedGameConfirmed after the game is closed.'
)

$branch = $null
try {
    $branch = (git branch --show-current).Trim()
} catch {
    $branch = $null
}

$result = [ordered]@{
    guardrail = 'runtime-state-preflight'
    intent = $Intent
    branch = $branch
    requiresInactiveGame = [bool]$requiresInactiveGame[$Intent]
    stoppedGameConfirmed = [bool]$StoppedGameConfirmed
    verdict = 'PASS'
    blockedReason = $null
    nextPatchHint = $null
    requiredPreflight = $requiredPreflight
}

if ($requiresInactiveGame[$Intent] -and -not $StoppedGameConfirmed) {
    $result.verdict = 'BLOCKED'
    $result.blockedReason = 'BLOCKED_GAME_RUNNING: save and close Bannerlord yourself before this intent; automation never closes or kills a running game'
    $result.nextPatchHint = 'Save in game, close Bannerlord yourself, then rerun this checker with -StoppedGameConfirmed.'

    if ($Json) {
        $result | ConvertTo-Json -Depth 8
    } else {
        Write-Host "BLOCKED: $($result.blockedReason)" -ForegroundColor Yellow
        Write-Host 'Required preflight:'
        foreach ($line in $requiredPreflight) {
            Write-Host "  $line"
        }
        Write-Host $result.nextPatchHint
    }
    exit 2
}

if ($Json) {
    $result | ConvertTo-Json -Depth 8
} else {
    Write-Host "PASS: runtime-state guardrail satisfied for intent '$Intent'."
}
