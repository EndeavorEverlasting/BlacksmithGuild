# Captures Bannerlord's real character rules, picks the best route for a goal, replays it, and checks the result.
# Stages: Capture (throwaway campaign), Analyze (offline), Replay (second campaign). -Publish pushes the evidence.
param(
    [ValidateSet('All', 'Capture', 'Analyze', 'Replay')]
    [string]$Stage = 'All',
    [string]$BuildPath,
    [string]$BannerlordRoot,
    [int]$TimeoutSec = 900,
    [switch]$ManualLaunch,
    [switch]$SkipSync,
    [switch]$Publish,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $repoRoot
. (Join-Path $PSScriptRoot 'bannerlord-paths.ps1')
. (Join-Path $PSScriptRoot 'character-build-analysis.ps1')

$utf8 = New-Object System.Text.UTF8Encoding($false)
if (-not $BuildPath) { $BuildPath = Join-Path $repoRoot 'docs/character-builds/aserai-trade-smith-commander.json' }
$BuildPath = (Resolve-Path -LiteralPath $BuildPath).Path
$buildName = [IO.Path]::GetFileNameWithoutExtension($BuildPath)
$evidenceDir = Join-Path $repoRoot "docs/evidence/character-rules/$buildName"
$rulesEvidence = Join-Path $evidenceDir 'rules.json'
$captureEvidence = Join-Path $evidenceDir 'observed-capture.json'
$replayEvidence = Join-Path $evidenceDir 'observed-replay.json'
$resultPath = Join-Path $evidenceDir 'certification.json'
$reportPath = Join-Path $evidenceDir 'analysis.md'

function Stop-Blocked {
    param([string]$State, [string]$Message)
    throw "BLOCKED_$State - $Message"
}

function Write-JsonFile {
    param([string]$Path, [object]$Value)
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    [IO.File]::WriteAllText($Path, (($Value | ConvertTo-Json -Depth 20) -replace "`r`n", "`n") + "`n", $utf8)
}

function Read-JsonFile {
    param([string]$Path)
    return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json)
}

function Invoke-Git {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $output = @(& git @args 2>&1 | ForEach-Object { "$_" }) } finally { $ErrorActionPreference = $previous }
    return [pscustomobject]@{ code = $LASTEXITCODE; text = ($output -join "`n").Trim() }
}

function Sync-Repo {
    if ($SkipSync) { return $false }
    $branch = (Invoke-Git branch --show-current).text
    if (-not $branch) { Stop-Blocked 'GIT_DETACHED' 'Check out the branch first.' }
    $before = (Invoke-Git rev-parse HEAD).text
    $fetch = Invoke-Git fetch origin $branch
    if ($fetch.code -ne 0) { Stop-Blocked 'GIT_FETCH' $fetch.text }
    $merge = Invoke-Git merge --ff-only FETCH_HEAD
    if ($merge.code -ne 0) { Stop-Blocked 'GIT_SYNC' "Local work is in the way of a fast-forward; nothing was changed. $($merge.text)" }
    return ((Invoke-Git rev-parse HEAD).text -ne $before)
}

function Test-GameOpen {
    $detection = Get-BannerlordProcessDetection -BannerlordRoot $script:gameRoot -CacheSec -1
    return [bool]($detection.gameProcessRunning -or $detection.launcherProcessPid)
}

function Assert-GameClosed {
    if (Test-GameOpen) {
        Stop-Blocked 'GAME_RUNNING' 'Save and close Bannerlord and its launcher, then run this again. This script never closes a session it did not start.'
    }
}

function Get-DllVersionId {
    param([string]$Path)
    return [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($Path)).ManifestModule.ModuleVersionId.ToString()
}

function Find-FreshCapture {
    param([string]$Name, [datetime]$SinceUtc, [string]$Schema)
    foreach ($root in @($script:gameRoot, (Get-BannerlordDocsRoot))) {
        $path = Join-Path $root $Name
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if ((Get-Item -LiteralPath $path).LastWriteTimeUtc -lt $SinceUtc) { continue }
        try { $json = Read-JsonFile $path } catch { continue }
        if ($json.schema -eq $Schema) { return $json }
    }
    return $null
}

# Installs the mod, starts one new campaign with the given config, and returns what the game wrote during this run.
function Invoke-GameRun {
    param([string]$Mode)

    Assert-GameClosed
    Write-Host "== $Mode run: build and install ==" -ForegroundColor Cyan
    & (Join-Path $repoRoot 'forge.ps1') | Out-Host
    $built = Get-DllVersionId (Join-Path $repoRoot 'Module/BlacksmithGuild/bin/Win64_Shipping_Client/BlacksmithGuild.dll')
    $installed = Get-DllVersionId (Join-Path $script:gameRoot 'Modules/BlacksmithGuild/bin/Win64_Shipping_Client/BlacksmithGuild.dll')
    if ($built -ne $installed) { Stop-Blocked 'INSTALL_MISMATCH' 'The installed mod is not the one just built.' }

    $configPath = Join-Path $script:gameRoot 'BlacksmithGuild_CharacterBuildVariantConfig.json'
    $previousConfig = if (Test-Path -LiteralPath $configPath) { [IO.File]::ReadAllBytes($configPath) } else { $null }
    $startUtc = (Get-Date).ToUniversalTime()
    try {
        $writer = Join-Path $PSScriptRoot 'write-character-build-launch-config.ps1'
        if ($Mode -eq 'Capture') {
            & $writer -Mode AgentHeadless -AgentSubMode catalog -BannerlordRoot $script:gameRoot | Out-Null
        } else {
            & $writer -Mode Replay -BestJsonPath $BuildPath -BannerlordRoot $script:gameRoot | Out-Null
        }

        if ($ManualLaunch) {
            & (Join-Path $PSScriptRoot 'write-launch-intent.ps1') -LaunchIntent play -BannerlordRoot $script:gameRoot | Out-Host
            Write-Host 'Start Bannerlord with The Blacksmith Guild enabled and press Play. The mod starts a new Sandbox campaign and makes the picks.' -ForegroundColor Yellow
        } else {
            & (Join-Path $repoRoot 'forge.ps1') -Launch -LaunchIntent play -SkipInstall -SkipSaveBackup -KeepCharacterConfig | Out-Host
        }

        $deadline = (Get-Date).AddSeconds($TimeoutSec)
        $observed = $null
        while ((Get-Date) -lt $deadline) {
            $observed = Find-FreshCapture -Name 'BlacksmithGuild_CharacterObserved.json' -SinceUtc $startUtc -Schema 'tbg.character-observed.v1'
            if ($observed) { break }
            Start-Sleep -Seconds 3
        }
        if (-not $observed) { Stop-Blocked 'NO_CHARACTER' "No finished character within $TimeoutSec seconds. See BlacksmithGuild_Phase1.log." }
        if ($observed.moduleVersionId -ne $built) { Stop-Blocked 'STALE_MOD' 'The game loaded a different build of the mod.' }

        $expectedMode = if ($Mode -eq 'Capture') { 'catalog' } else { 'replay' }
        if ($observed.mode -ne $expectedMode) { Stop-Blocked 'WRONG_MODE' "The game ran in '$($observed.mode)' mode, not '$expectedMode'." }

        $rules = $null
        if ($Mode -eq 'Capture') {
            $rules = Find-FreshCapture -Name 'BlacksmithGuild_CharacterRules.json' -SinceUtc $startUtc -Schema 'tbg.character-rules.v1'
            if (-not $rules) { Stop-Blocked 'NO_RULES' 'The game reached the map without writing its character rules.' }
            if ($rules.moduleVersionId -ne $built) { Stop-Blocked 'STALE_MOD' 'The rules came from a different build of the mod.' }
        }
        return [pscustomobject]@{ observed = $observed; rules = $rules }
    } finally {
        if ($null -ne $previousConfig) { [IO.File]::WriteAllBytes($configPath, $previousConfig) }
        elseif (Test-Path -LiteralPath $configPath) { Remove-Item -LiteralPath $configPath }
    }
}

function Wait-GameClosed {
    Write-Host 'Close Bannerlord without saving to continue; this campaign is throwaway.' -ForegroundColor Yellow
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while (Test-GameOpen) {
        if ((Get-Date) -ge $deadline) { Stop-Blocked 'GAME_RUNNING' 'Bannerlord is still open. Close it, then run with -Stage Replay.' }
        Start-Sleep -Seconds 3
    }
}

function Invoke-Analyze {
    foreach ($path in @($rulesEvidence, $captureEvidence)) {
        if (-not (Test-Path -LiteralPath $path)) { Stop-Blocked 'NO_CAPTURE' 'Run -Stage Capture on the gaming PC first.' }
    }
    $rules = Read-JsonFile $rulesEvidence
    $observed = Read-JsonFile $captureEvidence
    $goal = Read-JsonFile $BuildPath
    if ($rules.moduleVersionId -ne $observed.moduleVersionId -or $rules.gameVersion -ne $observed.gameVersion) {
        Stop-Blocked 'MIXED_CAPTURE' 'Rules and character come from different runs.'
    }
    Assert-TbgCharacterRules -Rules $rules
    $probeProblems = @(Test-TbgProbeMatchesVisits -Rules $rules -Observed $observed)
    if ($probeProblems.Count -gt 0) { Stop-Blocked 'PROBE_MISMATCH' ($probeProblems -join '; ') }

    $offset = Get-TbgOutcomeOffset -Rules $rules -Observed $observed
    $best = @(Invoke-TbgCharacterBuildAnalysis -Rules $rules -Goal $goal -Offset $offset)
    $openGoal = $goal | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $openGoal.require = @()
    $bestAny = @(Invoke-TbgCharacterBuildAnalysis -Rules $rules -Goal $openGoal -Offset $offset)

    $menuOf = @{}
    foreach ($menu in @($rules.menus)) { foreach ($option in @($menu.options)) { $menuOf[[string]$option.id] = [string]$menu.id } }
    $goal.selectedRoute = @($best[0].route | ForEach-Object {
            [ordered]@{ stage = ($menuOf[$_] -replace '^narrative_', '' -replace '_menu$', ''); menuId = $menuOf[$_]; optionId = $_; optionIndex = -1 }
        })
    $goal.status = 'analyzed'
    $goal.score = 0
    Write-JsonFile $BuildPath $goal

    $alternatives = @($best | ForEach-Object {
            [ordered]@{
                levelsAfterCreation = $_.levelsAfterCreation
                pointsNeeded = $_.pointsNeeded
                route = @($_.route)
                startAttributes = ConvertTo-TbgSortedMap $_.outcome.attributes
                startFocus = ConvertTo-TbgSortedMap $_.outcome.focus -OmitZero
                unspentFocus = $_.outcome.unspentFocus
                unspentAttributes = $_.outcome.unspentAttributes
                finalAttributes = ConvertTo-TbgSortedMap $_.plan.attributes
                finalFocus = ConvertTo-TbgSortedMap $_.plan.focus
            }
        })
    Write-JsonFile $resultPath ([ordered]@{
            schema = 'tbg.character-build-certification.v1'
            status = 'analyzed'
            build = $goal.selectedCandidateId
            gameVersion = $rules.gameVersion
            moduleVersionId = $rules.moduleVersionId
            sourceCommit = (Invoke-Git rev-parse HEAD).text
            offsetFromCapture = $offset
            best = $alternatives
            bestWithoutRequiredPicks = @($bestAny[0].route)
        })
    [IO.File]::WriteAllText($reportPath, (New-TbgAnalysisReport -Rules $rules -Goal $goal -Best $best -BestAny $bestAny), $utf8)
    Write-Host "Best route: $($best[0].route -join ' > ')" -ForegroundColor Green
    Write-Host "Report: $reportPath"
}

function Confirm-Replay {
    param([object]$Observed)

    $rules = Read-JsonFile $rulesEvidence
    $result = Read-JsonFile $resultPath
    $build = Read-JsonFile $BuildPath
    if ($Observed.gameVersion -ne $rules.gameVersion) { Stop-Blocked 'GAME_CHANGED' 'The game version changed after the capture. Run -Stage All again.' }

    $failures = @()
    $wanted = @($build.selectedRoute | ForEach-Object { $_.optionId }) -join ' > '
    $played = @($Observed.route | ForEach-Object { $_.optionId }) -join ' > '
    if ($wanted -ne $played) { $failures += "played route differs: $played" }
    $failures += @(Test-TbgProbeMatchesVisits -Rules $rules -Observed $Observed)

    $offset = Get-TbgOutcomeOffset -Rules $rules -Observed $Observed
    $names = @(@($offset.Keys) + @($result.offsetFromCapture.PSObject.Properties | ForEach-Object { $_.Name }) | Select-Object -Unique)
    foreach ($name in $names) {
        $before = Get-TbgMapValue $result.offsetFromCapture $name
        $after = if ($offset.Contains($name)) { [int]$offset[$name] } else { 0 }
        if ($before -ne $after) { $failures += "$name is $($after - $before) away from the prediction" }
    }

    $result.status = if ($failures.Count -eq 0) { 'certified' } else { 'failed' }
    $result | Add-Member -Force -NotePropertyName replayFailures -NotePropertyValue @($failures)
    $build.status = $result.status
    Write-JsonFile $resultPath $result
    Write-JsonFile $BuildPath $build
    if ($failures.Count -gt 0) { Write-Host "FAILED: $($failures -join '; ')" -ForegroundColor Red; return $false }
    Write-Host 'CERTIFIED: the finished character matches the prediction.' -ForegroundColor Green
    return $true
}

function Publish-Evidence {
    $branch = (Invoke-Git branch --show-current).text
    if (-not $branch -or $branch -in @('main', 'master')) { Stop-Blocked 'PUBLISH_BRANCH' 'Publish from a work branch, not the default branch.' }
    $paths = @($evidenceDir, $BuildPath)
    $add = Invoke-Git add -- @paths
    if ($add.code -ne 0) { Stop-Blocked 'GIT_ADD' $add.text }
    if ((Invoke-Git diff --cached --quiet -- @paths).code -ne 0) {
        $status = (Read-JsonFile $BuildPath).status
        $commit = Invoke-Git commit -m "evidence(character): $buildName $status" -- @paths
        if ($commit.code -ne 0) { Stop-Blocked 'GIT_COMMIT' $commit.text }
    }
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $push = Invoke-Git push origin "HEAD:refs/heads/$branch"
        if ($push.code -eq 0) { Write-Host "Pushed evidence to $branch." -ForegroundColor Green; return }
        $fetch = Invoke-Git fetch origin $branch
        if ($fetch.code -eq 0) {
            $merge = Invoke-Git merge --no-edit FETCH_HEAD
            if ($merge.code -ne 0) { Invoke-Git merge --abort | Out-Null; Stop-Blocked 'GIT_CONFLICT' 'Evidence is committed locally but conflicts with the remote branch.' }
        }
        Start-Sleep -Seconds (2 * $attempt)
    }
    Stop-Blocked 'GIT_PUSH' "Evidence is committed locally but was not pushed. $($push.text)"
}

if ($WhatIf) {
    Write-Host "Stage=$Stage Build=$BuildPath Publish=$Publish ManualLaunch=$ManualLaunch"
    Write-Host 'Would sync the branch, build and install the mod, start throwaway campaigns, and write evidence. Nothing was changed.'
    exit 0
}

try {
    if (Sync-Repo) {
        # The pull may have updated this script, so continue in the new version.
        & $PSCommandPath @PSBoundParameters -SkipSync
        exit $LASTEXITCODE
    }
    if ($Stage -ne 'Analyze') { $script:gameRoot = if ($BannerlordRoot) { $BannerlordRoot } else { Get-BannerlordRootFromRepo -RepoRoot $repoRoot } }

    if ($Stage -in @('All', 'Capture')) {
        $run = Invoke-GameRun -Mode 'Capture'
        Write-JsonFile $rulesEvidence $run.rules
        Write-JsonFile $captureEvidence $run.observed
        if (Test-Path -LiteralPath $replayEvidence) { Remove-Item -LiteralPath $replayEvidence }
    }
    if ($Stage -in @('All', 'Capture', 'Analyze')) { Invoke-Analyze }

    $passed = $true
    if ($Stage -in @('All', 'Replay')) {
        if ($Stage -eq 'All') { Wait-GameClosed }
        if (-not (Test-Path -LiteralPath $resultPath)) { Stop-Blocked 'NO_ANALYSIS' 'Run -Stage All or Capture first.' }
        $run = Invoke-GameRun -Mode 'Replay'
        Write-JsonFile $replayEvidence $run.observed
        $passed = Confirm-Replay -Observed $run.observed
    }
    if ($Publish) { Publish-Evidence }
    if (-not $passed) { exit 1 }
    exit 0
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 2
}
