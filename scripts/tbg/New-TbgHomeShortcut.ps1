# Creates (or refreshes) a desktop shortcut that opens TBG Home for the Blacksmith Guild mod.
param(
    [string]$ShortcutName = 'TBG Home.lnk'
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$target = Join-Path $repoRoot 'TbgHome.cmd'
if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
    throw "TbgHome.cmd was not found at $target"
}
$desktop = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) {
    throw 'Could not find the Windows Desktop folder.'
}
$shortcutPath = Join-Path $desktop $ShortcutName
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $target
$shortcut.WorkingDirectory = $repoRoot
$shortcut.WindowStyle = 7
$shortcut.Description = 'Open TBG Home for the Blacksmith Guild mod (settings, live status, audio output toggle)'
$shortcut.IconLocation = 'C:\Windows\System32\shell32.dll,21'
$shortcut.Save()
Write-Output "Desktop shortcut ready: $shortcutPath -> $target"
