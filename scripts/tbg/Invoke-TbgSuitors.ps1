# TBG suitors: read-only suitor list with where each suitor is, trait levels,
# skills and clan risk. Sends AnalyzeMarriageCandidates to the running mod inbox
# and prints the top matches from BlacksmithGuild_MarriageCandidates.json.
# Never moves the party, never writes a save.
param(
    [int]$Top = 10,
    [switch]$RestoreFocus
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$reportFileName = 'BlacksmithGuild_MarriageCandidates.json'

function Get-SuitorsStatus {
    $candidates = @(
        (Join-Path $bannerlordRoot 'BlacksmithGuild_Status.json'),
        (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_Status.json')
    )
    $statusPath = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { Get-Item -LiteralPath $_ } | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
    if (-not $statusPath) {
        throw 'BlacksmithGuild_Status.json not found. Start Bannerlord and load a campaign.'
    }
    try {
        return Get-Content -LiteralPath $statusPath.FullName -Raw | ConvertFrom-Json
    }
    catch {
        throw "Could not read Bannerlord status JSON: $($_.Exception.Message)"
    }
}

function Get-SuitorsReportPath {
    $candidates = @(
        (Join-Path $bannerlordRoot $reportFileName),
        (Join-Path (Get-BannerlordDocsRoot) $reportFileName)
    )
    $found = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { Get-Item -LiteralPath $_ }
    return ($found | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1)
}

function Get-Prop {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
    return $prop.Value
}

function Format-Signed {
    param([int]$Value)
    if ($Value -gt 0) { return "+$Value" }
    return "$Value"
}

function Show-Suitors {
    param([string]$ReportPath)

    try {
        $report = Get-Content -LiteralPath $ReportPath -Raw | ConvertFrom-Json
    }
    catch {
        Write-Host "Could not read the suitor report: $($_.Exception.Message)" -ForegroundColor Yellow
        return
    }

    $candidates = @($report.candidates)
    $alive = Get-Prop $report 'aliveHeroCount' '?'
    $eligible = Get-Prop $report 'eligibleHeroCount' '?'
    $count = $candidates.Count

    Write-Host ''
    Write-Host ("=== TBG SUITORS: showing top {0} of {1} (alive heroes scanned: {2}, eligible: {3}) ===" -f [Math]::Min($Top, $count), $count, $alive, $eligible) -ForegroundColor Cyan
    Write-Host ("Generated: {0}" -f (Get-Prop $report 'generatedUtc' '?'))
    Write-Host ("Verdict: {0}" -f (Get-Prop $report 'verdict' ''))
    $hasNewFields = ($count -eq 0) -or ($candidates[0].PSObject.Properties.Name -contains 'location') -or ($candidates[0].PSObject.Properties.Name -contains 'traits')
    if (-not $hasNewFields) {
        Write-Host 'Note: the running mod build is old and does not report location, traits or skills yet. The staged build adds them after reload.' -ForegroundColor Yellow
    }

    $rank = 0
    foreach ($c in @($candidates | Select-Object -First $Top)) {
        $rank++
        $name = Get-Prop $c 'candidate' '?'
        $clan = Get-Prop $c 'clan' 'no clan'
        $culture = Get-Prop $c 'culture' '?'
        $role = Get-Prop $c 'clanRole' ''
        $age = Get-Prop $c 'age' $null
        $location = Get-Prop $c 'location' ''
        $settlement = Get-Prop $c 'settlement' ''
        $where = if ($location) { $location } elseif ($settlement) { $settlement } else { 'unknown location' }
        $distance = Get-Prop $c 'distance' $null
        $route = Get-Prop $c 'routeSafety' '?'
        $relation = Get-Prop $c 'relation' $null
        $atWar = Get-Prop $c 'atWarWithPlayerFaction' $null
        $traits = Get-Prop $c 'traits' $null
        $good = Get-Prop $c 'goodTraitCount' $null
        $strengthened = Get-Prop $c 'strengthenedTraitCount' $null
        $bad = Get-Prop $c 'badTraitCount' $null
        $skillAvg = Get-Prop $c 'skillAverage' $null
        $topSkills = Get-Prop $c 'topSkills' ''
        $skillTopCount = Get-Prop $c 'skillTopCount' $null
        $risk = Get-Prop $c 'clanRisk' 'Unknown'
        $riskReasons = @(Get-Prop $c 'clanRiskReasons' @())
        $reasons = @(Get-Prop $c 'reasons' @())
        $score = Get-Prop $c 'score' 0

        Write-Host ''
        Write-Host ("#{0} {1} - {2} ({3}){4}" -f $rank, $name, $clan, $culture, $(if ($role) { ", $role" } else { '' })) -ForegroundColor White
        $distText = if ($null -ne $distance) { '{0:0.0} map units away' -f [double]$distance } else { 'distance unknown' }
        $relText = if ($null -ne $relation) { "relation $relation" } else { 'relation unknown' }
        $warText = if ($null -eq $atWar) { 'war unknown' } elseif ($atWar) { 'AT WAR with your faction' } else { 'not at war with you' }
        Write-Host ("   Where:     {0} ({1}); route {2}; {3}; {4}{5}" -f $where, $distText, $route, $relText, $warText, $(if ($null -ne $age) { "; age $age" } else { '' }))
        if ($traits) {
            $order = @('Valor', 'Mercy', 'Honor', 'Generosity', 'Calculating')
            $parts = @()
            foreach ($key in $order) {
                $v = Get-Prop $traits $key $null
                if ($null -ne $v) { $parts += ("{0} {1}" -f $key, (Format-Signed ([int]$v))) }
            }
            $traitText = if ($parts.Count -gt 0) { $parts -join '  ' } else { 'no traits read' }
            Write-Host ("   Traits:    {0}  (good {1}, strengthened +2: {2}, bad: {3})" -f $traitText, $good, $strengthened, $bad)
        }
        else {
            Write-Host '   Traits:    not reported by this mod build'
        }
        if ($null -ne $skillAvg) {
            Write-Host ("   Skills:    avg {0:0}; top {1}{2}" -f [double]$skillAvg, $topSkills, $(if ($null -ne $skillTopCount) { "; $skillTopCount at 200+" } else { '' }))
        }
        else {
            Write-Host '   Skills:    not reported by this mod build'
        }
        $riskLine = if ($riskReasons.Count -gt 0) { "{0} ({1})" -f $risk, ($riskReasons -join '; ') } else { "$risk" }
        Write-Host ("   Clan risk: {0}" -f $riskLine)
        $scoreText = if ($score -is [string]) { $score } else { '{0:0.0}' -f [double]$score }
        $reasonText = if ($reasons.Count -gt 0) { ' - ' + ($reasons -join '; ') } else { '' }
        Write-Host ("   Score:     {0}{1}" -f $scoreText, $reasonText)
    }

    Write-Host ''
    Write-Host ("Suitor list data: {0}" -f $ReportPath) -ForegroundColor Cyan
    Write-Host 'Read-only advice: the mod did not move your party, start courtship, or write a save.' -ForegroundColor DarkGray
}

$status = Get-SuitorsStatus
$sessionReady = Get-Prop $status 'campaignReady' $false
if (-not $sessionReady) {
    $session = Get-Prop $status 'session' $null
    if ($session) { $sessionReady = [bool](Get-Prop $session 'mapReady' $false) }
}
if (-not $sessionReady) {
    Write-Host 'Bannerlord is not on the campaign map with a loaded save. Load the campaign, then rerun. Nothing was sent.' -ForegroundColor Yellow
    exit 1
}

$null = Wait-TbgOperatorIdleForGameEffect -Purpose 'suitors_inbox'
$before = Get-SuitorsReportPath
$beforeWriteUtc = if ($before) { $before.LastWriteTimeUtc } else { [datetime]::MinValue }
Write-Host 'Sending AnalyzeMarriageCandidates to the running mod file inbox. The game stays open.' -ForegroundColor Cyan
& (Join-Path $repoRoot 'forge.ps1') -Command 'AnalyzeMarriageCandidates' -Wait
$exitCode = $LASTEXITCODE
if ($exitCode -eq 0) {
    $after = Get-SuitorsReportPath
    if (-not $after -or $after.LastWriteTimeUtc -le $beforeWriteUtc) {
        Write-Host 'No fresh suitor report was written. The game may be on a non-map screen or the mod inbox did not poll; the old report was not used.' -ForegroundColor Yellow
        exit 1
    }
    Show-Suitors -ReportPath $after.FullName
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
