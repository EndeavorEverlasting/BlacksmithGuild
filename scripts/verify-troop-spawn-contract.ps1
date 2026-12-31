param(
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

$ErrorActionPreference = 'Stop'

function Assert-Contains {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [string]$Label = $Pattern
    )
    $full = Join-Path $RepoRoot $Path
    if (-not (Test-Path -LiteralPath $full)) { throw "Missing file: $Path" }
    $text = Get-Content -LiteralPath $full -Raw
    if ($text -notmatch [regex]::Escape($Pattern)) { throw "Missing '$Label' in $Path" }
}

function Invoke-TroopSpawn {
    param([string[]]$Arguments, [string]$CatalogRoot)
    $shell = (Get-Process -Id $PID).Path
    $spawnScript = Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgSpawnTroops.ps1'
    $fullArgs = @('-NoProfile')
    if ($shell -match 'powershell\.exe$') { $fullArgs += @('-ExecutionPolicy', 'Bypass') }
    $fullArgs += @('-File', $spawnScript)
    $fullArgs += $Arguments
    if (-not [string]::IsNullOrWhiteSpace($CatalogRoot)) {
        $fullArgs += @('-CatalogRoot', $CatalogRoot)
    }
    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $shell @fullArgs 2>&1 | Out-String
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = $output }
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
    Write-Host "PASS: $Message" -ForegroundColor Green
}

Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'Invoke-TbgSpawnTroops.ps1'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'pause'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'Save impact'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'not prisoners'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'TBG-TROOP-SPAWN-001'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'campaign.add_troops'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'campaign.add_prisoner'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'campaign.add_prisoner'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'Invoke-TbgTrainer.ps1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'britannianarchers'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'khuzaitbesttroops'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'battanian_fian_champion'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'khuzait_khans_guard'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'CommandLineArgumentFunction("spawn_troops", "tbg")'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'CommandLineFunctionality.CallFunction'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'campaign.add_troops'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'campaign.add_prisoner'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'battanian_fian_champion'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'khuzait_khans_guard'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'BlacksmithGuild_TroopSpawn.json'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'SpawnTroopsCommand = TroopSpawnService.SpawnTroopsConsoleCommand'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'Strangler fallback'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern '[switch]$Legacy'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/conventions/troop-spawn.md' -Pattern 'tbg.spawn_troops khans guard 500'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'tbg.spawn_troops'

$spawnTokens = $null
$spawnErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgSpawnTroops.ps1'),
    [ref]$spawnTokens,
    [ref]$spawnErrors)
Assert-True ($spawnErrors.Count -eq 0) 'spawn script parses without PowerShell syntax errors'

$validatorTokens = $null
$validatorErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $RepoRoot 'scripts/verify-troop-spawn-contract.ps1'),
    [ref]$validatorTokens,
    [ref]$validatorErrors)
Assert-True ($validatorErrors.Count -eq 0) 'validator parses without PowerShell syntax errors'

$contract = Get-Content -LiteralPath (Join-Path $RepoRoot '.tbg/workflows/troop-spawn.contract.json') -Raw | ConvertFrom-Json
Assert-True ([string]$contract.schema -eq 'tbg.troop-spawn/v1') 'contract schema'
Assert-True ([string]$contract.ruleId -eq 'TBG-TROOP-SPAWN-001') 'contract rule id'
Assert-True ([string]$contract.mechanismClass -eq 'DETERMINISTIC_CODE') 'contract mechanism class'
Assert-True ([string]$contract.entrypoint -eq 'Spawn-TbgTroops.cmd') 'contract entrypoint'
Assert-True ([string]$contract.script -eq 'scripts/tbg/Invoke-TbgSpawnTroops.ps1') 'contract script'
Assert-True (@($contract.catalogSources).Count -ge 2) 'contract catalog sources'
Assert-True ([string]$contract.aliases.'britannian archers' -eq 'battanian_fian_champion') 'britannian archers alias'
Assert-True ([string]$contract.aliases.'khuzait best troops' -eq 'khuzait_khans_guard') 'khuzait best troops alias'
Assert-True ([int]$contract.limits.maxPerRequest -ge 1 -and [int]$contract.limits.maxTotal -ge [int]$contract.limits.maxPerRequest) 'contract limits'
Assert-True ([string]$contract.nativeConsoleCommand -match 'tbg\.spawn_troops') 'contract native console command'
Assert-True ([string]$contract.strangler.status -eq 'CODED_NOT_HOST_CERTIFIED') 'contract Strangler status is coded not host certified'
Assert-True (@($contract.invariants) -contains 'PREFER_NATIVE_CONSOLE_WITH_LEGACY_FALLBACK') 'contract Strangler fallback invariant'
Assert-True ([string]$contract.missionNotes.gangNeedsRecruits -match 'bandit troops' -and [string]$contract.missionNotes.gangNeedsRecruits -match 'not prisoners') 'Gang Needs Recruits mission note'

Assert-Contains -Path 'docs/conventions/troop-spawn.md' -Pattern 'TBG-TROOP-SPAWN-001'
Assert-Contains -Path 'docs/conventions/troop-spawn.md' -Pattern 'battanian_fian_champion'
Assert-Contains -Path 'docs/conventions/troop-spawn.md' -Pattern 'khuzait_khans_guard'
Assert-Contains -Path 'docs/conventions/troop-spawn.md' -Pattern 'Gang Needs Recruits'
Assert-Contains -Path 'docs/conventions/troop-spawn.md' -Pattern 'not prisoners'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'Spawn-TbgTroops.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Spawn-TbgTroops.cmd'
Assert-Contains -Path 'scripts/verify-clickable-command-surface.ps1' -Pattern 'Spawn-TbgTroops.cmd'

$fixtureRoot = Join-Path $RepoRoot 'artifacts/latest/troop-spawn/_selftest'
$sandboxCoreData = Join-Path $fixtureRoot 'Modules/SandBoxCore/ModuleData'
$sandboxData = Join-Path $fixtureRoot 'Modules/SandBox/ModuleData'
New-Item -ItemType Directory -Force -Path $sandboxCoreData | Out-Null
New-Item -ItemType Directory -Force -Path $sandboxData | Out-Null
$npcXml = @'
<?xml version="1.0" encoding="utf-8"?>
<NPCCharacters>
  <NPCCharacter id="battanian_fian" name="{=test}Battanian Fian" culture="Culture.battania" occupation="Soldier" level="26" />
  <NPCCharacter id="battanian_fian_champion" name="{=test}Battanian Fian Champion" culture="Culture.battania" occupation="Soldier" level="31" />
  <NPCCharacter id="khuzait_heavy_lancer" name="{=test}Khuzait Heavy Lancer" culture="Culture.khuzait" occupation="Soldier" level="26" />
  <NPCCharacter id="khuzait_khans_guard" name="{=test}Khuzait Khan's Guard" culture="Culture.khuzait" occupation="Soldier" level="31" />
  <NPCCharacter id="aserai_faris" name="{=test}Aserai Faris" culture="Culture.aserai" occupation="Soldier" level="26" />
  <NPCCharacter id="tournament_template_battania_one_participant_set_v1" name="{=!}tournament" culture="Culture.battania" occupation="Soldier" level="6" />
</NPCCharacters>
'@
$banditXml = @'
<?xml version="1.0" encoding="utf-8"?>
<NPCCharacters>
  <NPCCharacter id="looter" name="{=test}Looter" culture="Culture.looters" level="6" />
</NPCCharacters>
'@
[IO.File]::WriteAllText((Join-Path $sandboxCoreData 'spnpccharacters.xml'), $npcXml, (New-Object System.Text.UTF8Encoding($false)))
[IO.File]::WriteAllText((Join-Path $sandboxData 'bandits.xml'), $banditXml, (New-Object System.Text.UTF8Encoding($false)))

$r = Invoke-TroopSpawn -Arguments @('-Troops', 'looters | 20', '-DryRun') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -eq 0) 'dry-run looters exits 0'
Assert-True ($r.Output -match 'looter\s*\|\s*Looter' -and $r.Output -match 'campaign\.add_prisoner looter \| 20' -and $r.Output -match 'recruited in the Party screen') 'dry-run looters resolves and plans add_prisoner for bandit occupation'
Assert-True ($r.Output -notmatch 'Sent \d+ TBG console') 'dry-run does not report sending console commands'
Assert-True ($r.Output -match 'tbg\.spawn_troops looter 20') 'dry-run shows preferred tbg.spawn_troops for bandit looters'

$r = Invoke-TroopSpawn -Arguments @('-Troops', 'britannian archers | 3; khuzait best troops | 2', '-DryRun') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -eq 0) 'dry-run aliases exits 0'
Assert-True ($r.Output -match 'campaign\.add_troops battanian_fian_champion \| 3') 'britannian archers alias maps to Fian Champion'
Assert-True ($r.Output -match 'campaign\.add_troops khuzait_khans_guard \| 2') 'khuzait best troops alias maps to Khan''s Guard'
Assert-True ($r.Output -match 'tbg\.spawn_troops battanian_fian_champion 3' -and $r.Output -match 'tbg\.spawn_troops khuzait_khans_guard 2') 'dry-run shows preferred tbg.spawn_troops commands'

$r = Invoke-TroopSpawn -Arguments @('-Troop', 'khans guard', '-Count', '1', '-DryRun') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -eq 0 -and $r.Output -match 'campaign\.add_troops khuzait_khans_guard \| 1') 'shorthand -Troop/-Count resolves'

$r = Invoke-TroopSpawn -Arguments @('-Troops', 'aserai_faris | 2; aserai_faris | 3', '-DryRun') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -eq 0 -and $r.Output -match 'campaign\.add_troops aserai_faris \| 5') 'exact troop id resolves and duplicate entries aggregate'

$r = Invoke-TroopSpawn -Arguments @('-List', '-Culture', 'khuzait') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -eq 0 -and $r.Output -match 'khuzait_khans_guard' -and $r.Output -match 'Khuzait Khan''s Guard') 'list filter shows Khuzait troops'

$r = Invoke-TroopSpawn -Arguments @('-Troops', 'not_a_real_troop | 1', '-DryRun') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -ne 0) 'unknown troop fails closed'
Assert-True ($r.Output -match 'Unknown troop' -and $r.Output -notmatch 'campaign\.(add_troops|add_prisoner)') 'unknown troop emits no native command'

$r = Invoke-TroopSpawn -Arguments @('-Troops', 'battanian | 1', '-DryRun') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -ne 0 -and $r.Output -match 'Ambiguous troop') 'ambiguous name fails closed'

$r = Invoke-TroopSpawn -Arguments @('-Troops', 'looters | 0', '-DryRun') -CatalogRoot $fixtureRoot
Assert-True ($r.ExitCode -ne 0) 'zero count fails closed'

Write-Host 'Troop spawn contract: PASS' -ForegroundColor Green
