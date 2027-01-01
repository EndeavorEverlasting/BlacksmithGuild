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
    $previousEngineConfigPath = $env:TBG_ENGINE_CONFIG_PATH
    $serverProcess = $null
$resultDir = Join-Path $repoRoot 'artifacts/latest/tbg-home'
$resultPath = Join-Path $resultDir 'tbg-home-native-console.result.json'
$testServerPort = Get-Random -Minimum 18700 -Maximum 19700

try {
    New-Item -ItemType Directory -Force -Path $tempHome | Out-Null
    $env:TBG_HOME_DIR = $tempHome
    . $storePath
    . (Join-Path $repoRoot 'scripts/tbg/TbgDisplaySettings.ps1')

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
        preferredGameScreen = '\\.\DISPLAY2'
    }
    Assert-True 'settings save skill defaults' ($settings.defaultSkillTargets -eq 'Steward=25,Trade=300') $settings.defaultSkillTargets
    Assert-True 'settings save preferred game screen' ($settings.preferredGameScreen -eq '\\.\DISPLAY2') $settings.preferredGameScreen
    $settings2 = Save-TbgHomeSettings -Body @{ keepGameFocused = $false }
    Assert-True 'settings keep preferred game screen when other settings save' ($settings2.preferredGameScreen -eq '\\.\DISPLAY2') $settings2.preferredGameScreen
    $settingsAux = Save-TbgHomeSettings -Body @{ audioAutoSwitch = $true; audioPreferredOutput = 'bluetooth' }
    Assert-True 'settings save auto audio switch and preferred output' ($settingsAux.audioAutoSwitch -eq $true -and $settingsAux.audioPreferredOutput -eq 'bluetooth') ''
    Assert-True 'settings default preferred output to headphones' ((Get-TbgHomeSettingsDefaults).audioPreferredOutput -eq 'headphones') ''
    $null = Save-TbgHomeSettings -Body @{ audioPreferredOutput = 'headphones' }
    Assert-True 'store reads the preferred game screen' ((Get-TbgHomePreferredGameScreen) -eq '\\.\DISPLAY2') (Get-TbgHomePreferredGameScreen)
    Assert-Throws 'unsafe game screen value is rejected' { Save-TbgHomeSettings -Body @{ preferredGameScreen = 'not-a-screen' } } 'preferredGameScreen must be'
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

    # Display bridge: fixtures mirror the operator layout (left primary, middle target, right 720p TV).
    $fixtureTopology = @'
{"adapters":[{"index":0,"name":"Test GPU","outputs":[
  {"index":0,"deviceName":"\\\\.\\DISPLAY51","x":0,"y":0,"width":1920,"height":1080,"attached":true,"rotation":1,"monitorId":"","monitorDescription":"Left Monitor"},
  {"index":1,"deviceName":"\\\\.\\DISPLAY1","x":3840,"y":0,"width":1280,"height":720,"attached":true,"rotation":1,"monitorId":"","monitorDescription":"Small TV"},
  {"index":2,"deviceName":"\\\\.\\DISPLAY2","x":1920,"y":0,"width":1920,"height":1080,"attached":true,"rotation":1,"monitorId":"","monitorDescription":"Middle Monitor"}
]}]}
'@
    $fixtureTopo = Get-TbgDisplayTopology -TopologyJson $fixtureTopology
    $tempEngineConfig = Join-Path $tempHome 'engine_config.txt'
    $engineText = "graphics_adapter = 0`r`ncheat_mode = 1`r`ndisplay_width = 1920`r`ndisplay_height = 1080`r`ndisplay_mode = 1`r`nselected_monitor = 0`r`n"
    [IO.File]::WriteAllText($tempEngineConfig, $engineText, (New-Object System.Text.UTF8Encoding($false)))
    $displayState = Get-TbgDisplayState -ConfigPath $tempEngineConfig -Topology $fixtureTopo
    Assert-True 'display bridge lists three active screens in spatial order' ($displayState.screens.Count -eq 3 -and $displayState.screens[0].positionLabel -eq 'Left' -and $displayState.screens[1].positionLabel -eq 'Middle' -and $displayState.screens[2].positionLabel -eq 'Right') ''
    Assert-True 'display bridge keeps Bannerlord adapter/monitor order separate from position' ($displayState.screens[1].deviceName -eq '\\.\DISPLAY2' -and $displayState.screens[1].monitorIndex -eq 2 -and $displayState.screens[2].monitorIndex -eq 1) ''
    Assert-True 'display bridge detects Windows main screen at origin' ($displayState.screens[0].primary -eq $true -and $displayState.screens[1].primary -eq $false) ''
    Assert-True 'display bridge maps current engine config to monitor 0 (left)' ($displayState.currentTarget.deviceName -eq '\\.\DISPLAY51' -and $displayState.engineConfig.selectedMonitor -eq 0) ''
    Assert-Throws 'display bridge refuses to write while Bannerlord is running' { Set-TbgEngineDisplayTarget -DeviceName '\\.\DISPLAY2' -ConfigPath $tempEngineConfig -Topology $fixtureTopo -GameRunning $true } 'Bannerlord is running'
    $dry = Set-TbgEngineDisplayTarget -DeviceName '\\.\DISPLAY2' -ConfigPath $tempEngineConfig -Topology $fixtureTopo -DryRun
    Assert-True 'display bridge dry run plans the middle screen without writing' ($dry.ok -eq $true -and $dry.dryRun -eq $true -and $dry.applied -eq $false -and (($dry.changes | Where-Object { $_.key -eq 'selected_monitor' }).to -eq '2') -and ((Get-TbgEngineDisplayConfig -ConfigPath $tempEngineConfig).values.selectedMonitor -eq 0)) ''
    $applyMiddle = Set-TbgEngineDisplayTarget -DeviceName '\\.\DISPLAY2' -ConfigPath $tempEngineConfig -Topology $fixtureTopo
    $afterMiddle = Get-TbgEngineDisplayConfig -ConfigPath $tempEngineConfig
    Assert-True 'display bridge writes selected_monitor for the chosen screen' ($applyMiddle.applied -eq $true -and $afterMiddle.values.selectedMonitor -eq 2 -and $afterMiddle.values.graphicsAdapter -eq 0 -and $afterMiddle.values.displayWidth -eq 1920 -and $afterMiddle.values.displayHeight -eq 1080) ''
    Assert-True 'display bridge keeps other engine_config lines and makes a backup' ((Get-Content -LiteralPath $tempEngineConfig -Raw) -match 'cheat_mode = 1' -and (Test-Path -LiteralPath ($tempEngineConfig + '.tbg-backup') -PathType Leaf)) ''
    $applyTv = Set-TbgEngineDisplayTarget -DeviceName '\\.\DISPLAY1' -ConfigPath $tempEngineConfig -Topology $fixtureTopo
    $afterTv = Get-TbgEngineDisplayConfig -ConfigPath $tempEngineConfig
    Assert-True 'display bridge writes resolution and monitor for a 720p screen' ($applyTv.applied -eq $true -and $afterTv.values.selectedMonitor -eq 1 -and $afterTv.values.displayWidth -eq 1280 -and $afterTv.values.displayHeight -eq 720) ''
    Assert-Throws 'display bridge rejects unknown screens' { Set-TbgEngineDisplayTarget -DeviceName '\\.\DISPLAY99' -ConfigPath $tempEngineConfig -Topology $fixtureTopo } 'was not found'

    # Screen preflight: today's observed numbering has the LEFT screen at monitor 2 and the
    # MIDDLE screen at monitor 0. TBG Home chose the middle screen, but engine_config.txt
    # still points at monitor 2 (left). The check must catch and fix that before launch.
    $shiftedTopology = @'
{"adapters":[{"index":0,"name":"Test GPU","outputs":[
  {"index":0,"deviceName":"\\\\.\\DISPLAY2","x":0,"y":0,"width":1920,"height":1080,"attached":true,"rotation":1,"monitorId":"","monitorDescription":"Middle Monitor"},
  {"index":1,"deviceName":"\\\\.\\DISPLAY1","x":1920,"y":0,"width":1280,"height":720,"attached":true,"rotation":1,"monitorId":"","monitorDescription":"Small TV"},
  {"index":2,"deviceName":"\\\\.\\DISPLAY51","x":-1920,"y":0,"width":1920,"height":1080,"attached":true,"rotation":1,"monitorId":"","monitorDescription":"Left Monitor"}
]}]}
'@
    $shiftedTopo = Get-TbgDisplayTopology -TopologyJson $shiftedTopology
    $alignConfig = Join-Path $tempHome 'align-engine_config.txt'
    [IO.File]::WriteAllText($alignConfig, "graphics_adapter = 0`r`ndisplay_width = 1920`r`ndisplay_height = 1080`r`ndisplay_mode = 1`r`nselected_monitor = 2`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $align = Get-TbgDisplayAlignment -ConfigPath $alignConfig -PreferredDeviceName '\\.\DISPLAY2' -Topology $shiftedTopo
    Assert-True 'screen check detects shifted monitor numbering as a wrong-screen mismatch' ($align.status -eq 'mismatch' -and $align.needsFix -eq $true -and $align.preferred.monitorIndex -eq 0 -and $align.current.monitorIndex -eq 2 -and $align.desired.selectedMonitor -eq '0' -and $align.message -match 'wrong screen') ''
    $alignPreview = Invoke-TbgDisplayScreenCheck -ConfigPath $alignConfig -PreferredDeviceName '\\.\DISPLAY2' -Topology $shiftedTopo -DryRun
    Assert-True 'screen check preview plans the fix without writing engine_config' ($alignPreview.status -eq 'preview' -and $alignPreview.fixed -eq $false -and (($alignPreview.changes | Where-Object { $_.key -eq 'selected_monitor' }).from -eq '2') -and (($alignPreview.changes | Where-Object { $_.key -eq 'selected_monitor' }).to -eq '0') -and ((Get-TbgEngineDisplayConfig -ConfigPath $alignConfig).values.selectedMonitor -eq 2)) ''
    $alignBlocked = Invoke-TbgDisplayScreenCheck -ConfigPath $alignConfig -PreferredDeviceName '\\.\DISPLAY2' -Topology $shiftedTopo -GameRunning $true
    Assert-True 'screen check refuses to write while the game is running' ($alignBlocked.ok -eq $false -and $alignBlocked.blockedByRunningGame -eq $true -and $alignBlocked.fixed -eq $false -and ((Get-TbgEngineDisplayConfig -ConfigPath $alignConfig).values.selectedMonitor -eq 2)) ''
    $alignFixed = Invoke-TbgDisplayScreenCheck -ConfigPath $alignConfig -PreferredDeviceName '\\.\DISPLAY2' -Topology $shiftedTopo -GameRunning $false
    $alignAfter = Get-TbgEngineDisplayConfig -ConfigPath $alignConfig
    Assert-True 'screen check fixes graphics_adapter and selected_monitor before launch' ($alignFixed.fixed -eq $true -and $alignFixed.status -eq 'fixed' -and $alignAfter.values.graphicsAdapter -eq 0 -and $alignAfter.values.selectedMonitor -eq 0 -and $alignAfter.values.displayWidth -eq 1920 -and $alignAfter.values.displayHeight -eq 1080 -and $alignFixed.message -match 'fixed engine_config.txt before launch') ''
    $alignAligned = Invoke-TbgDisplayScreenCheck -ConfigPath $alignConfig -PreferredDeviceName '\\.\DISPLAY2' -Topology $shiftedTopo -GameRunning $false
    Assert-True 'screen check passes when engine_config already matches the TBG Home screen' ($alignAligned.ok -eq $true -and $alignAligned.alignment.aligned -eq $true -and $alignAligned.fixed -eq $false) ''
    $alignNone = Get-TbgDisplayAlignment -ConfigPath $alignConfig -PreferredDeviceName '' -Topology $shiftedTopo
    Assert-True 'screen check reports when TBG Home has no chosen screen' ($alignNone.status -eq 'no-preference' -and $alignNone.needsFix -eq $false) ''
    $alignMissing = Get-TbgDisplayAlignment -ConfigPath $alignConfig -PreferredDeviceName '\\.\DISPLAY99' -Topology $shiftedTopo
    Assert-True 'screen check reports when the chosen screen is not active' ($alignMissing.status -eq 'preferred-missing' -and $alignMissing.needsFix -eq $false) ''
    $alignNoConfig = Get-TbgDisplayAlignment -ConfigPath (Join-Path $tempHome 'missing-engine_config.txt') -PreferredDeviceName '\\.\DISPLAY2' -Topology $shiftedTopo
    Assert-True 'screen check reports when engine_config.txt is missing' ($alignNoConfig.status -eq 'config-missing') ''
    Assert-True 'launcher preflight runs the screen check before launcher context creation' ((Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/open-bannerlord-launcher.ps1') -Raw) -match 'Invoke-TbgDisplayScreenCheck' -and (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/open-bannerlord-launcher.ps1') -Raw) -match 'SCREEN CHECK' -and (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/open-bannerlord-launcher.ps1') -Raw) -match 'BLOCKED_SCREEN_CONFIG_MISMATCH') ''
    Assert-True 'display module enumerates real DXGI adapters and outputs' ((Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgDisplaySettings.ps1') -Raw) -match 'CreateDXGIFactory1' -and (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgDisplaySettings.ps1') -Raw) -match 'selected_monitor') ''

    $html = Get-Content -LiteralPath $htmlPath -Raw
    Assert-True 'home page uses native report header palette' ($html -match '--header:\s*#ffd959') ''
    Assert-True 'home page uses native report footer palette' ($html -match '--footer:\s*#8cf28c') ''
    Assert-True 'home page names local profile and TBG console' ($html -match 'Local Profile' -and $html -match 'TBG console') ''
    Assert-True 'home page bans pinned RGL overlay, hides RGL by default, and routes receipts to TBG console' ($html -notmatch 'Pin the native console open' -and $html -notmatch 'pinNativeConsoleReceipt' -and $html -match 'internal transport only' -and $html -match 'hidden by default' -and $html -match 'explicit -ShowConsole' -and $html -match 'TBG console and in-game feed') ''

    $serverText = Get-Content -LiteralPath $serverPath -Raw
    Assert-True 'server listens only on 127.0.0.1' ($serverText -match 'http://127\.0\.0\.1:\$Port/' -and $serverText -notmatch '0\.0\.0\.0') ''
    Assert-True 'server exposes profile/settings/live endpoints' ($serverText -match '/api/profile' -and $serverText -match '/api/settings' -and $serverText -match '/api/live/points' -and $serverText -match '/api/live/trainer' -and $serverText -match '/api/live/gold-target') ''
    Assert-True 'server exposes display bridge endpoints' ($serverText -match '/api/display/apply' -and $serverText -match "'/api/display'" -and $serverText -match 'TbgDisplaySettings\.ps1' -and $serverText -match 'Set-TbgEngineDisplayTarget' -and $serverText -match '/api/display/repair' -and $serverText -match 'Invoke-TbgDisplayScreenCheck') ''
    Assert-True 'home page has a game screen selector with plain position/name guidance' ($html -match 'Screen for Bannerlord' -and $html -match 'gameScreen' -and $html -match 'applyGameScreen' -and $html -match 'Windows screen numbers can differ') ''
    Assert-True 'home page shows the screen check warning and offers a one-click fix' ($html -match 'gameScreenWarning' -and $html -match 'repairGameScreen' -and $html -match 'Fix engine_config.txt now' -and $html -match '/api/display/repair') ''
    Assert-True 'docs describe the pre-launch screen check' ((Get-Content -LiteralPath (Join-Path $repoRoot 'docs/in-game-surfaces.md') -Raw) -match 'Invoke-TbgDisplayScreenCheck' -and (Get-Content -LiteralPath (Join-Path $repoRoot 'docs/in-game-surfaces.md') -Raw) -match 'BLOCKED_SCREEN_CONFIG_MISMATCH') ''
    Assert-True 'server routes live actions through existing wrappers' ($serverText -match 'Invoke-TbgHeroPoints\.ps1' -and $serverText -match 'Invoke-TbgTrainer\.ps1') ''
    Assert-True 'server records local receipts' ($serverText -match 'Add-TbgHomeReceipt') ''
    Assert-True 'audio card shows honest game sound check and engine sound fix controls' ($html -match 'Game sound check' -and $html -match 'runSoundCheck' -and $html -match 'fixAudioConfig' -and $html -match '/api/audio/config' -and $html -match 'activeApps') ''
    Assert-True 'home page has auto choose controls with default headphones and manual Bluetooth choice' ($html -match 'audioAutoSwitch' -and $html -match 'audioPreferredOutput' -and $html -match 'Headphones \(Yeti\)' -and $html -match 'Bluetooth speaker' -and $html -match 'saveAudioAuto' -and $html -match 'runAudioAuto' -and $html -match 'Apply auto choice now') ''
    Assert-True 'server exposes auto audio endpoint, preferred output setting and moves running game sound device on Apply' ($serverText -match "'/api/audio/auto'" -and $serverText -match 'Invoke-TbgAudioAutoSwitch' -and $serverText -match 'Set-TbgAudioGameSoundDevice' -and $serverText -match 'gameSoundDevice' -and $serverText -match 'audioPreferredOutput') ''
    Assert-True 'mod exposes TBG sound device command on the hidden backend' ((Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/SoundDeviceService.cs') -Raw) -match 'tbg\.sound_device' -and (Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs') -Raw) -match 'SoundDeviceService\.TryRunFromArguments') ''
    Assert-True 'server exposes audio config fix and sound check verdict' ($serverText -match "'/api/audio/config'" -and $serverText -match 'Set-TbgAudioEngineConfig' -and $serverText -match 'soundCheck') ''
    $audioText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgAudioSettings.ps1') -Raw
    Assert-True 'audio bridge detects game audio device and muted or unfocused state' ($audioText -match 'GAME_ON_OTHER_DEVICE' -and $audioText -match 'UNFOCUSED_SILENT' -and $audioText -match 'GetSessions' -and $audioText -match 'Set-TbgAudioEngineConfig') ''
    Assert-True 'audio bridge uses short timeout and sound command works on Party screen' ($audioText -match 'TimeoutSec 10 -ResultGraceSec 4' -and (Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs') -Raw) -match 'HasPendingSoundDeviceOnlyRequest' -and (Get-Content -LiteralPath (Join-Path $repoRoot 'src/BlacksmithGuild/DevTools/DevCommandFileInbox.cs') -Raw) -match 'soundDeviceSurfaceAllowed' -and $serverText -match 'TotalSeconds -lt 3') ''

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
    $serverEngineConfig = Join-Path $tempHome 'server-engine_config.txt'
    [IO.File]::WriteAllText($serverEngineConfig, "graphics_adapter = 0`r`ndisplay_width = 1920`r`ndisplay_height = 1080`r`ndisplay_mode = 1`r`nselected_monitor = 2`r`ndisable_sound = 1`r`nkeep_sounds_when_focused_out = 0`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $env:TBG_ENGINE_CONFIG_PATH = $serverEngineConfig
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
        $apiAudio = Invoke-RestMethod -Uri "$baseUrl/api/audio" -TimeoutSec 10 -ErrorAction Stop
        Assert-True 'API audio state includes live game sound check' ($apiAudio.schema -eq 'tbg.audio.state.v1' -and $null -ne $apiAudio.gameAudio -and $null -ne $apiAudio.gameAudio.PSObject.Properties['ok'] -and $null -ne $apiAudio.gameAudio.PSObject.Properties['message']) ''
        $apiAudioConfig = Invoke-RestMethod -Uri "$baseUrl/api/audio/config" -Method Post -ContentType 'application/json' -Body (@{ dryRun = $true } | ConvertTo-Json) -TimeoutSec 10 -ErrorAction Stop
        Assert-True 'API audio config preview plans keep_sounds_when_focused_out = 1 and disable_sound = 0' ($apiAudioConfig.ok -eq $true -and $apiAudioConfig.dryRun -eq $true -and $apiAudioConfig.applied -eq $false -and @($apiAudioConfig.changes | Where-Object { $_.key -eq 'keep_sounds_when_focused_out' -and $_.to -eq '1' }).Count -eq 1 -and @($apiAudioConfig.changes | Where-Object { $_.key -eq 'disable_sound' -and $_.to -eq '0' }).Count -eq 1) ($apiAudioConfig.output | Out-String)
        Assert-True 'API audio config preview leaves engine_config unchanged' ((Get-Content -LiteralPath $serverEngineConfig -Raw) -match 'keep_sounds_when_focused_out = 0' -and (Get-Content -LiteralPath $serverEngineConfig -Raw) -match 'disable_sound = 1') ''
        $saved = Invoke-RestMethod -Uri "$baseUrl/api/settings" -Method Post -ContentType 'application/json' -Body (@{ keepGameFocused = $true; writeInGameReceipt = $true; defaultSkillTargets = 'Steward=25'; defaultGoldTarget = 0; preferredSettlement = 'town_A1'; preferredGameScreen = '\\.\DISPLAY2' } | ConvertTo-Json) -TimeoutSec 5 -ErrorAction Stop
        Assert-True 'API settings save works' ($saved.ok -eq $true -and $saved.settings.preferredSettlement -eq 'town_A1' -and $saved.settings.preferredGameScreen -eq '\\.\DISPLAY2') ''
        $apiDisplay = Invoke-RestMethod -Uri "$baseUrl/api/display" -TimeoutSec 5 -ErrorAction Stop
        Assert-True 'API display state maps engine config to active screens' ($apiDisplay.schema -eq 'tbg.home.display.v1' -and @($apiDisplay.screens).Count -ge 1 -and $null -ne $apiDisplay.engineConfig -and $apiDisplay.configPath -eq $serverEngineConfig) "screens=$(@($apiDisplay.screens).Count) path=$($apiDisplay.configPath)"
        Assert-True 'API display state includes the TBG Home screen check' ($apiDisplay.alignment.schema -eq 'tbg.display.alignment.v1' -and $null -ne $apiDisplay.alignment.PSObject.Properties['needsFix']) ''
        $otherScreen = @($apiDisplay.screens | Where-Object { [int]$_.monitorIndex -ne [int]$apiDisplay.engineConfig.selectedMonitor }) | Select-Object -First 1
        if ($null -ne $otherScreen) {
            $null = Invoke-RestMethod -Uri "$baseUrl/api/settings" -Method Post -ContentType 'application/json' -Body (@{ preferredGameScreen = [string]$otherScreen.deviceName } | ConvertTo-Json) -TimeoutSec 5 -ErrorAction Stop
            $apiMismatch = Invoke-RestMethod -Uri "$baseUrl/api/display" -TimeoutSec 5 -ErrorAction Stop
            Assert-True 'API display state flags a wrong-screen mismatch between TBG Home and engine_config' ($apiMismatch.alignment.status -eq 'mismatch' -and $apiMismatch.alignment.needsFix -eq $true -and $apiMismatch.alignment.preferred.monitorIndex -eq $otherScreen.monitorIndex) ''
            $apiRepairPreview = Invoke-RestMethod -Uri "$baseUrl/api/display/repair" -Method Post -ContentType 'application/json' -Body (@{ dryRun = $true } | ConvertTo-Json) -TimeoutSec 10 -ErrorAction Stop
            Assert-True 'API display repair preview works without writing engine_config' ($apiRepairPreview.ok -eq $true -and $apiRepairPreview.dryRun -eq $true -and $apiRepairPreview.fixed -eq $false -and $apiRepairPreview.status -eq 'preview' -and (($apiRepairPreview.changes | Where-Object { $_.key -eq 'selected_monitor' }).to -eq [string]$otherScreen.monitorIndex)) ($apiRepairPreview.message | Out-String)
            Assert-True 'API display repair preview leaves engine_config unchanged' ((Get-TbgEngineDisplayConfig -ConfigPath $serverEngineConfig).values.selectedMonitor -eq 2) ''
        }
        else {
            Add-Pass 'API display repair preview skipped: only one active screen'
        }
        Assert-True 'API state includes display bridge' ($apiState.display.schema -eq 'tbg.home.display.v1' -and @($apiState.display.screens).Count -ge 1) ''
        $apiDisplayDry = Invoke-RestMethod -Uri "$baseUrl/api/display/apply" -Method Post -ContentType 'application/json' -Body (@{ deviceName = [string]@($apiDisplay.screens)[0].deviceName; dryRun = $true } | ConvertTo-Json) -TimeoutSec 10 -ErrorAction Stop
        Assert-True 'API display apply preview works without writing' ($apiDisplayDry.ok -eq $true -and $apiDisplayDry.dryRun -eq $true -and $apiDisplayDry.applied -eq $false -and $null -ne $apiDisplayDry.display) ''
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
    if ($null -eq $previousEngineConfigPath) { Remove-Item Env:TBG_ENGINE_CONFIG_PATH -ErrorAction SilentlyContinue }
    else { $env:TBG_ENGINE_CONFIG_PATH = $previousEngineConfigPath }
    Start-Sleep -Milliseconds 250
    try { Remove-Item -LiteralPath $tempHome -Recurse -Force -ErrorAction SilentlyContinue } catch { }
}

if ($failures.Count -gt 0) {
    Write-Host "FAIL (${passes} passed, $($failures.Count) failed)" -ForegroundColor Red
    exit 1
}
Write-Host "PASS ($passes passed, 0 failed)" -ForegroundColor Green
exit 0
