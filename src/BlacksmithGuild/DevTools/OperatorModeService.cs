using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    public enum LifecycleMode
    {
        AutoTraverse = 0,
        Tandem = 1
    }

    public sealed class OperatorPresenceSnapshot
    {
        public LifecycleMode Mode { get; set; }
        public bool GameForeground { get; set; }
        public long SystemIdleMs { get; set; }
        public bool OperatorInputActive { get; set; }
        public bool OperatorPresent => GameForeground;
        public bool AutoTraverseAllowed => Mode == LifecycleMode.AutoTraverse && !GameForeground && AutoTravelConsentService.Enabled;
        public bool OperatorDrivenTravel => Mode == LifecycleMode.Tandem || GameForeground;
        public bool BackgroundOnly => OperatorInputActive;
        public bool SafeForMutatingWork => !OperatorInputActive;
    }

    /// <summary>
    /// Shared lifecycle mode and operator-presence gate. All mutating lifecycles use
    /// this gate so clicking around in Bannerlord pauses automation and resumes on idle.
    /// Natural map traversal is the default (tandem: auto-iterate at visited settlements).
    /// Auto mode may request auto-travel, but AutoTravelConsentService requires the
    /// auto-travel setting explicitly on (default off) and an affirmative center-screen answer. Toggle
    /// from the native console with tbg.lifecycle_mode auto|tandem|toggle|status or Smithing.cmd mode.
    /// </summary>
    public static class OperatorModeService
    {
        public const string Schema = "tbg.lifecycle-mode/v1";
        public const string FileName = "BlacksmithGuild_LifecycleMode.json";
        public const string NativeConsoleCommand = "lifecycle_mode";
        public const int OperatorIdleThresholdMs = 3000;
        private const int SnapshotCacheMs = 50;

        private static readonly string ModePath = Path.Combine(BasePath.Name, FileName);
        private static readonly object ModeLock = new object();
        private static readonly Regex ModeRegex = new Regex("\"mode\"\\s*:\\s*\"([^\"]+)\"", RegexOptions.Compiled | RegexOptions.IgnoreCase);
        private static readonly Regex ExplicitAutoTraverseRegex = new Regex("\"explicitAutoTraverse\"\\s*:\\s*(true|false)", RegexOptions.Compiled | RegexOptions.IgnoreCase);

        private static bool _modeLoaded;
        private static DateTime _lastModeFileCheckUtc = DateTime.MinValue;
        private static DateTime _lastModeWriteUtc = DateTime.MinValue;
        private static LifecycleMode _mode = LifecycleMode.Tandem;
        private static OperatorPresenceSnapshot _cachedSnapshot;
        private static DateTime _cachedSnapshotUtc = DateTime.MinValue;

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

        [StructLayout(LayoutKind.Sequential)]
        private struct LASTINPUTINFO
        {
            public uint cbSize;
            public uint dwTime;
        }

        public static LifecycleMode Mode
        {
            get
            {
                EnsureModeLoaded();
                lock (ModeLock)
                {
                    return _mode;
                }
            }
        }

        public static string ModeKey(LifecycleMode mode)
        {
            return mode == LifecycleMode.Tandem ? "tandem" : "auto";
        }

        public static string ModeDisplayName(LifecycleMode mode)
        {
            return mode == LifecycleMode.Tandem ? "tandem" : "auto-traverse";
        }

        public static string ModeRule(LifecycleMode mode)
        {
            return mode == LifecycleMode.Tandem
                ? "tandem (default): natural operator-driven map travel; auto-iterate trade, resupply and smithing at settlements the operator visits; never auto-travel; pause on operator input and wait for idle"
                : "auto-traverse: requests auto-travel only through the center trait-style inquiry, and only when the auto-travel setting is explicitly on (default off) and the operator answers yes; otherwise waits for natural operator travel; no teleport; pause on operator input and wait for idle";
        }

        public static OperatorPresenceSnapshot GetSnapshot()
        {
            var now = DateTime.UtcNow;
            if (_cachedSnapshot != null && (now - _cachedSnapshotUtc).TotalMilliseconds < SnapshotCacheMs)
            {
                return _cachedSnapshot;
            }

            var foreground = IsGameForeground();
            var idleMs = ReadSystemIdleMs();
            var active = foreground && (idleMs < 0 || idleMs < OperatorIdleThresholdMs);
            _cachedSnapshot = new OperatorPresenceSnapshot
            {
                Mode = Mode,
                GameForeground = foreground,
                SystemIdleMs = idleMs,
                OperatorInputActive = active
            };
            _cachedSnapshotUtc = now;
            return _cachedSnapshot;
        }

        public static bool IsOperatorInputActive()
        {
            return GetSnapshot().OperatorInputActive;
        }

        public static bool IsMutatingWorkAllowed()
        {
            return !IsOperatorInputActive();
        }

        public static bool IsOperatorDrivenTravel()
        {
            return GetSnapshot().OperatorDrivenTravel;
        }

        public static bool IsAutoTraverseAllowed()
        {
            return GetSnapshot().AutoTraverseAllowed;
        }

        public static bool TryParseMode(string raw, out LifecycleMode mode)
        {
            mode = LifecycleMode.Tandem;
            var value = (raw ?? string.Empty).Trim().ToLowerInvariant();
            if (value == "auto" || value == "auto-traverse" || value == "auto_traverse"
                || value == "autotraverse" || value == "absent" || value == "1")
            {
                mode = LifecycleMode.AutoTraverse;
                return true;
            }

            if (value == "tandem" || value == "present" || value == "tandem-iterate" || value == "2")
            {
                mode = LifecycleMode.Tandem;
                return true;
            }

            return false;
        }

        public static bool SetMode(LifecycleMode mode, out string error)
        {
            error = null;
            try
            {
                var dir = Path.GetDirectoryName(ModePath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                var json =
                    "{\n" +
                    "  \"schema\": \"" + Schema + "\",\n" +
                    "  \"mode\": \"" + ModeKey(mode) + "\",\n" +
                    "  \"explicitAutoTraverse\": " + (mode == LifecycleMode.AutoTraverse ? "true" : "false") + ",\n" +
                    "  \"updatedUtc\": \"" + DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture) + "\"\n" +
                    "}\n";
                File.WriteAllText(ModePath, json, new UTF8Encoding(false));
                lock (ModeLock)
                {
                    _mode = mode;
                    _modeLoaded = true;
                    _lastModeWriteUtc = File.GetLastWriteTimeUtc(ModePath);
                }

                _cachedSnapshot = null;
                return true;
            }
            catch (Exception ex)
            {
                error = ex.Message;
                return false;
            }
        }

        public static string ExecuteCommand(string action)
        {
            var value = (action ?? string.Empty).Trim().ToLowerInvariant();
            if (value.Length == 0 || value == "status")
            {
                var snapshot = GetSnapshot();
                return "tbg.lifecycle_mode: " + ModeKey(snapshot.Mode) + " (" + ModeDisplayName(snapshot.Mode) + ")"
                    + "; foreground=" + snapshot.GameForeground
                    + "; idleMs=" + snapshot.SystemIdleMs.ToString(CultureInfo.InvariantCulture)
                    + "; operatorInput=" + (snapshot.OperatorInputActive ? "active" : "idle")
                    + "; operatorPresent=" + (snapshot.OperatorPresent ? "true" : "false")
                    + "; operatorDrivenTravel=" + (snapshot.OperatorDrivenTravel ? "true" : "false")
                    + "; autoTraverseAllowed=" + (snapshot.AutoTraverseAllowed ? "true" : "false")
                    + "; rule=" + ModeRule(snapshot.Mode);
            }

            if (value == "toggle")
            {
                return SetMode(Mode == LifecycleMode.AutoTraverse ? LifecycleMode.Tandem : LifecycleMode.AutoTraverse, out var toggleError)
                    ? "tbg.lifecycle_mode: " + ModeKey(Mode) + " (" + ModeDisplayName(Mode) + ")"
                    : "tbg.lifecycle_mode: failed: " + toggleError;
            }

            if (!TryParseMode(value, out var parsed))
            {
                return "Usage: tbg.lifecycle_mode [auto|tandem|toggle|status]";
            }

            return SetMode(parsed, out var error)
                ? "tbg.lifecycle_mode: " + ModeKey(parsed) + " (" + ModeDisplayName(parsed) + "); " + ModeRule(parsed)
                : "tbg.lifecycle_mode: failed: " + error;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction(NativeConsoleCommand, "tbg")]
        public static string LifecycleModeNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0 ? "status" : arguments[0];
            return ExecuteCommand(action);
        }

        private static void EnsureModeLoaded()
        {
            var now = DateTime.UtcNow;
            lock (ModeLock)
            {
                if (_modeLoaded && (now - _lastModeFileCheckUtc).TotalMilliseconds < 1000)
                {
                    return;
                }

                _lastModeFileCheckUtc = now;
                try
                {
                    if (!File.Exists(ModePath))
                    {
                        _modeLoaded = true;
                        return;
                    }

                    var stamp = File.GetLastWriteTimeUtc(ModePath);
                    if (_modeLoaded && stamp == _lastModeWriteUtc)
                    {
                        return;
                    }

                    var text = File.ReadAllText(ModePath);
                    var match = ModeRegex.Match(text);
                    if (match.Success && TryParseMode(match.Groups[1].Value, out var parsed))
                    {
                        // Fail-safe migration: an old bare "mode":"auto" file (written before
                        // explicit opt-in existed) is treated as tandem. Auto mode needs the
                        // explicitAutoTraverse marker written by SetMode / Smithing.cmd mode auto.
                        var optInMatch = ExplicitAutoTraverseRegex.Match(text);
                        var explicitAuto = optInMatch.Success
                            && string.Equals(optInMatch.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
                        _mode = parsed == LifecycleMode.AutoTraverse && !explicitAuto
                            ? LifecycleMode.Tandem
                            : parsed;
                    }

                    _lastModeWriteUtc = stamp;
                    _modeLoaded = true;
                }
                catch
                {
                    _modeLoaded = true;
                }
            }
        }

        private static bool IsGameForeground()
        {
            try
            {
                var handle = GetForegroundWindow();
                if (handle == IntPtr.Zero)
                {
                    return false;
                }

                GetWindowThreadProcessId(handle, out var processId);
                return processId == (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
            }
            catch
            {
                return false;
            }
        }

        private static long ReadSystemIdleMs()
        {
            try
            {
                var info = new LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO)) };
                if (!GetLastInputInfo(ref info))
                {
                    return -1;
                }

                var elapsed = unchecked((uint)Environment.TickCount - info.dwTime);
                return elapsed;
            }
            catch
            {
                return -1;
            }
        }
    }
}
