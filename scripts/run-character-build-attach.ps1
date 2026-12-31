# Attaches to a character creation the player already started. It never starts a throwaway campaign.
# Stages: capture the rules from the live screen, pick the best remaining options, and record the finished character.
# The mod must be loaded in the game for this to run, so the game has to be closed and started once with the mod installed.
param(
    [string]$BuildPath,
    [string]$BannerlordRoot,
    [int]$TimeoutSec = 900,
    [string]$SaveName,
    [switch]$ManualLaunch,
    [switch]$NoAssist,
    [switch]$SkipSync,
    [switch]$Publish,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $repoRoot
. (Join-Path $PSScriptRoot 'bannerlord-paths.ps1')
. (Join-Path $PSScriptRoot 'character-build-analysis.ps1')
. (Join-Path $PSScriptRoot 'tbg\TbgSessionGuard.ps1')

$utf8 = New-Object System.Text.UTF8Encoding($false)
if (-not $BuildPath) { $BuildPath = Join-Path $repoRoot 'docs/character-builds/aserai-trade-smith-commander.json' }
$BuildPath = (Resolve-Path -LiteralPath $BuildPath).Path
$buildName = [IO.Path]::GetFileNameWithoutExtension($BuildPath)
$evidenceDir = Join-Path $repoRoot "docs/evidence/character-rules/$buildName"
$rulesEvidence = Join-Path $evidenceDir 'rules.json'
$captureEvidence = Join-Path $evidenceDir 'observed-capture.json'
$liveEvidence = Join-Path $evidenceDir 'observed-live.json'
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

function Assert-ModSelectedInLauncher {
    # LauncherData.xml is operator authority; scripts never force-enable the mod. Fail closed when it is off.
    $launcherData = Join-Path (Get-BannerlordDocsRoot) 'Configs\LauncherData.xml'
    if (-not (Test-Path -LiteralPath $launcherData)) {
        Stop-Blocked 'MOD_NOT_ENABLED' 'LauncherData.xml was not found. Enable The Blacksmith Guild once in the Bannerlord launcher Mods tab, then run this again.'
    }
    [xml]$xml = Get-Content -LiteralPath $launcherData -Raw
    $mod = @($xml.UserData.SingleplayerData.ModDatas.UserModData | Where-Object { $_.Id -eq 'BlacksmithGuild' }) | Select-Object -First 1
    if (-not $mod -or ([string]$mod.IsSelected -ne 'true')) {
        Stop-Blocked 'MOD_NOT_ENABLED' 'The Blacksmith Guild is not selected in the Bannerlord launcher. Enable it once in the launcher Mods tab, then run this again. The cutscene skip, the main menu auto-start and the attach service all live in the mod.'
    }
}

function Test-GameOpen {
    $detection = Get-BannerlordProcessDetection -BannerlordRoot $script:gameRoot -CacheSec -1
    return [bool]($detection.gameProcessRunning -or $detection.launcherProcessPid)
}

function Assert-GameClosed {
    if (Test-GameOpen) {
        Stop-Blocked 'GAME_RUNNING' 'Save and close Bannerlord and its launcher, then run this again. The mod must load when the game starts, and this script never closes a session.'
    }
}

function Get-LiveFile {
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

function Write-RouteConfig {
    param([object]$Build, [object[]]$Steps, [string]$ConfigPath, [string]$SaveName)
    $SaveName = New-TbgAiAuthoredSaveName -BaseName $SaveName
    $null = Assert-TbgAiAuthoredSaveName -SaveName $SaveName
    $config = [ordered]@{
        mode              = 'attach'
        attachMode        = $true
        visibleMode       = $false
        decisionPauseMs   = 0
        catalogMode       = $false
        replayMode        = $false
        candidateId       = $Build.selectedCandidateId
        selectedBuildMode = $Build.selectedBuildMode
        testSaveName      = $SaveName
        route             = @($Steps)
    }
    $temporary = $ConfigPath + '.tmp'
    [IO.File]::WriteAllText($temporary, ($config | ConvertTo-Json -Depth 12), $utf8)
    if (Test-Path -LiteralPath $ConfigPath) { Remove-Item -LiteralPath $ConfigPath }
    Move-Item -LiteralPath $temporary -Destination $ConfigPath
}

function Get-AttachRemainingSteps {
    param([object]$Rules, [string]$MenuId, [object]$Plan, [string[]]$Picked)
    $menus = @(Get-TbgMenuOrderFrom -Rules $Rules -MenuId $MenuId)
    $steps = @()
    for ($i = $Picked.Count; $i -lt @($Plan.route).Count; $i++) {
        $menu = $menus[$i - $Picked.Count]
        if (-not $menu) { Stop-Blocked 'NO_ROUTE_MENU' "No menu for route step $i from $MenuId." }
        $steps += [ordered]@{
            stage       = ([string]$menu.id -replace '^narrative_', '' -replace '_menu$', '')
            menuId      = [string]$menu.id
            optionId    = [string]$Plan.route[$i]
            optionIndex = -1
        }
    }
    return $steps
}

function Publish-Evidence {
    $branch = (Invoke-Git branch --show-current).text
    if (-not $branch -or $branch -in @('main', 'master')) { Stop-Blocked 'PUBLISH_BRANCH' 'Publish from a work branch, not the default branch.' }
    $paths = @($evidenceDir, $BuildPath)
    $add = Invoke-Git add -- @paths
    if ($add.code -ne 0) { Stop-Blocked 'GIT_ADD' $add.text }
    if ((Invoke-Git diff --cached --quiet -- @paths).code -ne 0) {
        $status = (Read-JsonFile $BuildPath).status
        $commit = Invoke-Git commit -m "evidence(character): $buildName attach $status" -- @paths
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
    Write-Host "Attach Build=$BuildPath Publish=$Publish ManualLaunch=$ManualLaunch NoAssist=$NoAssist"
    Write-Host 'Would build and install the mod, write the attach config, wait for the player to reach character creation, read the rules there, write the remaining picks, and record the finished character. Nothing was changed.'
    exit 0
}

try {
    if (Sync-Repo) {
        & $PSCommandPath @PSBoundParameters -SkipSync
        exit $LASTEXITCODE
    }
    $script:gameRoot = if ($BannerlordRoot) { $BannerlordRoot } else { Get-BannerlordRootFromRepo -RepoRoot $repoRoot }
    $goal = Read-JsonFile $BuildPath
    Assert-GameClosed
    Assert-ModSelectedInLauncher

    Write-Host '== attach: build and install ==' -ForegroundColor Cyan
    & (Join-Path $repoRoot 'forge.ps1') | Out-Host
    $configPath = Join-Path $script:gameRoot 'BlacksmithGuild_CharacterBuildVariantConfig.json'
    if (-not $SaveName) { $SaveName = "$buildName attach $(Get-Date -Format 'yyyy-MM-dd HHmm')" }
    $SaveName = New-TbgAiAuthoredSaveName -BaseName $SaveName
    $null = Assert-TbgAiAuthoredSaveName -SaveName $SaveName
    Write-RouteConfig -Build $goal -Steps @() -ConfigPath $configPath -SaveName $SaveName
    Write-Host "New save name: $SaveName" -ForegroundColor Cyan

    $startUtc = (Get-Date).ToUniversalTime()
    if ($ManualLaunch) {
        & (Join-Path $repoRoot 'scripts/write-launch-intent.ps1') -LaunchIntent play -BannerlordRoot $script:gameRoot | Out-Null
        Write-Host 'Start Bannerlord through Steam Play, then press Play in the launcher (the mod is already selected). Do not click anything in the game; the mod auto-starts the new Sandbox creation and owns the character creation. See docs/conventions/execution-entry-points.md.' -ForegroundColor Yellow
    } else {
        & (Join-Path $repoRoot 'forge.ps1') -Launch -LaunchIntent play -SkipInstall -SkipSaveBackup -KeepCharacterConfig | Out-Host
    }
    # Leftmost-display coexistence (all lifecycles): the Bannerlord window lives on the leftmost display.
    try {
        $displayHelper = Join-Path $PSScriptRoot 'tbg/TbgBannerlordDisplay.ps1'
        if (-not (Get-Command Set-TbgBannerlordWindowOnLeftmostScreen -ErrorAction SilentlyContinue)) { . $displayHelper }
        $null = Set-TbgBannerlordWindowOnLeftmostScreen -RestoreOperatorFocus -WaitSec 20
    }
    catch { }

    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $rules = $null
    while ((Get-Date) -lt $deadline) {
        $rules = Get-LiveFile -Name 'BlacksmithGuild_CharacterRules.json' -SinceUtc $startUtc -Schema 'tbg.character-rules.v1'
        if ($rules -and $rules.attach -eq $true) { break }
        $rules = $null
        Start-Sleep -Seconds 3
    }
    if (-not $rules) { Stop-Blocked 'NO_ATTACH' "The game did not reach a narrative character creation screen within $TimeoutSec seconds. See BlacksmithGuild_Phase1.log." }
    Write-JsonFile $rulesEvidence $rules
    Write-Host "Rules captured from the live character creation at $($rules.capturedAtMenu)." -ForegroundColor Green

    $live = $null
    while ((Get-Date) -lt $deadline) {
        $live = Get-LiveFile -Name 'BlacksmithGuild_CharacterLive.json' -SinceUtc $startUtc -Schema 'tbg.character-attach.v1'
        if ($live -and $live.menuId) { break }
        $live = $null
        Start-Sleep -Seconds 2
    }
    if (-not $live) { Stop-Blocked 'NO_LIVE_MENU' 'The mod wrote the rules but not the live menu. See BlacksmithGuild_Phase1.log.' }
    Write-JsonFile $liveEvidence $live

    $picked = @($live.picked | ForEach-Object { [string]$_.optionId })
    $offered = @($live.offered | ForEach-Object { [string]$_.id })
    Write-Host "Current screen: $($live.menuId). Picks already made: $(if ($picked.Count) { $picked -join ', ' } else { 'none' })" -ForegroundColor Cyan
    $plan = @(Get-TbgAttachRoutePlan -Rules $rules -Goal $goal -Picked $picked -CurrentMenuId ([string]$live.menuId) -Offered $offered)
    $best = $plan[0]

    $remaining = @(Get-AttachRemainingSteps -Rules $rules -MenuId ([string]$live.menuId) -Plan $best -Picked $picked)
    $plannedRoute = @($picked) + @($remaining | ForEach-Object { [string]$_.optionId })

    [IO.File]::WriteAllText($reportPath, (New-TbgAttachReport -Rules $rules -Goal $goal -Live $live -Plan $plan), $utf8)
    foreach ($step in $remaining) {
        $option = @($rules.menus | ForEach-Object { $_.options } | Where-Object { $_.id -eq $step.optionId }) | Select-Object -First 1
        Write-Host ("  {0}: {1} ({2})" -f $step.menuId, $option.text, $step.optionId) -ForegroundColor Green
    }

    if ($NoAssist) {
        Write-Host "Report: $reportPath" -ForegroundColor Cyan
        Write-Host 'Advisory only (-NoAssist): make these picks in the game. Run without -NoAssist to let the mod make them.' -ForegroundColor Yellow
        exit 0
    }

    Write-RouteConfig -Build $goal -Steps $remaining -ConfigPath $configPath -SaveName $SaveName
    Write-Host 'Remaining picks written to the launch config. In the game: pick Default Start and Start Game, and press Done on the final skills screen when it asks. The mod picks each remaining option and moves on.' -ForegroundColor Yellow

    # Later menus can offer fewer options than the captured rules list. If the mod reports that a
    # planned pick is not on screen, plan again from the options the game shows at that menu.
    $observed = $null
    $handledFailure = ''
    while ((Get-Date) -lt $deadline) {
        $observed = Get-LiveFile -Name 'BlacksmithGuild_CharacterObserved.json' -SinceUtc $startUtc -Schema 'tbg.character-observed.v1'
        if ($observed) { break }
        $liveNow = Get-LiveFile -Name 'BlacksmithGuild_CharacterLive.json' -SinceUtc $startUtc -Schema 'tbg.character-attach.v1'
        if ($liveNow -and -not [string]::IsNullOrWhiteSpace([string]$liveNow.failure)) {
            $failureSignature = "$($liveNow.menuId)|$($liveNow.failure)"
            if ($failureSignature -ne $handledFailure) {
                $pickedNow = @($liveNow.picked | ForEach-Object { [string]$_.optionId })
                $offeredNow = @($liveNow.offered | ForEach-Object { [string]$_.id })
                $planNow = @(Get-TbgAttachRoutePlan -Rules $rules -Goal $goal -Picked $pickedNow -CurrentMenuId ([string]$liveNow.menuId) -Offered $offeredNow)
                $plan = $planNow
                $best = $planNow[0]
                $remaining = @(Get-AttachRemainingSteps -Rules $rules -MenuId ([string]$liveNow.menuId) -Plan $best -Picked $pickedNow)
                $plannedRoute = @($pickedNow) + @($remaining | ForEach-Object { [string]$_.optionId })
                Write-RouteConfig -Build $goal -Steps $remaining -ConfigPath $configPath -SaveName $SaveName
                [IO.File]::WriteAllText($reportPath, (New-TbgAttachReport -Rules $rules -Goal $goal -Live $liveNow -Plan $plan), $utf8)
                $handledFailure = $failureSignature
                Write-Host "The game did not offer the planned pick at $($liveNow.menuId). Planned again for the options on screen:" -ForegroundColor Yellow
                foreach ($step in $remaining) {
                    $option = @($rules.menus | ForEach-Object { $_.options } | Where-Object { $_.id -eq $step.optionId }) | Select-Object -First 1
                    Write-Host ("  {0}: {1} ({2})" -f $step.menuId, $option.text, $step.optionId) -ForegroundColor Green
                }
            }
        }
        Start-Sleep -Seconds 2
    }
    if (-not $observed) { Stop-Blocked 'NO_CHARACTER' "Character creation did not finish within $TimeoutSec seconds. See BlacksmithGuild_Phase1.log." }
    Write-JsonFile $captureEvidence $observed

    $saved = $null
    $savedDeadline = (Get-Date).AddSeconds([math]::Max(60, [math]::Min($TimeoutSec, 180)))
    while ((Get-Date) -lt $savedDeadline) {
        $saved = Get-LiveFile -Name 'BlacksmithGuild_CharacterAttachSaved.json' -SinceUtc $startUtc -Schema 'tbg.character-attach-saved.v1'
        if ($saved) { break }
        Start-Sleep -Seconds 3
    }
    $saveFile = $null
    if ($saved) {
        Write-JsonFile (Join-Path $evidenceDir 'saved-game.json') $saved
        $savesRoot = Join-Path (Get-BannerlordDocsRoot) 'Game Saves'
        $saveFile = @(Get-ChildItem -LiteralPath $savesRoot -Recurse -Filter '*.sav' -ErrorAction SilentlyContinue |
            Where-Object { $_.BaseName -eq $saved.saveName } | Sort-Object LastWriteTimeUtc -Descending) | Select-Object -First 1
        if ($saveFile) { Write-Host "Saved the character as new save: $($saveFile.FullName)" -ForegroundColor Green }
        else { Write-Host "The mod reported save '$($saved.saveName)', but no matching .sav file was found under $savesRoot." -ForegroundColor Yellow }
    } else {
        Write-Host 'The character reached the map, but the new save was not confirmed in time. Check BlacksmithGuild_Phase1.log.' -ForegroundColor Yellow
    }

    $wanted = @($plannedRoute)
    $played = @($observed.route | ForEach-Object { $_.optionId })
    $followed = ((@($wanted) -join '>') -eq (@($played) -join '>'))
    $result = [ordered]@{
        schema             = 'tbg.character-build-certification.v1'
        status             = 'analyzed'
        attach             = $true
        build              = $goal.selectedCandidateId
        gameVersion        = $rules.gameVersion
        moduleVersionId    = $rules.moduleVersionId
        sourceCommit       = (Invoke-Git rev-parse HEAD).text
        attachedAtMenu     = $live.menuId
        picksBeforeAttach  = @($picked)
        plannedRoute       = @($wanted)
        playedRoute        = @($played)
        planFollowed       = $followed
        levelsAfterCreation = $best.levelsAfterCreation
        pointsNeeded       = $best.pointsNeeded
        best               = @($plan | ForEach-Object {
                [ordered]@{
                    levelsAfterCreation = $_.levelsAfterCreation
                    pointsNeeded        = $_.pointsNeeded
                    route               = @($_.route)
                    finalAttributes     = ConvertTo-TbgSortedMap $_.plan.attributes
                    finalFocus          = ConvertTo-TbgSortedMap $_.plan.focus
                }
            })
        savedAs            = if ($saved) { [string]$saved.saveName } else { $null }
        savedFile          = if ($saveFile) { [string]$saveFile.FullName } else { $null }
        note               = 'Attach reads the rules from a character creation the player already started. It is not a replay, so it does not certify the build.'
    }
    Write-JsonFile $resultPath $result
    if ($followed) {
        Write-Host 'Character finished on the planned route. Result: analyzed (attach, not certified).' -ForegroundColor Green
    } else {
        Write-Host "Character finished on a different route than planned: planned [$($wanted -join '>')], played [$($played -join '>')]." -ForegroundColor Yellow
    }
    Write-Host "Report: $reportPath" -ForegroundColor Cyan
    if ($Publish) { Publish-Evidence }
    exit 0
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 2
}
