# TBG Home: external local app for profile, settings, live status, and native-console receipts.
# The server listens only on 127.0.0.1. Profile/settings/receipts stay outside the game
# under %LOCALAPPDATA%\TheBlacksmithGuild\Home (override with TBG_HOME_DIR).
param(
    [int]$Port = 8738,
    [switch]$OpenBrowser,
    [switch]$Serve,
    [switch]$NoBrowser,
    [switch]$Stop,
    [string]$RepoRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'TbgHomeStore.ps1')
. (Join-Path $PSScriptRoot 'TbgDisplaySettings.ps1')
. (Join-Path $PSScriptRoot 'TbgAudioSettings.ps1')
. (Join-Path $PSScriptRoot 'TbgNativeConsoleTransport.ps1')
. (Join-Path $RepoRoot 'scripts\bannerlord-paths.ps1')

$homePaths = Initialize-TbgHomeStore
$baseUrl = "http://127.0.0.1:$Port/"

function Write-TbgHomeLog {
    param([string]$Message)
    try {
        $line = "[{0}] {1}" -f ([DateTime]::UtcNow.ToString('o')), $Message
        [System.IO.File]::AppendAllText($homePaths.serverLog, $line + "`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    catch { }
}

function Test-TbgHomeGameRunning {
    $running = $false
    try {
        $root = Get-TbgBannerlordRootSafe
        if (-not [string]::IsNullOrWhiteSpace($root)) {
            $det = Get-BannerlordProcessDetection -BannerlordRoot $root -CacheSec 0
            if ([bool]$det.gameProcessRunning -or [int]$det.launcherProcessPid -gt 0) { $running = $true }
        }
    }
    catch { }
    return $running
}

function Get-TbgHomeDisplayState {
    $preferred = Get-TbgHomePreferredGameScreen
    $running = Test-TbgHomeGameRunning
    $topology = Get-TbgDisplayTopology
    $state = Get-TbgDisplayState -PreferredDeviceName $preferred -GameRunning $running -Topology $topology
    $state.alignment = Get-TbgDisplayAlignment -ConfigPath $state.configPath -PreferredDeviceName $preferred -Topology $topology
    return $state
}

function Get-TbgHomePowerShellPath {
    $command = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($null -ne $command) { return $command.Source }
    $command = Get-Command powershell -ErrorAction SilentlyContinue
    if ($null -ne $command) { return $command.Source }
    throw 'Could not locate pwsh or powershell.'
}

function Test-TbgHomeServer {
    param([string]$Url = $baseUrl, [int]$TimeoutSec = 2)
    try {
        $response = Invoke-RestMethod -Uri ($Url.TrimEnd('/') + '/api/health') -TimeoutSec $TimeoutSec -ErrorAction Stop
        return ($null -ne $response -and $response.ok -eq $true)
    }
    catch {
        return $false
    }
}

function Get-TbgBannerlordRootSafe {
    try { return (Get-BannerlordRootFromRepo -RepoRoot $RepoRoot) }
    catch { return '' }
}

function Invoke-TbgHomeChildScript {
    param([string]$ScriptPath, [string[]]$Arguments)
    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
        throw "Required script not found: $ScriptPath"
    }
    $pwshPath = Get-TbgHomePowerShellPath
    $output = & $pwshPath -NoProfile -ExecutionPolicy Bypass -File $ScriptPath @Arguments 2>&1 | Out-String
    return [pscustomobject]@{
        exitCode = $LASTEXITCODE
        output   = $output.Trim()
        arguments = $Arguments
    }
}

function Get-TbgHomeProperty {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function Send-TbgHomeJson {
    param($Context, [int]$StatusCode, $Payload)
    $json = $Payload | ConvertTo-Json -Depth 15
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $Context.Response.StatusCode = $StatusCode
    $Context.Response.ContentType = 'application/json; charset=utf-8'
    $Context.Response.Headers['Cache-Control'] = 'no-store'
    $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Context.Response.Close()
}

function Send-TbgHomeHtml {
    param($Context, [string]$Html)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Html)
    $Context.Response.StatusCode = 200
    $Context.Response.ContentType = 'text/html; charset=utf-8'
    $Context.Response.Headers['Cache-Control'] = 'no-store'
    $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Context.Response.Close()
}

function Read-TbgHomeRequestBody {
    param($Context)
    if ([int]$Context.Request.ContentLength64 -gt 65536) {
        throw 'Request body is larger than 64 KB.'
    }
    $reader = New-Object System.IO.StreamReader($Context.Request.InputStream, [System.Text.Encoding]::UTF8)
    try {
        $raw = $reader.ReadToEnd()
    }
    finally {
        $reader.Dispose()
    }
    if ([string]::IsNullOrWhiteSpace($raw)) { return @{} }
    return ($raw | ConvertFrom-Json -AsHashtable)
}

function Invoke-TbgHomeLiveAction {
    param(
        [string]$Action,
        [string]$ScriptPath,
        [string[]]$Arguments,
        [bool]$DryRun,
        [string]$Summary
    )
    $result = Invoke-TbgHomeChildScript -ScriptPath $ScriptPath -Arguments $Arguments
    $status = if ($result.exitCode -eq 0) { 'PASS' } else { 'FAIL' }
    $receipt = $null
    if (-not $DryRun) {
        $receipt = Add-TbgHomeReceipt -Action $Action -Status $status -Summary $Summary -Detail @{
            arguments = $Arguments
            exitCode  = $result.exitCode
            outputTail = (($result.output -split "`n") | Select-Object -Last 12) -join "`n"
        }
    }
    Write-TbgHomeLog ("{0} exit={1} dryRun={2}" -f $Action, $result.exitCode, $DryRun)
    return [ordered]@{
        ok            = ($result.exitCode -eq 0)
        exitCode      = $result.exitCode
        output        = $result.output
        arguments     = $Arguments
        receipt       = $receipt
        dryRun        = $DryRun
        proofCeiling  = if ($DryRun) { 'LOCAL_DRYRUN_NO_GAME_EFFECT' } else { 'COMMAND_REQUESTED_TBG_CONSOLE_TRANSPORT_OR_INBOX_RECEIPT' }
    }
}

function Resolve-TbgHomeFocusArgs {
    param($Settings)
    # Native actions use the hidden TBG backend by default and never open the RGL console.
    # Explicit -ShowConsole is the only visible RGL path and still always closes after transport.
    $keepFocused = ConvertTo-TbgBool (Get-TbgHomeProperty $Settings 'keepGameFocused' $true) $true
    if (-not $keepFocused) {
        return @('-RestoreFocus')
    }
    return @()
}

function Invoke-TbgHomePointsRequest {
    param($Body, $Settings)
    $attributePoints = [int](Get-TbgHomeProperty $Body 'attributePoints' 0)
    $focusPoints = [int](Get-TbgHomeProperty $Body 'focusPoints' 0)
    $skillLevels = [string](Get-TbgHomeProperty $Body 'skillLevels' '')
    $mode = ([string](Get-TbgHomeProperty $Body 'mode' 'native')).Trim().ToLowerInvariant()
    $dryRun = ConvertTo-TbgBool (Get-TbgHomeProperty $Body 'dryRun' $false) $false
    if ($attributePoints -lt 0 -or $attributePoints -gt 1000000) { throw 'attributePoints must be 0..1000000.' }
    if ($focusPoints -lt 0 -or $focusPoints -gt 1000000) { throw 'focusPoints must be 0..1000000.' }
    if ($mode -notin @('native', 'inbox')) { throw "mode must be 'native' or 'inbox'." }
    if ($attributePoints -le 0 -and $focusPoints -le 0 -and [string]::IsNullOrWhiteSpace($skillLevels)) {
        throw 'Specify attributePoints, focusPoints, and/or skillLevels.'
    }

    $arguments = New-Object System.Collections.Generic.List[string]
    if ($attributePoints -gt 0) { $arguments.Add('-AttributePoints'); $arguments.Add([string]$attributePoints) }
    if ($focusPoints -gt 0) { $arguments.Add('-FocusPoints'); $arguments.Add([string]$focusPoints) }
    if (-not [string]::IsNullOrWhiteSpace($skillLevels)) { $arguments.Add('-SkillLevels'); $arguments.Add($skillLevels.Trim()) }
    if ($mode -eq 'inbox') { $arguments.Add('-ViaInbox') }
    if ($dryRun) { $arguments.Add('-DryRun') }
    if (-not $dryRun) {
        foreach ($arg in (Resolve-TbgHomeFocusArgs -Settings $Settings)) { $arguments.Add($arg) }
    }

    $summary = "points grant mode=$mode attribute+$attributePoints focus+$focusPoints skills=$skillLevels"
    return Invoke-TbgHomeLiveAction -Action 'points-grant' -ScriptPath (Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgHeroPoints.ps1') -Arguments ([string[]]$arguments.ToArray()) -DryRun $dryRun -Summary $summary
}

function Invoke-TbgHomeTrainerRequest {
    param($Body, $Settings)
    $gold = [int](Get-TbgHomeProperty $Body 'gold' 0)
    $influence = [int](Get-TbgHomeProperty $Body 'influence' 0)
    $renown = [int](Get-TbgHomeProperty $Body 'renown' 0)
    $renownTarget = [int](Get-TbgHomeProperty $Body 'renownTarget' -1)
    $clanTier = [int](Get-TbgHomeProperty $Body 'clanTier' -1)
    $attributePoints = [int](Get-TbgHomeProperty $Body 'attributePoints' 0)
    $focusPoints = [int](Get-TbgHomeProperty $Body 'focusPoints' 0)
    $skillLevels = [string](Get-TbgHomeProperty $Body 'skillLevels' '')
    $settlementFood = [string](Get-TbgHomeProperty $Body 'settlementFood' '')
    $healParty = ConvertTo-TbgBool (Get-TbgHomeProperty $Body 'healParty' $false) $false
    $craftingMaterials = ConvertTo-TbgBool (Get-TbgHomeProperty $Body 'craftingMaterials' $false) $false
    $unlockCraftingPieces = ConvertTo-TbgBool (Get-TbgHomeProperty $Body 'unlockCraftingPieces' $false) $false
    $dryRun = ConvertTo-TbgBool (Get-TbgHomeProperty $Body 'dryRun' $false) $false

    if ($gold -lt 0 -or $gold -gt 100000000) { throw 'gold must be 0..100000000.' }
    if ($influence -lt 0 -or $influence -gt 1000000) { throw 'influence must be 0..1000000.' }
    if ($renown -lt 0 -or $renown -gt 1000000) { throw 'renown must be 0..1000000.' }
    if ($renownTarget -ne -1 -and ($renownTarget -lt 0 -or $renownTarget -gt 10000000)) { throw 'renownTarget must be 0..10000000 (or -1 to leave unset).' }
    if ($clanTier -ne -1 -and ($clanTier -lt 0 -or $clanTier -gt 20)) { throw 'clanTier must be 0..20 (or -1 to leave unset).' }
    if ($renownTarget -ge 0 -and $clanTier -ge 0) { throw 'Specify renownTarget or clanTier, not both.' }
    if ($attributePoints -lt 0 -or $attributePoints -gt 1000000) { throw 'attributePoints must be 0..1000000.' }
    if ($focusPoints -lt 0 -or $focusPoints -gt 1000000) { throw 'focusPoints must be 0..1000000.' }
    $hasLever = ($gold -gt 0) -or ($influence -gt 0) -or ($renown -gt 0) -or ($renownTarget -ge 0) -or ($clanTier -ge 0) -or ($attributePoints -gt 0) -or ($focusPoints -gt 0) -or
        (-not [string]::IsNullOrWhiteSpace($skillLevels)) -or (-not [string]::IsNullOrWhiteSpace($settlementFood)) -or
        $healParty -or $craftingMaterials -or $unlockCraftingPieces
    if (-not $hasLever) { throw 'Specify at least one trainer lever.' }

    $arguments = New-Object System.Collections.Generic.List[string]
    if ($gold -gt 0) { $arguments.Add('-Gold'); $arguments.Add([string]$gold) }
    if ($influence -gt 0) { $arguments.Add('-Influence'); $arguments.Add([string]$influence) }
    if ($renown -gt 0) { $arguments.Add('-Renown'); $arguments.Add([string]$renown) }
    if ($renownTarget -ge 0) { $arguments.Add('-RenownTarget'); $arguments.Add([string]$renownTarget) }
    if ($clanTier -ge 0) { $arguments.Add('-ClanTier'); $arguments.Add([string]$clanTier) }
    if ($attributePoints -gt 0) { $arguments.Add('-AttributePoints'); $arguments.Add([string]$attributePoints) }
    if ($focusPoints -gt 0) { $arguments.Add('-FocusPoints'); $arguments.Add([string]$focusPoints) }
    if (-not [string]::IsNullOrWhiteSpace($skillLevels)) { $arguments.Add('-SkillLevels'); $arguments.Add($skillLevels.Trim()) }
    if (-not [string]::IsNullOrWhiteSpace($settlementFood)) { $arguments.Add('-SettlementFood'); $arguments.Add($settlementFood.Trim()) }
    if ($healParty) { $arguments.Add('-HealParty') }
    if ($craftingMaterials) { $arguments.Add('-CraftingMaterials') }
    if ($unlockCraftingPieces) { $arguments.Add('-UnlockCraftingPieces') }
    if ($dryRun) { $arguments.Add('-DryRun') }
    if (-not $dryRun) {
        foreach ($arg in (Resolve-TbgHomeFocusArgs -Settings $Settings)) { $arguments.Add($arg) }
    }

    $summary = "trainer native gold+$gold influence+$influence renown+$renown renownTarget=$renownTarget clanTier=$clanTier attr+$attributePoints focus+$focusPoints skills=$skillLevels food=$settlementFood"
    return Invoke-TbgHomeLiveAction -Action 'trainer-grant' -ScriptPath (Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgTrainer.ps1') -Arguments ([string[]]$arguments.ToArray()) -DryRun $dryRun -Summary $summary
}

function Invoke-TbgHomeGoldTargetRequest {
    param($Body, $Settings)
    $target = [int](Get-TbgHomeProperty $Body 'targetGold' 0)
    $dryRun = ConvertTo-TbgBool (Get-TbgHomeProperty $Body 'dryRun' $false) $false
    if ($target -lt 0 -or $target -gt 100000000) { throw 'targetGold must be 0..100000000.' }
    $live = Get-TbgHomeLiveStatus -BannerlordRoot (Get-TbgBannerlordRootSafe)
    $snapshot = Get-TbgHomeProperty $live 'snapshot' $null
    if ($null -eq $snapshot) { throw 'No character build snapshot is available; cannot compute gold delta.' }
    $current = [int](Get-TbgHomeProperty $snapshot 'gold' 0)
    $delta = $target - $current
    if ($delta -le 0) {
        throw "Current snapshot gold is $current, which is already at or above the target $target. Native add_gold_to_hero can only increase gold."
    }
    $arguments = New-Object System.Collections.Generic.List[string]
    $arguments.Add('-Gold'); $arguments.Add([string]$delta)
    if ($dryRun) { $arguments.Add('-DryRun') }
    else {
        foreach ($arg in (Resolve-TbgHomeFocusArgs -Settings $Settings)) { $arguments.Add($arg) }
    }
    $summary = "restore gold target=$target current=$current delta=+$delta"
    $result = Invoke-TbgHomeLiveAction -Action 'gold-target' -ScriptPath (Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgTrainer.ps1') -Arguments ([string[]]$arguments.ToArray()) -DryRun $dryRun -Summary $summary
    $result.currentGold = $current
    $result.targetGold = $target
    $result.deltaGold = $delta
    return $result
}

function Invoke-TbgAudioAutoSwitch {
    $paths = Initialize-TbgHomeStore
    $settings = Read-TbgHomeJsonFile -Path $paths.settings
    $enabled = ConvertTo-TbgBool (Get-TbgObjectProperty $settings 'audioAutoSwitch' $true) $true
    if (-not $enabled) {
        return [ordered]@{ ok = $true; enabled = $false; changed = $false; message = 'Auto choose output is off.' }
    }
    $snapshot = Get-TbgAudioState -NoActivity
    $pref = $snapshot.autoPreference
    $desiredId = [string]$pref.recommendedDeviceId
    if ([string]::IsNullOrWhiteSpace($desiredId)) {
        return [ordered]@{ ok = $true; enabled = $true; changed = $false; message = [string]$pref.reason; autoPreference = $pref }
    }
    $target = @($snapshot.endpoints | Where-Object { [string]$_.deviceId -ieq $desiredId }) | Select-Object -First 1
    if ($null -eq $target) {
        return [ordered]@{ ok = $false; enabled = $true; changed = $false; message = "The preferred output device is not active: $desiredId"; autoPreference = $pref }
    }
    $defaultId = [string]$snapshot.defaultDeviceId
    $defaultNeeds = ($defaultId -ine $desiredId) -or ($snapshot.aligned -ne $true) -or ([string]$snapshot.defaultCommunicationDeviceId -ine $desiredId)
    $gameNeeds = $false
    if (Test-TbgHomeGameRunning) {
        $activeDevices = @($snapshot.gameAudio.activeDevices)
        if ($activeDevices.Count -gt 0) {
            $gameOnDesired = @($activeDevices | Where-Object { [string]$_.deviceId -ieq $desiredId })
            $gameNeeds = ($gameOnDesired.Count -eq 0)
        }
        elseif ($defaultNeeds) {
            $gameNeeds = $true
        }
    }
    if (-not $defaultNeeds -and -not $gameNeeds) {
        return [ordered]@{ ok = $true; enabled = $true; changed = $false; desiredDeviceId = $desiredId; desiredLabel = [string]$target.label; defaultDeviceId = $defaultId; message = [string]$pref.reason; autoPreference = $pref }
    }
    $signature = "$desiredId|$defaultNeeds|$gameNeeds"
    $now = [DateTime]::UtcNow
    if ($null -ne $script:TbgAudioAutoLast -and [string]$script:TbgAudioAutoLast.signature -eq $signature -and ($now - [DateTime]$script:TbgAudioAutoLast.atUtc).TotalSeconds -lt 3) {
        return [ordered]@{ ok = $true; enabled = $true; changed = $false; pendingRetry = $true; desiredDeviceId = $desiredId; desiredLabel = [string]$target.label; message = 'Auto switch retry cooldown is active.'; autoPreference = $pref }
    }
    $script:TbgAudioAutoLast = @{ signature = $signature; atUtc = $now }
    $errorText = $null
    $gameSwitch = $null
    try {
        if ($defaultNeeds) {
            $null = Set-TbgAudioSelectedDevices -DeviceIds @($desiredId)
        }
        if ($gameNeeds) {
            $bannerlordRoot = Get-TbgBannerlordRootSafe
            if ([string]::IsNullOrWhiteSpace($bannerlordRoot)) { throw 'Bannerlord folder was not found, so the running game sound device was not changed.' }
            $gameSwitch = Set-TbgAudioGameSoundDevice -Endpoint $target -BannerlordRoot $bannerlordRoot -RepoRoot $RepoRoot
        }
    }
    catch { $errorText = $_.Exception.Message }
    $appliedOk = ($null -eq $errorText) -and ($null -eq $gameSwitch -or [bool]$gameSwitch.ok)
    if ($appliedOk) {
        $null = Save-TbgHomeSettings -Body @{ selectedAudioDeviceIds = @($desiredId) }
    }
    $parts = New-Object System.Collections.Generic.List[string]
    if ($defaultNeeds) { $parts.Add("Windows default set to $($target.label)") | Out-Null }
    if ($gameNeeds -and $null -ne $gameSwitch) { $parts.Add("Bannerlord sound device: $([string]$gameSwitch.detail)") | Out-Null }
    $summary = (($parts.ToArray()) -join '. ')
    if ($summary.Length -gt 0) { $summary += '. ' }
    $summary += [string]$pref.reason
    if ($errorText) { $summary += ' Error: ' + $errorText }
    $receiptStatus = if ($appliedOk) { 'PASS' } else { 'WARN' }
    $receipt = Add-TbgHomeReceipt -Action 'audio-auto' -Status $receiptStatus -Summary $summary -Detail @{
        desiredDeviceId = $desiredId
        desiredLabel    = [string]$target.label
        defaultChanged  = [bool]$defaultNeeds
        gameChanged     = [bool]$gameNeeds
        gameSwitch      = $gameSwitch
        error           = $errorText
    }
    Write-TbgHomeLog ("audio-auto changed default={0} game={1} device={2} ok={3}" -f $defaultNeeds, $gameNeeds, [string]$target.label, $appliedOk)
    return [ordered]@{
        ok               = $appliedOk
        enabled          = $true
        changed          = $true
        error            = $errorText
        desiredDeviceId  = $desiredId
        desiredLabel     = [string]$target.label
        defaultChanged   = [bool]$defaultNeeds
        gameChanged      = [bool]$gameNeeds
        gameSwitch       = $gameSwitch
        message          = $summary
        receipt          = $receipt
        autoPreference   = $pref
        audio            = Get-TbgAudioState
    }
}

if ($Stop) {
    $info = Read-TbgHomeJsonFile -Path $homePaths.serverInfo
    if ($null -eq $info) {
        Write-Host 'TBG Home server is not recorded as running.'
        exit 0
    }
    $serverPid = [int](Get-TbgObjectProperty $info 'pid' 0)
    if ($serverPid -gt 0) {
        $process = Get-Process -Id $serverPid -ErrorAction SilentlyContinue
        if ($null -ne $process -and $process.ProcessName -in @('pwsh', 'powershell')) {
            Stop-Process -Id $serverPid -Force
            Write-Host "Stopped TBG Home server PID $serverPid."
        }
        else {
            Write-Host "Recorded TBG Home server PID $serverPid is not a live PowerShell process; nothing stopped."
        }
    }
    Remove-Item -LiteralPath $homePaths.serverInfo -Force -ErrorAction SilentlyContinue
    exit 0
}

if ($OpenBrowser) {
    if (-not (Test-TbgHomeServer -Url $baseUrl)) {
        $pwshPath = Get-TbgHomePowerShellPath
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Serve', '-Port', $Port, '-NoBrowser')
        Start-Process -FilePath $pwshPath -ArgumentList $argList -WindowStyle Hidden | Out-Null
        $ready = $false
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            if (Test-TbgHomeServer -Url $baseUrl) { $ready = $true; break }
        }
        if (-not $ready) {
            throw "TBG Home server did not become ready at $baseUrl. See $($homePaths.serverLog)."
        }
    }
    if (-not $NoBrowser) {
        Start-Process $baseUrl | Out-Null
    }
    exit 0
}

if (-not $Serve) { $Serve = $true }
$htmlPath = Join-Path $PSScriptRoot 'TbgHome.html'
if (-not (Test-Path -LiteralPath $htmlPath -PathType Leaf)) { throw "TBG Home page missing: $htmlPath" }
$html = [System.IO.File]::ReadAllText($htmlPath, [System.Text.Encoding]::UTF8)
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($baseUrl)
$listener.Start()
Write-TbgHomeJsonFile -Path $homePaths.serverInfo -Value ([ordered]@{
    pid = $PID
    port = $Port
    url = $baseUrl
    startedUtc = [DateTime]::UtcNow.ToString('o')
})
Write-TbgHomeLog "server started pid=$PID url=$baseUrl home=$($homePaths.root)"

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $method = $context.Request.HttpMethod
        $path = $context.Request.Url.AbsolutePath.TrimEnd('/')
        if ([string]::IsNullOrEmpty($path)) { $path = '/' }
        try {
            if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
                Send-TbgHomeHtml -Context $context -Html $html
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/api/health') {
                Send-TbgHomeJson -Context $context -StatusCode 200 -Payload ([ordered]@{
                    ok = $true
                    schema = 'tbg.home.health.v1'
                    pid = $PID
                    port = $Port
                    homeRoot = $homePaths.root
                })
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/api/state') {
                $state = Get-TbgHomeState -BannerlordRoot (Get-TbgBannerlordRootSafe)
                try { $state.display = Get-TbgHomeDisplayState }
                catch { $state.display = [ordered]@{ schema = 'tbg.home.display.v1'; error = $_.Exception.Message; screens = @(); gameRunning = (Test-TbgHomeGameRunning) } }
                try { $state.audio = Get-TbgAudioState }
                catch { $state.audio = [ordered]@{ schema = 'tbg.audio.state.v1'; error = $_.Exception.Message; endpoints = @() } }
                Send-TbgHomeJson -Context $context -StatusCode 200 -Payload $state
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/api/display') {
                Send-TbgHomeJson -Context $context -StatusCode 200 -Payload (Get-TbgHomeDisplayState)
                continue
            }
            if ($method -eq 'GET' -and $path -eq '/api/audio') {
                Send-TbgHomeJson -Context $context -StatusCode 200 -Payload (Get-TbgAudioState)
                continue
            }

            if ($method -ne 'POST') {
                Send-TbgHomeJson -Context $context -StatusCode 404 -Payload ([ordered]@{ ok = $false; error = 'not_found'; path = $path })
                continue
            }

            $body = Read-TbgHomeRequestBody -Context $context
            $state = Get-TbgHomeState -BannerlordRoot (Get-TbgBannerlordRootSafe)
            switch ($path) {
                '/api/profile' {
                    $profile = Save-TbgHomeProfile -Body $body
                    Send-TbgHomeJson -Context $context -StatusCode 200 -Payload ([ordered]@{ ok = $true; profile = $profile })
                }
                '/api/settings' {
                    $settings = Save-TbgHomeSettings -Body $body
                    Send-TbgHomeJson -Context $context -StatusCode 200 -Payload ([ordered]@{ ok = $true; settings = $settings })
                }
                '/api/display/apply' {
                    $deviceName = [string](Get-TbgHomeProperty $body 'deviceName' '')
                    $adapterIndex = [int](Get-TbgHomeProperty $body 'adapterIndex' -1)
                    $monitorIndex = [int](Get-TbgHomeProperty $body 'monitorIndex' -1)
                    $dryRun = ConvertTo-TbgBool (Get-TbgHomeProperty $body 'dryRun' $false) $false
                    $running = Test-TbgHomeGameRunning
                    $applyArgs = @{
                        ConfigPath  = (Get-TbgEngineConfigPath)
                        GameRunning = $running
                        DryRun      = $dryRun
                    }
                    if (-not [string]::IsNullOrWhiteSpace($deviceName)) { $applyArgs.DeviceName = $deviceName }
                    else { $applyArgs.AdapterIndex = $adapterIndex; $applyArgs.MonitorIndex = $monitorIndex }
                    $result = Set-TbgEngineDisplayTarget @applyArgs
                    if (-not $dryRun -and $result.applied) {
                        $null = Save-TbgHomeSettings -Body @{ preferredGameScreen = [string]$result.target.deviceName }
                        $result.receipt = Add-TbgHomeReceipt -Action 'game-screen' -Status 'PASS' -Summary ("Bannerlord screen set to {0} ({1})" -f $result.target.label, $result.target.bannerlordRef) -Detail @{
                            deviceName = [string]$result.target.deviceName
                            adapterIndex = [int]$result.target.adapterIndex
                            monitorIndex = [int]$result.target.monitorIndex
                            configPath = [string]$result.configPath
                            changes = @($result.changes)
                        }
                    }
                    $result.display = Get-TbgHomeDisplayState
                    Write-TbgHomeLog ("game-screen dryRun={0} applied={1} device={2}" -f $dryRun, $result.applied, [string]$result.target.deviceName)
                    Send-TbgHomeJson -Context $context -StatusCode 200 -Payload $result
                }
                '/api/display/repair' {
                    $preferred = Get-TbgHomePreferredGameScreen
                    if ([string]::IsNullOrWhiteSpace($preferred)) { throw 'TBG Home has no chosen game screen. Pick a screen and set it first.' }
                    $running = Test-TbgHomeGameRunning
                    $dryRun = ConvertTo-TbgBool (Get-TbgHomeProperty $body 'dryRun' $false) $false
                    $result = Invoke-TbgDisplayScreenCheck -PreferredDeviceName $preferred -GameRunning $running -DryRun:$dryRun
                    $result.output = [string]$result.message
                    if (-not $dryRun -and $result.fixed) {
                        $result.receipt = Add-TbgHomeReceipt -Action 'game-screen-repair' -Status 'PASS' -Summary ([string]$result.message) -Detail @{
                            deviceName = [string]$preferred
                            changes = @($result.changes)
                        }
                    }
                    $result.display = Get-TbgHomeDisplayState
                    Write-TbgHomeLog ("game-screen repair dryRun={0} fixed={1} preferred={2}" -f $dryRun, $result.fixed, $preferred)
                    Send-TbgHomeJson -Context $context -StatusCode 200 -Payload $result
                }
                '/api/audio/set' {
                    $dryRun = ConvertTo-TbgBool (Get-TbgHomeProperty $body 'dryRun' $false) $false
                    $confirm = ConvertTo-TbgBool (Get-TbgHomeProperty $body 'confirm' $false) $false
                    $ids = New-Object System.Collections.Generic.List[string]
                    $rawArray = Get-TbgHomeProperty $body 'deviceIds' $null
                    if ($null -ne $rawArray) {
                        foreach ($raw in @($rawArray)) {
                            $id = ([string]$raw).Trim()
                            if (-not [string]::IsNullOrWhiteSpace($id) -and -not $ids.Contains($id)) { $ids.Add($id) | Out-Null }
                        }
                    }
                    $singleId = ([string](Get-TbgHomeProperty $body 'deviceId' '')).Trim()
                    if ($ids.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($singleId)) { $ids.Add($singleId) | Out-Null }
                    if ($ids.Count -eq 0) { throw 'Pick at least one output device.' }
                    if (-not $confirm -and -not $dryRun) { throw 'confirmation required: pick one or more devices and press Apply.' }
                    $running = Test-TbgHomeGameRunning
                    $result = Set-TbgAudioSelectedDevices -DeviceIds ([string[]]$ids.ToArray()) -DryRun:$dryRun
                    $gameSwitch = $null
                    if ($dryRun) {
                        $gameSwitch = Set-TbgAudioGameSoundDevice -Endpoint $result.device -BannerlordRoot (Get-TbgBannerlordRootSafe) -RepoRoot $RepoRoot -DryRun
                    }
                    elseif ($running) {
                        try {
                            $bannerlordRoot = Get-TbgBannerlordRootSafe
                            if ([string]::IsNullOrWhiteSpace($bannerlordRoot)) { throw 'Bannerlord folder was not found.' }
                            $gameSwitch = Set-TbgAudioGameSoundDevice -Endpoint $result.device -BannerlordRoot $bannerlordRoot -RepoRoot $RepoRoot
                        }
                        catch {
                            $gameSwitch = [ordered]@{
                                ok        = $false
                                dryRun    = $false
                                attempted = $true
                                hint      = (Get-TbgAudioGameDeviceHint -Endpoint $result.device)
                                error     = $_.Exception.Message
                            }
                        }
                    }
                    else {
                        $gameSwitch = [ordered]@{
                            ok        = $true
                            dryRun    = $false
                            attempted = $false
                            hint      = (Get-TbgAudioGameDeviceHint -Endpoint $result.device)
                            detail    = 'Bannerlord is not running; only the Windows default output changed.'
                        }
                    }
                    $result.gameSoundDevice = $gameSwitch
                    if (-not $dryRun -and $result.applied) {
                        $preferredPicked = $null
                        if (Test-TbgAudioEndpointKeyword -Endpoint $result.device -Keyword 'Yeti') { $preferredPicked = 'headphones' }
                        elseif (Test-TbgAudioEndpointKeyword -Endpoint $result.device -Keyword 'SineAudio') { $preferredPicked = 'bluetooth' }
                        if ($null -ne $preferredPicked) { $null = Save-TbgHomeSettings -Body @{ audioPreferredOutput = [string]$preferredPicked } }
                    }
                    if (-not $dryRun) { $result.audio = Get-TbgAudioState }
                    $check = Get-TbgHomeProperty $result.audio 'gameAudio' $null
                    $result.soundCheck = $check
                    $checkOk = Get-TbgHomeProperty $check 'ok' $null
                    $checkMessage = [string](Get-TbgHomeProperty $check 'message' '')
                    if ($dryRun) {
                        $result.output = [string]$result.output + ' ' + [string](Get-TbgHomeProperty $gameSwitch 'detail' '')
                    }
                    elseif ([bool](Get-TbgHomeProperty $gameSwitch 'attempted' $false)) {
                        if ([bool]$gameSwitch.ok) {
                            $result.output = [string]$result.output + ' Bannerlord game sound device: ' + [string]$gameSwitch.detail
                        }
                        else {
                            $result.output = [string]$result.output + ' Bannerlord game sound device was not changed: ' + [string](Get-TbgHomeProperty $gameSwitch 'error' 'unknown error')
                        }
                    }
                    else {
                        $result.output = [string]$result.output + ' ' + [string](Get-TbgHomeProperty $gameSwitch 'detail' '')
                    }
                    if (-not [string]::IsNullOrWhiteSpace($checkMessage)) { $result.output = [string]$result.output + ' Game sound check: ' + $checkMessage }
                    if (-not $dryRun -and $result.applied) {
                        $null = Save-TbgHomeSettings -Body @{ selectedAudioDeviceIds = @($result.deviceIds) }
                        $labels = @($result.selectedDevices | ForEach-Object { [string]$_.label })
                        $summary = if ($result.multiple) { "Windows output set to {0}; picked {1} devices: {2}" -f [string]$result.device.label, $ids.Count, ($labels -join ', ') } else { "Windows output set to {0}" -f [string]$result.device.label }
                        if ([bool](Get-TbgHomeProperty $gameSwitch 'attempted' $false)) {
                            if ([bool]$gameSwitch.ok) { $summary = $summary + ' Bannerlord sound device: ' + [string]$gameSwitch.detail }
                            else { $summary = $summary + ' Bannerlord sound device failed: ' + [string](Get-TbgHomeProperty $gameSwitch 'error' 'unknown error') }
                        }
                        $receiptStatus = if ($checkOk -eq $false -or (-not [bool]$gameSwitch.ok)) { 'WARN' } else { 'PASS' }
                        if (-not [string]::IsNullOrWhiteSpace($checkMessage)) { $summary = $summary + ' Sound check: ' + $checkMessage }
                        $result.soundOk = $checkOk
                        $result.receipt = Add-TbgHomeReceipt -Action 'audio-output' -Status $receiptStatus -Summary $summary -Detail @{
                            deviceIds       = @($result.deviceIds)
                            labels          = @($labels)
                            primaryDeviceId = [string]$result.primaryDeviceId
                            aligned         = [bool]$result.aligned
                            gameSwitch      = $gameSwitch
                            soundCheckOk    = $checkOk
                            soundCheck      = $checkMessage
                        }
                    }
                    Write-TbgHomeLog ("audio-output dryRun={0} applied={1} device={2} picked={3} gameSwitchOk={4} soundOk={5}" -f $dryRun, $result.applied, [string]$result.device.label, $ids.Count, [bool](Get-TbgHomeProperty $gameSwitch 'ok' $false), $checkOk)
                    Send-TbgHomeJson -Context $context -StatusCode 200 -Payload $result
                }
                '/api/audio/auto' {
                    $result = Invoke-TbgAudioAutoSwitch
                    $statusCode = if ($result.ok) { 200 } else { 422 }
                    Send-TbgHomeJson -Context $context -StatusCode $statusCode -Payload $result
                }
                '/api/audio/config' {
                    $dryRun = ConvertTo-TbgBool (Get-TbgHomeProperty $body 'dryRun' $false) $false
                    $running = Test-TbgHomeGameRunning
                    $result = Set-TbgAudioEngineConfig -DryRun:$dryRun -GameRunning $running
                    if (-not $dryRun -and $result.applied) {
                        $changeText = (@($result.changes) | ForEach-Object { '{0} {1} -> {2}' -f $_.key, $_.from, $_.to }) -join '; '
                        $result.receipt = Add-TbgHomeReceipt -Action 'engine-sound-config' -Status 'PASS' -Summary ("Bannerlord sound settings updated: {0}" -f $changeText) -Detail @{
                            configPath  = [string]$result.configPath
                            soundDevice = $result.soundDevice
                            changes     = @($result.changes)
                        }
                    }
                    Write-TbgHomeLog ("engine-sound-config dryRun={0} applied={1} running={2}" -f $dryRun, $result.applied, $running)
                    Send-TbgHomeJson -Context $context -StatusCode 200 -Payload $result
                }
                '/api/live/points' {
                    $result = Invoke-TbgHomePointsRequest -Body $body -Settings $state.settings
                    $statusCode = if ($result.ok) { 200 } else { 422 }
                    Send-TbgHomeJson -Context $context -StatusCode $statusCode -Payload $result
                }
                '/api/live/trainer' {
                    $result = Invoke-TbgHomeTrainerRequest -Body $body -Settings $state.settings
                    $statusCode = if ($result.ok) { 200 } else { 422 }
                    Send-TbgHomeJson -Context $context -StatusCode $statusCode -Payload $result
                }
                '/api/live/gold-target' {
                    $result = Invoke-TbgHomeGoldTargetRequest -Body $body -Settings $state.settings
                    $statusCode = if ($result.ok) { 200 } else { 422 }
                    Send-TbgHomeJson -Context $context -StatusCode $statusCode -Payload $result
                }
                default {
                    Send-TbgHomeJson -Context $context -StatusCode 404 -Payload ([ordered]@{ ok = $false; error = 'not_found'; path = $path })
                }
            }
        }
        catch {
            $message = $_.Exception.Message
            Write-TbgHomeLog ("request failed {0} {1}: {2}" -f $method, $path, $message)
            try {
                Send-TbgHomeJson -Context $context -StatusCode 400 -Payload ([ordered]@{ ok = $false; error = $message; path = $path })
            }
            catch { }
        }
    }
}
finally {
    try { $listener.Stop() } catch { }
    try { $listener.Close() } catch { }
    $info = Read-TbgHomeJsonFile -Path $homePaths.serverInfo
    if ($null -ne $info -and [int](Get-TbgObjectProperty $info 'pid' 0) -eq $PID) {
        Remove-Item -LiteralPath $homePaths.serverInfo -Force -ErrorAction SilentlyContinue
    }
    Write-TbgHomeLog "server stopped pid=$PID"
}
