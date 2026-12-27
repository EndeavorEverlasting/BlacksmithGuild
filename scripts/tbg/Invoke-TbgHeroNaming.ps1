# TBG hero naming: sets the main hero name through the gated inbox path.
# Writes BlacksmithGuild_HeroNaming.json (heroName) and sends ApplyHeroNaming.
# The mod default/bootstrap convention is Cheeks McClappeth; passing -Name overrides the config.
param(
    [string]$Name = 'Cheeks McClappeth',
    [switch]$Show,
    [switch]$DryRun,
    [switch]$RestoreFocus
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$configPath = Join-Path $bannerlordRoot 'BlacksmithGuild_HeroNaming.json'
$resultPath = Join-Path $bannerlordRoot 'BlacksmithGuild_HeroNamingResult.json'

function Get-TbgHeroNamingStatus {
    $statusPath = Join-Path $bannerlordRoot 'BlacksmithGuild_Status.json'
    if (-not (Test-Path -LiteralPath $statusPath)) {
        $statusPath = Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_Status.json'
    }
    if (-not (Test-Path -LiteralPath $statusPath)) {
        throw 'BlacksmithGuild_Status.json not found. Start Bannerlord and load a campaign.'
    }
    try {
        return Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    }
    catch {
        throw "Could not read Bannerlord status JSON: $($_.Exception.Message)"
    }
}

function Assert-TbgHeroNamingSurface {
    $status = Get-TbgHeroNamingStatus
    if (-not [bool]$status.campaignReady -or -not [bool]$status.mainHeroReady) {
        throw 'Bannerlord is not on a campaign map with a ready main hero. Load a campaign map, then rerun. The game stays open; nothing was sent.'
    }
    $stateName = [string]$status.stateMachine.activeStateName
    if ($stateName -notin @('MapState', 'CharacterDeveloperState')) {
        throw "Bannerlord is not on a console-safe campaign screen (state=$stateName). Open the campaign map, then rerun. The game stays open; nothing was sent."
    }
}

if ($Show) {
    if ($DryRun) {
        Write-Host 'DryRun: would run .\forge.ps1 -Command ShowHeroNaming -Wait'
        exit 0
    }
    & (Join-Path $repoRoot 'forge.ps1') -Command ShowHeroNaming -Wait
    exit $LASTEXITCODE
}

$cleanName = ([string]$Name).Trim()
if ([string]::IsNullOrWhiteSpace($cleanName) -or $cleanName -match '[\r\n]' -or $cleanName.Length -gt 60) {
    throw 'Name must be 1..60 characters with no line breaks.'
}

$payload = [ordered]@{
    heroName = $cleanName
    updatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
} | ConvertTo-Json -Depth 3

if ($DryRun) {
    Write-Host "DryRun: would write $configPath"
    Write-Host $payload
    Write-Host 'DryRun: would run .\forge.ps1 -Command ApplyHeroNaming -Wait'
    exit 0
}

Assert-TbgHeroNamingSurface
$null = Wait-TbgOperatorIdleForGameEffect -Purpose 'hero_naming_inbox'
Set-Content -LiteralPath $configPath -Value $payload -Encoding UTF8
Write-Host "Wrote hero naming config: $configPath (heroName='$cleanName')" -ForegroundColor Green
Write-Host 'Sending ApplyHeroNaming to the running mod file inbox.' -ForegroundColor Cyan
& (Join-Path $repoRoot 'forge.ps1') -Command ApplyHeroNaming -Wait
$exitCode = $LASTEXITCODE

if ($exitCode -eq 0) {
    if (Test-Path -LiteralPath $resultPath) {
        try {
            $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
            Write-Host "Hero naming result: before='$($result.before)' after='$($result.after)' passed=$($result.passed)" -ForegroundColor Green
        }
        catch {
            Write-Host "Could not read hero naming result: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

if ($exitCode -eq 0 -and -not $RestoreFocus) {
    try {
        Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgNativeConsole.cs') -Raw) -ErrorAction Stop
        $focusError = $null
        if ([TbgTrainerConsole]::FocusGame([ref]$focusError)) {
            Write-Host 'Focus returned to Bannerlord. Use -RestoreFocus to keep focus in the terminal.' -ForegroundColor Cyan
        }
    }
    catch {
        Write-Host "Could not focus Bannerlord for the receipt: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

exit $exitCode
