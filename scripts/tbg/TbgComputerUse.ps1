# TBG repo-local computer-use adapter tailored to BlacksmithGuild / Bannerlord.
# Actions:
#   window-state : capture the Bannerlord window and print one compact JSON state
#                  (identity, foreground, bounds, screenshot, preview, live game status).
#   run-steps    : run a JSON step list (move_cursor, click, key, hotkey, sleep, capture).
#                  Every effect step passes the shared TBG interop gate first
#                  (lifecycle tbg-computer-use, live operator-idle probe, goal authorization,
#                  current-screen UI affordance, and window admission), then a 200 ms
#                  double check, then one bounded native input effect.
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('window-state', 'run-steps')]
    [string]$Action = 'window-state',
    [int]$ProcessId = 0,
    [long]$WindowHandle = 0,
    [string]$OutFile = '',
    [int]$MaxWidth = 1400,
    [string]$StepsFile = '',
    [string]$StepsJson = '',
    [string]$Lifecycle = 'tbg-computer-use',
    [string]$ControlName = '',
    [string]$ControlState = 'enabled',
    [string]$ActionKind = 'UI_BUTTON',
    [switch]$GoalAuthorizesComputerUse,
    [switch]$CaptureBefore,
    [string]$ObservedCaptureFile = '',
    [string]$ResultFile = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgInterop.ps1')

$runDir = Join-Path $repoRoot 'artifacts\latest\computer-use'

if (-not ('TbgComputerUseNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class TbgComputerUseNative
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }

    [StructLayout(LayoutKind.Sequential)]
    public struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }

    [StructLayout(LayoutKind.Sequential)]
    public struct HARDWAREINPUT { public uint uMsg; public ushort wParamL; public ushort wParamH; }

    [StructLayout(LayoutKind.Explicit)]
    public struct INPUT
    {
        [FieldOffset(0)] public uint type;
        [FieldOffset(8)] public MOUSEINPUT mi;
        [FieldOffset(8)] public KEYBDINPUT ki;
        [FieldOffset(8)] public HARDWAREINPUT hi;
    }

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetCursorPos(int X, int Y);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool IsWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern uint MapVirtualKey(uint uCode, uint uMapType);

    public static IntPtr FindLargestVisibleWindow(uint targetPid)
    {
        IntPtr best = IntPtr.Zero;
        long bestArea = 0;
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid != targetPid || !IsWindowVisible(h)) return true;
            RECT r;
            if (!GetWindowRect(h, out r)) return true;
            long area = (long)(r.Right - r.Left) * (r.Bottom - r.Top);
            if (area > bestArea) { bestArea = area; best = h; }
            return true;
        }, IntPtr.Zero);
        return best;
    }

    public static bool MoveCursor(int x, int y)
    {
        return SetCursorPos(x, y);
    }

    public static bool Click(bool right, int x, int y)
    {
        if (!SetCursorPos(x, y)) return false;
        INPUT[] inputs = new INPUT[2];
        inputs[0].type = 0;
        inputs[0].mi.dwFlags = right ? 0x0008u : 0x0002u;
        inputs[1].type = 0;
        inputs[1].mi.dwFlags = right ? 0x0010u : 0x0004u;
        uint sent = SendInput(2, inputs, Marshal.SizeOf(typeof(INPUT)));
        return sent == 2;
    }

    // Send scan-code keyboard input (KEYEVENTF_SCANCODE), the same form the game's
    // DirectInput keyboard reader accepts from real hardware. Virtual-key-only input was
    // not seen by the Bannerlord input system for hotkey chords.
    public static bool Key(ushort vk, bool down)
    {
        INPUT[] inputs = new INPUT[1];
        inputs[0].type = 1;
        inputs[0].ki.wVk = 0;
        inputs[0].ki.wScan = (ushort)MapVirtualKey(vk, 0);
        inputs[0].ki.dwFlags = 0x0008u | (down ? 0u : 0x0002u);
        return SendInput(1, inputs, Marshal.SizeOf(typeof(INPUT))) == 1;
    }
}
'@
}

Add-Type -AssemblyName System.Drawing

function Get-TbgProp {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $Default }
    return $prop.Value
}

function Get-TbgStepProp {
    param($Step, [string]$Name, $Default = $null)
    return (Get-TbgProp -Object $Step -Name $Name -Default $Default)
}

function Get-TbgWindowTitle {
    param([IntPtr]$Hwnd)
    $sb = New-Object System.Text.StringBuilder 512
    [void][TbgComputerUseNative]::GetWindowText($Hwnd, $sb, $sb.Capacity)
    return $sb.ToString()
}

function Resolve-TbgTargetWindow {
    param([int]$ProcessId = 0, [long]$WindowHandle = 0)
    $proc = $null
    $hwnd = [IntPtr]::Zero
    if ($WindowHandle -gt 0) {
        $hwnd = [IntPtr]$WindowHandle
        if (-not [TbgComputerUseNative]::IsWindow($hwnd)) { throw "Window handle $WindowHandle is not a valid window." }
        $wpid = [uint32]0
        [void][TbgComputerUseNative]::GetWindowThreadProcessId($hwnd, [ref]$wpid)
        if ($wpid -eq 0) { throw "Window handle $WindowHandle has no owning process." }
        $proc = Get-Process -Id ([int]$wpid) -ErrorAction Stop
    }
    elseif ($ProcessId -gt 0) {
        $proc = Get-Process -Id $ProcessId -ErrorAction Stop
        $hwnd = [TbgComputerUseNative]::FindLargestVisibleWindow([uint32]$proc.Id)
        if ($hwnd -eq [IntPtr]::Zero) { $hwnd = [IntPtr]$proc.MainWindowHandle }
    }
    else {
        $allowed = @('Bannerlord', 'TaleWorlds.MountAndBlade.Launcher', 'TaleWorlds.MountAndBlade')
        $candidates = @()
        foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
            if ($allowed -notcontains [string]$p.ProcessName) { continue }
            $h = [TbgComputerUseNative]::FindLargestVisibleWindow([uint32]$p.Id)
            if ($h -eq [IntPtr]::Zero) { continue }
            $r = New-Object TbgComputerUseNative+RECT
            if (-not [TbgComputerUseNative]::GetWindowRect($h, [ref]$r)) { continue }
            $area = [long]($r.Right - $r.Left) * [long]($r.Bottom - $r.Top)
            $candidates += [pscustomobject]@{ Process = $p; Hwnd = $h; Area = $area }
        }
        $best = $candidates | Sort-Object -Property Area -Descending | Select-Object -First 1
        if ($null -eq $best) { throw 'No visible Bannerlord game or launcher window found.' }
        $proc = $best.Process
        $hwnd = $best.Hwnd
    }
    if ($hwnd -eq [IntPtr]::Zero) { throw 'Target process has no visible top-level window.' }
    if (-not [TbgComputerUseNative]::IsWindowVisible($hwnd)) { throw 'Target window is not visible.' }
    return [pscustomobject]@{
        Process     = $proc
        ProcessName = [string]$proc.ProcessName
        ProcessId   = [int]$proc.Id
        Hwnd        = $hwnd
    }
}

function Get-TbgWindowBounds {
    param([IntPtr]$Hwnd)
    $rect = New-Object TbgComputerUseNative+RECT
    if (-not [TbgComputerUseNative]::GetWindowRect($Hwnd, [ref]$rect)) { throw 'GetWindowRect failed.' }
    $width = $rect.Right - $rect.Left
    $height = $rect.Bottom - $rect.Top
    if ($width -lt 1 -or $height -lt 1) { throw 'Target window has an empty rectangle.' }
    return [pscustomobject]@{
        Left = [int]$rect.Left
        Top = [int]$rect.Top
        Width = [int]$width
        Height = [int]$height
    }
}

function Get-TbgGameSummary {
    param($Probe)
    $summary = [ordered]@{
        activity     = if ($null -ne $Probe) { [string]$Probe.activity } else { 'UNKNOWN' }
        idleMs       = if ($null -ne $Probe) { $Probe.idleMs } else { $null }
        operatorIdle = if ($null -ne $Probe) { [bool]$Probe.operatorIdle } else { $false }
        gameObserved = if ($null -ne $Probe) { [bool]$Probe.gameObserved } else { $false }
    }
    try {
        $statusPath = if ($null -ne $Probe) { [string]$Probe.statusPath } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($statusPath) -and (Test-Path -LiteralPath $statusPath -PathType Leaf)) {
            $status = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json -ErrorAction Stop
            foreach ($name in @('mainHeroReady', 'phase', 'gameState', 'surface', 'activeState', 'updatedUtc', 'buildupUtc')) {
                $value = Get-TbgProp -Object $status -Name $name
                if ($null -ne $value) { $summary[$name] = $value }
            }
        }
    }
    catch {
    }
    return $summary
}

function Capture-TbgWindow {
    param([IntPtr]$Hwnd, [string]$ScreenshotPath, [string]$PreviewPath, [int]$MaxWidth = 1400)
    $bounds = Get-TbgWindowBounds -Hwnd $Hwnd
    foreach ($path in @($ScreenshotPath, $PreviewPath)) {
        $dir = Split-Path -Parent $path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    }
    $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.CopyFromScreen($bounds.Left, $bounds.Top, 0, 0, [System.Drawing.Size]::new($bounds.Width, $bounds.Height), [System.Drawing.CopyPixelOperation]::SourceCopy)
        }
        finally {
            $g.Dispose()
        }
        $bmp.Save($ScreenshotPath, [System.Drawing.Imaging.ImageFormat]::Png)

        $previewWidth = if ($bounds.Width -gt $MaxWidth -and $MaxWidth -gt 0) { $MaxWidth } else { $bounds.Width }
        $previewHeight = [int][Math]::Max(1, [Math]::Round($bounds.Height * ($previewWidth / [double]$bounds.Width)))
        $preview = New-Object System.Drawing.Bitmap $previewWidth, $previewHeight
        try {
            $pg = [System.Drawing.Graphics]::FromImage($preview)
            try {
                $pg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $pg.DrawImage($bmp, 0, 0, $previewWidth, $previewHeight)
            }
            finally {
                $pg.Dispose()
            }
            $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
            if ($null -ne $codec) {
                $encoderParams = New-Object System.Drawing.Imaging.EncoderParameters 1
                $encoderParams.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), ([long]82)
                $preview.Save($PreviewPath, $codec, $encoderParams)
            }
            else {
                $preview.Save($PreviewPath, [System.Drawing.Imaging.ImageFormat]::Png)
            }
        }
        finally {
            $preview.Dispose()
        }
    }
    finally {
        $bmp.Dispose()
    }
    $sha = (Get-FileHash -LiteralPath $ScreenshotPath -Algorithm SHA256).Hash
    return [pscustomobject]@{
        Bounds = $bounds
        PreviewWidth = $previewWidth
        PreviewHeight = $previewHeight
        Sha256 = $sha
    }
}

function Get-TbgForegroundShape {
    $fg = [TbgComputerUseNative]::GetForegroundWindow()
    $fgPid = [uint32]0
    [void][TbgComputerUseNative]::GetWindowThreadProcessId($fg, [ref]$fgPid)
    return [pscustomobject]@{
        Hwnd = $fg
        ProcessId = [int]$fgPid
        HwndText = ('0x{0:X}' -f $fg.ToInt64())
    }
}

function ConvertTo-TbgKeyVk {
    param([string]$KeyName)
    $k = ($KeyName + '').Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($k)) { throw 'Key name is empty.' }
    $map = @{
        'alt' = 0x12; 'menu' = 0x12; 'ctrl' = 0x11; 'control' = 0x11; 'shift' = 0x10;
        'enter' = 0x0D; 'return' = 0x0D; 'esc' = 0x1B; 'escape' = 0x1B; 'space' = 0x20;
        'tab' = 0x09; 'backspace' = 0x08; 'delete' = 0x2E; 'left' = 0x25; 'up' = 0x26;
        'right' = 0x27; 'down' = 0x28; 'home' = 0x24; 'end' = 0x23; 'pageup' = 0x21; 'pagedown' = 0x22
    }
    if ($map.ContainsKey($k)) { return [uint16]$map[$k] }
    if ($k.Length -eq 1) {
        $ch = $k[0]
        if ($ch -ge 'a' -and $ch -le 'z') { return [uint16](0x41 + ([int][char]$ch - [int][char]'a')) }
        if ($ch -ge '0' -and $ch -le '9') { return [uint16](0x30 + ([int][char]$ch - [int][char]'0')) }
    }
    if ($k -match '^f([1-9]|1[0-2])$') {
        $n = [int]$Matches[1]
        return [uint16](0x70 + ($n - 1))
    }
    throw "Unsupported key name: $KeyName"
}

function Test-TbgCurrentObservationReady {
    param([string]$Path, $ObservedUtc)
    if ([string]::IsNullOrWhiteSpace($Path) -or $null -eq $ObservedUtc) { return $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $ageMs = ([DateTime]::UtcNow - [DateTime]$ObservedUtc).TotalMilliseconds
    return ($ageMs -ge 0 -and $ageMs -le 300000)
}

function Get-TbgGateDecisionForStep {
    param(
        [string]$Primitive,
        [string]$EntryControlName,
        [string]$EntryControlState,
        [string]$EntryActionKind,
        [bool]$ObservedFromCurrentScreen = $false,
        $TargetInfo
    )
    $fgShape = Get-TbgForegroundShape
    $request = [ordered]@{
        schema   = 'tbg.interop-gate.request/v1'
        lifecycle = $Lifecycle
        primitive = $Primitive
        goalSet  = [ordered]@{ authorizesComputerUse = [bool]$GoalAuthorizesComputerUse }
        ui       = [ordered]@{
            controlName = $EntryControlName
            controlState = $EntryControlState
            actionKind = $EntryActionKind
            observedFromCurrentScreen = $ObservedFromCurrentScreen
        }
        target   = [ordered]@{
            processName = $TargetInfo.ProcessName
            foregroundPid = $fgShape.ProcessId
            intendedPid = $TargetInfo.ProcessId
            foregroundHwnd = $fgShape.HwndText
            intendedHwnd = ('0x{0:X}' -f $TargetInfo.Hwnd.ToInt64())
        }
        sessionRef = 'tbg-computer-use'
    }
    return (Get-TbgInteropGateDecision -Request $request -LiveProbe)
}

function Invoke-TbgWindowState {
    $target = Resolve-TbgTargetWindow -ProcessId $ProcessId -WindowHandle $WindowHandle
    $bounds = Get-TbgWindowBounds -Hwnd $target.Hwnd
    $title = Get-TbgWindowTitle -Hwnd $target.Hwnd
    $fgShape = Get-TbgForegroundShape
    $isForeground = ($fgShape.Hwnd -eq $target.Hwnd)

    $gate = Get-TbgInteropGateDecision -Request ([ordered]@{
        schema = 'tbg.interop-gate.request/v1'
        lifecycle = $Lifecycle
        primitive = 'SCREENSHOT_OBSERVE'
    }) -LiveProbe
    if ($gate.allowed -ne $true) {
        Write-Output (([ordered]@{
            schema = 'tbg.computer-use.window-state/v1'
            ok = $false
            action = 'window-state'
            interop = [ordered]@{ lifecycle = $Lifecycle; primitive = 'SCREENSHOT_OBSERVE'; state = [string]$gate.state; allowed = $false; exitCode = [int]$gate.exitCode }
        }) | ConvertTo-Json -Depth 6 -Compress)
        exit 2
    }

    if ([string]::IsNullOrWhiteSpace($OutFile)) {
        $OutFile = Join-Path $runDir 'window-state.png'
    }
    elseif (-not [IO.Path]::IsPathRooted($OutFile)) {
        $OutFile = Join-Path $repoRoot $OutFile
    }
    $previewPath = [IO.Path]::ChangeExtension($OutFile, '.preview.jpg')
    $capture = Capture-TbgWindow -Hwnd $target.Hwnd -ScreenshotPath $OutFile -PreviewPath $previewPath -MaxWidth $MaxWidth
    $probe = Get-TbgLiveInteropProbe
    $state = [ordered]@{
        schema = 'tbg.computer-use.window-state/v1'
        ok = $true
        action = 'window-state'
        capturedUtc = [DateTime]::UtcNow.ToString('o')
        processName = $target.ProcessName
        processId = $target.ProcessId
        windowHandle = ('0x{0:X}' -f $target.Hwnd.ToInt64())
        windowTitle = $title
        foreground = $isForeground
        bounds = [ordered]@{ x = $bounds.Left; y = $bounds.Top; width = $bounds.Width; height = $bounds.Height }
        screenshotPath = $OutFile
        previewPath = $previewPath
        previewWidth = $capture.PreviewWidth
        previewHeight = $capture.PreviewHeight
        sha256 = $capture.Sha256
        game = Get-TbgGameSummary -Probe $probe
        interop = [ordered]@{ lifecycle = $Lifecycle; primitive = 'SCREENSHOT_OBSERVE'; state = [string]$gate.state; allowed = [bool]$gate.allowed; exitCode = [int]$gate.exitCode }
    }
    Write-Output ($state | ConvertTo-Json -Depth 8 -Compress)
    exit 0
}

function Invoke-TbgRunSteps {
    $raw = $StepsJson
    if (-not [string]::IsNullOrWhiteSpace($StepsFile)) {
        $path = $StepsFile
        if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $repoRoot $path }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Steps file not found: $path" }
        $raw = Get-Content -LiteralPath $path -Raw
    }
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'run-steps needs -StepsFile or -StepsJson.' }
    $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
    $steps = @($parsed)
    if ($steps.Count -eq 0) { throw 'run-steps step list is empty.' }

    $target = Resolve-TbgTargetWindow -ProcessId $ProcessId -WindowHandle $WindowHandle
    if ([string]::IsNullOrWhiteSpace($ResultFile)) {
        $ResultFile = Join-Path $runDir 'run-steps.result.json'
    }
    elseif (-not [IO.Path]::IsPathRooted($ResultFile)) {
        $ResultFile = Join-Path $repoRoot $ResultFile
    }
    $resultDir = Split-Path -Parent $ResultFile
    if ($resultDir -and -not (Test-Path -LiteralPath $resultDir)) { New-Item -ItemType Directory -Force -Path $resultDir | Out-Null }

    $results = @()
    $overall = 'Ok'
    $exitCode = 0
    $capturedBefore = $false
    $beforeCapturePath = ''
    $observedCapturePath = ''
    $observedCaptureUtc = $null
    $index = -1

    if (-not [string]::IsNullOrWhiteSpace($ObservedCaptureFile)) {
        $obsPath = $ObservedCaptureFile
        if (-not [IO.Path]::IsPathRooted($obsPath)) { $obsPath = Join-Path $repoRoot $obsPath }
        if (-not (Test-Path -LiteralPath $obsPath -PathType Leaf)) { throw "ObservedCaptureFile not found: $obsPath" }
        $observedCapturePath = $obsPath
        $observedCaptureUtc = (Get-Item -LiteralPath $obsPath).LastWriteTimeUtc
    }

    foreach ($step in $steps) {
        $index++
        $tool = [string](Get-TbgStepProp $step 'tool' '')
        $entry = [ordered]@{
            index = $index
            tool = $tool
            status = 'NotRun'
        }
        try {
            switch ($tool) {
                'sleep' {
                    $ms = [int](Get-TbgStepProp $step 'ms' 0)
                    if ($ms -lt 0 -or $ms -gt 60000) { throw "sleep ms out of range: $ms" }
                    Start-Sleep -Milliseconds $ms
                    $entry.status = 'Ok'
                    $entry.detail = "slept ${ms}ms"
                }
                'capture' {
                    $capPath = [string](Get-TbgStepProp $step 'path' '')
                    if ([string]::IsNullOrWhiteSpace($capPath)) { $capPath = Join-Path $runDir ("capture-{0}.png" -f $index) }
                    elseif (-not [IO.Path]::IsPathRooted($capPath)) { $capPath = Join-Path $repoRoot $capPath }
                    $capPreview = [IO.Path]::ChangeExtension($capPath, '.preview.jpg')
                    $cap = Capture-TbgWindow -Hwnd $target.Hwnd -ScreenshotPath $capPath -PreviewPath $capPreview -MaxWidth $MaxWidth
                    $entry.status = 'Ok'
                    $entry.screenshotPath = $capPath
                    $entry.previewPath = $capPreview
                    $entry.sha256 = $cap.Sha256
                    $observedCapturePath = $capPath
                    $observedCaptureUtc = [DateTime]::UtcNow
                }
                { $_ -in @('move_cursor', 'click', 'key', 'hotkey') } {
                    $primitive = switch ($tool) {
                        'move_cursor' { 'MOVE' }
                        'click' { 'CLICK' }
                        'key' { 'KEY' }
                        'hotkey' { 'HOTKEY' }
                    }
                    $stepControlName = [string](Get-TbgStepProp $step 'controlName' $ControlName)
                    $stepControlState = [string](Get-TbgStepProp $step 'controlState' $ControlState)
                    $stepActionKind = [string](Get-TbgStepProp $step 'actionKind' $ActionKind)

                    if ($tool -eq 'hotkey') {
                        $chordNames = @(Get-TbgStepProp $step 'keys' @()) | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() }
                        $chordVks = @()
                        try {
                            $chordVks = @($chordNames | ForEach-Object { [uint16](ConvertTo-TbgKeyVk -KeyName $_) })
                        }
                        catch {
                            $chordVks = @()
                        }
                        # Resolve aliases to virtual keys before the hard-denied chord check:
                        # alt and menu both map to VK 0x12, f4 maps to VK 0x73.
                        if (($chordVks -contains [uint16]0x12) -and ($chordVks -contains [uint16]0x73)) {
                            $entry.status = 'Held'
                            $entry.primitive = 'HOTKEY'
                            $entry.gateState = 'HOLD_DESTRUCTIVE_PRIMITIVE_DENIED'
                            $entry.gateExitCode = 2
                            $entry.detail = 'hard-denied hotkey chord alt+f4 refused before the gate; no input sent'
                            $overall = 'Held'
                            $exitCode = 2
                            break
                        }
                    }

                    if ($CaptureBefore -and -not $capturedBefore) {
                        $beforeCapturePath = Join-Path $runDir 'before-first-effect.png'
                        $beforePreviewPath = [IO.Path]::ChangeExtension($beforeCapturePath, '.preview.jpg')
                        $null = Capture-TbgWindow -Hwnd $target.Hwnd -ScreenshotPath $beforeCapturePath -PreviewPath $beforePreviewPath -MaxWidth $MaxWidth
                        $capturedBefore = $true
                    }

                    $observationReady = Test-TbgCurrentObservationReady -Path $observedCapturePath -ObservedUtc $observedCaptureUtc
                    $entry.observedFromCurrentScreen = $observationReady
                    $gate = Get-TbgGateDecisionForStep -Primitive $primitive -EntryControlName $stepControlName -EntryControlState $stepControlState -EntryActionKind $stepActionKind -ObservedFromCurrentScreen $observationReady -TargetInfo $target
                    $entry.primitive = $primitive
                    $entry.gateState = [string]$gate.state
                    $entry.gateExitCode = [int]$gate.exitCode

                    if ([string]$gate.state -ne 'RESUME_CANDIDATE') {
                        if ([int]$gate.exitCode -eq 0) {
                            $entry.status = 'Yielded'
                            $entry.detail = "interop gate yield: $([string]$gate.state); no input sent"
                            $overall = 'Yielded'
                        }
                        else {
                            $entry.status = 'Held'
                            $entry.detail = "interop gate hold: $([string]$gate.state); no input sent"
                            $overall = 'Held'
                            $exitCode = 2
                        }
                        break
                    }

                    # Host adapter owns one bounded effect after a 200 ms double check.
                    Start-Sleep -Milliseconds 200
                    $recheck = Get-TbgLiveInteropProbe
                    if (-not ([bool]$recheck.operatorIdle)) {
                        $entry.status = 'Yielded'
                        $entry.detail = "operator activity resumed during 200 ms double check (idleMs=$($recheck.idleMs)); no input sent"
                        $overall = 'Yielded'
                        break
                    }
                    $fgNow = Get-TbgForegroundShape
                    if ($fgNow.Hwnd -ne $target.Hwnd -or $fgNow.ProcessId -ne $target.ProcessId) {
                        $entry.status = 'Held'
                        $entry.detail = 'target window lost foreground during 200 ms double check; no input sent'
                        $overall = 'Held'
                        $exitCode = 2
                        break
                    }

                    switch ($tool) {
                        'move_cursor' {
                            $x = [int](Get-TbgStepProp $step 'x')
                            $y = [int](Get-TbgStepProp $step 'y')
                            if (-not [TbgComputerUseNative]::MoveCursor($x, $y)) { throw "SetCursorPos failed for ($x,$y)" }
                            $entry.detail = "moved cursor to ($x,$y)"
                        }
                        'click' {
                            $x = [int](Get-TbgStepProp $step 'x')
                            $y = [int](Get-TbgStepProp $step 'y')
                            $button = ([string](Get-TbgStepProp $step 'button' 'left')).ToLowerInvariant()
                            if (-not [TbgComputerUseNative]::Click(($button -eq 'right'), $x, $y)) { throw "SendInput click failed for ($x,$y)" }
                            $entry.detail = "$button click at ($x,$y)"
                        }
                        'key' {
                            $vk = ConvertTo-TbgKeyVk -KeyName ([string](Get-TbgStepProp $step 'key' ''))
                            if (-not [TbgComputerUseNative]::Key($vk, $true)) { throw 'SendInput key down failed' }
                            try {
                                Start-Sleep -Milliseconds 40
                            }
                            finally {
                                [void][TbgComputerUseNative]::Key($vk, $false)
                            }
                            $entry.detail = "pressed key vk=$vk"
                        }
                        'hotkey' {
                            $names = @(Get-TbgStepProp $step 'keys' @())
                            if ($names.Count -eq 0) { throw 'hotkey needs keys: ["alt","l"]' }
                            $vks = @($names | ForEach-Object { ConvertTo-TbgKeyVk -KeyName ([string]$_) })
                            $pressed = @()
                            try {
                                foreach ($vk in $vks) {
                                    if (-not [TbgComputerUseNative]::Key([uint16]$vk, $true)) { throw "SendInput hotkey down failed vk=$vk" }
                                    $pressed += [uint16]$vk
                                    Start-Sleep -Milliseconds 60
                                }
                                Start-Sleep -Milliseconds 60
                            }
                            finally {
                                for ($i = $pressed.Count - 1; $i -ge 0; $i--) {
                                    [void][TbgComputerUseNative]::Key([uint16]$pressed[$i], $false)
                                    Start-Sleep -Milliseconds 60
                                }
                            }
                            $entry.detail = "pressed hotkey $($names -join '+')"
                        }
                    }
                    $entry.status = 'Ok'
                }
                default {
                    throw "Unsupported step tool: '$tool'"
                }
            }
        }
        catch {
            $entry.status = 'Error'
            $entry.detail = $_.Exception.Message
            $overall = 'Error'
            $exitCode = 2
        }
        $results += [pscustomobject]$entry
        if ($overall -in @('Yielded', 'Held', 'Error')) { break }
    }

    $summary = [ordered]@{
        schema = 'tbg.computer-use.run-steps/v1'
        ok = ($overall -eq 'Ok')
        action = 'run-steps'
        lifecycle = $Lifecycle
        state = $overall
        generatedUtc = [DateTime]::UtcNow.ToString('o')
        target = [ordered]@{
            processName = $target.ProcessName
            processId = $target.ProcessId
            windowHandle = ('0x{0:X}' -f $target.Hwnd.ToInt64())
        }
        goalAuthorizesComputerUse = [bool]$GoalAuthorizesComputerUse
        beforeCapturePath = $beforeCapturePath
        steps = @($results)
        resultPath = $ResultFile
    }
    $json = $summary | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText($ResultFile, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
    Write-Output ($summary | ConvertTo-Json -Depth 10 -Compress)
    exit $exitCode
}

if ($Action -eq 'window-state') {
    Invoke-TbgWindowState
}
else {
    Invoke-TbgRunSteps
}
