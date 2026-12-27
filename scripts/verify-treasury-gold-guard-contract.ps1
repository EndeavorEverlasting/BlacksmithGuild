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
    if (-not (Test-Path -LiteralPath $full)) {
        throw "Missing file: $Path"
    }

    $text = Get-Content -LiteralPath $full -Raw
    if ($text -notmatch [regex]::Escape($Pattern)) {
        throw "Missing '$Label' in $Path"
    }
}

Assert-Contains -Path 'src/BlacksmithGuild/Treasury/GoldDeficitGuardPolicy.cs' -Pattern 'DefaultTargetGold = 1000000'
Assert-Contains -Path 'src/BlacksmithGuild/Treasury/GoldDeficitGuardPolicy.cs' -Pattern 'DefaultDeficitThreshold = 250000'
Assert-Contains -Path 'src/BlacksmithGuild/Treasury/GoldDeficitGuardPolicy.cs' -Pattern 'AnchorInitialized'
Assert-Contains -Path 'src/BlacksmithGuild/Treasury/GoldDeficitGuardService.cs' -Pattern 'BlacksmithGuild_GoldDeficitGuard.json'
Assert-Contains -Path 'src/BlacksmithGuild/Treasury/GoldDeficitGuardService.cs' -Pattern 'BlacksmithGuild_TreasuryGoldGuard.json'
Assert-Contains -Path 'src/BlacksmithGuild/Treasury/GoldDeficitGuardService.cs' -Pattern 'GiveGoldAction.ApplyBetweenCharacters(null, hero'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'PollGoldDeficitGuard'
Assert-Contains -Path 'src/BlacksmithGuild/Behaviors/BlacksmithGuildCampaignBehavior.cs' -Pattern 'BlacksmithGuild_GoldDeficitGuardAnchor'
Assert-Contains -Path 'src/BlacksmithGuild/SubModule.cs' -Pattern 'PollGoldDeficitGuard()'

Add-Type -Path (Join-Path $RepoRoot 'src/BlacksmithGuild/Treasury/GoldDeficitGuardPolicy.cs') -ErrorAction Stop

function Assert-Equal {
    param($Actual, $Expected, [string]$Label)
    if ($Actual -ne $Expected) {
        throw "Gold guard policy failed '$Label': expected $Expected, got $Actual"
    }
}

$settings = New-Object 'BlacksmithGuild.Treasury.GoldDeficitGuardSettings'

$init = [BlacksmithGuild.Treasury.GoldDeficitGuardPolicy]::Evaluate(1050000, -1, $false, $settings)
Assert-Equal $init.AnchorInitialized $true 'initializes anchor'
Assert-Equal $init.Triggered $false 'initial measurement does not trigger'
Assert-Equal $init.NextAnchor 1050000 'measures first gold'

$belowThreshold = [BlacksmithGuild.Treasury.GoldDeficitGuardPolicy]::Evaluate(800001, 1050000, $true, $settings)
Assert-Equal $belowThreshold.Triggered $false 'no trigger below 250k deficit'
Assert-Equal $belowThreshold.NextAnchor 1050000 'keeps high-water anchor'

$trigger = [BlacksmithGuild.Treasury.GoldDeficitGuardPolicy]::Evaluate(800000, 1050000, $true, $settings)
Assert-Equal $trigger.Triggered $true 'triggers at 250k deficit'
Assert-Equal $trigger.GrantGold 200000 'grants only enough to reach 1m'
Assert-Equal $trigger.NextAnchor 1000000 'resets anchor to target after top-up'

$nextCycle = [BlacksmithGuild.Treasury.GoldDeficitGuardPolicy]::Evaluate(750000, 1000000, $true, $settings)
Assert-Equal $nextCycle.Triggered $true 'triggers again from new 1m anchor'
Assert-Equal $nextCycle.GrantGold 250000 'grants 250k after reset'
Assert-Equal $nextCycle.NextAnchor 1000000 'keeps 1m anchor after second top-up'

$aboveTarget = [BlacksmithGuild.Treasury.GoldDeficitGuardPolicy]::Evaluate(1200000, 1500000, $true, $settings)
Assert-Equal $aboveTarget.Triggered $false 'does not grant while already above target'
Assert-Equal $aboveTarget.NextAnchor 1200000 'rebases anchor above target'

$highWater = [BlacksmithGuild.Treasury.GoldDeficitGuardPolicy]::Evaluate(1300000, 1000000, $true, $settings)
Assert-Equal $highWater.Triggered $false 'rising gold does not trigger'
Assert-Equal $highWater.NextAnchor 1300000 'raises high-water anchor'

$disabledSettings = New-Object 'BlacksmithGuild.Treasury.GoldDeficitGuardSettings'
$disabledSettings.Enabled = $false
$disabled = [BlacksmithGuild.Treasury.GoldDeficitGuardPolicy]::Evaluate(500000, 1000000, $true, $disabledSettings)
Assert-Equal $disabled.Triggered $false 'disabled guard does not trigger'

Write-Host 'Treasury gold guard contract: PASS'
