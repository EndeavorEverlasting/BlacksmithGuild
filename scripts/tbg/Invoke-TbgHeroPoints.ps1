# Grant arbitrary unspent attribute/focus points and/or direct skill levels to the current main hero.
# Default path uses the hidden TBG mod-side backend (no RGL console overlay, no focus steal).
# -ShowConsole explicitly forces the old visible RGL transport for debugging; it closes after the command.
# -ViaInbox writes BlacksmithGuild_PointsGrant.json and sends the TBG GrantProgressionPoints command.
param(
    [ValidateRange(0, 1000000)]
    [int]$AttributePoints = 0,
    [ValidateRange(0, 1000000)]
    [int]$FocusPoints = 0,
    [string[]]$SkillLevels = @(),
    [ValidateRange(0, 1000)]
    [int]$AllSkills = 0,
    [switch]$IncludeCompanions,
    [switch]$ViaInbox,
    [switch]$ShowConsole,
    [switch]$RestoreFocus,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgNativeConsoleTransport.ps1')
$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot

$allSkillIds = @(
    'OneHanded', 'TwoHanded', 'Polearm', 'Bow', 'Crossbow', 'Throwing',
    'Riding', 'Athletics', 'Crafting', 'Scouting', 'Tactics', 'Roguery',
    'Charm', 'Leadership', 'Trade', 'Steward', 'Medicine', 'Engineering'
)

function ConvertTo-CanonicalSkillName {
    param([string]$Name)
    $key = (($Name -replace '[\s_-]', '')).ToLowerInvariant()
    $map = @{
        onehanded = 'OneHanded'; twohanded = 'TwoHanded'; polearm = 'Polearm'; polearms = 'Polearm'
        bow = 'Bow'; crossbow = 'Crossbow'; throwing = 'Throwing'; riding = 'Riding'
        athletics = 'Athletics'; smithing = 'Crafting'; crafting = 'Crafting'
        scouting = 'Scouting'; tactics = 'Tactics'; roguery = 'Roguery'; charm = 'Charm'
        leadership = 'Leadership'; trade = 'Trade'; steward = 'Steward'; medicine = 'Medicine'
        engineering = 'Engineering'
    }
    if ($map.ContainsKey($key)) { return $map[$key] }
    return $Name.Trim()
}

function Get-TbgSkillIdsForAll {
    param([string]$BannerlordRoot)
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($id in $allSkillIds) { $ids.Add($id) | Out-Null }

    $rulesPath = Join-Path $BannerlordRoot 'BlacksmithGuild_CharacterRules.json'
    if (Test-Path -LiteralPath $rulesPath) {
        try {
            $rules = Get-Content -LiteralPath $rulesPath -Raw | ConvertFrom-Json
            foreach ($skill in @($rules.skills)) {
                $id = [string]$skill.id
                if (-not [string]::IsNullOrWhiteSpace($id) -and -not ($ids -contains $id)) {
                    $ids.Add($id) | Out-Null
                }
            }
        }
        catch {
            Write-Host "Could not read skill list from $rulesPath : $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    return @($ids.ToArray())
}

function Assert-TbgNativeConsoleSurface {
    param([string]$BannerlordRoot)

    $statusPath = Join-Path $BannerlordRoot 'BlacksmithGuild_Status.json'
    if (-not (Test-Path -LiteralPath $statusPath)) {
        Write-Host 'Status JSON not found; continuing without console-surface check.' -ForegroundColor Yellow
        return
    }

    try {
        $status = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    }
    catch {
        Write-Host "Could not read status JSON console surface: $($_.Exception.Message)" -ForegroundColor Yellow
        return
    }

    $surface = [string]$status.session.readinessSurface
    if (-not [string]::IsNullOrWhiteSpace($surface) -and $surface -eq 'map_surface') { return }

    $stateName = [string]$status.stateMachine.activeStateName
    $campaignReady = [bool]$status.campaignReady
    $mainHeroReady = [bool]$status.mainHeroReady
    $allowedStates = @('MapState', 'CharacterDeveloperState')
    if ($campaignReady -and $mainHeroReady -and ($allowedStates -contains $stateName)) { return }

    throw "Bannerlord is not on a console-safe campaign screen (state=$stateName, readinessSurface=$surface). Open the campaign map, settlement menu, or Character screen, then rerun. The game stays open; nothing was sent."
}

function Initialize-TbgNativeConsoleType {
    param([string]$RepoRoot)
    $consoleSource = Get-Content -LiteralPath (Join-Path $RepoRoot 'scripts/tbg/TbgNativeConsole.cs') -Raw
    if (-not ([System.Management.Automation.PSTypeName]'TbgTrainerConsole').Type) {
        Add-Type -TypeDefinition $consoleSource -ErrorAction Stop
    }
}

function Focus-TbgGameWindowForReceipt {
    param([string]$RepoRoot)
    Initialize-TbgNativeConsoleType -RepoRoot $RepoRoot
    $focusError = $null
    if (-not [TbgTrainerConsole]::FocusGame([ref]$focusError)) {
        Write-Host "Could not focus Bannerlord for the in-game receipt: $focusError" -ForegroundColor Yellow
        return $false
    }
    return $true
}

$skillTargets = [ordered]@{}
foreach ($entry in $SkillLevels) {
    foreach ($piece in ($entry -split '[,;]')) {
        if ([string]::IsNullOrWhiteSpace($piece)) { continue }
        $match = [regex]::Match($piece, '^\s*([^=:]+?)\s*[=:]\s*(-?\d+)\s*$')
        if (-not $match.Success) {
            throw "Invalid -SkillLevels entry '$piece'. Use Skill=Level, for example: -SkillLevels Steward=25,Trade=300"
        }
        $skill = ConvertTo-CanonicalSkillName -Name $match.Groups[1].Value
        $level = [int]$match.Groups[2].Value
        if ($level -lt 1 -or $level -gt 1000) {
            throw "Skill target for $skill must be 1..1000 (got $level)."
        }
        $skillTargets[$skill] = $level
    }
}

if ($AllSkills -gt 0) {
    foreach ($skill in (Get-TbgSkillIdsForAll -BannerlordRoot $bannerlordRoot)) {
        if (-not $skillTargets.Contains($skill)) { $skillTargets[$skill] = $AllSkills }
    }
}

if ($AttributePoints -le 0 -and $FocusPoints -le 0 -and $skillTargets.Count -eq 0) {
    throw 'Specify -AttributePoints N, -FocusPoints N, -SkillLevels Skill=Level,... and/or -AllSkills N. Example: .\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100 -SkillLevels Steward=25,Trade=300'
}

if ($ViaInbox -and $ShowConsole) {
    throw '-ShowConsole only applies to the native console path; -ViaInbox uses the hidden mod inbox.'
}

if ($IncludeCompanions -and -not $ViaInbox -and $skillTargets.Count -gt 0) {
    throw '-IncludeCompanions on the native console path grants attribute and focus points only. Use -ViaInbox with -IncludeCompanions to also apply skill levels to every companion.'
}

if ($ViaInbox) {
    $grantPath = Join-Path $bannerlordRoot 'BlacksmithGuild_PointsGrant.json'
    $payload = [ordered]@{
        addAttributePoints = $AttributePoints
        addFocusPoints    = $FocusPoints
        skillTargets      = $skillTargets
        includeCompanions = [bool]$IncludeCompanions
    }
    if ($DryRun) {
        Write-Host "DryRun: would write $grantPath"
        $payload | ConvertTo-Json -Depth 5
        Write-Host "DryRun: would run .\forge.ps1 -Command GrantProgressionPoints -Wait"
        exit 0
    }

    Assert-TbgNativeConsoleSurface -BannerlordRoot $bannerlordRoot
    $payload | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $grantPath -Encoding UTF8
    Write-Host "Wrote point grant file: $grantPath (attribute +$AttributePoints, focus +$FocusPoints, skill targets $($skillTargets.Count), includeCompanions=$([bool]$IncludeCompanions))" -ForegroundColor Green
    Write-Host 'Sending GrantProgressionPoints to the running mod file inbox (requires campaign map and a reload with the GrantProgressionPoints command).' -ForegroundColor Cyan
    & (Join-Path $repoRoot 'forge.ps1') -Command GrantProgressionPoints -Wait
    $inboxExit = $LASTEXITCODE
    if ($inboxExit -eq 0 -and -not $RestoreFocus) {
        try {
            $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'progression_inbox_receipt_focus'
            if (Focus-TbgGameWindowForReceipt -RepoRoot $repoRoot) {
                Write-Host 'The in-game receipt is visible in Bannerlord and focus stays on the game. Use -RestoreFocus to return focus to your terminal.' -ForegroundColor Cyan
            }
        }
        catch {
            Write-Host "Skipped receipt focus: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    exit $inboxExit
}

foreach ($skill in $skillTargets.Keys) {
    if ($skillTargets[$skill] -gt 300) {
        throw "Native console set_skill_player caps skills at 300 (requested $skill=$($skillTargets[$skill])). Use -ViaInbox with -SkillLevels $skill=$($skillTargets[$skill]) to set skill levels up to 1000."
    }
}

$commands = New-Object System.Collections.Generic.List[string]
# Hidden TBG backend commands (tbg.*) run in-process and do not need cheat mode.
# Only prepend config.cheat_mode when at least one native campaign command needs it.
if (-not $IncludeCompanions) {
    $commands.Add('config.cheat_mode 1')
}
if ($IncludeCompanions) {
    $commands.Add("tbg.grant_party_points $AttributePoints $FocusPoints")
} else {
    if ($AttributePoints -gt 0) {
        $commands.Add("campaign.add_attribute_points_to_hero $AttributePoints")
    }
    if ($FocusPoints -gt 0) {
        $commands.Add("campaign.add_focus_points_to_hero $FocusPoints")
    }
}
foreach ($skill in $skillTargets.Keys) {
    $commands.Add("campaign.set_skill_player $skill | $($skillTargets[$skill])")
}

if ($DryRun) {
    Write-Host 'DryRun: native commands for the hidden TBG console backend, nothing sent (add -ShowConsole to force the visible RGL console):'
    foreach ($command in $commands) {
        Write-Host "  $command"
    }
    exit 0
}

Assert-TbgNativeConsoleSurface -BannerlordRoot $bannerlordRoot
$null = Wait-TbgOperatorIdleForGameEffect -Purpose 'native_console_progression'
if ($ShowConsole) {
    Initialize-TbgNativeConsoleType -RepoRoot $repoRoot
    $restoreFocus = [bool]$RestoreFocus
    $errorText = $null
    if (-not [TbgTrainerConsole]::SendCommands([string[]]$commands.ToArray(), $restoreFocus, [ref]$errorText)) {
        throw $errorText
    }

    Write-Host "Sent TBG console transport commands to Bannerlord: attribute +$AttributePoints, focus +$FocusPoints, skill targets $($skillTargets.Count), companions=$([bool]$IncludeCompanions)." -ForegroundColor Green
    Write-Host 'Explicit -ShowConsole: the RGL console overlay was closed after the command. Receipts stay on the TBG console and in-game feed; the game stays open on its normal screen.' -ForegroundColor Cyan
    exit 0
}

$result = Send-TbgNativeConsoleBackend -Commands ([string[]]$commands.ToArray()) -Source 'Invoke-TbgHeroPoints.ps1' -BannerlordRoot $bannerlordRoot -RepoRoot $repoRoot
Write-Host "Sent $($result.executedCount) command(s) through the hidden TBG console backend: attribute +$AttributePoints, focus +$FocusPoints, skill targets $($skillTargets.Count), companions=$([bool]$IncludeCompanions)." -ForegroundColor Green
Write-Host 'No RGL console overlay opened; focus was not stolen. Receipts stay on the TBG console and in-game feed; the game stays open on its normal screen.' -ForegroundColor Cyan
