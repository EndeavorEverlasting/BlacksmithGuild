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
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hWnd, ref POINT lpPoint);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

    private const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
    private const uint MOUSEEVENTF_LEFTUP = 0x0004;
    private const uint KEYEVENTF_KEYUP = 0x0002;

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
            var pt = new POINT { X = (int)(w * xs[i]), Y = (int)(h * ys[i]) };
            if (!ClientToScreen(hwnd, ref pt)) continue;
            SetCursorPos(pt.X, pt.Y);
            System.Threading.Thread.Sleep(40);
            mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, UIntPtr.Zero);
            mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, UIntPtr.Zero);
            if (i + 1 < Math.Min(xs.Length, ys.Length)) System.Threading.Thread.Sleep(120);
        }
        return true;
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
            long scopeHwnd = 0;
            try { if (scope != null) scopeHwnd = scope.Current.NativeWindowHandle; } catch { }
            if (scopeHwnd == 0) scopeHwnd = hwnd;
            if (scopeHwnd != 0 && ClickClientFraction(new IntPtr(scopeHwnd), new[] { 0.48, 0.50, 0.47 }, new[] { 0.93, 0.94, 0.92 }))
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
                if (string.IsNullOrEmpty(DetectKind(pid, hwnd)))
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
    try {
        Add-Type -TypeDefinition $dialogHostSource -ReferencedAssemblies @(
            'UIAutomationClient',
            'UIAutomationTypes',
            'System.Windows.Forms',
            'System.dll',
            'System.Core.dll',
            'System.Collections.dll',
            'System.Threading.Thread.dll'
        ) -ErrorAction Stop
    }
    catch {
        if (-not ('TbgLauncherDialogHost' -as [type])) { throw }
    }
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
