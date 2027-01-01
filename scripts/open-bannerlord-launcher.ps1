# Opens the Bannerlord launcher through the shared launcher-window context helper.
# This wrapper intentionally writes the S1 baseline/context even when an existing launcher is reused.
# Contract visibility:
# - existing launcher detected; reusing
# - Forge Stop approval
param(
    [string]$BannerlordRoot,
    [switch]$AllowExistingProcess,
    [Parameter(Mandatory = $true)]
    [ValidateSet('play', 'continue')]
    [string]$LaunchIntent,
    [string]$EntryPoint = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'launcher-window-context.ps1')

function Set-TbgBrightnessCalibrated {
    try {
        $documents = [Environment]::GetFolderPath('MyDocuments')
        $configPath = Join-Path $documents 'Mount and Blade II Bannerlord\Configs\engine_config.txt'
        if (Test-Path -LiteralPath $configPath -PathType Leaf) {
            $content = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8
            if ($content -match 'brightness_calibrated\s*=\s*0') {
                $newContent = $content -replace 'brightness_calibrated\s*=\s*0', 'brightness_calibrated = 1'
                $newContent | Set-Content -LiteralPath $configPath -Encoding UTF8 -Force
                Write-Host "Set-TbgBrightnessCalibrated: Updated brightness_calibrated to 1 in engine_config.txt" -ForegroundColor Green
            }
        }
    } catch {
        Write-Warning "Set-TbgBrightnessCalibrated failed: $_"
    }
}

Set-TbgBrightnessCalibrated

function Get-BannerlordRootFromRepo {
    param([string]$RepoRoot)
    $csproj = Join-Path $RepoRoot 'src\BlacksmithGuild\BlacksmithGuild.csproj'
    if ($csproj -match '<GameFolder>([^<]+)</GameFolder>') {
        $fromCsproj = $Matches[1] -replace '&amp;', '&'
        if (Test-Path -LiteralPath $fromCsproj) { return $fromCsproj }
    }
    $default = 'C:\Program Files (x86)\Steam\steamapps\common\Mount & Blade II Bannerlord'
    if (Test-Path -LiteralPath $default) { return $default }
    throw 'Bannerlord install not found. Set GameFolder in BlacksmithGuild.csproj.'
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $BannerlordRoot) {
    $BannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $RepoRoot
}

$compatibilityGatePath = Join-Path $RepoRoot 'scripts\tbg\Assert-TbgGameCompatibilityGate.ps1'
if (-not (Test-Path -LiteralPath $compatibilityGatePath -PathType Leaf)) {
    throw "BLOCKED_GAME_BUILD_UNVALIDATED: compatibility gate is missing at $compatibilityGatePath"
}
$compatibilityGate = & $compatibilityGatePath -Gate launcher -RepoRoot $RepoRoot -BannerlordRoot $BannerlordRoot -NoExit -PassThru
if (-not $compatibilityGate -or -not [bool]$compatibilityGate.allowed) {
    $terminalState = if ($compatibilityGate) { [string]$compatibilityGate.terminalState } else { 'BLOCKED_game_compatibility_result_missing' }
    $nextCommand = if ($compatibilityGate -and $compatibilityGate.nextCommand) { [string]$compatibilityGate.nextCommand } else { '.\ForgeGameUpdate.cmd check' }
    throw "BLOCKED_GAME_BUILD_UNVALIDATED: launcher gate returned $terminalState. Next: $nextCommand"
}

# TBG screen preflight: compare the screen chosen in TBG Home with engine_config.txt
# (graphics_adapter and selected_monitor) before the launcher starts. If the game is closed
# and the values disagree, fix engine_config.txt so the game does not open on the wrong screen.
try {
    if (-not (Get-Command Get-BannerlordProcessDetection -ErrorAction SilentlyContinue)) {
        . (Join-Path $PSScriptRoot 'bannerlord-paths.ps1')
    }
    . (Join-Path $PSScriptRoot 'tbg\TbgHomeStore.ps1')
    . (Join-Path $PSScriptRoot 'tbg\TbgInterop.ps1')
    . (Join-Path $PSScriptRoot 'tbg\TbgDisplaySettings.ps1')
    $screenGameRunning = $false
    try {
        $screenDetection = Get-BannerlordProcessDetection -BannerlordRoot $BannerlordRoot -CacheSec 0
        if ($null -ne $screenDetection) { $screenGameRunning = [bool]$screenDetection.gameProcessRunning }
    }
    catch { $screenGameRunning = [bool](@(Get-Process -Name 'Bannerlord' -ErrorAction SilentlyContinue | Where-Object { try { -not $_.HasExited } catch { $false } })) }
    # Launcher start consults the interop gate before any screen write or launcher action.
    $effectiveEntryPoint = if (-not [string]::IsNullOrWhiteSpace($EntryPoint)) { $EntryPoint } elseif ($LaunchIntent -eq 'continue') { 'ForgeContinue.cmd' } else { 'Forge.cmd' }
    $launchGateRequest = [pscustomobject]@{
        schema      = 'tbg.interop-gate.request/v1'
        lifecycle   = 'launcher-start'
        primitive   = 'LAUNCH_GAME'
        entryPoint  = $effectiveEntryPoint
        gameRunning = [bool]$screenGameRunning
    }
    $launchGate = Get-TbgInteropGateDecision -Request $launchGateRequest -LiveProbe
    if (-not [bool]$launchGate.allowed) {
        throw ("BLOCKED_LAUNCH_GATE: {0}" -f $launchGate.state)
    }
    $preferredScreen = Get-TbgHomePreferredGameScreen
    $screenCheck = Invoke-TbgDisplayScreenCheck -PreferredDeviceName $preferredScreen -GameRunning $screenGameRunning
    if ($screenCheck.warning) {
        Write-Host ("SCREEN CHECK: {0}" -f $screenCheck.warning) -ForegroundColor Yellow
    }
    if ($screenCheck.fixed) {
        Write-Host ("SCREEN CHECK: {0}" -f $screenCheck.message) -ForegroundColor Green
    }
    $launchBlockedScreen = @('mismatch', 'config-target-missing')
    if (-not $screenCheck.ok -or ($launchBlockedScreen -contains [string]$screenCheck.status)) {
        throw ("BLOCKED_SCREEN_CONFIG_MISMATCH: {0}" -f $screenCheck.message)
    }
}
catch {
    if ($_.Exception.Message -like 'BLOCKED_SCREEN_CONFIG_MISMATCH*' -or $_.Exception.Message -like 'BLOCKED_LAUNCH_GATE*') { throw }
    Write-Host ("SCREEN CHECK warning: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
}

$result = Ensure-TbgLauncherWindowContext -BannerlordRoot $BannerlordRoot -LaunchIntent $LaunchIntent `
    -Mode LaunchSetup -AllowExistingProcess:$AllowExistingProcess -CreatedBy 'open-bannerlord-launcher.ps1'

$ctx = $result.context
if ($ctx.isExistingLauncherReuse) {
    & (Join-Path $PSScriptRoot 'write-launch-log.ps1') -BannerlordRoot $BannerlordRoot -Message "open-launcher: existing launcher detected; reusing context path=$($result.path) pid=$($ctx.processId) hwnd=$($ctx.hwnd)"
    Write-Host "open-launcher: existing launcher detected; reusing context pid=$($ctx.processId) hwnd=$($ctx.hwnd)" -ForegroundColor Cyan
} elseif ($ctx.isFreshLaunch) {
    & (Join-Path $PSScriptRoot 'write-launch-log.ps1') -BannerlordRoot $BannerlordRoot -Message "open-launcher: fresh launcher context created path=$($result.path) pid=$($ctx.processId) hwnd=$($ctx.hwnd)"
    Write-Host "open-launcher: fresh launcher context created pid=$($ctx.processId) hwnd=$($ctx.hwnd)" -ForegroundColor Cyan
} else {
    & (Join-Path $PSScriptRoot 'write-launch-log.ps1') -BannerlordRoot $BannerlordRoot -Message "open-launcher: launcher context created path=$($result.path) pid=$($ctx.processId) hwnd=$($ctx.hwnd)"
    Write-Host "open-launcher: launcher context created pid=$($ctx.processId) hwnd=$($ctx.hwnd)" -ForegroundColor Cyan
}
