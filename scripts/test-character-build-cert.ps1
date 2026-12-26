# Offline test for the character build certification flow. Uses synthetic rules and a fake game; never starts Bannerlord.
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'character-build-analysis.ps1')

$script:failed = 0
function Check {
    param([string]$Name, [bool]$Ok)
    if ($Ok) { Write-Host "PASS: $Name" -ForegroundColor Green } else { $script:failed++; Write-Host "FAIL: $Name" -ForegroundColor Red }
}
function Test-Throws {
    param([scriptblock]$Action, [string]$Pattern)
    try { & $Action | Out-Null; return $false } catch { return $_.Exception.Message -match $Pattern }
}

$fixturePath = Join-Path $repoRoot '.tbg/harness/fixtures/character-build/synthetic-rules.fixture.json'
$fixture = [IO.File]::ReadAllText($fixturePath)
$rules = $fixture | ConvertFrom-Json
$goalJson = '{"selectedCandidateId":"test","selectedBuildMode":"test","score":0,"status":"proposed","require":[],"targets":[{"skill":"Trade","level":250,"weight":3},{"skill":"Crafting","level":275,"weight":3},{"skill":"Steward","level":250,"weight":2}],"selectedRoute":[]}'
$goal = $goalJson | ConvertFrom-Json

# The search must agree with trying every route one at a time.
$skillIndex = @{}
foreach ($skill in $rules.skills) { $skillIndex[$skill.id] = $skill }
$lowest = [int]::MaxValue
foreach ($family in $rules.families) {
    foreach ($a in $family.offered.youth) { foreach ($b in $family.offered.adult) { foreach ($c in $family.offered.age) {
                $outcome = Get-TbgRouteOutcome -Rules $rules -OptionIds @($family.optionId, $a, $b, $c)
                $plan = Get-TbgTargetPlan -Rules $rules -SkillIndex $skillIndex -Targets $goal.targets -Outcome $outcome
                if ($plan -and $plan.levels -lt $lowest) { $lowest = $plan.levels }
            } } }
}
$best = @(Invoke-TbgCharacterBuildAnalysis -Rules $rules -Goal $goal)
Check 'search finds the true minimum' ($best[0].levelsAfterCreation -eq $lowest)
Check 'plan reaches every target' (@($goal.targets | Where-Object {
            $attribute = $skillIndex[$_.skill].attributes[0]
            [int]$skillIndex[$_.skill].ceilings[$best[0].plan.attributes[$attribute]][$best[0].plan.focus[$_.skill]] -lt $_.level
        }).Count -eq 0)

$goal.require = @('fam_town')
Check 'required pick is kept' (@(Invoke-TbgCharacterBuildAnalysis -Rules $rules -Goal $goal | Where-Object { $_.route[0] -ne 'fam_town' }).Count -eq 0)
$goal.require = @('missing_option')
Check 'unknown required pick is rejected' (Test-Throws { Invoke-TbgCharacterBuildAnalysis -Rules $rules -Goal $goal } 'not in the game')
$goal.require = @()

$blank = $fixture | ConvertFrom-Json
foreach ($menu in $blank.menus) { foreach ($option in $menu.options) { $option.skills = @(); $option.focus = 0 } }
Check 'blank rewards are rejected' (Test-Throws { Assert-TbgCharacterRules $blank } 'no option rewards')
$partial = $fixture | ConvertFrom-Json
$partial.complete = $false
Check 'incomplete capture is rejected' (Test-Throws { Assert-TbgCharacterRules $partial } 'incomplete')

# Attach: a character creation that is already under way. No family probe in the rules.
$attach = $fixture | ConvertFrom-Json
$attach | Add-Member -NotePropertyName attach -NotePropertyValue $true -Force
$attach.families = @()
Check 'attach rules are accepted without families' (-not (Test-Throws { Assert-TbgCharacterRules $attach } 'families'))
$order = @(Get-TbgMenuOrderFrom -Rules $attach -MenuId 'youth' | ForEach-Object { $_.id }) -join ','
Check 'attach menu order starts at the current menu' ($order -eq 'youth,adult,age')
$flat = @(Get-TbgMenuOrderFrom -Rules $attach -MenuId 'youth')
Check 'attach menu order is a flat list' ($flat.Count -eq 3 -and $flat[0].id -eq 'youth' -and $flat[2].id -eq 'age')
$plan = @(Get-TbgAttachRoutePlan -Rules $attach -Goal $goal -Picked @('fam_rural') -CurrentMenuId 'youth' -Offered @('y_horses', 'y_people', 'y_staff'))
Check 'attach plan keeps the picks already made' ($plan[0].route[0] -eq 'fam_rural')
Check 'attach plan recommends an offered option' (@('y_horses', 'y_people', 'y_staff') -contains $plan[0].nextPick)
Check 'attach plan fills every remaining menu' (@($plan[0].route).Count -eq 4 -and @($plan[0].remainingMenus).Count -eq 3)
$narrow = @(Get-TbgAttachRoutePlan -Rules $attach -Goal $goal -Picked @('fam_rural') -CurrentMenuId 'youth' -Offered @('y_people'))
Check 'attach plan stays inside the offered options' ($narrow[0].route[1] -eq 'y_people')
$attachGoal = $goal | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$attachGoal.require = @('fam_town')
Check 'attach plan rejects a required pick already passed' (Test-Throws { Get-TbgAttachRoutePlan -Rules $attach -Goal $attachGoal -Picked @('fam_rural') -CurrentMenuId 'youth' -Offered @('y_horses', 'y_people', 'y_staff') } 'No route')

# Whole flow against a fake game, in a throwaway repository with a local remote.
$temp = Join-Path ([IO.Path]::GetTempPath()) ('tbg-charcert-' + [guid]::NewGuid().ToString('N'))
$savedProfile = $env:USERPROFILE
$location = Get-Location
$hostExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell' }
try {
    $repo = Join-Path $temp 'repo'
    $game = Join-Path $temp 'game'
    $dllRel = 'bin/Win64_Shipping_Client'
    foreach ($dir in @("$repo/scripts", "$repo/docs/character-builds", "$repo/Module/BlacksmithGuild/$dllRel", "$game/Modules/BlacksmithGuild/$dllRel", "$temp/home")) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $env:USERPROFILE = Join-Path $temp 'home'
    foreach ($name in @('run-character-build-cert.ps1', 'character-build-analysis.ps1', 'bannerlord-paths.ps1', 'write-character-build-launch-config.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination "$repo/scripts/$name"
    }
    $dll = Join-Path $repo "Module/BlacksmithGuild/$dllRel/BlacksmithGuild.dll"
    Add-Type -TypeDefinition 'public class TbgFake { }' -OutputAssembly $dll
    Copy-Item -LiteralPath $dll -Destination "$game/Modules/BlacksmithGuild/$dllRel/BlacksmithGuild.dll"
    $versionId = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll)).ManifestModule.ModuleVersionId.ToString()
    [IO.File]::WriteAllText("$repo/rules.json", $fixture)
    [IO.File]::WriteAllText("$repo/docs/character-builds/test.json", $goalJson)
    [IO.File]::WriteAllText("$repo/.gitignore", "Module/`nfault.txt`n")

    # Fake game: writes what the mod would write, for whichever config is in place when it is launched.
    $fake = @'
param([switch]$Launch, [string]$LaunchIntent, [switch]$SkipInstall, [switch]$SkipSaveBackup, [switch]$KeepCharacterConfig)
if (-not $Launch) { return }
if (-not $KeepCharacterConfig) { throw 'config would be overwritten' }
. (Join-Path $PSScriptRoot 'scripts/character-build-analysis.ps1')
$game = '__GAME__'
$config = [IO.File]::ReadAllText("$game/BlacksmithGuild_CharacterBuildVariantConfig.json") | ConvertFrom-Json
$rules = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'rules.json')) | ConvertFrom-Json
$rules.moduleVersionId = '__MVID__'
$route = if ($config.mode -eq 'replay') { @($config.route | ForEach-Object { $_.optionId }) } else { @('fam_rural', 'y_horses', 'a_fight', 'age_20') }
$fault = Join-Path $PSScriptRoot 'fault.txt'
$outcome = Get-TbgRouteOutcome -Rules $rules -OptionIds $route
if ($config.mode -eq 'replay' -and (Test-Path $fault)) { $outcome.attributes['social'] += 1 }
$family = $rules.families | Where-Object { $_.optionId -eq $route[0] }
$menus = @('family', 'youth', 'adult', 'age')
$observed = [ordered]@{
    schema = 'tbg.character-observed.v1'; gameVersion = $rules.gameVersion; moduleVersionId = '__MVID__'; mode = $config.mode
    hero = @{ attributes = $outcome.attributes; focus = $outcome.focus; skills = $outcome.skills; unspentFocus = $outcome.unspentFocus + 6; unspentAttributes = $outcome.unspentAttributes }
    route = @(for ($i = 0; $i -lt 4; $i++) { @{ menuId = $menus[$i]; optionId = $route[$i] } })
    visits = @(foreach ($m in @('youth', 'adult', 'age')) { @{ menuId = $m; offered = @($family.offered.$m) } })
}
if ($config.mode -eq 'catalog') { [IO.File]::WriteAllText("$game/BlacksmithGuild_CharacterRules.json", ($rules | ConvertTo-Json -Depth 20)) }
[IO.File]::WriteAllText("$game/BlacksmithGuild_CharacterObserved.json", ($observed | ConvertTo-Json -Depth 20))
'@
    [IO.File]::WriteAllText("$repo/forge.ps1", $fake.Replace('__GAME__', $game).Replace('__MVID__', $versionId))

    Set-Location -LiteralPath $repo
    $ErrorActionPreference = 'Continue'
    & git init -q --bare "$temp/remote.git" 2>&1 | Out-Null
    & git init -q . 2>&1 | Out-Null
    & git checkout -q -b work 2>&1 | Out-Null
    foreach ($pair in @(@('user.name', 'test'), @('user.email', 'test@example.invalid'), @('commit.gpgsign', 'false'), @('core.autocrlf', 'false'))) { & git config $pair[0] $pair[1] }
    & git remote add origin "$temp/remote.git"
    & git add . 2>&1 | Out-Null
    & git commit -q -m start 2>&1 | Out-Null
    & git push -q origin work 2>&1 | Out-Null

    $run = { param([string[]]$More) & $hostExe -NoProfile -ExecutionPolicy Bypass -File "$repo/scripts/run-character-build-cert.ps1" -BuildPath "$repo/docs/character-builds/test.json" -BannerlordRoot $game -TimeoutSec 5 @More 2>&1 | Out-String }
    $output = & $run @('-Publish')
    $code = $LASTEXITCODE
    if ($code -ne 0) { Write-Host $output }
    $evidence = "$repo/docs/evidence/character-rules/test/certification.json"
    Check 'full flow exits 0' ($code -eq 0)
    Check 'build is certified' ((Test-Path $evidence) -and ([IO.File]::ReadAllText($evidence) | ConvertFrom-Json).status -eq 'certified')
    Check 'free points added by the game are measured' (([IO.File]::ReadAllText($evidence) | ConvertFrom-Json).offsetFromCapture.unspentFocus -eq 6)
    Check 'evidence reaches the remote' ((& git rev-parse HEAD) -eq (& git --git-dir "$temp/remote.git" rev-parse work))
    Check 'launch config is put back' (-not (Test-Path "$game/BlacksmithGuild_CharacterBuildVariantConfig.json"))

    [IO.File]::WriteAllText("$repo/fault.txt", 'x')
    & $run @('-Stage', 'Replay') | Out-Null
    Check 'wrong finished character fails' ($LASTEXITCODE -eq 1 -and ([IO.File]::ReadAllText($evidence) | ConvertFrom-Json).status -eq 'failed')
    Remove-Item -LiteralPath "$repo/fault.txt"

    [IO.File]::WriteAllText("$repo/forge.ps1", '')
    $output = & $run @('-Stage', 'Capture', '-SkipSync')
    Check 'old game files are not accepted as a new run' ($LASTEXITCODE -eq 2 -and $output -match 'BLOCKED_NO_CHARACTER')
} finally {
    $ErrorActionPreference = 'Stop'
    Set-Location $location
    $env:USERPROFILE = $savedProfile
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:failed -gt 0) { Write-Host "$($script:failed) check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host 'Character build certification flow: all checks passed.' -ForegroundColor Green
exit 0
