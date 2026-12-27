# Hidden mod-side native console transport (default). Writes the request payload and
# asks the running Blacksmith Guild mod to call Bannerlord's command dispatcher directly.
# It never opens, focuses, or leaves visible the RGL Command line console.
function Send-TbgNativeConsoleBackend {
    param(
        [Parameter(Mandatory = $true)][string[]]$Commands,
        [string]$Source = 'TBG console',
        [Parameter(Mandatory = $true)][string]$BannerlordRoot,
        [Parameter(Mandatory = $true)][string]$RepoRoot
    )

    if ($null -eq $Commands -or $Commands.Count -eq 0) {
        throw 'Hidden TBG console backend needs at least one command.'
    }

    $requestPath = Join-Path $BannerlordRoot 'BlacksmithGuild_NativeConsole.json'
    $resultPath = Join-Path $BannerlordRoot 'BlacksmithGuild_NativeConsoleResult.json'

    if (Test-Path -LiteralPath $resultPath -PathType Leaf) {
        Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue
    }

    $payload = [ordered]@{
        schemaVersion = 1
        source        = $Source
        commands      = [string[]]$Commands
        showConsole   = $false
        updatedAtUtc  = (Get-Date).ToUniversalTime().ToString('o')
    }
    $payload | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $requestPath -Encoding UTF8

    & (Join-Path $RepoRoot 'forge.ps1') -Command RunNativeConsoleCommands -Wait
    $forgeExit = $LASTEXITCODE
    if ($forgeExit -ne 0) {
        throw "Hidden TBG console backend command failed with exit code $forgeExit. No RGL console was opened; the game stays open."
    }

    if (-not (Test-Path -LiteralPath $resultPath -PathType Leaf)) {
        throw 'Hidden TBG console backend did not write a result. The running mod may be older than this build. Close Bannerlord, run ForgeContinue.cmd, then retry. No RGL console was opened.'
    }

    try {
        $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
    }
    catch {
        throw "Hidden TBG console backend result could not be read: $($_.Exception.Message)"
    }

    if ([string]$result.status -ne 'Ok') {
        $detail = [string]$result.detail
        if ([string]::IsNullOrWhiteSpace($detail)) { $detail = 'backend command failed without detail' }
        throw "Hidden TBG console backend failed: $detail"
    }

    return $result
}
