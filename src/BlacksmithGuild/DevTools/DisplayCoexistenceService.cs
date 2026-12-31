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

        private static bool _initialized;
        private static DateTime _lastCheckUtc = DateTime.MinValue;
        private static int _lastCheckTick;
        private static string _lastLifecycle = "none";
        private static string _lastReason = "not_checked";
        private static int _monitorCount;
        private static bool _hasLeftmost;
        private static int _leftmostLeft, _leftmostTop, _leftmostRight, _leftmostBottom;
        private static bool _windowFound;
        private static bool _onLeftmost;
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

                var monitors = ReadMonitors(out var leftmost, out var hasLeftmost);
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
                    _windowFound = FindGameWindow() != IntPtr.Zero;
                    WriteReportIfChanged();
                    return;
                }

                var hwnd = ResolveGameWindow();
                if (hwnd == IntPtr.Zero)
                {
                    _windowFound = false;
                    _onLeftmost = false;
                    _lastReason = "no_bannerlord_window";
                    WriteReportIfChanged();
                    return;
                }

                _windowFound = true;
                _hwnd = hwnd;
                GetWindowRect(hwnd, out var before);
                SetRect(before);

                if (CenterInMonitor(before, leftmost))
                {
                    _onLeftmost = true;
                    _unplaced = false;
                    _lastReason = "already_on_leftmost_display";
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
                        leftmost.Left,
                        leftmost.Top,
                        leftmost.Right - leftmost.Left,
                        leftmost.Bottom - leftmost.Top,
                        SwpNoZOrder | SwpNoActivate | SwpShowWindow);
                }
                else if (_foregroundWasGameAtApply)
                {
                    // The operator is in the game: restoring and re-maximizing is safe here.
                    ShowWindow(hwnd, SwRestore);
                    moved = SetWindowPos(
                        hwnd,
                        IntPtr.Zero,
                        leftmost.Left,
                        leftmost.Top,
                        leftmost.Right - leftmost.Left,
                        leftmost.Bottom - leftmost.Top,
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
                        leftmost.Left,
                        leftmost.Top,
                        leftmost.Right - leftmost.Left,
                        leftmost.Bottom - leftmost.Top,
                        SwpNoZOrder | SwpNoActivate | SwpShowWindow);
                }

                GetWindowRect(hwnd, out var after);
                SetRect(after);
                _onLeftmost = CenterInMonitor(after, leftmost);
                if (moved && _onLeftmost)
                {
                    _placedByMod = true;
                    _applyCount++;
                    _unplaced = false;
                    _lastReason = "moved_to_leftmost_display";
                    ForgeStatus.Log(
                        $"[TBG DISPLAY] moved Bannerlord window to leftmost display " +
                        $"({leftmost.Left},{leftmost.Top})-({leftmost.Right},{leftmost.Bottom}) " +
                        $"lifecycle={_lastLifecycle} foregroundWasGame={_foregroundWasGameAtApply.ToString().ToLowerInvariant()} " +
                        $"zoomed={_zoomedAtApply.ToString().ToLowerInvariant()}");
                }
                else
                {
                    _unplaced = !_onLeftmost;
                    _lastReason = _onLeftmost ? "already_on_leftmost_display" : "set_window_pos_failed";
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
            if (_hwnd != IntPtr.Zero && IsWindow(_hwnd) && IsWindowVisible(_hwnd) && CenterInMonitor(ReadRect(_hwnd), ReadLeftmostMonitor()))
            {
                return _hwnd;
            }

            return FindGameWindow();
        }

        private static RECT ReadLeftmostMonitor()
        {
            ReadMonitors(out var leftmost, out _);
            return leftmost;
        }

        private static RECT ReadRect(IntPtr hwnd)
        {
            GetWindowRect(hwnd, out var rect);
            return rect;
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

        private static List<RECT> ReadMonitors(out RECT leftmost, out bool hasLeftmost)
        {
            var monitors = new List<RECT>(2);
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hMonitor, IntPtr hdc, ref RECT lprc, IntPtr data) =>
            {
                var info = new MONITORINFO { cbSize = Marshal.SizeOf(typeof(MONITORINFO)) };
                if (GetMonitorInfo(hMonitor, ref info))
                {
                    monitors.Add(info.rcMonitor);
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
            var signature = $"{_monitorCount}|{_leftmostLeft},{_leftmostTop},{_leftmostRight},{_leftmostBottom}|{_windowFound}|{_onLeftmost}|{_placedByMod}|{_unplaced}|{_lastReason}|{_rectLeft},{_rectTop},{_rectRight},{_rectBottom}";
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
                   $"  \"gameWindowFound\": {_windowFound.ToString().ToLowerInvariant()},\n" +
                   $"  \"applied\": {(_placedByMod && _lastReason == "moved_to_leftmost_display").ToString().ToLowerInvariant()},\n" +
                   $"  \"alreadyOnLeftmost\": {(_lastReason == "already_on_leftmost_display").ToString().ToLowerInvariant()},\n" +
                   $"  \"unplaced\": {_unplaced.ToString().ToLowerInvariant()},\n" +
                   $"  \"onLeftmostDisplay\": {_onLeftmost.ToString().ToLowerInvariant()},\n" +
                   $"  \"placedByMod\": {_placedByMod.ToString().ToLowerInvariant()},\n" +
                   $"  \"applyCount\": {_applyCount},\n" +
                   $"  \"reason\": \"{Escape(_lastReason)}\",\n" +
                   $"  \"lifecycle\": \"{Escape(_lastLifecycle)}\",\n" +
                   $"  \"hwnd\": {_hwnd.ToInt64()},\n" +
                   $"  \"windowRect\": {(_hasRect ? $"{{\"left\":{_rectLeft},\"top\":{_rectTop},\"right\":{_rectRight},\"bottom\":{_rectBottom}}}" : "null")},\n" +
                   $"  \"mechanism\": \"Bannerlord window held on the leftmost display while another app or game uses the other display; SWP_NOZORDER|SWP_NOACTIVATE; enforced at module load, every lifecycle hook, and every application tick\"\n" +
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
                   $"    \"windowFound\": {_windowFound.ToString().ToLowerInvariant()},\n" +
                   $"    \"onLeftmostDisplay\": {_onLeftmost.ToString().ToLowerInvariant()},\n" +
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
                   $"    \"mechanism\": \"Bannerlord stays on the leftmost display on multi-display computers while another app or game uses the other display; never activates the game when unfocused; no-op on a single display\"\n" +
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
