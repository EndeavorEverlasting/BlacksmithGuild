#!/usr/bin/env pwsh
# Focused synthetic-window fixture test for scripts/tbg/TbgLauncherDialogs.ps1.
# Spawns a local WinForms window that imitates each known Bannerlord launcher dialog, then
# proves the deterministic responder detects and clears it in code within the 2000 ms SLA.
[CmdletBinding()]
param(
    [ValidateSet('', 'CAUTION', 'MODULE_MISMATCH', 'SAFE_MODE', 'CRASH_REPORTER')][string]$FixtureKind = '',
    [string]$ReadyFile = '',
    [string]$OutputPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

if ($FixtureKind -ne '') {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $text = switch ($FixtureKind) {
        'CRASH_REPORTER' { 'Bannerlord has crashed\r\n\r\nCrash Reporter' }
        'SAFE_MODE' { 'Safe Mode\r\n\r\nThe game did not exit correctly.' }
        'MODULE_MISMATCH' { 'Module Mismatch\r\n\r\nThe game has different modules.' }
        'CAUTION' { 'CAUTION\r\n\r\nThe Blacksmith Guild depends on Native(v1.4.6.0), current version is Native(v1.5.7.25802). Are you sure?' }
    }
    $buttonText = switch ($FixtureKind) {
        'CRASH_REPORTER' { 'No' }
        'SAFE_MODE' { 'No' }
        'MODULE_MISMATCH' { 'Yes' }
        'CAUTION' { 'Confirm' }
    }
    # Test scaffolding only: keep the fixture completely off the operator desktop. It must never
    # appear over the running game or look like a product dialog.
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'TBG-DIALOG-FIXTURE'
    $form.FormBorderStyle = 'None'
    $form.ClientSize = New-Object System.Drawing.Size(640, 360)
    $form.StartPosition = 'Manual'
    $form.Location = New-Object System.Drawing.Point(-32000, -32000)
    $form.ShowInTaskbar = $false
    $form.TopMost = $false
    $label = New-Object System.Windows.Forms.Label
    $label.Name = 'DialogHeading'
    $label.Text = switch ($FixtureKind) {
        'CRASH_REPORTER' { 'Crash Reporter' }
        'SAFE_MODE' { 'Safe Mode' }
        'MODULE_MISMATCH' { 'Module Mismatch' }
        'CAUTION' { 'CAUTION' }
    }
    $label.Left = 30; $label.Top = 30; $label.Width = 580; $label.Height = 120
    $body = New-Object System.Windows.Forms.Label
    $body.Name = 'DialogBody'
    $body.Text = $text
    $body.Left = 30; $body.Top = 140; $body.Width = 580; $body.Height = 120
    $button = New-Object System.Windows.Forms.Button
    $button.Name = 'DialogButton'
    $button.Text = $buttonText
    $button.Left = 500; $button.Top = 300; $button.Width = 100; $button.Height = 32
    $button.Add_Click({
        param($sender, $eventArgs)
        $sender.FindForm().Close()
    })
    $form.Controls.AddRange(@($label, $body, $button))
    $form.Add_Shown({
        if (-not [string]::IsNullOrWhiteSpace($ReadyFile)) {
            [IO.File]::WriteAllText($ReadyFile, 'ready', (New-Object System.Text.UTF8Encoding($false)))
        }
    })
    [void]$form.ShowDialog()
    exit 0
}

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $repoRoot 'artifacts/latest/strangler-decision-taxonomy/launcher-dialogs-fixture.result.json'
} elseif (-not [IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath = Join-Path $repoRoot $OutputPath
}

. (Join-Path $PSScriptRoot 'TbgLauncherDialogs.ps1')

$expectedRule = @{
    CRASH_REPORTER  = 'TBG-BOOT-04'
    SAFE_MODE       = 'TBG-BOOT-05'
    MODULE_MISMATCH = 'TBG-BOOT-06'
    CAUTION         = 'TBG-BOOT-07'
}
$results = [System.Collections.Generic.List[object]]::new()
$failures = [System.Collections.Generic.List[string]]::new()
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("tbg-dialog-fixture-{0}-{1}" -f $PID, ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null

foreach ($kind in @('CAUTION', 'MODULE_MISMATCH', 'SAFE_MODE', 'CRASH_REPORTER')) {
    $ready = Join-Path $tempRoot ("ready-{0}.flag" -f $kind)
    $proc = $null
    try {
        $proc = Start-Process -FilePath 'pwsh' -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath,
            '-FixtureKind', $kind, '-ReadyFile', $ready
        ) -PassThru
        $waitUntil = (Get-Date).AddSeconds(15)
        while (-not (Test-Path -LiteralPath $ready) -and (Get-Date) -lt $waitUntil) { Start-Sleep -Milliseconds 50 }
        if (-not (Test-Path -LiteralPath $ready)) { throw "fixture $kind did not become ready" }
        $response = Invoke-TbgLauncherDialogResponse -TargetPid $proc.Id -Hwnd 0
        $ok = ($response.detected -eq $true) -and ($response.kind -eq $kind) -and ($response.ruleId -eq $expectedRule[$kind]) -and
              ($response.clicked -eq $true) -and ($response.cleared -eq $true) -and ([long]$response.elapsedMs -le 2000)
        if (-not $ok) { $failures.Add("$kind not cleared within SLA: $($response | ConvertTo-Json -Compress)") | Out-Null }
        $results.Add([ordered]@{
            kind = $kind; ruleId = $response.ruleId; click = $response.click; clicked = $response.clicked;
            cleared = $response.cleared; elapsedMs = $response.elapsedMs; method = $response.method; pass = $ok
        }) | Out-Null
        Write-Host ("{0}: kind={1} ruleId={2} click={3} cleared={4} elapsedMs={5} method={6}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $kind, $response.ruleId, $response.click, $response.cleared, $response.elapsedMs, $response.method)
    }
    catch {
        $failures.Add("$kind fixture error: $($_.Exception.Message)") | Out-Null
        Write-Host "FAIL: $kind fixture error: $($_.Exception.Message)" -ForegroundColor Red
    }
    finally {
        if ($null -ne $proc -and -not $proc.HasExited) {
            try { if ($proc.CloseMainWindow()) { [void]$proc.WaitForExit(2000) } } catch { }
            try { if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } } catch { }
        }
    }
}

try { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue } catch { }
$verdict = if ($failures.Count -eq 0 -and $results.Count -eq 4) { 'PASS' } else { 'FAIL' }
$obj = [ordered]@{
    schema = 'tbg.launcher-dialogs-fixture.result.v1'
    verdict = $verdict
    slaMs = 2000
    fixtureCount = $results.Count
    results = @($results)
    failures = @($failures)
    proofCeiling = 'SYNTHETIC_WINDOW_FIXTURE_NOT_LIVE_LAUNCHER'
    checkedUtc = (Get-Date).ToUniversalTime().ToString('o')
}
$dir = Split-Path -Parent $OutputPath
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[IO.File]::WriteAllText($OutputPath, (($obj | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("launcher-dialogs-fixture: {0} ({1}/4 cleared in code <= 2000 ms)" -f $verdict, $results.Count)
if ($verdict -ne 'PASS') { exit 1 }
exit 0
