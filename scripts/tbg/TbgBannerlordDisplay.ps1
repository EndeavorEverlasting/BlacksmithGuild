# Leftmost-display coexistence governance (all lifecycles).
# Bannerlord lives on the leftmost display while another app or game (for example The Sims 4)
# is active on the other display. The game never needs OS focus for background mod work, and
# moving it to the leftmost display never activates it when it is not the foreground window.
#
# Functions:
#   Get-TbgDisplayTopology                 - all monitor rects and the leftmost display
#   Get-TbgBannerlordGameWindow            - the live Bannerlord game window (Bannerlord process
#                                            or the hosted launcher window with 'Singleplayer PID')
#   Set-TbgBannerlordWindowOnLeftmostScreen - place the game window on the leftmost display
#   Test-TbgBannerlordOnLeftmostDisplay    - read-only check used by probes and validators
$script:TbgDisplayAllowedProcesses = @('Bannerlord', 'TaleWorlds.MountAndBlade.Launcher', 'TaleWorlds.MountAndBlade', 'MountAndBlade')

if (-not ('TbgDisplayNative' -as [type])) {
    $tbgDisplaySource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class TbgDisplayNative
{
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
    public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

    [DllImport("user32.dll")] public static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);
    [DllImport("user32.dll")] public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder text, int maxCount);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    public static List<IntPtr> EnumTopLevelWindows()
    {
        var result = new List<IntPtr>();
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam) { result.Add(hWnd); return true; }, IntPtr.Zero);
        return result;
    }

    public static string ReadWindowTitle(IntPtr hWnd)
    {
        try
        {
            int len = GetWindowTextLength(hWnd);
            if (len <= 0) { return string.Empty; }
            var sb = new StringBuilder(len + 2);
            GetWindowText(hWnd, sb, sb.Capacity);
            return sb.ToString();
        }
        catch { return string.Empty; }
    }

    public static string ReadClassName(IntPtr hWnd)
    {
        try
        {
            var sb = new StringBuilder(256);
            GetClassName(hWnd, sb, sb.Capacity);
            return sb.ToString();
        }
        catch { return string.Empty; }
    }

    public static bool ForceForeground(IntPtr hWnd)
    {
        try
        {
            if (hWnd == IntPtr.Zero) { return false; }
            IntPtr fg = GetForegroundWindow();
            uint fgPid = 0;
            uint curTid = GetCurrentThreadId();
            uint fgTid = fg == IntPtr.Zero ? 0 : GetWindowThreadProcessId(fg, out fgPid);
            if (fgTid != 0 && fgTid != curTid) { AttachThreadInput(curTid, fgTid, true); }
            bool ok = SetForegroundWindow(hWnd);
            if (!ok) { ok = BringWindowToTop(hWnd); }
            if (fgTid != 0 && fgTid != curTid) { AttachThreadInput(curTid, fgTid, false); }
            return ok;
        }
        catch { return false; }
    }
}
'@
    Add-Type -TypeDefinition $tbgDisplaySource -Language CSharp -ErrorAction Stop | Out-Null
}

function Get-TbgDisplayTopology {
    $monitors = New-Object System.Collections.ArrayList
    $callback = [TbgDisplayNative+MonitorEnumProc] {
        param($hMonitor, $hdc, [ref]$lprcMonitor, $data)
        $info = New-Object 'TbgDisplayNative+MONITORINFO'
        $info.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf([type]'TbgDisplayNative+MONITORINFO')
        if ([TbgDisplayNative]::GetMonitorInfo($hMonitor, [ref]$info)) {
            [void]$monitors.Add([pscustomobject]@{
                left = [int]$info.rcMonitor.Left
                top = [int]$info.rcMonitor.Top
                right = [int]$info.rcMonitor.Right
                bottom = [int]$info.rcMonitor.Bottom
                workLeft = [int]$info.rcWork.Left
                workTop = [int]$info.rcWork.Top
                workRight = [int]$info.rcWork.Right
                workBottom = [int]$info.rcWork.Bottom
                primary = (($info.dwFlags -band 1) -ne 0)
            })
        }
        return $true
    }
    [void][TbgDisplayNative]::EnumDisplayMonitors([IntPtr]::Zero, [IntPtr]::Zero, $callback, [IntPtr]::Zero)
    $sorted = @($monitors | Sort-Object left, top)
    $leftmost = if ($sorted.Count -gt 0) { $sorted[0] } else { $null }
    $primary = @($sorted | Where-Object { $_.primary } | Select-Object -First 1)
    if ($null -eq $primary) { $primary = $leftmost }
    return [pscustomobject]@{
        monitors = $sorted
        monitorCount = $sorted.Count
        leftmost = $leftmost
        primary = $primary
        hasMultipleDisplays = ($sorted.Count -gt 1)
    }
}

function Get-TbgBannerlordGameWindow {
    $candidates = @()
    foreach ($procName in $script:TbgDisplayAllowedProcesses) {
        foreach ($proc in @(Get-Process -Name $procName -ErrorAction SilentlyContinue)) {
            $hwnd = [IntPtr]$proc.MainWindowHandle
            if ($hwnd -eq [IntPtr]::Zero) { continue }
            $title = [string]$proc.MainWindowTitle
            if ([string]::IsNullOrWhiteSpace($title)) { try { $title = [TbgDisplayNative]::ReadWindowTitle($hwnd) } catch { } }
            $isGame = ($proc.ProcessName -eq 'Bannerlord') -or ($title -match 'Singleplayer PID\s*:') -or ($title -match 'Multiplayer PID\s*:')
            if (-not $isGame) { continue }
            $rect = New-Object 'TbgDisplayNative+RECT'
            [void][TbgDisplayNative]::GetWindowRect($hwnd, [ref]$rect)
            $candidates += [pscustomobject]@{
                hwnd = $hwnd
                pid = [int]$proc.Id
                processName = [string]$proc.ProcessName
                title = $title
                left = [int]$rect.Left; top = [int]$rect.Top; right = [int]$rect.Right; bottom = [int]$rect.Bottom
                visible = [bool][TbgDisplayNative]::IsWindowVisible($hwnd)
                maximized = [bool][TbgDisplayNative]::IsZoomed($hwnd)
            }
        }
    }
    return ($candidates | Where-Object { $_.visible } | Sort-Object { ($_.right - $_.left) * ($_.bottom - $_.top) } -Descending | Select-Object -First 1)
}

function Get-TbgRectCenter {
    param([int]$Left, [int]$Top, [int]$Right, [int]$Bottom)
    return [pscustomobject]@{ x = [int](($Left + $Right) / 2); y = [int](($Top + $Bottom) / 2) }
}

function Test-TbgRectCenterInMonitor {
    param($Rect, $Monitor)
    if ($null -eq $Rect -or $null -eq $Monitor) { return $false }
    $c = Get-TbgRectCenter -Left $Rect.left -Top $Rect.top -Right $Rect.right -Bottom $Rect.bottom
    return ($c.x -ge $Monitor.left -and $c.x -lt $Monitor.right -and $c.y -ge $Monitor.top -and $c.y -lt $Monitor.bottom)
}

function Test-TbgWindowFillsMonitor {
    # True when the window's visible part covers at least MinCoveragePercent of the monitor
    # (default 98%: true fullscreen). A maximized or nearly full window leaves the taskbar
    # and border exposed and does not count, so a chat app or settings window never pushes
    # Bannerlord off the main display. Pure function: used by the detector and its tests.
    param($Rect, $Monitor, [int]$MinCoveragePercent = 98)
    if ($null -eq $Rect -or $null -eq $Monitor) { return $false }
    $mw = [int]($Monitor.right - $Monitor.left); $mh = [int]($Monitor.bottom - $Monitor.top)
    if ($mw -le 0 -or $mh -le 0) { return $false }
    $x1 = [Math]::Max([int]$Rect.left, [int]$Monitor.left); $x2 = [Math]::Min([int]$Rect.right, [int]$Monitor.right)
    $y1 = [Math]::Max([int]$Rect.top, [int]$Monitor.top); $y2 = [Math]::Min([int]$Rect.bottom, [int]$Monitor.bottom)
    $iw = [Math]::Max(0, $x2 - $x1); $ih = [Math]::Max(0, $y2 - $y1)
    return (($iw * $ih * 100) -ge ($mw * $mh * $MinCoveragePercent))
}

function Get-TbgCoexistenceBusyMonitors {
    # Displays that count as "occupied by another fullscreen game or meeting". The game's
    # preferred display is the Windows primary display; the leftmost display is the least
    # desirable and is used only when another fullscreen app fills the primary display.
    # So the busy display is the primary display only. With three displays, a fullscreen
    # app on the far right does not push Bannerlord to the leftmost display. When the
    # topology has no primary flag, every non-leftmost display is a busy candidate.
    param($Topology)
    if ($null -eq $Topology -or -not $Topology.hasMultipleDisplays) { return @() }
    $leftmost = $Topology.leftmost
    $primary = $Topology.primary
    if ($null -ne $primary -and $null -ne $leftmost -and
        $primary.left -eq $leftmost.left -and $primary.top -eq $leftmost.top -and
        $primary.right -eq $leftmost.right -and $primary.bottom -eq $leftmost.bottom) {
        return @()
    }
    if ($null -ne $primary) { return @($primary) }
    return @($Topology.monitors | Where-Object {
        $null -eq $leftmost -or $_.left -ne $leftmost.left -or $_.top -ne $leftmost.top -or $_.right -ne $leftmost.right -or $_.bottom -ne $leftmost.bottom
    })
}

function Find-TbgOtherFullscreenAppWindow {
    # Another game or app that fills the Windows primary display in true fullscreen (for
    # example The Sims 4 on the main right screen, or a Teams meeting in fullscreen). A
    # visible, non-minimized, activatable top-level window of another process whose title is
    # set and whose visible part fills at least 98% of the busy display counts. When this
    # returns nothing, the primary display is free and Bannerlord uses the primary display.
    param($Topology, [int]$MinCoveragePercent = 98)
    if ($null -eq $Topology -or -not $Topology.hasMultipleDisplays) { return $null }
    $monitors = @(Get-TbgCoexistenceBusyMonitors -Topology $Topology)
    if ($monitors.Count -eq 0) { return $null }
    $selfPid = $PID
    $shellClasses = @('Progman', 'WorkerW', 'Shell_TrayWnd', 'Shell_SecondaryTrayWnd', 'Windows.UI.Core.CoreWindow')
    $best = $null
    $bestArea = 0
    foreach ($hwnd in [TbgDisplayNative]::EnumTopLevelWindows()) {
        if (-not [TbgDisplayNative]::IsWindowVisible($hwnd)) { continue }
        if ([TbgDisplayNative]::IsIconic($hwnd)) { continue }
        [uint32]$wpid = 0
        [void][TbgDisplayNative]::GetWindowThreadProcessId($hwnd, [ref]$wpid)
        if ($wpid -eq 0 -or [int]$wpid -eq $selfPid) { continue }
        $procName = ''
        try { $procName = [string](Get-Process -Id ([int]$wpid) -ErrorAction Stop).ProcessName } catch { continue }
        if ($script:TbgDisplayAllowedProcesses -contains $procName) { continue }
        $className = ''
        try { $className = [TbgDisplayNative]::ReadClassName($hwnd) } catch { $className = '' }
        if ($shellClasses -contains $className) { continue }
        # The automation cursor overlay (cua-driver, class Cua.AgentCursorOverlay*) is a
        # click-through helper window that spans the whole desktop. Click-through windows
        # (WS_EX_TRANSPARENT = 0x20) never take input, so they are not an operator game or app.
        if ($procName -ieq 'cua-driver' -or $className -like 'Cua.AgentCursorOverlay*') { continue }
        $exStyle = 0
        try { $exStyle = [int64][TbgDisplayNative]::GetWindowLongPtr($hwnd, -20) } catch { $exStyle = 0 }
        if (($exStyle -band 0x20) -ne 0) { continue }
        if (($exStyle -band 0x08000000) -ne 0) { continue }
        $title = [TbgDisplayNative]::ReadWindowTitle($hwnd)
        if ([string]::IsNullOrWhiteSpace($title)) { continue }
        $rect = New-Object 'TbgDisplayNative+RECT'
        [void][TbgDisplayNative]::GetWindowRect($hwnd, [ref]$rect)
        $w = [int]($rect.Right - $rect.Left); $h = [int]($rect.Bottom - $rect.Top)
        if ($w -lt 640 -or $h -lt 360) { continue }
        $windowRect = [pscustomobject]@{ left = [int]$rect.Left; top = [int]$rect.Top; right = [int]$rect.Right; bottom = [int]$rect.Bottom }
        foreach ($m in $monitors) {
            if (-not (Test-TbgRectCenterInMonitor -Rect $windowRect -Monitor $m)) { continue }
            if (-not (Test-TbgWindowFillsMonitor -Rect $windowRect -Monitor $m -MinCoveragePercent $MinCoveragePercent)) { continue }
            $iw = [Math]::Max(0, [Math]::Min($windowRect.right, [int]$m.right) - [Math]::Max($windowRect.left, [int]$m.left))
            $ih = [Math]::Max(0, [Math]::Min($windowRect.bottom, [int]$m.bottom) - [Math]::Max($windowRect.top, [int]$m.top))
            $intersectionArea = $iw * $ih
            if ($intersectionArea -gt $bestArea) {
                $bestArea = $intersectionArea
                $best = [pscustomobject]@{ hwnd = $hwnd; pid = [int]$wpid; processName = $procName; title = $title }
            }
        }
    }
    return $best
}

function Find-TbgOperatorWindow {
    # Best-effort operator app window on another display: the largest visible non-Bannerlord
    # top-level window whose center is on a non-leftmost monitor. Used only when the game holds
    # the foreground after a placement and -RestoreOperatorFocus was requested.
    param($Leftmost, $GamePid)
    $best = $null
    $bestArea = 0
    foreach ($hwnd in [TbgDisplayNative]::EnumTopLevelWindows()) {
        if (-not [TbgDisplayNative]::IsWindowVisible($hwnd)) { continue }
        if ([TbgDisplayNative]::IsIconic($hwnd)) { continue }
        [uint32]$wpid = 0
        [void][TbgDisplayNative]::GetWindowThreadProcessId($hwnd, [ref]$wpid)
        if ([int]$wpid -eq [int]$GamePid) { continue }
        if ($wpid -eq [uint32]$PID) { continue }
        $title = [TbgDisplayNative]::ReadWindowTitle($hwnd)
        if ([string]::IsNullOrWhiteSpace($title)) { continue }
        $rect = New-Object 'TbgDisplayNative+RECT'
        [void][TbgDisplayNative]::GetWindowRect($hwnd, [ref]$rect)
        $w = [int]($rect.Right - $rect.Left); $h = [int]($rect.Bottom - $rect.Top)
        if ($w -lt 200 -or $h -lt 150) { continue }
        if ($null -ne $Leftmost -and (Test-TbgRectCenterInMonitor -Rect ([pscustomobject]@{ left = $rect.Left; top = $rect.Top; right = $rect.Right; bottom = $rect.Bottom }) -Monitor $Leftmost)) { continue }
        $area = $w * $h
        if ($area -gt $bestArea) { $bestArea = $area; $best = [pscustomobject]@{ hwnd = $hwnd; pid = [int]$wpid; title = $title; rect = $rect } }
    }
    return $best
}

function Resolve-TbgBannerlordTargetDisplay {
    # Target display depends on another fullscreen app or game filling the Windows primary
    # display. With one present the target is the leftmost display (least desirable); with
    # none the target is the Windows primary display. Pure function: used by placement and
    # by the synthetic validator checks.
    param($Topology, $OtherApp)
    $leftmost = $Topology.leftmost
    $primary = if ($null -ne $Topology.primary) { $Topology.primary } else { $leftmost }
    $required = ($null -ne $OtherApp)
    return [pscustomobject]@{
        required = $required
        target = if ($required) { $leftmost } else { $primary }
    }
}

function Get-TbgBannerlordDisplayState {
    # onLeftmostDisplay is true only when the window center is on the leftmost display.
    # onTargetDisplay is true when the window center is on the chosen target display.
    param($Rect, $Topology, $Target)
    $leftmost = if ($null -ne $Topology) { $Topology.leftmost } else { $null }
    $onLeftmost = $false
    $onTarget = $false
    if ($null -ne $Rect) {
        if ($null -ne $leftmost) { $onLeftmost = Test-TbgRectCenterInMonitor -Rect $Rect -Monitor $leftmost }
        if ($null -ne $Target) { $onTarget = Test-TbgRectCenterInMonitor -Rect $Rect -Monitor $Target }
    }
    return [pscustomobject]@{ onLeftmostDisplay = $onLeftmost; onTargetDisplay = $onTarget }
}

function Set-TbgBannerlordWindowOnLeftmostScreen {
    param(
        [switch]$RestoreOperatorFocus,
        [int]$WaitSec = 0,
        [string]$ReportPath = ''
    )
    $deadline = (Get-Date).AddSeconds([Math]::Max(0, $WaitSec))
    $game = $null
    while ($true) {
        $game = Get-TbgBannerlordGameWindow
        if ($null -ne $game -or (Get-Date) -ge $deadline) { break }
        Start-Sleep -Milliseconds 500
    }
    $topology = Get-TbgDisplayTopology
    $leftmost = $topology.leftmost
    # Leftmost coexistence is needed only while another game or app fills a non-leftmost
    # display (the operator's main screen). With no game there, Bannerlord uses the main display.
    $otherApp = $null
    try { $otherApp = Find-TbgOtherFullscreenAppWindow -Topology $topology } catch { $otherApp = $null }
    $resolved = Resolve-TbgBannerlordTargetDisplay -Topology $topology -OtherApp $otherApp
    $leftmostRequired = [bool]$resolved.required
    $target = $resolved.target
    $result = [ordered]@{
        schema = 'tbg.leftmost-display-coexistence/v1'
        checkedUtc = (Get-Date).ToUniversalTime().ToString('o')
        monitorCount = $topology.monitorCount
        leftmostDisplay = $leftmost
        targetDisplay = $target
        otherGameDetected = $leftmostRequired
        otherGameProcess = if ($null -ne $otherApp) { $otherApp.processName } else { '' }
        gameWindowFound = ($null -ne $game)
        applied = $false
        alreadyOnLeftmost = $false
        alreadyOnTarget = $false
        onLeftmostDisplay = $false
        onTargetDisplay = $false
        unplaced = $false
        reason = ''
        hwnd = if ($null -ne $game) { $game.hwnd.ToInt64() } else { 0 }
        pid = if ($null -ne $game) { $game.pid } else { 0 }
        processName = if ($null -ne $game) { $game.processName } else { '' }
        windowRectBefore = $null
        windowRectAfter = $null
        foregroundWasGame = $false
        operatorFocusRestored = $false
    }
    if (-not $topology.hasMultipleDisplays) {
        $result.reason = 'single_display'
        if ($ReportPath) { ($result | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $ReportPath -Encoding UTF8 }
        return [pscustomobject]$result
    }
    if ($null -eq $game) {
        $result.reason = 'no_bannerlord_window'
        if ($ReportPath) { ($result | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $ReportPath -Encoding UTF8 }
        return [pscustomobject]$result
    }
    $result.windowRectBefore = [pscustomobject]@{ left = $game.left; top = $game.top; right = $game.right; bottom = $game.bottom }
    $fg = [TbgDisplayNative]::GetForegroundWindow()
    $result.foregroundWasGame = ($fg -eq $game.hwnd)
    if (Test-TbgRectCenterInMonitor -Rect $result.windowRectBefore -Monitor $target) {
        $result.alreadyOnTarget = $true
        $state = Get-TbgBannerlordDisplayState -Rect $result.windowRectBefore -Topology $topology -Target $target
        $result.onLeftmostDisplay = [bool]$state.onLeftmostDisplay
        $result.onTargetDisplay = [bool]$state.onTargetDisplay
        $result.alreadyOnLeftmost = ($leftmostRequired -and [bool]$state.onLeftmostDisplay)
        $result.reason = if ($leftmostRequired) { 'already_on_leftmost_display' } else { 'already_on_main_display_no_other_game' }
    }
    else {
        $h = $game.hwnd
        $wasZoomed = [bool][TbgDisplayNative]::IsZoomed($h)
        if ($wasZoomed) { [void][TbgDisplayNative]::ShowWindow($h, 9) }
        # SWP_NOZORDER=0x4, SWP_NOACTIVATE=0x10, SWP_SHOWWINDOW=0x40
        $moved = [TbgDisplayNative]::SetWindowPos($h, [IntPtr]::Zero, $target.left, $target.top, ($target.right - $target.left), ($target.bottom - $target.top), (0x4 -bor 0x10 -bor 0x40))
        if ($wasZoomed) { [void][TbgDisplayNative]::ShowWindow($h, 3) }
        $rect = New-Object 'TbgDisplayNative+RECT'
        [void][TbgDisplayNative]::GetWindowRect($h, [ref]$rect)
        $result.windowRectAfter = [pscustomobject]@{ left = [int]$rect.Left; top = [int]$rect.Top; right = [int]$rect.Right; bottom = [int]$rect.Bottom }
        $state = Get-TbgBannerlordDisplayState -Rect $result.windowRectAfter -Topology $topology -Target $target
        $result.onLeftmostDisplay = [bool]$state.onLeftmostDisplay
        $result.onTargetDisplay = [bool]$state.onTargetDisplay
        $result.alreadyOnLeftmost = ($leftmostRequired -and [bool]$state.onLeftmostDisplay)
        $result.applied = [bool]$moved
        $result.unplaced = -not [bool]$moved
        $result.reason = if ($moved) { if ($leftmostRequired) { 'moved_to_leftmost_display' } else { 'moved_to_main_display_no_other_game' } } else { 'set_window_pos_failed' }
    }
    if (-not $result.applied -and -not $result.alreadyOnTarget) {
        # keep the window rect after for evidence
    }
    if ($RestoreOperatorFocus -and ($result.foregroundWasGame -or ([TbgDisplayNative]::GetForegroundWindow() -eq $game.hwnd))) {
        $operator = Find-TbgOperatorWindow -Leftmost $target -GamePid $game.pid
        if ($null -ne $operator) {
            $result.operatorFocusRestored = [bool][TbgDisplayNative]::ForceForeground($operator.hwnd)
            $result | Add-Member -NotePropertyName operatorWindowTitle -NotePropertyValue $operator.title -Force
        }
    }
    if ($ReportPath) {
        try {
            $dir = Split-Path -Parent $ReportPath
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            ($result | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $ReportPath -Encoding UTF8
        }
        catch { }
    }
    return [pscustomobject]$result
}

function Test-TbgBannerlordOnLeftmostDisplay {
    $topology = Get-TbgDisplayTopology
    $game = Get-TbgBannerlordGameWindow
    if (-not $topology.hasMultipleDisplays) {
        return [pscustomobject]@{ required = $false; monitorCount = $topology.monitorCount; windowFound = ($null -ne $game); onLeftmost = $true; onTargetDisplay = $true; otherGameDetected = $false; targetDisplay = $topology.leftmost }
    }
    $otherApp = $null
    try { $otherApp = Find-TbgOtherFullscreenAppWindow -Topology $topology } catch { $otherApp = $null }
    $resolved = Resolve-TbgBannerlordTargetDisplay -Topology $topology -OtherApp $otherApp
    $leftmostRequired = [bool]$resolved.required
    $target = $resolved.target
    $rect = $null
    if ($null -ne $game) {
        $rect = [pscustomobject]@{ left = $game.left; top = $game.top; right = $game.right; bottom = $game.bottom }
    }
    $state = Get-TbgBannerlordDisplayState -Rect $rect -Topology $topology -Target $target
    return [pscustomobject]@{ required = $leftmostRequired; monitorCount = $topology.monitorCount; windowFound = ($null -ne $game); onLeftmost = [bool]$state.onLeftmostDisplay; onTargetDisplay = [bool]$state.onTargetDisplay; otherGameDetected = $leftmostRequired; targetDisplay = $target }
}
