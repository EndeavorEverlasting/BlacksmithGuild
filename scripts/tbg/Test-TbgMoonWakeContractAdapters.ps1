# Validator for the TBG MoonWake contract adapters.
# Static checks plus live adapter calls against the read-only MoonWake checkout.
# Writes only under artifacts/latest/moonwake-adapters and removes its own self-test scratch files.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$MoonWakeRoot = '',
    [string]$OutputPath = 'artifacts/latest/moonwake-adapters/moonwake-adapters.result.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
if (-not [IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath = Join-Path $RepoRoot $OutputPath
}

$failures = [System.Collections.Generic.List[string]]::new()
$checks = [System.Collections.Generic.List[object]]::new()
$passes = 0
function Add-Pass([string]$Message, [string]$Detail = '') {
    $script:passes++
    $script:checks.Add([ordered]@{ name = $Message; pass = $true; detail = $Detail }) | Out-Null
    Write-Host "PASS: $Message" -ForegroundColor Green
}
function Add-Failure([string]$Message, [string]$Detail = '') {
    $script:failures.Add($Message) | Out-Null
    $script:checks.Add([ordered]@{ name = $Message; pass = $false; detail = $Detail }) | Out-Null
    Write-Host "FAIL: $Message ($Detail)" -ForegroundColor Red
}
function Get-Text([string]$RelativePath) {
    $path = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Add-Failure "missing file $RelativePath"; return $null }
    return Get-Content -LiteralPath $path -Raw
}
function Require-Match([string]$Label, [AllowNull()][string]$Text, [string]$Pattern) {
    if ($null -eq $Text) { return }
    if ($Text -match $Pattern) { Add-Pass $Label } else { Add-Failure "$Label missing $Pattern" }
}

$adapter = Join-Path $RepoRoot 'scripts/tbg/Invoke-TbgMoonWakeContract.ps1'
$cmd = Join-Path $RepoRoot 'Invoke-MoonWakeContract.cmd'
$pwshPath = (Get-Process -Id $PID).Path
if ([string]::IsNullOrWhiteSpace($pwshPath)) { $pwshPath = 'pwsh' }

function Invoke-Adapter {
    param([string[]]$Arguments)
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $pwshPath
    $psi.ArgumentList.Add('-NoProfile')
    $psi.ArgumentList.Add('-ExecutionPolicy')
    $psi.ArgumentList.Add('Bypass')
    $psi.ArgumentList.Add('-File')
    $psi.ArgumentList.Add($adapter)
    foreach ($arg in $Arguments) { $psi.ArgumentList.Add([string]$arg) }
    $psi.WorkingDirectory = $RepoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $proc.StandardInput.Close()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $out = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    return [pscustomobject]@{ ExitCode = $proc.ExitCode; Out = $out; Err = $errTask.GetAwaiter().GetResult() }
}
function Get-TextFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return Get-Content -LiteralPath $Path -Raw
}

# ---- static checks ----
$doc = Get-Text 'docs/conventions/moonwake-contract-adapters.md'
$contractRaw = Get-Text '.tbg/workflows/moonwake-contract-adapters.contract.json'
$skill = Get-Text '.tbg/skills/moonwake-contract-adapters/SKILL.md'
$cmdText = Get-TextFile $cmd
$adapterText = Get-TextFile $adapter

Require-Match 'doc names the adapter command' $doc 'Invoke-MoonWakeContract\.cmd'
Require-Match 'doc names the-foundry' $doc 'the-foundry'
Require-Match 'doc names twelfth-gear' $doc 'twelfth-gear'
Require-Match 'doc names the-closers' $doc 'the-closers'
Require-Match 'doc names TheClosers shortcut' $doc 'TheClosers\.cmd'
$closersSkill = Get-Text '.tbg/skills/the-closers/SKILL.md'
if ($null -ne $closersSkill) {
    foreach ($section in @('## Use when', '## Do not use when', '## Read first', '## Owned scope', '## Forbidden scope', '## Done gate')) {
        if ($closersSkill -match [regex]::Escape($section)) { Add-Pass "the-closers skill has $section" } else { Add-Failure "the-closers skill has $section" }
    }
    Require-Match 'the-closers skill names the adapter command' $closersSkill 'Invoke-MoonWakeContract\.cmd'
    Require-Match 'the-closers skill names the shortcut command' $closersSkill 'TheClosers\.cmd'
}
$closersCmd = Get-TextFile (Join-Path $RepoRoot 'TheClosers.cmd')
if ($null -ne $closersCmd) {
    Require-Match 'TheClosers.cmd forwards to the adapter script' $closersCmd 'scripts\\tbg\\Invoke-TbgMoonWakeContract\.ps1'
    Require-Match 'TheClosers.cmd passes the closers action' $closersCmd 'closers %\*'
} else { Add-Failure 'missing TheClosers.cmd' }
Require-Match 'doc names MOONWAKE_ROOT' $doc 'MOONWAKE_ROOT'
Require-Match 'doc names fail-closed root code' $doc 'MOONWAKE_ROOT_NOT_FOUND'
Require-Match 'doc states read-only upstream' $doc 'never writes there'
if ($null -ne $skill) {
    foreach ($section in @('## Use when', '## Do not use when', '## Read first', '## Owned scope', '## Forbidden scope', '## Done gate')) {
        if ($skill -match [regex]::Escape($section)) { Add-Pass "skill has $section" } else { Add-Failure "skill has $section" }
    }
    Require-Match 'skill names the adapter command' $skill 'Invoke-MoonWakeContract\.cmd'
}
if ($null -ne $cmdText) {
    Require-Match 'cmd wrapper calls the adapter script' $cmdText 'scripts\\tbg\\Invoke-TbgMoonWakeContract\.ps1'
} else { Add-Failure 'missing Invoke-MoonWakeContract.cmd' }
if ($null -ne $adapterText) {
    Require-Match 'adapter is authored for pwsh 7' $adapterText '#!/usr/bin/env pwsh'
    Require-Match 'adapter resolves MOONWAKE_ROOT' $adapterText 'MOONWAKE_ROOT'
    Require-Match 'adapter passes workspace to Foundry advance' $adapterText "'--workspace'"
    Require-Match 'adapter implements closers action' $adapterText "'closers' \{"
    Require-Match 'adapter wraps prompt_group_walk.py' $adapterText 'prompt_group_walk\.py'
    Require-Match 'adapter wraps prompt_group_cli.py' $adapterText 'prompt_group_cli\.py'
}
if ($null -ne $contractRaw) {
    try { $contract = $contractRaw | ConvertFrom-Json -ErrorAction Stop } catch { Add-Failure 'contract parses as JSON' }
    if ($null -ne $contract) {
        if ($contract.schema -eq 'tbg.moonwake-contract-adapters.contract.v1') { Add-Pass 'contract schema' } else { Add-Failure 'contract schema' }
        if ($contract.upstream.repository -eq 'EndeavorEverlasting/Moonwake' -and $contract.upstream.readOnly -eq $true) { Add-Pass 'contract declares read-only MoonWake upstream' } else { Add-Failure 'contract declares read-only MoonWake upstream' }
        $contractIds = @($contract.upstream.contracts | ForEach-Object { [string]$_.id })
        if (($contractIds -contains 'the-foundry') -and ($contractIds -contains 'twelfth-gear') -and ($contractIds -contains 'foundry-closers') -and ($contractIds -contains 'the-closers')) { Add-Pass 'contract lists upstream contracts' } else { Add-Failure 'contract lists upstream contracts' }
        $contractCommands = @($contract.commands | ForEach-Object { [string]$_.name })
        if ($contractCommands -contains 'closers') { Add-Pass 'contract lists closers command' } else { Add-Failure 'contract lists closers command' }
    }
}

# ---- live adapter checks ----
$pathArgs = @()
if (-not [string]::IsNullOrWhiteSpace($MoonWakeRoot)) { $pathArgs = @('-MoonWakeRoot', $MoonWakeRoot) }

$helpResult = Invoke-Adapter (@('help'))
if ($helpResult.ExitCode -eq 0 -and $helpResult.Out -match 'Invoke-MoonWakeContract\.cmd') { Add-Pass 'adapter help' }
else { Add-Failure 'adapter help' $helpResult.Err }

$listResult = Invoke-Adapter (@('list') + $pathArgs)
$listJson = $null
if ($listResult.ExitCode -eq 0) { try { $listJson = $listResult.Out | ConvertFrom-Json -ErrorAction Stop } catch { } }
if ($null -ne $listJson) {
    Add-Pass 'adapter list returns JSON'
    $contracts = @($listJson.contracts | ForEach-Object { [string]$_.id })
    if (($contracts -contains 'the-foundry') -and ($contracts -contains 'foundry-closers')) { Add-Pass 'adapter list includes the-foundry and foundry-closers' } else { Add-Failure 'adapter list includes the-foundry and foundry-closers' ($contracts -join ',') }
    $skills = @($listJson.skills | ForEach-Object { [string]$_.name })
    if (($skills -contains 'the-foundry') -and ($skills -contains 'twelfth-gear')) { Add-Pass 'adapter list includes upstream skills' } else { Add-Failure 'adapter list includes upstream skills' ($skills -join ',') }
    if ([string]$listJson.moonWakeRoot -ne '' -and -not [string]::IsNullOrWhiteSpace([string]$listJson.moonWakeRoot)) { Add-Pass 'adapter list reports MoonWake root' ([string]$listJson.moonWakeRoot) }
    else { Add-Failure 'adapter list reports MoonWake root' }
} else { Add-Failure 'adapter list returns JSON' $listResult.Err }

$skillResult = Invoke-Adapter (@('skill', 'the-foundry') + $pathArgs)
$skillJson = $null
if ($skillResult.ExitCode -eq 0) { try { $skillJson = $skillResult.Out | ConvertFrom-Json -ErrorAction Stop } catch { } }
if ($null -ne $skillJson -and (([string]$skillJson.path) -eq 'skills/the-foundry/SKILL.md') -and ([string]$skillJson.sha256 -match '^[0-9a-f]{64}$')) {
    Add-Pass 'adapter skill the-foundry resolves canonical path and sha256' ([string]$skillJson.sha256)
} else { Add-Failure 'adapter skill the-foundry resolves canonical path and sha256' $skillResult.Err }

$resolveResult = Invoke-Adapter (@('resolve', 'the-foundry') + $pathArgs)
$resolveJson = $null
if ($resolveResult.ExitCode -eq 0) { try { $resolveJson = $resolveResult.Out | ConvertFrom-Json -ErrorAction Stop } catch { } }
if ($null -ne $resolveJson -and ([string]$resolveJson.fingerprint -match '^[0-9a-f]{64}$')) {
    Add-Pass 'adapter resolve the-foundry returns fingerprint' ([string]$resolveJson.fingerprint)
} else { Add-Failure 'adapter resolve the-foundry returns fingerprint' $resolveResult.Err }

$unknownResult = Invoke-Adapter (@('resolve', 'no-such-contract') + $pathArgs)
if ($unknownResult.ExitCode -ne 0) { Add-Pass 'adapter resolve unknown contract fails closed' ("exit " + $unknownResult.ExitCode) }
else { Add-Failure 'adapter resolve unknown contract fails closed' 'unexpected exit 0' }

$missingRoot = Join-Path ([IO.Path]::GetTempPath()) ('tbg-no-such-moonwake-' + [guid]::NewGuid().ToString('N'))
$missingRootResult = Invoke-Adapter (@('list', '-MoonWakeRoot', $missingRoot))
if ($missingRootResult.ExitCode -eq 2 -and (($missingRootResult.Err + $missingRootResult.Out) -match 'MOONWAKE_ROOT_NOT_FOUND')) {
    Add-Pass 'adapter missing MoonWake root fails closed with MOONWAKE_ROOT_NOT_FOUND'
} else { Add-Failure 'adapter missing MoonWake root fails closed with MOONWAKE_ROOT_NOT_FOUND' ("exit " + $missingRootResult.ExitCode + " " + $missingRootResult.Err) }

$unknownAction = Invoke-Adapter (@('bogus-action') + $pathArgs)
if ($unknownAction.ExitCode -eq 2 -and (($unknownAction.Err + $unknownAction.Out) -match 'UNKNOWN_ACTION')) { Add-Pass 'adapter unknown action fails closed' }
else { Add-Failure 'adapter unknown action fails closed' ("exit " + $unknownAction.ExitCode) }

$selftestDir = Join-Path $RepoRoot 'artifacts/latest/moonwake-adapters/_selftest'
$stateFile = Join-Path $selftestDir ('selftest-' + [guid]::NewGuid().ToString('N') + '.state.json')
$bogusReceipt = Join-Path $selftestDir ('selftest-' + [guid]::NewGuid().ToString('N') + '.receipt.json')
try {
    if (-not (Test-Path -LiteralPath $selftestDir)) { New-Item -ItemType Directory -Force -Path $selftestDir | Out-Null }
    $startResult = Invoke-Adapter (@('start', 'the-foundry', '-ParentId', 'adapter-selftest', '-State', $stateFile) + $pathArgs)
    if ($startResult.ExitCode -eq 0 -and (Test-Path -LiteralPath $stateFile -PathType Leaf)) { Add-Pass 'adapter start creates a fresh Foundry state' }
    else { Add-Failure 'adapter start creates a fresh Foundry state' ("exit " + $startResult.ExitCode + " " + $startResult.Err) }

    $restartResult = Invoke-Adapter (@('start', 'the-foundry', '-ParentId', 'adapter-selftest', '-State', $stateFile) + $pathArgs)
    if ($restartResult.ExitCode -eq 2 -and (($restartResult.Err + $restartResult.Out) -match 'STATE_ALREADY_EXISTS')) { Add-Pass 'adapter start refuses an existing state file' }
    else { Add-Failure 'adapter start refuses an existing state file' ("exit " + $restartResult.ExitCode) }

    Set-Content -LiteralPath $bogusReceipt -Value '{"stage_id":"meaning-and-sources"}' -Encoding utf8
    $bogusAdvance = Invoke-Adapter (@('advance', 'the-foundry', '-ParentId', 'adapter-selftest', '-Receipt', $bogusReceipt, '-State', $stateFile) + $pathArgs)
    if ($bogusAdvance.ExitCode -ne 0 -and (($bogusAdvance.Err + $bogusAdvance.Out) -match 'FOUNDRY_HOLD')) { Add-Pass 'adapter advance refuses a malformed receipt through Foundry' }
    else { Add-Failure 'adapter advance refuses a malformed receipt through Foundry' ("exit " + $bogusAdvance.ExitCode + " " + $bogusAdvance.Err) }
}
finally {
    foreach ($scratch in @($stateFile, $bogusReceipt)) { if (Test-Path -LiteralPath $scratch) { Remove-Item -LiteralPath $scratch -Force } }
    if (Test-Path -LiteralPath $selftestDir) {
        $remaining = @(Get-ChildItem -LiteralPath $selftestDir -Force)
        if ($remaining.Count -eq 0) { Remove-Item -LiteralPath $selftestDir -Force }
    }
}

$gearValidate = Invoke-Adapter (@('gear', 'validate') + $pathArgs)
if ($gearValidate.ExitCode -eq 0 -and $gearValidate.Out -match 'SOURCE_STRUCTURE_VALID') { Add-Pass 'adapter gear validate passes' }
else { Add-Failure 'adapter gear validate passes' ("exit " + $gearValidate.ExitCode + " " + $gearValidate.Err) }

$routeInput = '{"parent_digest":"' + ('0' * 64) + '","work_id":"adapter-selftest","project_state":"GREENFIELD","history_evidence":"NONE"}'
$gearRoute = Invoke-Adapter (@('gear', 'route', '-InputJson', $routeInput) + $pathArgs)
$gearRouteJson = $null
if ($gearRoute.ExitCode -eq 0) { try { $gearRouteJson = ($gearRoute.Out.Trim() | ConvertFrom-Json -ErrorAction Stop) } catch { } }
if ($gearRoute.ExitCode -eq 0 -and $null -ne $gearRouteJson -and ([string]$gearRouteJson.mode -eq 'SKIP_DEEP_RECOVERY' -or [string]$gearRouteJson.mode -eq 'RECOVER_CONTEXT' -or [string]$gearRouteJson.mode -eq 'REUSE_VERIFIED_CONTEXT')) { Add-Pass 'adapter gear route returns a context mode' ([string]$gearRouteJson.mode) }
else { Add-Failure 'adapter gear route returns JSON' ("exit " + $gearRoute.ExitCode + " " + $gearRoute.Err + " " + $gearRoute.Out) }

$gearBogus = Invoke-Adapter (@('gear', 'bogus') + $pathArgs)
if ($gearBogus.ExitCode -eq 2 -and (($gearBogus.Err + $gearBogus.Out) -match 'INVALID_GEAR_COMMAND')) { Add-Pass 'adapter gear rejects unknown command' }
else { Add-Failure 'adapter gear rejects unknown command' ("exit " + $gearBogus.ExitCode) }

$closersSkillResult = Invoke-Adapter (@('skill', 'the-closers') + $pathArgs)
$closersSkillJson = $null
if ($closersSkillResult.ExitCode -eq 0) { try { $closersSkillJson = $closersSkillResult.Out | ConvertFrom-Json -ErrorAction Stop } catch { } }
if ($null -ne $closersSkillJson -and (([string]$closersSkillJson.path) -eq 'skills/the-closers/SKILL.md') -and ([string]$closersSkillJson.sha256 -match '^[0-9a-f]{64}$')) {
    Add-Pass 'adapter skill the-closers resolves canonical path and sha256' ([string]$closersSkillJson.sha256)
} else { Add-Failure 'adapter skill the-closers resolves canonical path and sha256' $closersSkillResult.Err }

$closersBogus = Invoke-Adapter (@('closers', 'bogus') + $pathArgs)
if ($closersBogus.ExitCode -eq 2 -and (($closersBogus.Err + $closersBogus.Out) -match 'INVALID_CLOSERS_COMMAND')) { Add-Pass 'adapter closers rejects unknown command' }
else { Add-Failure 'adapter closers rejects unknown command' ("exit " + $closersBogus.ExitCode) }

$missingClosersState = Join-Path $RepoRoot 'artifacts/latest/closers/__selftest_missing.json'
$closersMissing = Invoke-Adapter (@('closers', 'current', '-State', $missingClosersState) + $pathArgs)
if ($closersMissing.ExitCode -eq 2 -and (($closersMissing.Err + $closersMissing.Out) -match 'STATE_NOT_FOUND')) { Add-Pass 'adapter closers current fails closed without state' }
else { Add-Failure 'adapter closers current fails closed without state' ("exit " + $closersMissing.ExitCode) }

$closersNoContext = Invoke-Adapter (@('closers', 'start', '-State', $missingClosersState) + $pathArgs)
if ($closersNoContext.ExitCode -eq 2 -and (($closersNoContext.Err + $closersNoContext.Out) -match 'MISSING_CONTEXT')) { Add-Pass 'adapter closers start requires context' }
else { Add-Failure 'adapter closers start requires context' ("exit " + $closersNoContext.ExitCode) }

$closersReviewNoInput = Invoke-Adapter (@('closers', 'review', '-State', $missingClosersState, '-Reason', 'x') + $pathArgs)
if ($closersReviewNoInput.ExitCode -eq 2 -and (($closersReviewNoInput.Err + $closersReviewNoInput.Out) -match 'STATE_NOT_FOUND|MISSING_REVIEW_INPUT')) { Add-Pass 'adapter closers review fails closed without state or input' }
else { Add-Failure 'adapter closers review fails closed without state or input' ("exit " + $closersReviewNoInput.ExitCode) }

if ($closersSkillResult.ExitCode -eq 0 -and $null -ne $closersSkillJson -and -not (Test-Path -LiteralPath $missingClosersState)) { Add-Pass 'adapter closers selftest leaves no scratch state' } else { Add-Failure 'adapter closers selftest leaves no scratch state' }

$mwCommit = ''
if ($null -ne $listJson -and $null -ne $listJson.PSObject.Properties['moonWakeCommit']) { $mwCommit = [string]$listJson.moonWakeCommit }
$result = [ordered]@{
    schema          = 'tbg.moonwake-adapters.result.v1'
    verdict         = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
    pass            = $passes
    failures        = @($failures)
    moonWakeRoot    = if ($null -ne $listJson) { [string]$listJson.moonWakeRoot } else { '' }
    moonWakeCommit  = $mwCommit
    checks          = @($checks)
    checkedUtc      = (Get-Date).ToUniversalTime().ToString('o')
}
$dir = Split-Path -Parent $OutputPath
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[IO.File]::WriteAllText($OutputPath, (($result | ConvertTo-Json -Depth 8) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("{0} ({1} passed, {2} failed)" -f $result.verdict, $passes, $failures.Count)
if ($failures.Count -gt 0) { exit 1 }
exit 0
