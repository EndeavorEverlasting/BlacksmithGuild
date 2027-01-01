# Creates (or refreshes) a desktop shortcut that builds and loads the latest mod DLL.
# The shortcut runs the registered ForgeReload.cmd entry point with -Shortcut so no
# command prompt pause is needed. It still follows the normal reload gates and reports.
param(
    [string]$ShortcutName = 'TBG Load Latest DLL.lnk'
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$target = Join-Path $repoRoot 'ForgeReload.cmd'
if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
    throw "ForgeReload.cmd was not found at $target"
}
$desktop = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) {
    throw 'Could not find the Windows Desktop folder.'
}
$shortcutPath = Join-Path $desktop $ShortcutName
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $target
$shortcut.Arguments = '-Shortcut'
$shortcut.WorkingDirectory = $repoRoot
$shortcut.WindowStyle = 1
$shortcut.Description = 'Save, close, build and load the latest BlacksmithGuild DLL, then relaunch the game'
$shortcut.IconLocation = 'C:\Windows\System32\shell32.dll,21'
$shortcut.Save()
Write-Output "Desktop shortcut ready: $shortcutPath -> $target -Shortcut"
