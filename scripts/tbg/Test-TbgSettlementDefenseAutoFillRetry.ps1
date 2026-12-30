# Focused test for the settlement-defense watcher retry state machine.
# Tests the same state functions used by Invoke-TbgSettlementDefenseAutoFill.ps1.
$ErrorActionPreference = 'Stop'
$watcherPath = Join-Path $PSScriptRoot 'Invoke-TbgSettlementDefenseAutoFill.ps1'
. $watcherPath -StateLogicOnly

$script:Passed = 0
$script:Failed = 0

function Assert-Equal {
    param(
        [Parameter(Mandatory = $false)]$Actual,
        [Parameter(Mandatory = $false)]$Expected,
        [Parameter(Mandatory = $true)][string]$Message
    )
    if ($Actual -eq $Expected) {
        $script:Passed++
        Write-Host "PASS: $Message"
    }
    else {
        $script:Failed++
        Write-Host "FAIL: $Message (expected '$Expected', got '$Actual')"
    }
}

$t0 = [datetime]'2026-01-01T00:00:00Z'
$mapSig = 'MapState|||map_surface'
$townSig = 'MapState|||town|settlement_menu'

# 1. Initial safe screen triggers the post-reload fill.
$state = New-TbgAutoRetryState
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0
Assert-Equal $trigger 'post-reload-initial' 'initial safe screen triggers post-reload fill'
Set-TbgAutoTriggerSuccess -State $state -Signature $mapSig -NowUtc $t0

# 2. Same safe screen does not retry after success.
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(5)
Assert-Equal $trigger '' 'same safe screen does not retry after success'

# 3. Entering the keep/encounter menu arms a retry, and leaving it retries once the interval passes.
[void](Get-TbgAutoTriggerDecision -Safety 'unsafe_menu_encounter' -Signature '' -State $state -NowUtc $t0.AddSeconds(6))
Assert-Equal $state.sawUnsafeSinceRun $true 'keep/encounter menu arms retry'
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(10)
Assert-Equal $trigger '' 'retry waits for minimum command interval'
Assert-Equal $state.pendingTrigger 'returned-to-safe-after-unsafe' 'pending retry is retained during interval wait'
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(20)
Assert-Equal $trigger 'returned-to-safe-after-unsafe' 'leaving keep menu triggers retry after interval'
Set-TbgAutoTriggerSuccess -State $state -Signature $mapSig -NowUtc $t0.AddSeconds(20)

# 4. Failed attempt does not retry immediately on the same safe screen, then retries after a stale keep status clears.
$state = New-TbgAutoRetryState
Set-TbgAutoTriggerSuccess -State $state -Signature $mapSig -NowUtc $t0
Set-TbgAutoTriggerFailure -State $state -Signature $mapSig -NowUtc $t0.AddSeconds(30)
Assert-Equal $state.failedSinceSuccess $true 'failed attempt is remembered'
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(31)
Assert-Equal $trigger '' 'failed attempt does not retry immediately on same safe screen'
[void](Get-TbgAutoTriggerDecision -Safety 'status_stale_45s' -Signature '' -State $state -NowUtc $t0.AddSeconds(32))
Assert-Equal $state.sawUnsafeSinceRun $true 'stale keep status arms retry'
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(50)
Assert-Equal $trigger 'returned-to-safe-after-unsafe' 'retry after stale keep status clears'

# 5. Failed attempt retries when the safe surface signature changes without a seen unsafe state.
$state = New-TbgAutoRetryState
Set-TbgAutoTriggerSuccess -State $state -Signature $mapSig -NowUtc $t0
Set-TbgAutoTriggerFailure -State $state -Signature $mapSig -NowUtc $t0.AddSeconds(30)
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $townSig -State $state -NowUtc $t0.AddSeconds(50)
Assert-Equal $trigger 'left-keep-menu-after-failure' 'safe surface change after failure triggers retry'

# 6. Failed attempt retries on fallback recheck when the safe signature stays the same.
$state = New-TbgAutoRetryState
Set-TbgAutoTriggerSuccess -State $state -Signature $mapSig -NowUtc $t0
Set-TbgAutoTriggerFailure -State $state -Signature $mapSig -NowUtc $t0.AddSeconds(30)
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(50)
Assert-Equal $trigger '' 'same safe signature waits for fallback recheck'
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(210)
Assert-Equal $trigger 'periodic-recheck' 'fallback recheck triggers after interval from last attempt'

# 7. Transient idle/unreadable states do not arm a retry.
$state = New-TbgAutoRetryState
Set-TbgAutoTriggerSuccess -State $state -Signature $mapSig -NowUtc $t0
[void](Get-TbgAutoTriggerDecision -Safety 'operator_idle_1200ms' -Signature '' -State $state -NowUtc $t0.AddSeconds(5))
Assert-Equal $state.sawUnsafeSinceRun $false 'operator idle does not arm retry'
[void](Get-TbgAutoTriggerDecision -Safety 'status_unreadable' -Signature '' -State $state -NowUtc $t0.AddSeconds(6))
Assert-Equal $state.sawUnsafeSinceRun $false 'unreadable status does not arm retry'
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(20)
Assert-Equal $trigger '' 'transient states do not cause a same-screen retry'

# 8. A retry armed before the initial fill still keeps the initial trigger.
$state = New-TbgAutoRetryState
[void](Get-TbgAutoTriggerDecision -Safety 'battle_or_mission_active' -Signature '' -State $state -NowUtc $t0)
$trigger = Get-TbgAutoTriggerDecision -Safety 'ready' -Signature $mapSig -State $state -NowUtc $t0.AddSeconds(20)
Assert-Equal $trigger 'post-reload-initial' 'initial fill runs when first safe screen returns'

if ($script:Failed -gt 0) {
    throw "$($script:Failed) watcher retry state assertion(s) failed"
}

Write-Host "ALL WATCHER RETRY STATE CHECKS PASSED ($($script:Passed) passed)" -ForegroundColor Green
