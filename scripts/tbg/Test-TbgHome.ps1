# Offline validator for TBG Home and native-console receipts.
# Exercises local profile/settings persistence, receipt logging, server endpoints
# with dry-run actions only, and static source contracts. Never touches the game.
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$storePath = Join-Path $repoRoot 'scripts/tbg/TbgHomeStore.ps1'
$serverPath = Join-Path $repoRoot 'scripts/tbg/Start-TbgHome.ps1'
$htmlPath = Join-Path $repoRoot 'scripts/tbg/TbgHome.html'

$failures = New-Object System.Collections.Generic.List[string]
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }
function Assert-True([string]$Label, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { Add-Pass $Label } else { Add-Failure "$Label $Detail" }
}
function Assert-Throws([string]$Label, [scriptblock]$Action, [string]$Pattern = '') {
    try {
        & $Action | Out-Null
        Add-Failure "$Label (no error)"
    }
    catch {
        $message = $_.Exception.Message
        if ([string]::IsNullOrEmpty($Pattern) -or $message -match $Pattern) { Add-Pass $Label }
        else { Add-Failure "$Label (wrong error: $message)" }
    }
}

$tempHome = Join-Path ([IO.Path]::GetTempPath()) ('tbg-home-test-' + [guid]::NewGuid().ToString('N'))
$previousHome = $env:TBG_HOME_DIR
$serverProcess = $null
$resultDir = Join-Path $repoRoot 'artifacts/latest/tbg-home'
$resultPath = Join-Path $resultDir 'tbg-home-native-console.result.json'
$testServerPort = Get-Random -Minimum 18700 -Maximum 19700

try {
    New-Item -ItemType Directory -Force -Path $tempHome | Out-Null
    $env:TBG_HOME_DIR = $tempHome
    . $storePath

    $paths = Initialize-TbgHomeStore
    Assert-True 'home root uses TBG_HOME_DIR override' ($paths.root -eq $tempHome) $paths.root
    Assert-True 'profile defaults file is created' (Test-Path -LiteralPath $paths.profile -PathType Leaf) $paths.profile
    Assert-True 'settings defaults file is created' (Test-Path -LiteralPath $paths.settings -PathType Leaf) $paths.settings
    Assert-True 'default profile is AseraiTradeSmithCommander' ((Get-TbgHomeProfileDefaults).archetype -eq 'AseraiTradeSmithCommander') ''

    $profile = Save-TbgHomeProfile -Body @{ displayName = 'Bazaar Quartermaster'; archetype = 'AseraiTradeSmithCommander'; culture = 'Aserai' }
    Assert-True 'profile saves display name' ($profile.displayName -eq 'Bazaar Quartermaster') $profile.displayName
    Assert-True 'profile keeps stable profile id' ($profile.profileId -eq 'local-default') $profile.profileId
    Assert-Throws 'empty display name is rejected' { Save-TbgHomeProfile -Body @{ displayName = '  ' } } 'displayName is required'
    Assert-Throws 'unsafe archetype is rejected' { Save-TbgHomeProfile -Body @{ archetype = 'bad value!' } } 'archetype must be'

    $settings = Save-TbgHomeSettings -Body @{
        keepGameFocused = $true
        writeInGameReceipt = $true
        defaultSkillTargets = 'Steward=25,Trade=300'
        defaultGoldTarget = 1056046
        preferredSettlement = 'town_A1'
    }
    Assert-True 'settings save skill defaults' ($settings.defaultSkillTargets -eq 'Steward=25,Trade=300') $settings.defaultSkillTargets
    Assert-True 'settings save gold target' ($settings.defaultGoldTarget -eq 1056046) ([string]$settings.defaultGoldTarget)
    Assert-True 'settings do not expose a pinned RGL console receipt option' ($null -eq $settings.PSObject.Properties['pinNativeConsoleReceipt']) ''
    Assert-Throws 'invalid skill default is rejected' { Save-TbgHomeSettings -Body @{ defaultSkillTargets = 'Steward=zero' } } 'Invalid defaultSkillTargets'
    Assert-Throws 'invalid gold target is rejected' { Save-TbgHomeSettings -Body @{ defaultGoldTarget = 999999999 } } 'defaultGoldTarget must be'

    $receipt1 = Add-TbgHomeReceipt -Action 'points-grant' -Status 'PASS' -Summary 'first receipt' -Detail @{ ok = $true }
    Start-Sleep -Milliseconds 20
    $receipt2 = Add-TbgHomeReceipt -Action 'trainer-grant' -Status 'PASS' -Summary 'second receipt' -Detail @{ ok = $true }
    $receipts = @(Get-TbgHomeReceipts -Limit 10)
    Assert-True 'receipts append and newest comes first' ($receipts.Count -eq 2 -and $receipts[0].action -eq 'trainer-grant' -and $receipts[1].action -eq 'points-grant') "count=$($receipts.Count)"
    Assert-True 'receipt records timestamp and status' ($receipt2.status -eq 'PASS' -and -not [string]::IsNullOrWhiteSpace($receipt2.timestampUtc)) ''

    $state = Get-TbgHomeState
    Assert-True 'state exposes profile, settings, receipts, live' ($state.schema -eq 'tbg.home.state.v1' -and $state.profile.displayName -eq 'Bazaar Quartermaster' -and $state.settings.defaultGoldTarget -eq 1056046 -and $state.receipts.Count -eq 2 -and $null -ne $state.live) ''

    $html = Get-Content -LiteralPath $htmlPath -Raw
    Assert-True 'home page uses native report header palette' ($html -match '--header:\s*#ffd959') ''
    Assert-True 'home page uses native report footer palette' ($html -match '--footer:\s*#8cf28c') ''
    Assert-True 'home page names local profile and TBG console' ($html -match 'Local Profile' -and $html -match 'TBG console') ''
    Assert-True 'home page bans pinned RGL overlay, hides RGL by default, and routes receipts to TBG console' ($html -notmatch 'Pin the native console open' -and $html -notmatch 'pinNativeConsoleReceipt' -and $html -match 'internal transport only' -and $html -match 'hidden by default' -and $html -match 'explicit -ShowConsole' -and $html -match 'TBG console and in-game feed') ''

    $serverText = Get-Content -LiteralPath $serverPath -Raw
    Assert-True 'server listens only on 127.0.0.1' ($serverText -match 'http://127\.0\.0\.1:\$Port/' -and $serverText -notmatch '0\.0\.0\.0') ''
    Assert-True 'server exposes profile/settings/live endpoints' ($serverText -match '/api/profile' -and $serverText -match '/api/settings' -and $serverText -match '/api/live/points' -and $serverText -match '/api/live/trainer' -and $serverText -match '/api/live/gold-target') ''
    Assert-True 'server routes live actions through existing wrappers' ($serverText -match 'Invoke-TbgHeroPoints\.ps1' -and $serverText -match 'Invoke-TbgTrainer\.ps1') ''
    Assert-True 'server records local receipts' ($serverText -match 'Add-TbgHomeReceipt') ''

    $heroText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/Invoke-TbgHeroPoints.ps1') -Raw
    $trainerText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/Invoke-TbgTrainer.ps1') -Raw
    $consoleText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgNativeConsole.cs') -Raw
    $guardText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgSessionGuard.ps1') -Raw
    $nativeReceiptText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/Reporting/NativeConsoleReceipt.cs') -Raw
    $scenarioText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/CharacterProgressionTestScenarios.cs') -Raw
    $trainerServiceText = Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/Trainer/TrainerModelService.cs') -Raw

    Assert-True 'shared console helper treats RGL as internal transport and always closes it' ($consoleText -notmatch 'keepConsoleOpen' -and $consoleText -match 'internal transport only' -and $consoleText -match 'restoreFocus' -and $consoleText -match 'FocusGame' -and $consoleText -match 'finally') ''
    Assert-True 'hero wrapper closes RGL after TBG console transport' ($heroText -match '\$RestoreFocus' -and $heroText -notmatch 'keepConsoleOpen' -and $heroText -match 'SendCommands\(\[string\[\]\]\$commands\.ToArray\(\), \$restoreFocus' -and $heroText -match 'TbgNativeConsole\.cs') ''
    Assert-True 'trainer wrapper closes RGL after TBG console transport' ($trainerText -match '\$RestoreFocus' -and $trainerText -notmatch 'keepConsoleOpen' -and $trainerText -match 'SendCommands\(\[string\[\]\]\$commands\.ToArray\(\), \$restoreFocus' -and $trainerText -match 'Focus-TbgGameWindowForReceipt') ''
    Assert-True 'TBG Home server does not pin RGL open and defaults to hidden backend' ($serverText -notmatch 'pinNativeConsoleReceipt' -and $serverText -match 'hidden TBG backend by default') ''
    Assert-True 'hero wrapper defaults to hidden backend and keeps explicit ShowConsole opt-in' ($heroText -match 'Send-TbgNativeConsoleBackend' -and $heroText -match '\[switch\]\$ShowConsole' -and $heroText -notmatch 'keepConsoleOpen') ''
    Assert-True 'trainer wrapper defaults to hidden backend and keeps explicit ShowConsole opt-in' ($trainerText -match 'Send-TbgNativeConsoleBackend' -and $trainerText -match '\[switch\]\$ShowConsole' -and $trainerText -notmatch 'keepConsoleOpen') ''
    Assert-True 'wrapper inbox path focuses the game for in-game receipt' ($heroText -match 'Focus-TbgGameWindowForReceipt' -and $trainerText -match 'Focus-TbgGameWindowForReceipt') ''
    Assert-True 'wrappers enforce operator idle before game effect' ($heroText -match 'Wait-TbgOperatorIdleForGameEffect' -and $trainerText -match 'Wait-TbgOperatorIdleForGameEffect' -and $guardText -match 'TbgOperatorIdleThresholdMs = 3000') ''
    Assert-True 'hero wrapper allows Character screen console path' ($heroText -match 'CharacterDeveloperState' -and $heroText -match 'Assert-TbgNativeConsoleSurface') ''
    Assert-True 'home page describes idle wait and Character screen path' ($html -match '3 seconds of quiet' -and $html -match 'Character screen') ''
    Assert-True 'receipt artwork reuses ReportFormatter/ReportLineStyle' ($nativeReceiptText -match 'ReportFormatter\.BeginCertReport' -and $nativeReceiptText -match 'ReportLineStyle' -and $nativeReceiptText -match 'EndReport') ''
    Assert-True 'progression grant emits native receipt' ($scenarioText -match 'NativeConsoleReceipt\.EmitCert') ''
    Assert-True 'trainer levers emits native receipt' ($trainerServiceText -match 'NativeConsoleReceipt\.EmitCert') ''
    Assert-True 'launcher wrapper exists' (Test-Path -LiteralPath (Join-Path $repoRoot 'TbgHome.cmd') -PathType Leaf) ''

    # Start the real local server against the temporary home and verify endpoints with dry-run actions.
    $pwshPath = (Get-Command pwsh -ErrorAction Stop).Source
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $serverPath, '-Serve', '-Port', [string]$testServerPort, '-NoBrowser')
    $serverProcess = Start-Process -FilePath $pwshPath -ArgumentList $arguments -PassThru -WindowStyle Hidden
    $baseUrl = "http://127.0.0.1:$testServerPort"
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        try {
            $health = Invoke-RestMethod -Uri "$baseUrl/api/health" -TimeoutSec 2 -ErrorAction Stop
            if ($health.ok -eq $true) { $ready = $true; break }
        }
        catch { continue }
    }
    Assert-True 'local server starts and answers health' $ready "url=$baseUrl"
    if ($ready) {
        $apiState = Invoke-RestMethod -Uri "$baseUrl/api/state" -TimeoutSec 5 -ErrorAction Stop
        Assert-True 'API state returns saved profile' ($apiState.profile.displayName -eq 'Bazaar Quartermaster') ''
        $saved = Invoke-RestMethod -Uri "$baseUrl/api/settings" -Method Post -ContentType 'application/json' -Body (@{ keepGameFocused = $true; writeInGameReceipt = $true; defaultSkillTargets = 'Steward=25'; defaultGoldTarget = 0; preferredSettlement = 'town_A1' } | ConvertTo-Json) -TimeoutSec 5 -ErrorAction Stop
        Assert-True 'API settings save works' ($saved.ok -eq $true -and $saved.settings.preferredSettlement -eq 'town_A1') ''
        $pointsDry = Invoke-RestMethod -Uri "$baseUrl/api/live/points" -Method Post -ContentType 'application/json' -Body (@{ attributePoints = 10; focusPoints = 5; skillLevels = 'Steward=25'; mode = 'native'; dryRun = $true } | ConvertTo-Json) -TimeoutSec 20 -ErrorAction Stop
        Assert-True 'API points dry-run exits pass' ($pointsDry.ok -eq $true -and $pointsDry.dryRun -eq $true) ($pointsDry.output | Out-String)
        Assert-True 'API points dry-run prints native commands' (([string]$pointsDry.output) -match 'campaign\.add_attribute_points_to_hero 10' -and ([string]$pointsDry.output) -match 'campaign\.set_skill_player Steward \| 25') ([string]$pointsDry.output)
        $trainerDry = Invoke-RestMethod -Uri "$baseUrl/api/live/trainer" -Method Post -ContentType 'application/json' -Body (@{ gold = 1000; skillLevels = 'Steward=25'; dryRun = $true } | ConvertTo-Json) -TimeoutSec 20 -ErrorAction Stop
        Assert-True 'API trainer dry-run exits pass' ($trainerDry.ok -eq $true) ([string]$trainerDry.output)
        Assert-True 'API trainer dry-run prints native gold and skill commands' (([string]$trainerDry.output) -match 'campaign\.add_gold_to_hero 1000' -and ([string]$trainerDry.output) -match 'campaign\.set_skill_player Steward \| 25') ([string]$trainerDry.output)
    }

    $result = [ordered]@{
        schema = 'tbg.home-native-console.validation.v1'
        verdict = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
        passes = $passes
        failures = @($failures.ToArray())
        homeRoot = $tempHome
        proofCeiling = 'LOCAL_STORE_AND_SERVER_DRYRUN_SOURCE_NOT_LIVE_GAME_RECEIPT'
        gameTouched = $false
    }
    New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
    [IO.File]::WriteAllText($resultPath, (($result | ConvertTo-Json -Depth 8) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
}
catch {
    Add-Failure "test crashed: $($_.Exception.Message)"
    try {
        $result = [ordered]@{
            schema = 'tbg.home-native-console.validation.v1'
            verdict = 'FAIL'
            passes = $passes
            failures = @($failures.ToArray())
            error = $_.Exception.Message
            proofCeiling = 'LOCAL_STORE_AND_SERVER_DRYRUN_SOURCE_NOT_LIVE_GAME_RECEIPT'
        }
        New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
        [IO.File]::WriteAllText($resultPath, (($result | ConvertTo-Json -Depth 8) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    catch { }
}
finally {
    try {
        if ($null -ne $serverProcess -and -not $serverProcess.HasExited) {
            Stop-Process -Id $serverProcess.Id -Force -ErrorAction SilentlyContinue
        }
    }
    catch { }
    try {
        $serverInfoPath = Join-Path $tempHome 'server.json'
        if (Test-Path -LiteralPath $serverInfoPath -PathType Leaf) {
            $info = Get-Content -LiteralPath $serverInfoPath -Raw | ConvertFrom-Json
            if ($info.pid) {
                $proc = Get-Process -Id ([int]$info.pid) -ErrorAction SilentlyContinue
                if ($null -ne $proc -and $proc.ProcessName -in @('pwsh', 'powershell')) {
                    Stop-Process -Id ([int]$info.pid) -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }
    catch { }
    if ($null -eq $previousHome) { Remove-Item Env:TBG_HOME_DIR -ErrorAction SilentlyContinue }
    else { $env:TBG_HOME_DIR = $previousHome }
    Start-Sleep -Milliseconds 250
    try { Remove-Item -LiteralPath $tempHome -Recurse -Force -ErrorAction SilentlyContinue } catch { }
}

if ($failures.Count -gt 0) {
    Write-Host "FAIL (${passes} passed, $($failures.Count) failed)" -ForegroundColor Red
    exit 1
}
Write-Host "PASS ($passes passed, 0 failed)" -ForegroundColor Green
exit 0
