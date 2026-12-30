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

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
    Write-Host "PASS: $Message" -ForegroundColor Green
}

$service = 'src/BlacksmithGuild/PlayerKingdom/PlayerKingdomService.cs'
$transport = 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs'
$hotkeys = 'src/BlacksmithGuild/DevTools/DevHotkeyHandler.cs'

Assert-Contains -Path $service -Pattern 'tbg.found_kingdom'
Assert-Contains -Path $service -Pattern 'tbg.operate_as_kingdom'
Assert-Contains -Path $service -Pattern 'CommandLineArgumentFunction("found_kingdom", "tbg")'
Assert-Contains -Path $service -Pattern 'CommandLineArgumentFunction("operate_as_kingdom", "tbg")'
Assert-Contains -Path $service -Pattern 'KingdomManager.CreateKingdom'
Assert-Contains -Path $service -Pattern 'tbg_player_kingdom'
Assert-Contains -Path $service -Pattern 'BlacksmithGuild_PlayerKingdom.json'
Assert-Contains -Path $service -Pattern 'BlacksmithGuild_Kingdom.json'
Assert-Contains -Path $service -Pattern 'CanUseNativeConsoleSurface'
Assert-Contains -Path $service -Pattern 'IsPlayerKingdomCommand'
Assert-Contains -Path $service -Pattern 'TryRunFromArguments'
Assert-Contains -Path $service -Pattern 'alreadyKingdom'
Assert-Contains -Path $service -Pattern 'screenOpened'
Assert-Contains -Path $service -Pattern 'FoundPlayerKingdomCommand'
Assert-Contains -Path $service -Pattern 'OperateAsKingdomCommand'

Assert-Contains -Path $transport -Pattern 'FoundKingdomCommand = PlayerKingdomService.FoundKingdomConsoleCommand'
Assert-Contains -Path $transport -Pattern 'OperateAsKingdomCommand = PlayerKingdomService.OperateAsKingdomConsoleCommand'
Assert-Contains -Path $transport -Pattern 'PlayerKingdomService.IsPlayerKingdomCommand(name)'
Assert-Contains -Path $transport -Pattern 'PlayerKingdomService.TryRunFromArguments(name, arguments'

Assert-Contains -Path $hotkeys -Pattern 'PlayerKingdomService.OperateAsKingdomCommand'
Assert-Contains -Path $hotkeys -Pattern '"Ctrl+Alt+N"'

Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'FoundPlayerKingdom'"
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'OperateAsKingdom'"
Assert-Contains -Path 'README.md' -Pattern 'Ctrl+Alt+N'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'tbg.found_kingdom'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'tbg.operate_as_kingdom'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'Ctrl+Alt+N'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'tbg.found_kingdom'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'tbg.operate_as_kingdom'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'Ctrl+Alt+N'
Assert-Contains -Path 'docs/conventions/player-kingdom.md' -Pattern 'tbg.found_kingdom'
Assert-Contains -Path 'docs/conventions/player-kingdom.md' -Pattern 'tbg.operate_as_kingdom'
Assert-Contains -Path 'docs/conventions/player-kingdom.md' -Pattern 'Ctrl+Alt+N'
Assert-Contains -Path 'docs/conventions/player-kingdom.md' -Pattern 'BlacksmithGuild_PlayerKingdom.json'

$computerUse = Get-Content -LiteralPath (Join-Path $RepoRoot 'scripts/tbg/TbgComputerUse.ps1') -Raw
Assert-True ($computerUse -match 'MapVirtualKey' -and $computerUse -match '0x0008u') 'computer-use keyboard input uses scan codes'

Write-Host 'Player kingdom contract: PASS' -ForegroundColor Green
