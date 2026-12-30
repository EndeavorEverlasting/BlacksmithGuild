# Hidden mod-side native console transport (default). Writes the request payload and
# asks the running Blacksmith Guild mod to call Bannerlord's command dispatcher directly.
# It never opens, focuses, or leaves visible the RGL Command line console.
function Send-TbgNativeConsoleBackend {
    param(
        [Parameter(Mandatory = $true)][string[]]$Commands,
        [string]$Source = 'TBG console',
        [Parameter(Mandatory = $true)][string]$BannerlordRoot,
        [Parameter(Mandatory = $true)][string]$RepoRoot,
        [int]$TimeoutSec = 60,
        [int]$ResultGraceSec = 15
    )

    if ($null -eq $Commands -or $Commands.Count -eq 0) {
        throw 'Hidden TBG console backend needs at least one command.'
    }

    $requestPath = Join-Path $BannerlordRoot 'BlacksmithGuild_NativeConsole.json'
    $resultPath = Join-Path $BannerlordRoot 'BlacksmithGuild_NativeConsoleResult.json'
    $reloadHint = "Reload needed: save the game, close Bannerlord, run ForgeContinue.cmd to load the latest mod build, then retry. The helper opened no RGL console and left the game running."

    if (Test-Path -LiteralPath $resultPath -PathType Leaf) {
        Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue
    }
    $requestStartedUtc = [DateTime]::UtcNow

    $payload = [ordered]@{
        schemaVersion = 1
        source        = $Source
        commands      = [string[]]$Commands
    }
    $payload | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $requestPath -Encoding UTF8

    $forgeOutput = & (Join-Path $RepoRoot 'forge.ps1') -Command RunNativeConsoleCommands -Wait -TimeoutSec $TimeoutSec *>&1 | Out-String
    $forgeExit = $LASTEXITCODE
    $forgeText = (($forgeOutput -replace '\s+', ' ').Trim())
    if ($forgeText.Length -gt 240) { $forgeText = $forgeText.Substring(0, 240) + '...' }

    function Read-TbgConsoleResultFresh {
        if (-not (Test-Path -LiteralPath $resultPath -PathType Leaf)) { return $null }
        try {
            $candidate = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
        }
        catch {
            return $null
        }
        $generatedRaw = [string]$candidate.generatedUtc
        if (-not [string]::IsNullOrWhiteSpace($generatedRaw)) {
            try {
                $generated = [datetimeoffset]::Parse($generatedRaw).UtcDateTime
                if ($generated -lt $requestStartedUtc.AddSeconds(-2)) { return $null }
            }
            catch { return $null }
        }
        return $candidate
    }

    $result = Read-TbgConsoleResultFresh
    if ($null -eq $result) {
        # The game can process the request during a map/menu transition after the Forge wait ends.
        # Poll for the real result file instead of treating that wait as a false timeout.
        $resultDeadline = [DateTime]::UtcNow.AddSeconds([Math]::Max(0, $ResultGraceSec))
        while ($null -eq $result -and [DateTime]::UtcNow -lt $resultDeadline) {
            Start-Sleep -Milliseconds 250
            $result = Read-TbgConsoleResultFresh
        }
    }

    if ($null -eq $result) {
        throw "Hidden TBG console backend result was not written within $TimeoutSec seconds (plus ${ResultGraceSec}s grace). The request may still be pending; no command result was read. The game stays open. $reloadHint"
    }

    if ($null -ne $result) {
        if ([string]$result.status -eq 'Ok') {
            return $result
        }

        $detail = [string]$result.detail
        if ([string]::IsNullOrWhiteSpace($detail)) { $detail = 'backend command failed without detail' }
        if ($detail -match 'console_surface_blocked|Hidden console backend blocked') {
            throw "Bannerlord is not on a console-safe screen for the hidden TBG console backend: $detail. Open the campaign map, settlement menu, or Character screen and retry. The game stays open; nothing was sent."
        }
        throw "Hidden TBG console backend failed: $detail"
    }

    if ($forgeText -match 'Timeout waiting for command') {
        throw "Hidden TBG console backend reload needed: the running mod did not answer within $TimeoutSec seconds (timeout). The running mod may be older than this build, or its inbox is not polling on this screen. $reloadHint"
    }

    if ($forgeText -match 'ack result:\s*Unknown') {
        throw "Hidden TBG console backend reload needed: the running mod does not recognize RunNativeConsoleCommands. $reloadHint"
    }

    if ($forgeExit -ne 0) {
        $reason = if ($forgeText) { " Forge output: $forgeText" } else { '' }
        throw "Hidden TBG console backend reload needed: command did not complete (exit $forgeExit).$reason $reloadHint"
    }

    throw "Hidden TBG console backend reload needed: the running mod returned no result file. $reloadHint"
}
