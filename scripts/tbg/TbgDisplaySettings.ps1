# TBG Home display / Bannerlord screen bridge.
# Reads the Windows/DXGI adapter and output order (the order Bannerlord uses for
# graphics_adapter and selected_monitor) and writes engine_config.txt on request.
# Camera-style config keys: graphics_adapter, selected_monitor, display_width, display_height.

$script:TbgDisplayNativeSource = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class TbgDisplayNative
{
    [DllImport("dxgi.dll", ExactSpelling = true)]
    private static extern int CreateDXGIFactory1(ref Guid riid, out IntPtr ppFactory);

    [DllImport("user32.dll", EntryPoint = "EnumDisplayDevicesW", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern bool EnumDisplayDevicesW(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DISPLAY_DEVICE
    {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int EnumAdaptersDelegate(IntPtr self, uint adapter, out IntPtr ppAdapter);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int EnumOutputsDelegate(IntPtr self, uint output, out IntPtr ppOutput);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int GetAdapterDescDelegate(IntPtr self, out DXGI_ADAPTER_DESC desc);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int GetOutputDescDelegate(IntPtr self, out DXGI_OUTPUT_DESC desc);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate uint ReleaseDelegate(IntPtr self);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DXGI_ADAPTER_DESC
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
        public uint VendorId, DeviceId, SubSysId, Revision;
        public UIntPtr DedicatedVideoMemory, DedicatedSystemMemory, SharedSystemMemory;
        public uint LuidLow; public int LuidHigh;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DXGI_OUTPUT_DESC
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        public RECT DesktopCoordinates;
        [MarshalAs(UnmanagedType.Bool)] public bool AttachedToDesktop;
        public int Rotation;
        public IntPtr Monitor;
    }

    private static IntPtr VtblFn(IntPtr obj, int slot)
    {
        IntPtr vtbl = Marshal.ReadIntPtr(obj);
        return Marshal.ReadIntPtr(vtbl, slot * IntPtr.Size);
    }

    private static string J(string value)
    {
        if (value == null) return "";
        return value.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " ");
    }

    private static string MonitorId(string displayDeviceName, out string description)
    {
        description = "";
        try
        {
            var mon = new DISPLAY_DEVICE();
            mon.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (EnumDisplayDevicesW(displayDeviceName, 0, ref mon, 0))
            {
                description = mon.DeviceString ?? "";
                return mon.DeviceID ?? "";
            }
        }
        catch { }
        return "";
    }

    public static string GetTopologyJson()
    {
        var sb = new StringBuilder();
        try
        {
            Guid iid = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
            IntPtr factory;
            int hr = CreateDXGIFactory1(ref iid, out factory);
            if (hr != 0)
            {
                return "{\"error\":\"CreateDXGIFactory1 failed 0x" + hr.ToString("X8") + "\"}";
            }
            var enumAdapters = (EnumAdaptersDelegate)Marshal.GetDelegateForFunctionPointer(VtblFn(factory, 7), typeof(EnumAdaptersDelegate));
            var releaseFactory = (ReleaseDelegate)Marshal.GetDelegateForFunctionPointer(VtblFn(factory, 2), typeof(ReleaseDelegate));
            sb.Append("{\"adapters\":[");
            bool firstAdapter = true;
            for (uint a = 0; a < 32; a++)
            {
                IntPtr adapter;
                int ahr = enumAdapters(factory, a, out adapter);
                if (ahr != 0) break;
                var getDesc = (GetAdapterDescDelegate)Marshal.GetDelegateForFunctionPointer(VtblFn(adapter, 8), typeof(GetAdapterDescDelegate));
                var enumOutputs = (EnumOutputsDelegate)Marshal.GetDelegateForFunctionPointer(VtblFn(adapter, 7), typeof(EnumOutputsDelegate));
                var releaseAdapter = (ReleaseDelegate)Marshal.GetDelegateForFunctionPointer(VtblFn(adapter, 2), typeof(ReleaseDelegate));
                DXGI_ADAPTER_DESC ad;
                getDesc(adapter, out ad);
                if (!firstAdapter) sb.Append(",");
                firstAdapter = false;
                sb.Append("{\"index\":").Append(a);
                sb.Append(",\"name\":\"").Append(J(ad.Description)).Append("\"");
                sb.Append(",\"vendorId\":").Append(ad.VendorId);
                sb.Append(",\"deviceId\":").Append(ad.DeviceId);
                sb.Append(",\"outputs\":[");
                bool firstOutput = true;
                for (uint o = 0; o < 32; o++)
                {
                    IntPtr output;
                    int ohr = enumOutputs(adapter, o, out output);
                    if (ohr != 0) break;
                    var getOutputDesc = (GetOutputDescDelegate)Marshal.GetDelegateForFunctionPointer(VtblFn(output, 7), typeof(GetOutputDescDelegate));
                    var releaseOutput = (ReleaseDelegate)Marshal.GetDelegateForFunctionPointer(VtblFn(output, 2), typeof(ReleaseDelegate));
                    DXGI_OUTPUT_DESC od;
                    getOutputDesc(output, out od);
                    string monDesc;
                    string monId = MonitorId(od.DeviceName, out monDesc);
                    if (!firstOutput) sb.Append(",");
                    firstOutput = false;
                    int width = od.DesktopCoordinates.Right - od.DesktopCoordinates.Left;
                    int height = od.DesktopCoordinates.Bottom - od.DesktopCoordinates.Top;
                    sb.Append("{\"index\":").Append(o);
                    sb.Append(",\"deviceName\":\"").Append(J(od.DeviceName)).Append("\"");
                    sb.Append(",\"x\":").Append(od.DesktopCoordinates.Left);
                    sb.Append(",\"y\":").Append(od.DesktopCoordinates.Top);
                    sb.Append(",\"width\":").Append(width);
                    sb.Append(",\"height\":").Append(height);
                    sb.Append(",\"attached\":").Append(od.AttachedToDesktop ? "true" : "false");
                    sb.Append(",\"rotation\":").Append(od.Rotation);
                    sb.Append(",\"monitorId\":\"").Append(J(monId)).Append("\"");
                    sb.Append(",\"monitorDescription\":\"").Append(J(monDesc)).Append("\"}");
                    releaseOutput(output);
                }
                sb.Append("]}");
                releaseAdapter(adapter);
            }
            sb.Append("]}");
            releaseFactory(factory);
            return sb.ToString();
        }
        catch (Exception ex)
        {
            return "{\"error\":\"" + J(ex.Message) + "\"}";
        }
    }
}
'@

if (-not (Get-Command Get-TbgInteropGateDecision -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'TbgInterop.ps1')
}

function Get-TbgEngineConfigPath {
    param([string]$ConfigPath = '')
    if (-not [string]::IsNullOrWhiteSpace($ConfigPath)) { return $ConfigPath }
    if (-not [string]::IsNullOrWhiteSpace($env:TBG_ENGINE_CONFIG_PATH)) { return $env:TBG_ENGINE_CONFIG_PATH }
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        return (Join-Path $env:USERPROFILE 'Documents\Mount and Blade II Bannerlord\Configs\engine_config.txt')
    }
    return (Join-Path $HOME 'Documents/Mount and Blade II Bannerlord/Configs/engine_config.txt')
}

function ConvertTo-TbgNullableInt {
    param($Value)
    if ($null -eq $Value) { return $null }
    $parsed = 0
    if ([int]::TryParse(([string]$Value).Trim(), [ref]$parsed)) { return $parsed }
    return $null
}

function ConvertTo-TbgDisplayHashtable {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [System.Collections.IDictionary]) {
        $map = [ordered]@{}
        foreach ($key in @($Value.Keys)) { $map[[string]$key] = ConvertTo-TbgDisplayHashtable -Value $Value[$key] }
        return $map
    }
    if ($Value -is [string] -or $Value -is [ValueType]) { return $Value }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = New-Object System.Collections.Generic.List[object]
        foreach ($item in $Value) { $items.Add((ConvertTo-TbgDisplayHashtable -Value $item)) | Out-Null }
        return @($items.ToArray())
    }
    $map = [ordered]@{}
    foreach ($property in @($Value.PSObject.Properties)) { $map[[string]$property.Name] = ConvertTo-TbgDisplayHashtable -Value $property.Value }
    return $map
}

function Get-TbgDisplayTopology {
    param([string]$TopologyJson = '')
    if ([string]::IsNullOrWhiteSpace($TopologyJson)) {
        if (-not ('TbgDisplayNative' -as [type])) {
            Add-Type -TypeDefinition $script:TbgDisplayNativeSource
        }
        $TopologyJson = [TbgDisplayNative]::GetTopologyJson()
    }
    $parsed = ConvertTo-TbgDisplayHashtable -Value ($TopologyJson | ConvertFrom-Json)
    if ($null -ne $parsed -and $parsed.Contains('error') -and $parsed['error']) {
        throw "Display topology read failed: $($parsed['error'])"
    }

    $friendlyNames = @{}
    try {
        foreach ($m in @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction Stop)) {
            $instance = [string]$m.InstanceName
            if ($instance -match '^DISPLAY\\([^\\]+)\\') {
                $code = $Matches[1].ToUpperInvariant()
                $name = (($m.UserFriendlyName | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) -join '').Trim()
                if (-not [string]::IsNullOrWhiteSpace($name)) { $friendlyNames[$code] = $name }
            }
        }
    }
    catch { }

    $adapters = New-Object System.Collections.Generic.List[object]
    $outputs = New-Object System.Collections.Generic.List[object]
    foreach ($adapter in @($parsed['adapters'])) {
        if ($null -eq $adapter) { continue }
        $adapterIndex = [int]$adapter['index']
        $adapterName = [string]$adapter['name']
        $adapters.Add([ordered]@{ index = $adapterIndex; name = $adapterName }) | Out-Null
        foreach ($output in @($adapter['outputs'])) {
            if ($null -eq $output) { continue }
            $monitorId = [string]$output['monitorId']
            $model = ''
            if ($monitorId -match '^MONITOR\\([^\\]+)\\') {
                $code = $Matches[1].ToUpperInvariant()
                if ($friendlyNames.ContainsKey($code)) { $model = $friendlyNames[$code] }
            }
            if ([string]::IsNullOrWhiteSpace($model)) { $model = [string]$output['monitorDescription'] }
            if ([string]::IsNullOrWhiteSpace($model)) { $model = 'Monitor' }
            $outputs.Add([ordered]@{
                adapterIndex       = $adapterIndex
                adapterName        = $adapterName
                monitorIndex       = [int]$output['index']
                deviceName         = [string]$output['deviceName']
                x                  = [int]$output['x']
                y                  = [int]$output['y']
                width              = [int]$output['width']
                height             = [int]$output['height']
                attached           = [bool]$output['attached']
                rotation           = [int]$output['rotation']
                monitorId          = $monitorId
                model              = $model
            }) | Out-Null
        }
    }
    return [ordered]@{ adapters = @($adapters.ToArray()); outputs = @($outputs.ToArray()) }
}

function Get-TbgDisplayScreens {
    param($Topology)
    $active = @($Topology.outputs | Where-Object { $_.attached -and $_.width -gt 0 -and $_.height -gt 0 })
    $sorted = @($active | Sort-Object -Property @{ Expression = { $_.x } }, @{ Expression = { $_.y } }, @{ Expression = { $_.adapterIndex } }, @{ Expression = { $_.monitorIndex } })
    $count = $sorted.Count
    $screens = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $count; $i++) {
        $item = $sorted[$i]
        $position = 'middle'
        if ($count -eq 1) { $position = 'only screen' }
        elseif ($i -eq 0) { $position = 'left' }
        elseif ($i -eq ($count - 1)) { $position = 'right' }
        $positionLabel = (Get-Culture).TextInfo.ToTitleCase($position)
        $primary = ($item.x -eq 0 -and $item.y -eq 0)
        $screens.Add([ordered]@{
            deviceName     = $item.deviceName
            adapterIndex   = $item.adapterIndex
            adapterName    = $item.adapterName
            monitorIndex   = $item.monitorIndex
            model          = $item.model
            width          = $item.width
            height         = $item.height
            x              = $item.x
            y              = $item.y
            position       = $position
            positionLabel  = $positionLabel
            primary        = $primary
            label          = ("{0} - {1} - {2}x{3}" -f $positionLabel, $item.model, $item.width, $item.height)
            bannerlordRef  = ("adapter {0}, monitor {1}" -f $item.adapterIndex, $item.monitorIndex)
        }) | Out-Null
    }
    return @($screens.ToArray())
}

function Get-TbgEngineDisplayConfig {
    param([string]$ConfigPath = '')
    $path = Get-TbgEngineConfigPath -ConfigPath $ConfigPath
    $values = [ordered]@{
        graphicsAdapter = $null
        selectedMonitor = $null
        displayWidth    = $null
        displayHeight   = $null
        displayMode     = $null
        refreshRate     = ''
    }
    $exists = Test-Path -LiteralPath $path -PathType Leaf
    if ($exists) {
        $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8
        foreach ($line in ($raw -split "\r\n|\n|\r")) {
            if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
                $key = $Matches[1]
                $value = $Matches[2]
                switch ($key) {
                    'graphics_adapter' { $values.graphicsAdapter = ConvertTo-TbgNullableInt $value }
                    'selected_monitor' { $values.selectedMonitor = ConvertTo-TbgNullableInt $value }
                    'display_width'    { $values.displayWidth = ConvertTo-TbgNullableInt $value }
                    'display_height'   { $values.displayHeight = ConvertTo-TbgNullableInt $value }
                    'display_mode'     { $values.displayMode = ConvertTo-TbgNullableInt $value }
                    'display_refresh_rate' { $values.refreshRate = ([string]$value).Trim() }
                }
            }
        }
    }
    return [ordered]@{ path = $path; exists = $exists; values = $values }
}

function Get-TbgDisplayState {
    param(
        [string]$ConfigPath = '',
        $Topology = $null,
        [bool]$GameRunning = $false,
        [string]$PreferredDeviceName = ''
    )
    if ($null -eq $Topology) { $Topology = Get-TbgDisplayTopology }
    $screens = @(Get-TbgDisplayScreens -Topology $Topology)
    $config = Get-TbgEngineDisplayConfig -ConfigPath $ConfigPath
    $values = $config.values
    $current = $null
    if ($null -ne $values.graphicsAdapter -and $null -ne $values.selectedMonitor) {
        $current = $screens | Where-Object { $_.adapterIndex -eq $values.graphicsAdapter -and $_.monitorIndex -eq $values.selectedMonitor } | Select-Object -First 1
    }
    $currentTarget = $null
    if ($null -ne $current) {
        $currentTarget = [ordered]@{
            deviceName    = $current.deviceName
            adapterIndex  = $current.adapterIndex
            monitorIndex  = $current.monitorIndex
            model         = $current.model
            width         = $current.width
            height        = $current.height
            positionLabel = $current.positionLabel
            label         = $current.label
            bannerlordRef = $current.bannerlordRef
        }
    }
    return [ordered]@{
        schema             = 'tbg.home.display.v1'
        configPath         = $config.path
        configExists       = $config.exists
        engineConfig       = $values
        gameRunning        = $GameRunning
        screens            = $screens
        currentTarget      = $currentTarget
        preferredDeviceName = $PreferredDeviceName
        generatedUtc       = [DateTime]::UtcNow.ToString('o')
    }
}

function Get-TbgDisplayAlignment {
    param(
        [string]$ConfigPath = '',
        [string]$PreferredDeviceName = '',
        $Topology = $null
    )
    $state = Get-TbgDisplayState -ConfigPath $ConfigPath -Topology $Topology -PreferredDeviceName $PreferredDeviceName
    $screens = @($state.screens)
    $preferredName = ([string]$PreferredDeviceName).Trim()
    $preferred = $null
    if (-not [string]::IsNullOrWhiteSpace($preferredName)) {
        $preferred = $screens | Where-Object { $_.deviceName -ieq $preferredName } | Select-Object -First 1
    }
    $current = $state.currentTarget
    $values = $state.engineConfig
    $desired = $null
    if ($null -ne $preferred) {
        $desired = [ordered]@{
            deviceName      = $preferred.deviceName
            adapterIndex    = $preferred.adapterIndex
            monitorIndex    = $preferred.monitorIndex
            graphicsAdapter = [string]$preferred.adapterIndex
            selectedMonitor = [string]$preferred.monitorIndex
            displayWidth    = [string]$preferred.width
            displayHeight   = [string]$preferred.height
            label           = $preferred.label
            bannerlordRef   = $preferred.bannerlordRef
        }
    }
    $status = 'aligned'
    $aligned = $false
    $needsFix = $false
    $warning = ''
    $message = ''
    if (-not $state.configExists) {
        $status = 'config-missing'
        $warning = "Screen check: Bannerlord engine_config.txt was not found at $($state.configPath). Start Bannerlord once and exit normally to create it."
        $message = $warning
    }
    elseif ([string]::IsNullOrWhiteSpace($preferredName)) {
        $status = 'no-preference'
        $warning = 'Screen check: TBG Home has no chosen game screen yet. Pick a screen in TBG Home so the launcher can check engine_config.txt before it starts.'
        $message = $warning
    }
    elseif ($null -eq $preferred) {
        $status = 'preferred-missing'
        $warning = "Screen check: TBG Home chose $preferredName, but that screen is not active now. Reconnect the screen or pick another screen in TBG Home."
        $message = $warning
    }
    elseif ($null -eq $current) {
        $status = 'config-target-missing'
        $needsFix = $true
        $warning = "Screen check: engine_config.txt uses adapter $($values.graphicsAdapter), monitor $($values.selectedMonitor), which is not an active screen. TBG Home chose $($preferred.label) ($($preferred.bannerlordRef))."
        $message = $warning
    }
    else {
        $sameTarget = ($current.adapterIndex -eq $preferred.adapterIndex -and $current.monitorIndex -eq $preferred.monitorIndex)
        $sameSize = ($values.displayWidth -eq $preferred.width -and $values.displayHeight -eq $preferred.height)
        if (-not $sameTarget) {
            $status = 'mismatch'
            $needsFix = $true
            $warning = "Screen check: TBG Home chose $($preferred.label) ($($preferred.bannerlordRef)). engine_config.txt uses adapter $($values.graphicsAdapter), monitor $($values.selectedMonitor) ($($current.label)). The game would start on the wrong screen."
            $message = $warning
        }
        elseif (-not $sameSize) {
            $status = 'mismatch'
            $needsFix = $true
            $warning = "Screen check: TBG Home chose $($preferred.label) ($($preferred.bannerlordRef)). engine_config.txt uses $($values.displayWidth)x$($values.displayHeight) on that monitor. The game would start at the wrong size."
            $message = $warning
        }
        else {
            $aligned = $true
            $message = "Screen check: engine_config.txt matches the TBG Home screen ($($preferred.label); $($preferred.bannerlordRef))."
        }
    }
    return [ordered]@{
        schema              = 'tbg.display.alignment.v1'
        status              = $status
        aligned             = $aligned
        needsFix            = $needsFix
        preferredDeviceName = $preferredName
        preferred           = $preferred
        current             = $current
        desired             = $desired
        warning             = $warning
        message             = $message
    }
}

function Invoke-TbgDisplayScreenCheck {
    param(
        [string]$ConfigPath = '',
        [string]$PreferredDeviceName = '',
        $Topology = $null,
        [bool]$GameRunning = $false,
        [switch]$DryRun
    )
    if ($null -eq $Topology) { $Topology = Get-TbgDisplayTopology }
    $alignment = Get-TbgDisplayAlignment -ConfigPath $ConfigPath -PreferredDeviceName $PreferredDeviceName -Topology $Topology
    $status = $alignment.status
    $warning = $alignment.warning
    $message = $alignment.message
    $fixed = $false
    $blocked = $false
    $changes = @()
    $target = $alignment.preferred
    $ok = $true
    if ($alignment.needsFix) {
        if ($GameRunning -and -not $DryRun) {
            $blocked = $true
            $ok = $false
            $message = $alignment.warning + ' Close Bannerlord, then run the check again.'
        }
        elseif ($null -ne $alignment.desired) {
            $result = Set-TbgEngineDisplayTarget -DeviceName ([string]$alignment.desired.deviceName) -ConfigPath $ConfigPath -Topology $Topology -GameRunning $GameRunning -DryRun:$DryRun
            $changes = @($result.changes)
            $target = $result.target
            $changeText = if ($changes.Count -eq 0) { 'no changes' } else { ($changes | ForEach-Object { "{0} {1} -> {2}" -f $_.key, $_.from, $_.to }) -join '; ' }
            $updated = Get-TbgDisplayAlignment -ConfigPath $result.configPath -PreferredDeviceName $PreferredDeviceName -Topology $Topology
            if ($DryRun) {
                $status = 'preview'
                $message = $alignment.warning + " Preview: engine_config.txt would change $changeText."
            }
            elseif ($result.applied) {
                $fixed = $true
                $status = 'fixed'
                $alignment = $updated
                $message = "Screen check fixed engine_config.txt before launch: TBG Home chose $($target.label) ($($target.bannerlordRef)). Changed $changeText."
            }
            else {
                $alignment = $updated
                $status = $updated.status
                $message = $updated.message
            }
        }
    }
    return [ordered]@{
        schema               = 'tbg.display.screen-check.v1'
        ok                   = $ok
        status               = $status
        dryRun               = [bool]$DryRun
        fixed                = $fixed
        blockedByRunningGame = $blocked
        gameRunning          = [bool]$GameRunning
        warning              = $warning
        message              = $message
        changes              = @($changes)
        target               = $target
        alignment            = $alignment
    }
}

function Set-TbgEngineDisplayTarget {
    param(
        [string]$DeviceName = '',
        [int]$AdapterIndex = -1,
        [int]$MonitorIndex = -1,
        [string]$ConfigPath = '',
        $Topology = $null,
        [bool]$GameRunning = $false,
        [switch]$DryRun
    )
    if (-not $DryRun) {
        # Single enforcement point: every screen config write consults the interop gate.
        # SET_GAME_SCREEN never closes the game and holds while Bannerlord or its launcher is open.
        $screenGateRequest = [pscustomobject]@{
            schema      = 'tbg.interop-gate.request/v1'
            lifecycle   = 'game-screen-config'
            primitive   = 'SET_GAME_SCREEN'
            entryPoint  = 'TbgDisplaySettings.ps1'
            gameRunning = [bool]$GameRunning
        }
        $screenGate = Get-TbgInteropGateDecision -Request $screenGateRequest -LiveProbe
        if (-not [bool]$screenGate.allowed) {
            if ([bool]$GameRunning) {
                throw "Bannerlord is running. Close the game before you change the game screen. ($($screenGate.state))"
            }
            throw ("Screen config blocked by interoperability gate: {0}. {1}" -f $screenGate.state, (($screenGate.reasons | Select-Object -First 1)))
        }
    }
    if ($null -eq $Topology) { $Topology = Get-TbgDisplayTopology }
    $screens = @(Get-TbgDisplayScreens -Topology $Topology)
    $target = $null
    if (-not [string]::IsNullOrWhiteSpace($DeviceName)) {
        $target = $screens | Where-Object { $_.deviceName -ieq $DeviceName.Trim() } | Select-Object -First 1
    }
    elseif ($AdapterIndex -ge 0 -and $MonitorIndex -ge 0) {
        $target = $screens | Where-Object { $_.adapterIndex -eq $AdapterIndex -and $_.monitorIndex -eq $MonitorIndex } | Select-Object -First 1
    }
    if ($null -eq $target) {
        $requested = if (-not [string]::IsNullOrWhiteSpace($DeviceName)) { $DeviceName } else { "adapter $AdapterIndex monitor $MonitorIndex" }
        throw "Active screen '$requested' was not found. Refresh the screen list and try again."
    }

    $config = Get-TbgEngineDisplayConfig -ConfigPath $ConfigPath
    $path = $config.path
    if (-not $config.exists) {
        throw "Bannerlord engine_config.txt was not found at $path. Start Bannerlord once to create it."
    }
    $rawBytes = [IO.File]::ReadAllBytes($path)
    $hasBom = ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF)
    $offset = if ($hasBom) { 3 } else { 0 }
    $text = (New-Object System.Text.UTF8Encoding($false)).GetString($rawBytes, $offset, $rawBytes.Length - $offset)

    $wanted = [ordered]@{
        graphics_adapter = [string]$target.adapterIndex
        selected_monitor = [string]$target.monitorIndex
        display_width    = [string]$target.width
        display_height   = [string]$target.height
    }
    $parts = [regex]::Split($text, '(\r\n|\n|\r)')
    $changes = New-Object System.Collections.Generic.List[object]
    $found = @{}
    for ($i = 0; $i -lt $parts.Count; $i += 2) {
        $line = $parts[$i]
        if ($line -match '^(\s*)([A-Za-z0-9_]+)(\s*=\s*)(.*?)(\s*)$') {
            $key = $Matches[2]
            if ($wanted.Contains($key)) {
                $found[$key] = $true
                $currentValue = $Matches[4]
                $newValue = [string]$wanted[$key]
                if ($currentValue -ne $newValue) {
                    $changes.Add([ordered]@{ key = $key; from = $currentValue; to = $newValue }) | Out-Null
                }
                if (-not $DryRun) {
                    $parts[$i] = "{0}{1}{2}{3}{4}" -f $Matches[1], $key, $Matches[3], $newValue, $Matches[5]
                }
            }
        }
    }
    foreach ($key in $wanted.Keys) {
        if (-not $found.ContainsKey($key)) {
            throw "Bannerlord engine_config.txt is missing '$key'. Start Bannerlord once and exit normally to rebuild the file."
        }
    }

    $changeText = if ($changes.Count -eq 0) { 'no changes' } else { ($changes | ForEach-Object { "{0} {1} -> {2}" -f $_.key, $_.from, $_.to }) -join '; ' }
    $applied = $false
    if (-not $DryRun -and $changes.Count -gt 0) {
        $backupPath = "$path.tbg-backup"
        if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
            Copy-Item -LiteralPath $path -Destination $backupPath -Force
        }
        $newText = $parts -join ''
        $outBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($newText)
        if ($hasBom) {
            $withBom = New-Object byte[] ($outBytes.Length + 3)
            $withBom[0] = 0xEF; $withBom[1] = 0xBB; $withBom[2] = 0xBF
            [Array]::Copy($outBytes, 0, $withBom, 3, $outBytes.Length)
            $outBytes = $withBom
        }
        $tempPath = "$path.tbg-tmp-$PID"
        [IO.File]::WriteAllBytes($tempPath, $outBytes)
        Move-Item -LiteralPath $tempPath -Destination $path -Force
        $applied = $true
    }
    $verb = if ($DryRun) { 'Preview' } elseif ($applied) { 'Set' } else { 'Already set' }
    $output = "{0} Bannerlord screen: {1} ({2}). {3}. Config: {4}" -f $verb, $target.label, $target.bannerlordRef, $changeText, $path
    $updatedConfig = if ($DryRun) { $config } else { Get-TbgEngineDisplayConfig -ConfigPath $ConfigPath }
    return [ordered]@{
        ok           = $true
        dryRun       = [bool]$DryRun
        applied      = $applied
        changes      = @($changes.ToArray())
        target       = $target
        engineConfig = $updatedConfig.values
        configPath   = $path
        output       = $output
        proofCeiling = if ($DryRun) { 'LOCAL_DRYRUN_NO_CONFIG_WRITE' } else { 'LOCAL_CONFIG_WRITE_NOT_LIVE_SCREEN_PROOF' }
    }
}
