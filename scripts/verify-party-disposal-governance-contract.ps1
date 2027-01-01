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

$doc = 'docs/conventions/party-disposal-governance.md'
Assert-Contains -Path $doc -Pattern 'Town trade first'
Assert-Contains -Path $doc -Pattern 'open the settlement **Trade** menu, preferably with a town'
Assert-Contains -Path $doc -Pattern 'Sell everything the merchant can buy first'
Assert-Contains -Path $doc -Pattern 'Discard fallback'
Assert-Contains -Path $doc -Pattern 'no settlement/trade menu is reachable'
Assert-Contains -Path $doc -Pattern 'Never click the discard-panel Take All double-arrow'
Assert-Contains -Path $doc -Pattern 'inventory animals exceed total party men'
Assert-Contains -Path $doc -Pattern 'Do not add troops to dilute herding'

Assert-Contains -Path 'AGENTS.md' -Pattern 'docs/conventions/party-disposal-governance.md'
Assert-Contains -Path 'AGENTS.md' -Pattern 'Town trade first'
Assert-Contains -Path 'AGENTS.md' -Pattern 'sell everything the merchant can buy before discarding'
Assert-Contains -Path 'AGENTS.md' -Pattern 'never click the discard-panel Take All double-arrow' -Label 'AGENTS Take All prohibition'
Assert-Contains -Path 'AGENTS.md' -Pattern 'scripts/verify-party-disposal-governance-contract.ps1'

Assert-Contains -Path 'docs/conventions/live-game-computer-use.md' -Pattern 'party-disposal-governance.md'
Assert-Contains -Path 'docs/conventions/live-game-computer-use.md' -Pattern 'town-trade-first disposal'

Assert-Contains -Path 'src/BlacksmithGuild/HorseMarket/HerdLedgerService.cs' -Pattern 'town_trade_first_sell_excess_animals'
Assert-Contains -Path 'src/BlacksmithGuild/HorseMarket/HerdLedgerService.cs' -Pattern 'discard_only_unbuyable_remainder_when_no_town_trade'
Assert-Contains -Path 'src/BlacksmithGuild/HorseMarket/HerdLedgerService.cs' -Pattern 'herdPenalty = spareMounts > men' -Label 'accurate herding threshold advisory'
Assert-Contains -Path 'docs/conventions/party-disposal-governance.md' -Pattern 'party-speed-management.md'
Assert-Contains -Path 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs' -Pattern 'sell_at_town_trade_first'
Assert-Contains -Path 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs' -Pattern 'town_trade_first_discard_only_unbuyable_remainder'
Assert-Contains -Path 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs' -Pattern 'Never use the discard-panel Take All double-arrow'
Assert-Contains -Path 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs' -Pattern 'report.CurrentHerdingExcess = Math.Max(0, report.CurrentAnimals - report.MemberCount)' -Label 'party speed plan uses total party men herd target'

Write-Host 'Party disposal governance contract: PASS'
