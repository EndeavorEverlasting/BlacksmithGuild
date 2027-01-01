using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Leftmost-display coexistence governance (all lifecycles).
    ///
    /// When the computer has more than one display, the Bannerlord window lives on the leftmost
    /// display. The other display belongs to the operator: another game (for example The Sims 4),
    /// a browser, or a team meeting. The mod enforces this at module load, every named lifecycle
    /// hook, game/campaign load, mission entry, and application tick. The move never activates
    /// the game when it is unfocused (SWP_NOZORDER | SWP_NOACTIVATE), and the mod never closes,
    /// kills, or relaunches the game. On a single display the service is a no-op.
    /// </summary>
    public static class DisplayCoexistenceService
    {
        public const string FileName = "BlacksmithGuild_DisplayCoexistence.json";
        public const string Schema = "tbg.leftmost-display-coexistence/v1";

        private const int SwRestore = 9;
        private const int SwShowNoActivate = 4;
        private const int SwMaximize = 3;
        private const uint SwpNoZOrder = 0x0004;
        private const uint SwpNoActivate = 0x0010;
        private const uint SwpShowWindow = 0x0040;
        private const uint MonitorInfoPrimary = 1;

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MONITORINFO
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
        }

        private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);
        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

        [DllImport("user32.dll")]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsZoomed(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassName(IntPtr hWnd, StringBuilder text, int maxCount);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
        private static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);

        private const int GwlExStyle = -20;
        private const long WsExTransparent = 0x00000020;
        private const long WsExNoActivate = 0x08000000;
        private const int FullscreenCoveragePercent = 98;
        private const string AutomationCursorOverlayClassPrefix = "Cua.AgentCursorOverlay";

        private static bool _initialized;
        private static DateTime _lastCheckUtc = DateTime.MinValue;
        private static int _lastCheckTick;
        private static string _lastLifecycle = "none";
        private static string _lastReason = "not_checked";
        private static int _monitorCount;
        private static bool _hasLeftmost;
        private static int _leftmostLeft, _leftmostTop, _leftmostRight, _leftmostBottom;
        private static bool _hasTarget;
        private static int _targetLeft, _targetTop, _targetRight, _targetBottom;
        private static bool _otherGameDetected;
        private static string _otherGameProcess = string.Empty;
        private static bool _windowFound;
        private static bool _onLeftmost;
        private static bool _onTarget;
        private static bool _placedByMod;
        private static bool _unplaced;
        private static int _applyCount;
        private static int _checks;
        private static IntPtr _hwnd = IntPtr.Zero;
        private static bool _hasRect;
        private static int _rectLeft, _rectTop, _rectRight, _rectBottom;
        private static string _lastWrittenSignature = string.Empty;
        private static bool _foregroundWasGameAtApply;
        private static bool _zoomedAtApply;
        private static string _processName = string.Empty;

        public static bool Initialized => _initialized;
        public static bool OnLeftmostDisplay => _onLeftmost;
        public static bool OnTargetDisplay => _onTarget;
        public static bool OtherGameDetected => _otherGameDetected;
        public static bool PlacedByMod => _placedByMod;
        public static int MonitorCount => _monitorCount;
        public static string LastReason => _lastReason;
        public static string ReportPath => Path.Combine(BasePath.Name, FileName);

        public static void OnModuleLoad()
        {
            _initialized = true;
            _lastLifecycle = "OnSubModuleLoad";
            Check(force: true);
        }

        public static void OnLifecycle(string phase)
        {
            if (!_initialized)
            {
                return;
            }

            _lastLifecycle = string.IsNullOrEmpty(phase) ? "unknown" : phase;
            Check(force: true);
        }

        public static void Poll()
        {
            if (!_initialized)
            {
                return;
            }

            var now = Environment.TickCount;
            if (TickDelta(now) < 2000)
            {
                return;
            }

            Check(force: false);
        }

        private static int TickDelta(int now)
        {
            return unchecked(now - _lastCheckTick);
        }

        private static void Check(bool force)
        {
            try
            {
                _lastCheckTick = Environment.TickCount;
                _lastCheckUtc = DateTime.UtcNow;
                _checks++;

                var monitors = ReadMonitors(out var leftmost, out var primary, out var hasLeftmost, out var hasPrimary);
                _monitorCount = monitors.Count;
                _hasLeftmost = hasLeftmost;
                if (hasLeftmost)
                {
                    _leftmostLeft = leftmost.Left;
                    _leftmostTop = leftmost.Top;
                    _leftmostRight = leftmost.Right;
                    _leftmostBottom = leftmost.Bottom;
                }

                if (monitors.Count <= 1 || !hasLeftmost)
                {
                    _lastReason = "single_display";
                    _onLeftmost = true;
                    _onTarget = true;
                    _windowFound = FindGameWindow() != IntPtr.Zero;
                    WriteReportIfChanged();
                    return;
                }

                // Leftmost coexistence is needed only while another game or app fills a
                // non-leftmost display (the operator's main screen). With no game there,
                // Bannerlord uses the Windows main display instead of the leftmost display.
                _otherGameProcess = FindOtherFullscreenAppWindow(monitors, leftmost, primary, hasPrimary);
                _otherGameDetected = !string.IsNullOrEmpty(_otherGameProcess);
                var target = _otherGameDetected ? leftmost : (hasPrimary ? primary : leftmost);
                _hasTarget = true;
                _targetLeft = target.Left;
                _targetTop = target.Top;
                _targetRight = target.Right;
                _targetBottom = target.Bottom;

                var hwnd = ResolveGameWindow();
                if (hwnd == IntPtr.Zero)
                {
                    _windowFound = false;
                    _onLeftmost = false;
                    _onTarget = false;
                    _lastReason = "no_bannerlord_window";
                    WriteReportIfChanged();
                    return;
                }

                _windowFound = true;
                _hwnd = hwnd;
                GetWindowRect(hwnd, out var before);
                SetRect(before);

                if (CenterInMonitor(before, target))
                {
                    _onLeftmost = CenterInMonitor(before, leftmost);
                    _onTarget = true;
                    _unplaced = false;
                    _lastReason = _otherGameDetected ? "already_on_leftmost_display" : "already_on_main_display_no_other_game";
                    WriteReportIfChanged();
                    return;
                }

                _foregroundWasGameAtApply = GetForegroundWindow() == hwnd;
                _zoomedAtApply = IsZoomed(hwnd);
                bool moved;
                if (!_zoomedAtApply)
                {
                    moved = SetWindowPos(
                        hwnd,
                        IntPtr.Zero,
                        target.Left,
                        target.Top,
                        target.Right - target.Left,
                        target.Bottom - target.Top,
                        SwpNoZOrder | SwpNoActivate | SwpShowWindow);
                }
                else if (_foregroundWasGameAtApply)
                {
                    // The operator is in the game: restoring and re-maximizing is safe here.
                    ShowWindow(hwnd, SwRestore);
                    moved = SetWindowPos(
                        hwnd,
                        IntPtr.Zero,
                        target.Left,
                        target.Top,
                        target.Right - target.Left,
                        target.Bottom - target.Top,
                        SwpNoZOrder | SwpNoActivate | SwpShowWindow);
                    ShowWindow(hwnd, SwMaximize);
                }
                else
                {
                    // Another app or game holds the foreground: move without activating.
                    ShowWindow(hwnd, SwShowNoActivate);
                    moved = SetWindowPos(
                        hwnd,
                        IntPtr.Zero,
                        target.Left,
                        target.Top,
                        target.Right - target.Left,
                        target.Bottom - target.Top,
                        SwpNoZOrder | SwpNoActivate | SwpShowWindow);
                }

                GetWindowRect(hwnd, out var after);
                SetRect(after);
                _onLeftmost = CenterInMonitor(after, leftmost);
                _onTarget = CenterInMonitor(after, target);
                if (moved && _onTarget)
                {
                    _placedByMod = true;
                    _applyCount++;
                    _unplaced = false;
                    _lastReason = _otherGameDetected ? "moved_to_leftmost_display" : "moved_to_main_display_no_other_game";
                    ForgeStatus.Log(
                        $"[TBG DISPLAY] moved Bannerlord window to " +
                        $"{(_otherGameDetected ? "leftmost" : "main")} display " +
                        $"({target.Left},{target.Top})-({target.Right},{target.Bottom}) " +
                        $"otherGame={_otherGameDetected.ToString().ToLowerInvariant()} " +
                        $"lifecycle={_lastLifecycle} foregroundWasGame={_foregroundWasGameAtApply.ToString().ToLowerInvariant()} " +
                        $"zoomed={_zoomedAtApply.ToString().ToLowerInvariant()}");
                }
                else
                {
                    _unplaced = !_onTarget;
                    _lastReason = _onTarget ? (_otherGameDetected ? "already_on_leftmost_display" : "already_on_main_display_no_other_game") : "set_window_pos_failed";
                }

                WriteReportIfChanged();
            }
            catch (Exception ex)
            {
                _lastReason = "error";
                ForgeStatus.Log($"[TBG DISPLAY] leftmost placement failed: {ex.Message}");
            }
        }

        private static IntPtr ResolveGameWindow()
        {
            if (_hwnd != IntPtr.Zero && IsWindow(_hwnd) && IsWindowVisible(_hwnd))
            {
                return _hwnd;
            }

            return FindGameWindow();
        }

        private static string FindOtherFullscreenAppWindow(List<RECT> monitors, RECT leftmost, RECT primary, bool hasPrimary)
        {
            // Another game or app that fills the Windows primary display in true fullscreen (for
            // example The Sims 4 on the main right screen, or a Teams meeting in fullscreen). The
            // preferred display for Bannerlord is the primary display; the leftmost display is the
            // least desirable and is used only while another fullscreen app fills the primary
            // display. With three displays, a fullscreen app on the far right does not push
            // Bannerlord to the leftmost display. A visible, non-minimized, activatable top-level
            // window of another process with a title whose visible part fills at least 98% of the
            // primary monitor counts. A maximized or nearly full window leaves the taskbar and
            // border exposed and does not count. Returns the process name, or an empty string
            // when the primary display is free.
            uint currentPid = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
            var others = new List<RECT>(2);
            bool primaryDiffersFromLeftmost = !(primary.Left == leftmost.Left && primary.Top == leftmost.Top &&
                                                 primary.Right == leftmost.Right && primary.Bottom == leftmost.Bottom);
            if (hasPrimary && primaryDiffersFromLeftmost)
            {
                others.Add(primary);
            }
            else
            {
                foreach (var m in monitors)
                {
                    if (m.Left == leftmost.Left && m.Top == leftmost.Top && m.Right == leftmost.Right && m.Bottom == leftmost.Bottom)
                    {
                        continue;
                    }

                    others.Add(m);
                }
            }

            if (others.Count == 0)
            {
                return string.Empty;
            }

            string bestProcess = string.Empty;
            long bestArea = 0;
            EnumWindows((hWnd, lParam) =>
            {
                if (!IsWindowVisible(hWnd) || IsIconic(hWnd))
                {
                    return true;
                }

                GetWindowThreadProcessId(hWnd, out var pid);
                if (pid == 0 || pid == currentPid)
                {
                    return true;
                }

                string processName;
                try
                {
                    processName = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName;
                }
                catch
                {
                    return true;
                }

                if (IsBannerlordProcessName(processName))
                {
                    return true;
                }

                var classBuilder = new StringBuilder(256);
                GetClassName(hWnd, classBuilder, classBuilder.Capacity);
                var className = classBuilder.ToString();
                if (className == "Progman" || className == "WorkerW" || className == "Shell_TrayWnd" ||
                    className == "Shell_SecondaryTrayWnd" || className == "Windows.UI.Core.CoreWindow")
                {
                    return true;
                }

                if (IsAutomationOverlayWindow(hWnd, processName, className))
                {
                    return true;
                }

                var len = GetWindowTextLength(hWnd);
                if (len <= 0)
                {
                    return true;
                }

                GetWindowRect(hWnd, out var rect);
                long width = rect.Right - rect.Left;
                long height = rect.Bottom - rect.Top;
                if (width < 640 || height < 360)
                {
                    return true;
                }

                foreach (var m in others)
                {
                    long monitorArea = (long)(m.Right - m.Left) * (m.Bottom - m.Top);
                    if (monitorArea <= 0 || !CenterInMonitor(rect, m))
                    {
                        continue;
                    }

                    long ix = Math.Max(0, Math.Min(rect.Right, m.Right) - Math.Max(rect.Left, m.Left));
                    long iy = Math.Max(0, Math.Min(rect.Bottom, m.Bottom) - Math.Max(rect.Top, m.Top));
                    long visibleArea = ix * iy;
                    if (visibleArea * 100 >= monitorArea * FullscreenCoveragePercent && visibleArea > bestArea)
                    {
                        bestArea = visibleArea;
                        bestProcess = processName;
                    }
                }

                return true;
            }, IntPtr.Zero);

            return bestProcess;
        }

        // The automation cursor overlay (process cua-driver, class Cua.AgentCursorOverlay*) is a
        // click-through helper window that spans the whole desktop. Click-through windows
        // (WS_EX_TRANSPARENT) never take input, so they are not an operator game or app.
        private static bool IsAutomationOverlayWindow(IntPtr hWnd, string processName, string className)
        {
            if (string.Equals(processName, "cua-driver", StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            if (!string.IsNullOrEmpty(className) &&
                className.StartsWith(AutomationCursorOverlayClassPrefix, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            long exStyle = GetWindowLongPtr(hWnd, GwlExStyle).ToInt64();
            return (exStyle & (WsExTransparent | WsExNoActivate)) != 0;
        }

        private static bool IsBannerlordProcessName(string processName)
        {
            return string.Equals(processName, "Bannerlord", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(processName, "TaleWorlds.MountAndBlade.Launcher", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(processName, "TaleWorlds.MountAndBlade", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(processName, "MountAndBlade", StringComparison.OrdinalIgnoreCase);
        }

        private static IntPtr FindGameWindow()
        {
            uint currentPid = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
            IntPtr best = IntPtr.Zero;
            long bestArea = 0;
            string bestTitle = string.Empty;
            EnumWindows((hWnd, lParam) =>
            {
                if (!IsWindowVisible(hWnd))
                {
                    return true;
                }

                GetWindowThreadProcessId(hWnd, out var pid);
                if (pid != currentPid)
                {
                    return true;
                }

                var len = GetWindowTextLength(hWnd);
                if (len <= 0)
                {
                    return true;
                }

                var sb = new StringBuilder(len + 2);
                GetWindowText(hWnd, sb, sb.Capacity);
                if (sb.Length == 0)
                {
                    return true;
                }

                GetWindowRect(hWnd, out var rect);
                long area = (long)(rect.Right - rect.Left) * (rect.Bottom - rect.Top);
                if (area > bestArea)
                {
                    bestArea = area;
                    best = hWnd;
                    bestTitle = sb.ToString();
                }

                return true;
            }, IntPtr.Zero);

            if (best != IntPtr.Zero)
            {
                _processName = "self";
                if (string.IsNullOrEmpty(_lastTitle) || _hwnd != best)
                {
                    _lastTitle = bestTitle;
                }
            }

            return best;
        }

        private static string _lastTitle = string.Empty;

        private static List<RECT> ReadMonitors(out RECT leftmost, out RECT primary, out bool hasLeftmost, out bool hasPrimary)
        {
            var monitors = new List<RECT>(2);
            var primaryRect = default(RECT);
            var hasPrimaryMonitor = false;
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hMonitor, IntPtr hdc, ref RECT lprc, IntPtr data) =>
            {
                var info = new MONITORINFO { cbSize = Marshal.SizeOf(typeof(MONITORINFO)) };
                if (GetMonitorInfo(hMonitor, ref info))
                {
                    monitors.Add(info.rcMonitor);
                    if ((info.dwFlags & MonitorInfoPrimary) != 0)
                    {
                        primaryRect = info.rcMonitor;
                        hasPrimaryMonitor = true;
                    }
                }

                return true;
            }, IntPtr.Zero);

            leftmost = default(RECT);
            hasLeftmost = false;
            foreach (var m in monitors)
            {
                if (!hasLeftmost || m.Left < leftmost.Left || (m.Left == leftmost.Left && m.Top < leftmost.Top))
                {
                    leftmost = m;
                    hasLeftmost = true;
                }
            }

            primary = hasPrimaryMonitor ? primaryRect : leftmost;
            hasPrimary = hasPrimaryMonitor || hasLeftmost;
            return monitors;
        }

        private static bool CenterInMonitor(RECT rect, RECT monitor)
        {
            if (monitor.Right <= monitor.Left || monitor.Bottom <= monitor.Top)
            {
                return false;
            }

            int cx = (rect.Left + rect.Right) / 2;
            int cy = (rect.Top + rect.Bottom) / 2;
            return cx >= monitor.Left && cx < monitor.Right && cy >= monitor.Top && cy < monitor.Bottom;
        }

        private static void SetRect(RECT rect)
        {
            _hasRect = true;
            _rectLeft = rect.Left;
            _rectTop = rect.Top;
            _rectRight = rect.Right;
            _rectBottom = rect.Bottom;
        }

        private static void WriteReportIfChanged()
        {
            var signature = $"{_monitorCount}|{_leftmostLeft},{_leftmostTop},{_leftmostRight},{_leftmostBottom}|{_targetLeft},{_targetTop},{_targetRight},{_targetBottom}|{_otherGameDetected}|{_otherGameProcess}|{_windowFound}|{_onLeftmost}|{_onTarget}|{_placedByMod}|{_unplaced}|{_lastReason}|{_rectLeft},{_rectTop},{_rectRight},{_rectBottom}";
            if (signature == _lastWrittenSignature)
            {
                return;
            }

            try
            {
                File.WriteAllText(ReportPath, BuildReportJson(), new UTF8Encoding(false));
                _lastWrittenSignature = signature;
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG DISPLAY] report write failed: {ex.Message}");
            }
        }

        private static string BuildReportJson()
        {
            return "{\n" +
                   $"  \"schema\": \"{Schema}\",\n" +
                   $"  \"checkedUtc\": \"{_lastCheckUtc:o}\",\n" +
                   $"  \"source\": \"mod\",\n" +
                   $"  \"monitorCount\": {_monitorCount},\n" +
                   $"  \"leftmostDisplay\": {(_hasLeftmost ? $"{{\"left\":{_leftmostLeft},\"top\":{_leftmostTop},\"right\":{_leftmostRight},\"bottom\":{_leftmostBottom}}}" : "null")},\n" +
                   $"  \"targetDisplay\": {(_hasTarget ? $"{{\"left\":{_targetLeft},\"top\":{_targetTop},\"right\":{_targetRight},\"bottom\":{_targetBottom}}}" : "null")},\n" +
                   $"  \"otherGameDetected\": {_otherGameDetected.ToString().ToLowerInvariant()},\n" +
                   $"  \"otherGameProcess\": \"{Escape(_otherGameProcess)}\",\n" +
                   $"  \"gameWindowFound\": {_windowFound.ToString().ToLowerInvariant()},\n" +
                   $"  \"applied\": {(_placedByMod && (_lastReason == "moved_to_leftmost_display" || _lastReason == "moved_to_main_display_no_other_game")).ToString().ToLowerInvariant()},\n" +
                   $"  \"alreadyOnLeftmost\": {(_lastReason == "already_on_leftmost_display").ToString().ToLowerInvariant()},\n" +
                   $"  \"alreadyOnTarget\": {(_lastReason == "already_on_leftmost_display" || _lastReason == "already_on_main_display_no_other_game").ToString().ToLowerInvariant()},\n" +
                   $"  \"unplaced\": {_unplaced.ToString().ToLowerInvariant()},\n" +
                   $"  \"onLeftmostDisplay\": {_onLeftmost.ToString().ToLowerInvariant()},\n" +
                   $"  \"onTargetDisplay\": {_onTarget.ToString().ToLowerInvariant()},\n" +
                   $"  \"placedByMod\": {_placedByMod.ToString().ToLowerInvariant()},\n" +
                   $"  \"applyCount\": {_applyCount},\n" +
                   $"  \"reason\": \"{Escape(_lastReason)}\",\n" +
                   $"  \"lifecycle\": \"{Escape(_lastLifecycle)}\",\n" +
                   $"  \"hwnd\": {_hwnd.ToInt64()},\n" +
                   $"  \"windowRect\": {(_hasRect ? $"{{\"left\":{_rectLeft},\"top\":{_rectTop},\"right\":{_rectRight},\"bottom\":{_rectBottom}}}" : "null")},\n" +
                   $"  \"mechanism\": \"Bannerlord window held on the leftmost display only while another game or app fills the other display; click-through overlay windows and the automation cursor overlay (cua-driver) are not another game or app; with no other game there Bannerlord uses the Windows main display; SWP_NOZORDER|SWP_NOACTIVATE; enforced at module load, every lifecycle hook, and every application tick\"\n" +
                   "}\n";
        }

        /// <summary>JSON block for BlacksmithGuild_Status.json. Safe to call on every status flush.</summary>
        public static string BuildStatusJsonBlock()
        {
            return "  \"displayCoexistence\": {\n" +
                   $"    \"schema\": \"{Schema}\",\n" +
                   $"    \"initialized\": {_initialized.ToString().ToLowerInvariant()},\n" +
                   $"    \"monitorCount\": {_monitorCount},\n" +
                   $"    \"leftmostDisplay\": {(_hasLeftmost ? $"{{\"left\":{_leftmostLeft},\"top\":{_leftmostTop},\"right\":{_leftmostRight},\"bottom\":{_leftmostBottom}}}" : "null")},\n" +
                   $"    \"targetDisplay\": {(_hasTarget ? $"{{\"left\":{_targetLeft},\"top\":{_targetTop},\"right\":{_targetRight},\"bottom\":{_targetBottom}}}" : "null")},\n" +
                   $"    \"otherGameDetected\": {_otherGameDetected.ToString().ToLowerInvariant()},\n" +
                   $"    \"otherGameProcess\": \"{Escape(_otherGameProcess)}\",\n" +
                   $"    \"windowFound\": {_windowFound.ToString().ToLowerInvariant()},\n" +
                   $"    \"onLeftmostDisplay\": {_onLeftmost.ToString().ToLowerInvariant()},\n" +
                   $"    \"onTargetDisplay\": {_onTarget.ToString().ToLowerInvariant()},\n" +
                   $"    \"placedByMod\": {_placedByMod.ToString().ToLowerInvariant()},\n" +
                   $"    \"unplaced\": {_unplaced.ToString().ToLowerInvariant()},\n" +
                   $"    \"applyCount\": {_applyCount},\n" +
                   $"    \"checks\": {_checks},\n" +
                   $"    \"lastReason\": \"{Escape(_lastReason)}\",\n" +
                   $"    \"lastLifecycle\": \"{Escape(_lastLifecycle)}\",\n" +
                   $"    \"hwnd\": {_hwnd.ToInt64()},\n" +
                   $"    \"windowRect\": {(_hasRect ? $"{{\"left\":{_rectLeft},\"top\":{_rectTop},\"right\":{_rectRight},\"bottom\":{_rectBottom}}}" : "null")},\n" +
                   $"    \"lastCheckedAtUtc\": {FormatUtc(_lastCheckUtc)},\n" +
                   $"    \"reportPath\": \"{Escape(FileName)}\",\n" +
                   $"    \"mechanism\": \"Bannerlord stays on the leftmost display only while another game or app fills the other display; click-through overlay windows and the automation cursor overlay (cua-driver) are not another game or app; with no other game there Bannerlord uses the Windows main display; never activates the game when unfocused; no-op on a single display\"\n" +
                   "  },\n";
        }

        private static string FormatUtc(DateTime value)
        {
            return value == DateTime.MinValue ? "null" : $"\"{value:o}\"";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");
        }
    }
}
