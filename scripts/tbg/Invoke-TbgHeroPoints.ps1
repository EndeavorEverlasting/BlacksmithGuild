# Grant arbitrary unspent attribute/focus points to the current main hero.
# Default path uses Bannerlord's native developer console (Alt+`); the game stays open.
# -ViaInbox writes BlacksmithGuild_PointsGrant.json and sends the TBG GrantProgressionPoints command.
param(
    [ValidateRange(0, 1000000)]
    [int]$AttributePoints = 0,
    [ValidateRange(0, 1000000)]
    [int]$FocusPoints = 0,
    [switch]$ViaInbox,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

if ($AttributePoints -le 0 -and $FocusPoints -le 0) {
    throw 'Specify -AttributePoints N and/or -FocusPoints N (whole numbers 1..1000000). Example: .\Grant-TbgHeroPoints.cmd -AttributePoints 100 -FocusPoints 100'
}

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot

function Assert-TbgCampaignMapSurface {
    param([string]$BannerlordRoot)

    $statusPath = Join-Path $BannerlordRoot 'BlacksmithGuild_Status.json'
    if (-not (Test-Path -LiteralPath $statusPath)) {
        Write-Host 'Status JSON not found; continuing without campaign map-surface check.' -ForegroundColor Yellow
        return
    }

    try {
        $status = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    }
    catch {
        Write-Host "Could not read status JSON map surface: $($_.Exception.Message)" -ForegroundColor Yellow
        return
    }

    $surface = [string]$status.session.readinessSurface
    if (-not [string]::IsNullOrWhiteSpace($surface) -and $surface -ne 'map_surface') {
        throw "Bannerlord is not on the campaign map (session.readinessSurface=$surface). Close town/inventory screens and return to the map, then rerun. The game stays open; nothing was sent."
    }
}

if ($ViaInbox) {
    $grantPath = Join-Path $bannerlordRoot 'BlacksmithGuild_PointsGrant.json'
    $payload = [ordered]@{
        addAttributePoints = $AttributePoints
        addFocusPoints    = $FocusPoints
    }
    if ($DryRun) {
        Write-Host "DryRun: would write $grantPath"
        $payload | ConvertTo-Json
        Write-Host "DryRun: would run .\forge.ps1 -Command GrantProgressionPoints -Wait"
        exit 0
    }

    Assert-TbgCampaignMapSurface -BannerlordRoot $bannerlordRoot
    $payload | ConvertTo-Json | Set-Content -LiteralPath $grantPath -Encoding UTF8
    Write-Host "Wrote point grant file: $grantPath (attribute +$AttributePoints, focus +$FocusPoints)" -ForegroundColor Green
    Write-Host 'Sending GrantProgressionPoints to the running mod file inbox (requires campaign map and a reload with the GrantProgressionPoints command).' -ForegroundColor Cyan
    & (Join-Path $repoRoot 'forge.ps1') -Command GrantProgressionPoints -Wait
    exit $LASTEXITCODE
}

$commands = New-Object System.Collections.Generic.List[string]
$commands.Add('config.cheat_mode 1')
if ($AttributePoints -gt 0) {
    $commands.Add("campaign.add_attribute_points_to_hero $AttributePoints")
}
if ($FocusPoints -gt 0) {
    $commands.Add("campaign.add_focus_points_to_hero $FocusPoints")
}

if ($DryRun) {
    Write-Host 'DryRun: native dev console commands (Alt+`), nothing sent:'
    foreach ($command in $commands) {
        Write-Host "  $command"
    }
    exit 0
}

Assert-TbgCampaignMapSurface -BannerlordRoot $bannerlordRoot
$consoleSource = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class TbgHeroPointConsole
{
    private const string GameProcessName = "Bannerlord";
    private const string GameProcessNameAlt = "TaleWorlds.MountAndBlade";
    private const string LauncherProcessName = "TaleWorlds.MountAndBlade.Launcher";
    private const int SW_RESTORE = 9;
    private const uint INPUT_KEYBOARD = 1;
    private const uint KEYEVENTF_KEYUP = 0x0002;
    private const uint KEYEVENTF_UNICODE = 0x0004;
    private const uint KEYEVENTF_SCANCODE = 0x0008;
    private const uint CF_UNICODETEXT = 13;
    private const uint GMEM_MOVEABLE = 0x0002;
    private const ushort VK_MENU = 0x12;
    private const ushort VK_CONTROL = 0x11;
    private const ushort V = 0x56;
    private const ushort VK_OEM_3 = 0xC0;
    private const ushort VK_RETURN = 0x0D;

    [StructLayout(LayoutKind.Sequential)]
    private struct INPUT
    {
        public uint type;
        public InputUnion U;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MOUSEINPUT mi;
        [FieldOffset(0)] public KEYBDINPUT ki;
        [FieldOffset(0)] public HARDWAREINPUT hi;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MOUSEINPUT
    {
        public int dx;
        public int dy;
        public uint mouseData;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KEYBDINPUT
    {
        public ushort wVk;
        public ushort wScan;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HARDWAREINPUT
    {
        public uint uMsg;
        public ushort wParamL;
        public ushort wParamH;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern bool BringWindowToTop(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);

    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();

    [DllImport("user32.dll")]
    private static extern uint MapVirtualKey(uint uCode, uint uMapType);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool OpenClipboard(IntPtr hWndNewOwner);

    [DllImport("user32.dll")]
    private static extern bool CloseClipboard();

    [DllImport("user32.dll")]
    private static extern bool EmptyClipboard();

    [DllImport("user32.dll")]
    private static extern IntPtr SetClipboardData(uint uFormat, IntPtr hMem);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalAlloc(uint uFlags, UIntPtr dwBytes);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalLock(IntPtr hMem);

    [DllImport("kernel32.dll")]
    private static extern bool GlobalUnlock(IntPtr hMem);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalFree(IntPtr hMem);

    public static IntPtr FindGameWindow(out string title)
    {
        title = null;
        IntPtr fallback = IntPtr.Zero;
        string fallbackTitle = null;
        string[] names = { GameProcessName, GameProcessNameAlt, LauncherProcessName };
        foreach (string name in names)
        {
            foreach (Process process in Process.GetProcessesByName(name))
            {
                try
                {
                    IntPtr hwnd = process.MainWindowHandle;
                    if (hwnd == IntPtr.Zero)
                    {
                        continue;
                    }

                    string windowTitle = process.MainWindowTitle ?? string.Empty;
                    if (windowTitle.IndexOf("Mount and Blade II Bannerlord", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        windowTitle.IndexOf("Mount & Blade II Bannerlord", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        windowTitle.IndexOf("Bannerlord", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        title = windowTitle;
                        return hwnd;
                    }

                    if (fallback == IntPtr.Zero)
                    {
                        fallback = hwnd;
                        fallbackTitle = windowTitle;
                    }
                }
                catch
                {
                }
                finally
                {
                    process.Dispose();
                }
            }
        }

        title = fallbackTitle;
        return fallback;
    }

    private static bool ForceForeground(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero)
        {
            return false;
        }

        if (GetForegroundWindow() == hwnd)
        {
            return true;
        }

        IntPtr foreground = GetForegroundWindow();
        uint foregroundPid;
        uint foregroundThread = GetWindowThreadProcessId(foreground, out foregroundPid);
        uint targetPid;
        uint targetThread = GetWindowThreadProcessId(hwnd, out targetPid);
        uint currentThread = GetCurrentThreadId();
        bool attachedForeground = false;
        bool attachedTarget = false;
        try
        {
            if (foregroundThread != 0 && foregroundThread != currentThread)
            {
                attachedForeground = AttachThreadInput(currentThread, foregroundThread, true);
            }
            if (targetThread != 0 && targetThread != currentThread)
            {
                attachedTarget = AttachThreadInput(currentThread, targetThread, true);
            }

            if (IsIconic(hwnd))
            {
                ShowWindow(hwnd, SW_RESTORE);
            }
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
            Thread.Sleep(250);
        }
        finally
        {
            if (attachedForeground)
            {
                AttachThreadInput(currentThread, foregroundThread, false);
            }
            if (attachedTarget)
            {
                AttachThreadInput(currentThread, targetThread, false);
            }
        }

        return GetForegroundWindow() == hwnd;
    }

    private static void SendVirtualKey(ushort vk, bool keyUp)
    {
        INPUT input = new INPUT();
        input.type = INPUT_KEYBOARD;
        input.U.ki = new KEYBDINPUT();
        input.U.ki.wVk = 0;
        input.U.ki.wScan = (ushort)MapVirtualKey(vk, 0);
        input.U.ki.dwFlags = KEYEVENTF_SCANCODE | (keyUp ? KEYEVENTF_KEYUP : 0);
        SendInput(1, new INPUT[] { input }, Marshal.SizeOf(typeof(INPUT)));
    }

    private static void SetClipboardText(string text)
    {
        byte[] bytes = Encoding.Unicode.GetBytes((text ?? string.Empty) + "\0");
        IntPtr hGlobal = GlobalAlloc(GMEM_MOVEABLE, (UIntPtr)bytes.Length);
        if (hGlobal == IntPtr.Zero)
        {
            throw new InvalidOperationException("Could not allocate clipboard memory.");
        }

        IntPtr target = GlobalLock(hGlobal);
        if (target == IntPtr.Zero)
        {
            GlobalFree(hGlobal);
            throw new InvalidOperationException("Could not lock clipboard memory.");
        }

        try
        {
            Marshal.Copy(bytes, 0, target, bytes.Length);
        }
        finally
        {
            GlobalUnlock(hGlobal);
        }

        bool opened = false;
        for (int attempt = 0; attempt < 10; attempt++)
        {
            if (OpenClipboard(IntPtr.Zero))
            {
                opened = true;
                break;
            }
            Thread.Sleep(50);
        }

        if (!opened)
        {
            GlobalFree(hGlobal);
            throw new InvalidOperationException("Could not open the clipboard.");
        }

        bool transferred = false;
        try
        {
            EmptyClipboard();
            if (SetClipboardData(CF_UNICODETEXT, hGlobal) != IntPtr.Zero)
            {
                transferred = true;
            }
        }
        finally
        {
            CloseClipboard();
            if (!transferred)
            {
                GlobalFree(hGlobal);
            }
        }

        if (!transferred)
        {
            throw new InvalidOperationException("Could not set clipboard text.");
        }
    }

    private static void ToggleConsole()
    {
        SendVirtualKey(VK_MENU, false);
        Thread.Sleep(120);
        SendVirtualKey(VK_OEM_3, false);
        Thread.Sleep(120);
        SendVirtualKey(VK_OEM_3, true);
        Thread.Sleep(80);
        SendVirtualKey(VK_MENU, true);
        Thread.Sleep(500);
    }

    private static void TypeLine(string text)
    {
        SetClipboardText(text);
        SendVirtualKey(VK_CONTROL, false);
        Thread.Sleep(70);
        SendVirtualKey(V, false);
        Thread.Sleep(70);
        SendVirtualKey(V, true);
        Thread.Sleep(70);
        SendVirtualKey(VK_CONTROL, true);
        Thread.Sleep(300);
        SendVirtualKey(VK_RETURN, false);
        Thread.Sleep(90);
        SendVirtualKey(VK_RETURN, true);
        Thread.Sleep(500);
    }

    private static void RestoreForeground(IntPtr previous, IntPtr gameWindow)
    {
        if (previous != IntPtr.Zero && previous != gameWindow)
        {
            ForceForeground(previous);
        }
    }

    public static bool SendCommands(string[] commands, out string error)
    {
        error = null;
        string title;
        IntPtr gameWindow = FindGameWindow(out title);
        if (gameWindow == IntPtr.Zero)
        {
            error = "Bannerlord game window not found. Start the game first; this helper never launches or stops the game.";
            return false;
        }

        IntPtr previous = GetForegroundWindow();
        if (!ForceForeground(gameWindow))
        {
            RestoreForeground(previous, gameWindow);
            error = "Could not bring the Bannerlord window to the foreground.";
            return false;
        }

        try
        {
            Thread.Sleep(300);
            ToggleConsole();
            if (commands != null)
            {
                foreach (string command in commands)
                {
                    if (!string.IsNullOrEmpty(command))
                    {
                        TypeLine(command);
                    }
                }
            }
            ToggleConsole();
            Thread.Sleep(350);
        }
        catch (Exception ex)
        {
            error = ex.Message;
            return false;
        }
        finally
        {
            RestoreForeground(previous, gameWindow);
        }

        return true;
    }
}
'@

if (-not ([System.Management.Automation.PSTypeName]'TbgHeroPointConsole').Type) {
    Add-Type -TypeDefinition $consoleSource -ErrorAction Stop
}

$errorText = $null
if (-not [TbgHeroPointConsole]::SendCommands([string[]]$commands.ToArray(), [ref]$errorText)) {
    throw $errorText
}

Write-Host "Sent native console commands to Bannerlord: attribute +$AttributePoints, focus +$FocusPoints." -ForegroundColor Green
Write-Host 'The game stays open. Open the dev console (Alt+`) or Character screen to confirm the unspent points.'
