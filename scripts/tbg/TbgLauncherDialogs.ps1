# Deterministic launcher dialog response host (Strangler replacement for agent/manual clicks).
# Known launcher dialogs are deterministic: CAUTION Confirm, Module Mismatch Yes, Safe Mode No,
# Crash Reporter No. Code must detect and clear each one within 2000 ms. No human gate.
# The decision table is TbgBootPlanner.ps1 rules TBG-BOOT-04..TBG-BOOT-07.
# This file only observes and clicks the known dialog controls in the launcher process/window.

if (-not ('TbgLauncherDialogHost' -as [type])) {
    $dialogHostSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Automation;

public class TbgLauncherDialogAction
{
    public string Kind = "";
    public string RuleId = "";
    public string Click = "";
    public bool Detected = false;
    public bool Clicked = false;
    public bool Cleared = false;
    public long ElapsedMs = 0;
    public string Method = "";
    public string Detail = "";
}

public static class TbgLauncherDialogHost
{
    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hWnd, ref POINT lpPoint);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextLength(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, System.Text.StringBuilder text, int maxCount);

    private const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
    private const uint MOUSEEVENTF_LEFTUP = 0x0004;
    private const uint KEYEVENTF_KEYUP = 0x0002;
    private const uint WM_LBUTTONDOWN = 0x0201;
    private const uint WM_LBUTTONUP = 0x0202;

    private static string Norm(string s)
    {
        if (string.IsNullOrEmpty(s)) return "";
        return s.Replace("&", "").Trim().ToLowerInvariant();
    }

    private static List<AutomationElement> GetRoots(int pid, long hwnd)
    {
        var roots = new List<AutomationElement>();
        var seen = new HashSet<long>();
        if (hwnd != 0)
        {
            try
            {
                var fromHandle = AutomationElement.FromHandle(new IntPtr(hwnd));
                if (fromHandle != null)
                {
                    roots.Add(fromHandle);
                    try { seen.Add(fromHandle.Current.NativeWindowHandle); } catch { }
                }
            }
            catch { }
        }
        try
        {
            var cond = new PropertyCondition(AutomationElement.ProcessIdProperty, pid);
            var windows = AutomationElement.RootElement.FindAll(TreeScope.Children, cond);
            foreach (AutomationElement window in windows)
            {
                try
                {
                    var handle = window.Current.NativeWindowHandle;
                    if (seen.Contains(handle)) continue;
                    seen.Add(handle);
                    roots.Add(window);
                }
                catch { }
            }
        }
        catch { }
        return roots;
    }

    private static bool ScopeHasFragment(AutomationElement scope, params string[] fragments)
    {
        if (scope == null) return false;
        try
        {
            var title = scope.Current.Name ?? "";
            foreach (var fragment in fragments)
            {
                if (!string.IsNullOrWhiteSpace(fragment) && title.IndexOf(fragment, StringComparison.OrdinalIgnoreCase) >= 0) return true;
            }
        }
        catch { }
        var controlTypes = new[] { ControlType.Text, ControlType.Button, ControlType.Custom, ControlType.Group, ControlType.Pane, ControlType.Document };
        foreach (var controlType in controlTypes)
        {
            try
            {
                var typeCondition = new PropertyCondition(AutomationElement.ControlTypeProperty, controlType);
                var elements = scope.FindAll(TreeScope.Descendants, typeCondition);
                foreach (AutomationElement element in elements)
                {
                    try
                    {
                        var name = element.Current.Name ?? "";
                        foreach (var fragment in fragments)
                        {
                            if (!string.IsNullOrWhiteSpace(fragment) && name.IndexOf(fragment, StringComparison.OrdinalIgnoreCase) >= 0) return true;
                        }
                    }
                    catch { }
                }
            }
            catch { }
        }
        return false;
    }

    private static AutomationElement FindScope(List<AutomationElement> roots, string[] titleFragments, string[] contentFragments)
    {
        foreach (var root in roots)
        {
            try
            {
                var title = root.Current.Name ?? "";
                foreach (var fragment in titleFragments)
                {
                    if (!string.IsNullOrWhiteSpace(fragment) && title.IndexOf(fragment, StringComparison.OrdinalIgnoreCase) >= 0) return root;
                }
            }
            catch { }
        }
        foreach (var root in roots)
        {
            if (ScopeHasFragment(root, contentFragments)) return root;
        }
        return null;
    }

    private static AutomationElement FindButton(AutomationElement scope, string[] names)
    {
        if (scope == null) return null;
        var controlTypes = new[] { ControlType.Button, ControlType.Custom, ControlType.Hyperlink };
        foreach (var controlType in controlTypes)
        {
            try
            {
                var typeCondition = new PropertyCondition(AutomationElement.ControlTypeProperty, controlType);
                var elements = scope.FindAll(TreeScope.Descendants, typeCondition);
                foreach (AutomationElement element in elements)
                {
                    try
                    {
                        var normalized = Norm(element.Current.Name);
                        foreach (var name in names)
                        {
                            if (normalized == Norm(name)) return element;
                        }
                    }
                    catch { }
                }
            }
            catch { }
        }
        return null;
    }

    private static bool InvokeElement(AutomationElement element)
    {
        if (element == null) return false;
        try
        {
            object pattern;
            if (element.TryGetCurrentPattern(InvokePattern.Pattern, out pattern))
            {
                ((InvokePattern)pattern).Invoke();
                return true;
            }
        }
        catch { }
        return false;
    }

    private static bool ClickClientPoint(IntPtr hwnd, int x, int y)
    {
        if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return false;
        SetForegroundWindow(hwnd);
        System.Threading.Thread.Sleep(80);
        if (GetForegroundWindow() != hwnd)
        {
            // The launcher is behind another app or focus is locked: a real mouse click would
            // land on the covering window. Post the click directly to the bound launcher window
            // so the deterministic response does not wait on foreground.
            IntPtr lParam = (IntPtr)(((y & 0xffff) << 16) | (x & 0xffff));
            PostMessage(hwnd, WM_LBUTTONDOWN, (IntPtr)1, lParam);
            System.Threading.Thread.Sleep(40);
            PostMessage(hwnd, WM_LBUTTONUP, IntPtr.Zero, lParam);
            return true;
        }
        var pt = new POINT { X = x, Y = y };
        if (!ClientToScreen(hwnd, ref pt)) return false;
        SetCursorPos(pt.X, pt.Y);
        System.Threading.Thread.Sleep(40);
        mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, UIntPtr.Zero);
        mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, UIntPtr.Zero);
        return true;
    }

    private static bool IsDialogCleared(int pid, long hwnd)
    {
        if (hwnd != 0)
        {
            var h = new IntPtr(hwnd);
            if (!IsWindow(h)) return true;
            var len = GetWindowTextLength(h);
            if (len > 0)
            {
                var sb = new System.Text.StringBuilder(len + 2);
                GetWindowText(h, sb, sb.Capacity);
                var title = sb.ToString();
                // After Confirm the launcher window becomes the game window; the dialog is gone.
                if (title.IndexOf("Singleplayer PID", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    title.IndexOf("Multiplayer PID", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            }
        }
        return string.IsNullOrEmpty(DetectKind(pid, hwnd));
    }

    private static bool ClickClientFraction(IntPtr hwnd, double[] xs, double[] ys)
    {
        if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return false;
        RECT rect;
        if (!GetClientRect(hwnd, out rect)) return false;
        int w = rect.Right - rect.Left;
        int h = rect.Bottom - rect.Top;
        if (w <= 0 || h <= 0) return false;
        SetForegroundWindow(hwnd);
        System.Threading.Thread.Sleep(80);
        for (int i = 0; i < Math.Min(xs.Length, ys.Length); i++)
        {
            if (!ClickClientPoint(hwnd, (int)(w * xs[i]), (int)(h * ys[i]))) continue;
            if (i + 1 < Math.Min(xs.Length, ys.Length)) System.Threading.Thread.Sleep(120);
        }
        return true;
    }

    private static IntPtr ResolveCaptureHwnd(int pid, long hwnd)
    {
        if (hwnd != 0 && IsWindow(new IntPtr(hwnd))) return new IntPtr(hwnd);
        var roots = GetRoots(pid, hwnd);
        foreach (var root in roots)
        {
            try
            {
                var handle = root.Current.NativeWindowHandle;
                if (handle != 0 && IsWindow(new IntPtr(handle))) return new IntPtr(handle);
            }
            catch { }
        }
        return IntPtr.Zero;
    }

    private static Bitmap CaptureWindow(IntPtr hwnd)
    {
        RECT rect;
        if (!GetWindowRect(hwnd, out rect)) return null;
        int w = rect.Right - rect.Left;
        int h = rect.Bottom - rect.Top;
        if (w <= 0 || h <= 0) return null;
        try
        {
            var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                IntPtr hdc = g.GetHdc();
                try { PrintWindow(hwnd, hdc, 2); }
                finally { g.ReleaseHdc(hdc); }
            }
            return bmp;
        }
        catch { return null; }
    }

    private static double Lum(Color c)
    {
        return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B;
    }

    // The Bannerlord launcher renders every dialog in one custom-drawn pane with no UI Automation
    // descendants, so UIA text detection cannot see the dependency CAUTION dialog (issue #178).
    // Signature (relative to the borderless window): dark dialog interior, bright centered heading
    // in the title band, gold frame on the left edge, and a bright Confirm label in the button row.
    // The button row is rightmost-bright-text-cluster "Confirm" beside "Cancel"; we return that
    // cluster's center in client pixels so the deterministic click lands on the observed control.
    private static bool DetectCautionPixels(int pid, long hwnd, out Rectangle confirmClientRect)
    {
        confirmClientRect = Rectangle.Empty;
        IntPtr target = ResolveCaptureHwnd(pid, hwnd);
        if (target == IntPtr.Zero) return false;
        using (var bmp = CaptureWindow(target))
        {
            if (bmp == null) return false;
            int w = bmp.Width;
            int h = bmp.Height;
            if (w < 200 || h < 120) return false;
            int dark = 0, total = 0;
            for (int y = (int)(h * 0.35); y < (int)(h * 0.85); y += 3)
            {
                for (int x = (int)(w * 0.15); x < (int)(w * 0.85); x += 3)
                {
                    total++;
                    if (Lum(bmp.GetPixel(x, y)) < 45) dark++;
                }
            }
            if (total == 0 || ((double)dark / total) < 0.80) return false;
            int bright = 0;
            for (int y = (int)(h * 0.22); y < (int)(h * 0.32); y++)
            {
                for (int x = (int)(w * 0.35); x < (int)(w * 0.65); x++)
                {
                    if (Lum(bmp.GetPixel(x, y)) > 150) bright++;
                }
            }
            if (bright < 100) return false;
            int gold = 0, goldTotal = 0;
            for (int y = (int)(h * 0.1); y < (int)(h * 0.9); y += 2)
            {
                for (int x = 0; x < (int)(w * 0.15); x += 2)
                {
                    goldTotal++;
                    Color c = bmp.GetPixel(x, y);
                    if (c.R > 120 && c.G > 85 && c.B < 100 && (c.R - c.B) > 60) gold++;
                }
            }
            if (goldTotal == 0 || ((double)gold / goldTotal) < 0.08) return false;
            // Find the rightmost bright text cluster in the button row (Confirm, right of Cancel).
            int y0 = (int)(h * 0.92);
            int y1 = (int)(h * 0.955);
            int xMin = (int)(w * 0.25);
            int xMax = (int)(w * 0.75);
            int bestStart = -1, bestEnd = -1, segStart = -1, prevX = -100;
            for (int x = xMin; x <= xMax; x++)
            {
                bool hasText = false;
                for (int y = y0; y < y1; y++)
                {
                    if (Lum(bmp.GetPixel(x, y)) > 65) { hasText = true; break; }
                }
                if (hasText)
                {
                    if (segStart < 0) segStart = x;
                    prevX = x;
                }
                else if (segStart >= 0 && x - prevX > 8)
                {
                    if ((prevX - segStart) >= 12) { bestStart = segStart; bestEnd = prevX; }
                    segStart = -1;
                }
            }
            if (segStart >= 0 && (prevX - segStart) >= 12) { bestStart = segStart; bestEnd = prevX; }
            if (bestStart >= 0)
            {
                int cx = (bestStart + bestEnd) / 2;
                int cy = (y0 + y1) / 2;
                confirmClientRect = new Rectangle(cx - 6, cy - 6, 12, 12);
            }
            else
            {
                confirmClientRect = new Rectangle((int)(w * 0.53), (int)(h * 0.937), 12, 12);
            }
            return true;
        }
    }

    private static bool SendAltN()
    {
        keybd_event(0x12, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x4E, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x4E, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        keybd_event(0x12, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        return true;
    }

    public static string DetectKind(int pid, long hwnd)
    {
        var roots = GetRoots(pid, hwnd);
        if (roots.Count == 0) return "";
        // Strict precedence matches TbgBootPlanner TBG-BOOT-04..TBG-BOOT-07.
        if (FindScope(roots, new[] { "* _*", "Crash Reporter", "Bannerlord has crashed" }, new[] { "Crash Reporter" }) != null) return "CRASH_REPORTER";
        if (FindScope(roots, new[] { "Safe Mode" }, new[] { "Safe Mode" }) != null) return "SAFE_MODE";
        if (FindScope(roots, new[] { "Module Mismatch" }, new[] { "Module Mismatch", "different modules" }) != null) return "MODULE_MISMATCH";
        if (FindScope(roots, new[] { "CAUTION" }, new[] { "CAUTION" }) != null) return "CAUTION";
        Rectangle ignored;
        if (DetectCautionPixels(pid, hwnd, out ignored)) return "CAUTION";
        return "";
    }

    private static bool TryClick(int pid, long hwnd, string kind, out string method, out string detail)
    {
        method = "";
        detail = "";
        var roots = GetRoots(pid, hwnd);
        if (kind == "CRASH_REPORTER")
        {
            var scope = FindScope(roots, new[] { "* _*", "Crash Reporter", "Bannerlord has crashed" }, new[] { "Crash Reporter" });
            var button = FindButton(scope, new[] { "No", "&No", "Close", "Cancel" });
            if (InvokeElement(button)) { method = "uia_invoke"; return true; }
            try { if (scope != null) SetForegroundWindow(new IntPtr(scope.Current.NativeWindowHandle)); } catch { }
            method = "alt_n_fallback";
            return SendAltN();
        }
        if (kind == "SAFE_MODE")
        {
            var scope = FindScope(roots, new[] { "Safe Mode" }, new[] { "Safe Mode" });
            var button = FindButton(scope, new[] { "No", "&No", "NO" });
            if (InvokeElement(button)) { method = "uia_invoke"; return true; }
            try { if (scope != null) SetForegroundWindow(new IntPtr(scope.Current.NativeWindowHandle)); } catch { }
            method = "alt_n_fallback";
            return SendAltN();
        }
        if (kind == "MODULE_MISMATCH")
        {
            var scope = FindScope(roots, new[] { "Module Mismatch" }, new[] { "Module Mismatch", "different modules" });
            var button = FindButton(scope, new[] { "Yes", "&Yes", "YES" });
            if (InvokeElement(button)) { method = "uia_invoke"; return true; }
            long scopeHwnd = 0;
            try { if (scope != null) scopeHwnd = scope.Current.NativeWindowHandle; } catch { }
            if (scopeHwnd == 0) scopeHwnd = hwnd;
            if (scopeHwnd != 0 && ClickClientFraction(new IntPtr(scopeHwnd), new[] { 0.54, 0.56, 0.52 }, new[] { 0.58, 0.56, 0.60 }))
            {
                method = "client_fraction_fallback";
                return true;
            }
            detail = "module mismatch dialog found but no clickable Yes control";
            return false;
        }
        if (kind == "CAUTION")
        {
            var scope = FindScope(roots, new[] { "CAUTION" }, new[] { "CAUTION" });
            var button = FindButton(scope, new[] { "Confirm", "CONFIRM", "&Confirm", "OK" });
            if (InvokeElement(button)) { method = "uia_invoke"; return true; }
            Rectangle confirmRect;
            if (DetectCautionPixels(pid, hwnd, out confirmRect))
            {
                IntPtr targetHwnd = ResolveCaptureHwnd(pid, hwnd);
                if (targetHwnd != IntPtr.Zero && ClickClientPoint(targetHwnd, confirmRect.X + confirmRect.Width / 2, confirmRect.Y + confirmRect.Height / 2))
                {
                    method = "pixel_signature_confirm_click";
                    return true;
                }
            }
            long scopeHwnd = 0;
            try { if (scope != null) scopeHwnd = scope.Current.NativeWindowHandle; } catch { }
            if (scopeHwnd == 0) scopeHwnd = hwnd;
            if (scopeHwnd != 0 && ClickClientFraction(new IntPtr(scopeHwnd), new[] { 0.53, 0.50, 0.47 }, new[] { 0.938, 0.93, 0.92 }))
            {
                method = "client_fraction_fallback";
                return true;
            }
            detail = "CAUTION dialog found but no clickable Confirm control";
            return false;
        }
        return false;
    }

    public static TbgLauncherDialogAction Respond(int pid, long hwnd)
    {
        var result = new TbgLauncherDialogAction();
        var watch = Stopwatch.StartNew();
        string kind = DetectKind(pid, hwnd);
        if (string.IsNullOrEmpty(kind))
        {
            result.ElapsedMs = watch.ElapsedMilliseconds;
            return result;
        }
        result.Detected = true;
        result.Kind = kind;
        if (kind == "CRASH_REPORTER") { result.RuleId = "TBG-BOOT-04"; result.Click = "No"; }
        else if (kind == "SAFE_MODE") { result.RuleId = "TBG-BOOT-05"; result.Click = "No"; }
        else if (kind == "MODULE_MISMATCH") { result.RuleId = "TBG-BOOT-06"; result.Click = "Yes"; }
        else if (kind == "CAUTION") { result.RuleId = "TBG-BOOT-07"; result.Click = "Confirm"; }

        string method;
        string detail;
        result.Clicked = TryClick(pid, hwnd, kind, out method, out detail);
        result.Method = method;
        result.Detail = detail;

        if (result.Clicked)
        {
            // Deterministic response budget: the dialog must be cleared within 2000 ms of detection.
            while (watch.ElapsedMilliseconds < 2000)
            {
                System.Threading.Thread.Sleep(100);
                if (IsDialogCleared(pid, hwnd))
                {
                    result.Cleared = true;
                    break;
                }
            }
        }
        result.ElapsedMs = watch.ElapsedMilliseconds;
        return result;
    }
}
'@
    # Windows PowerShell 5.1 (Forge.cmd) and PowerShell 7 have different assembly names for
    # drawing and WinForms. Try the runtime's own set, then the other set, so the deterministic
    # dialog host loads in both shells instead of blocking game load on an Add-Type error.
    $assemblySets = if ($PSVersionTable.PSEdition -eq 'Core') {
        @(
            @('UIAutomationClient', 'UIAutomationTypes', 'System.Drawing.Common', 'System.Drawing.Primitives', 'System.Private.Windows.GdiPlus', 'System.Private.Windows.Core', 'System.Windows.Forms', 'System.dll', 'System.Core.dll', 'System.Collections.dll', 'System.Threading.Thread.dll'),
            @('UIAutomationClient', 'UIAutomationTypes', 'System.Drawing', 'System.Windows.Forms', 'System.dll', 'System.Core.dll')
        )
    } else {
        @(
            @('UIAutomationClient', 'UIAutomationTypes', 'System.Drawing', 'System.Windows.Forms', 'System.dll', 'System.Core.dll'),
            @('UIAutomationClient', 'UIAutomationTypes', 'System.Drawing.Common', 'System.Windows.Forms', 'System.dll', 'System.Core.dll')
        )
    }
    $loaded = $false
    foreach ($set in $assemblySets) {
        try {
            Add-Type -TypeDefinition $dialogHostSource -ReferencedAssemblies $set -ErrorAction Stop
            $loaded = $true
            break
        }
        catch {
            if ('TbgLauncherDialogHost' -as [type]) { $loaded = $true; break }
        }
    }
    if (-not $loaded) { throw 'TbgLauncherDialogHost failed to compile in this PowerShell runtime.' }
}

function Get-TbgLauncherDialogDetection {
    param(
        [Parameter(Mandatory = $true)][int]$TargetPid,
        [long]$Hwnd = 0
    )
    $kind = [TbgLauncherDialogHost]::DetectKind($TargetPid, $Hwnd)
    $ruleId = ''
    $click = ''
    switch ($kind) {
        'CRASH_REPORTER' { $ruleId = 'TBG-BOOT-04'; $click = 'No' }
        'SAFE_MODE' { $ruleId = 'TBG-BOOT-05'; $click = 'No' }
        'MODULE_MISMATCH' { $ruleId = 'TBG-BOOT-06'; $click = 'Yes' }
        'CAUTION' { $ruleId = 'TBG-BOOT-07'; $click = 'Confirm' }
    }
    return [pscustomobject][ordered]@{
        detected = (-not [string]::IsNullOrEmpty($kind))
        kind = $kind
        ruleId = $ruleId
        click = $click
    }
}

function Invoke-TbgLauncherDialogResponse {
    param(
        [Parameter(Mandatory = $true)][int]$TargetPid,
        [long]$Hwnd = 0
    )
    $r = [TbgLauncherDialogHost]::Respond($TargetPid, $Hwnd)
    return [pscustomobject][ordered]@{
        detected = [bool]$r.Detected
        kind = [string]$r.Kind
        ruleId = [string]$r.RuleId
        click = [string]$r.Click
        clicked = [bool]$r.Clicked
        cleared = [bool]$r.Cleared
        elapsedMs = [long]$r.ElapsedMs
        method = [string]$r.Method
        detail = [string]$r.Detail
    }
}
