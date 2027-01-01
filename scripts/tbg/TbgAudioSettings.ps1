# TBG Home audio output bridge.
# Lists active Windows playback devices (from the MMDevices registry) and switches the
# Windows default output device (console, multimedia, and communications roles) on request.
# Bannerlord follows the Windows default output while its in-game Sound Device is Default.

$script:TbgAudioNativeSource = @'
using System;
using System.Runtime.InteropServices;

public class TbgAudioSessionInfo
{
    public int ProcessId;
    public string ProcessName;
    public int State;
    public bool Muted;
    public float Volume;
    public bool IsGame;
}

public class TbgAudioEndpointVolumeInfo
{
    public bool Muted;
    public float Volume;
}

public static class TbgAudioNative
{
    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
        int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
        int RegisterEndpointNotificationCallback(IntPtr client);
        int UnregisterEndpointNotificationCallback(IntPtr client);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDevice
    {
        int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
        int OpenPropertyStore(int access, out IntPtr store);
        int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        int GetState(out int state);
    }

    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioMeterInformation
    {
        int GetPeakValue(out float peak);
        int GetMeteringChannelCount(out int channelCount);
        int GetChannelsPeakValues(int channelCount, [Out] float[] peakValues);
        int QueryHardwareSupport(out int hardwareSupportMask);
    }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioEndpointVolume
    {
        int RegisterControlChangeNotify(IntPtr notify);
        int UnregisterControlChangeNotify(IntPtr notify);
        int GetChannelCount(out int count);
        int SetMasterVolumeLevel(float level, ref Guid ctx);
        int SetMasterVolumeLevelScalar(float level, ref Guid ctx);
        int GetMasterVolumeLevel(out float level);
        int GetMasterVolumeLevelScalar(out float level);
        int SetChannelVolumeLevel(int ch, float level, ref Guid ctx);
        int SetChannelVolumeLevelScalar(int ch, float level, ref Guid ctx);
        int GetChannelVolumeLevel(int ch, out float level);
        int GetChannelVolumeLevelScalar(int ch, out float level);
        int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid ctx);
        int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
        int GetVolumeStepInfo(out int step, out int stepCount);
        int VolumeStepUp(ref Guid ctx);
        int VolumeStepDown(ref Guid ctx);
        int QueryHardwareSupport(out int mask);
        int GetVolumeRange(out float min, out float max, out float inc);
    }

    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioSessionManager2
    {
        int GetAudioSessionControl(IntPtr sessionGuid, int flags, out IntPtr ctl);
        int GetSimpleAudioVolume(IntPtr sessionGuid, int flags, out IntPtr vol);
        int GetSessionEnumerator(out IAudioSessionEnumerator e);
        int RegisterSessionNotification(IntPtr notify);
        int UnregisterSessionNotification(IntPtr notify);
        int RegisterDuckNotification(string name, IntPtr notify);
        int UnregisterDuckNotification(IntPtr notify);
    }

    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioSessionEnumerator
    {
        int GetCount(out int count);
        int GetSession(int index, out IAudioSessionControl ctl);
    }

    [ComImport, Guid("F4B1A599-7266-4319-A8CA-E70ACB11E8CD"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioSessionControl
    {
        int GetState(out int state);
        int GetDisplayName(out IntPtr name);
        int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, ref Guid ctx);
        int GetIconPath(out IntPtr path);
        int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, ref Guid ctx);
        int GetGroupingParam(out Guid g);
        int SetGroupingParam(ref Guid g, ref Guid ctx);
        int RegisterAudioSessionNotification(IntPtr n);
        int UnregisterAudioSessionNotification(IntPtr n);
    }

    [ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioSessionControl2
    {
        int GetState(out int state);
        int GetDisplayName(out IntPtr name);
        int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, ref Guid ctx);
        int GetIconPath(out IntPtr path);
        int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, ref Guid ctx);
        int GetGroupingParam(out Guid g);
        int SetGroupingParam(ref Guid g, ref Guid ctx);
        int RegisterAudioSessionNotification(IntPtr n);
        int UnregisterAudioSessionNotification(IntPtr n);
        int GetSessionIdentifier(out IntPtr id);
        int GetSessionInstanceIdentifier(out IntPtr id);
        int GetProcessId(out int pid);
        int IsSystemSoundsSession();
        int SetDuckingPreference(bool opt);
    }

    [ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISimpleAudioVolume
    {
        int SetMasterVolume(float level, ref Guid ctx);
        int GetMasterVolume(out float level);
        int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid ctx);
        int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    private class MMDeviceEnumeratorComObject { }

    [ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")]
    private class PolicyConfigClient { }

    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPolicyConfig
    {
        int GetMixFormat([MarshalAs(UnmanagedType.LPWStr)] string deviceName, IntPtr format);
        int GetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string deviceName, int bDefault, IntPtr format);
        int ResetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string deviceName);
        int SetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string deviceName, IntPtr endFormat, IntPtr mixFormat);
        int GetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string deviceName, int bDefault, IntPtr pmftDefaultPeriod, IntPtr pmftMinimumPeriod);
        int SetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string deviceName, IntPtr pmftPeriod);
        int GetShareMode([MarshalAs(UnmanagedType.LPWStr)] string deviceName, IntPtr mode);
        int SetShareMode([MarshalAs(UnmanagedType.LPWStr)] string deviceName, IntPtr mode);
        int GetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string deviceName, IntPtr key, IntPtr value);
        int SetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string deviceName, IntPtr key, IntPtr value);
        int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string deviceName, int role);
        int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string deviceName, int visible);
    }

    public static string GetDefaultId(int role)
    {
        try
        {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
            IMMDevice device;
            int hr = enumerator.GetDefaultAudioEndpoint(0, role, out device);
            if (hr != 0) return "";
            string id;
            hr = device.GetId(out id);
            if (hr != 0) return "";
            return id;
        }
        catch { return ""; }
    }

    public static float[] GetPeaks(string[] deviceIds)
    {
        var result = new float[deviceIds == null ? 0 : deviceIds.Length];
        if (deviceIds == null || deviceIds.Length == 0) return result;
        try
        {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
            Guid iid = typeof(IAudioMeterInformation).GUID;
            for (int i = 0; i < deviceIds.Length; i++)
            {
                try
                {
                    IMMDevice device;
                    if (enumerator.GetDevice(deviceIds[i], out device) != 0 || device == null) continue;
                    object obj;
                    if (device.Activate(ref iid, 23, IntPtr.Zero, out obj) != 0 || obj == null) continue;
                    var meter = (IAudioMeterInformation)obj;
                    float peak;
                    if (meter.GetPeakValue(out peak) == 0) result[i] = peak;
                }
                catch { }
            }
        }
        catch { }
        return result;
    }

    public static TbgAudioSessionInfo[] GetSessions(string deviceId)
    {
        var list = new System.Collections.Generic.List<TbgAudioSessionInfo>();
        try
        {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
            IMMDevice dev;
            if (enumerator.GetDevice(deviceId, out dev) != 0 || dev == null) return list.ToArray();
            Guid smIid = typeof(IAudioSessionManager2).GUID;
            object so;
            if (dev.Activate(ref smIid, 23, IntPtr.Zero, out so) != 0 || so == null) return list.ToArray();
            var sm = (IAudioSessionManager2)so;
            IAudioSessionEnumerator se;
            if (sm.GetSessionEnumerator(out se) != 0 || se == null) return list.ToArray();
            int n;
            if (se.GetCount(out n) != 0) return list.ToArray();
            for (int i = 0; i < n; i++)
            {
                try
                {
                    IAudioSessionControl c;
                    if (se.GetSession(i, out c) != 0 || c == null) continue;
                    var info = new TbgAudioSessionInfo();
                    c.GetState(out info.State);
                    var c2 = c as IAudioSessionControl2;
                    int pid = 0;
                    if (c2 != null) { try { c2.GetProcessId(out pid); } catch { } }
                    if (pid <= 0) continue;
                    info.ProcessId = pid;
                    info.ProcessName = "";
                    try { info.ProcessName = System.Diagnostics.Process.GetProcessById(pid).ProcessName; } catch { }
                    try
                    {
                        var sv = (ISimpleAudioVolume)c;
                        sv.GetMute(out info.Muted);
                        sv.GetMasterVolume(out info.Volume);
                    }
                    catch { }
                    string nm = (info.ProcessName ?? "").ToLowerInvariant();
                    info.IsGame = nm.StartsWith("taleworlds.mountandblade") || nm.Contains("bannerlord");
                    list.Add(info);
                }
                catch { }
            }
        }
        catch { }
        return list.ToArray();
    }

    public static TbgAudioEndpointVolumeInfo GetEndpointVolumeInfo(string deviceId)
    {
        var info = new TbgAudioEndpointVolumeInfo();
        try
        {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
            IMMDevice dev;
            if (enumerator.GetDevice(deviceId, out dev) != 0 || dev == null) return info;
            Guid volIid = typeof(IAudioEndpointVolume).GUID;
            object vo;
            if (dev.Activate(ref volIid, 23, IntPtr.Zero, out vo) != 0 || vo == null) return info;
            var vol = (IAudioEndpointVolume)vo;
            float scalar = 0;
            vol.GetMasterVolumeLevelScalar(out scalar);
            bool mute = false;
            vol.GetMute(out mute);
            info.Volume = scalar;
            info.Muted = mute;
        }
        catch { }
        return info;
    }

    public static int GetForegroundProcessId()
    {
        try
        {
            IntPtr h = GetForegroundWindow();
            if (h == IntPtr.Zero) return 0;
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            return (int)pid;
        }
        catch { return 0; }
    }

    public static int SetDefault(string deviceId, int role)
    {
        try
        {
            var config = (IPolicyConfig)(new PolicyConfigClient());
            return config.SetDefaultEndpoint(deviceId, role);
        }
        catch (Exception ex)
        {
            return ex.HResult;
        }
    }
}
'@

if ($null -eq ('TbgAudioNative' -as [type])) {
    Add-Type -TypeDefinition $script:TbgAudioNativeSource
}

function Get-TbgAudioDefaultIds {
    return [ordered]@{
        console        = [TbgAudioNative]::GetDefaultId(0)
        multimedia     = [TbgAudioNative]::GetDefaultId(1)
        communications = [TbgAudioNative]::GetDefaultId(2)
    }
}

function Get-TbgAudioEndpoints {
    $defaults = Get-TbgAudioDefaultIds
    $root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
    $list = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $root) {
        foreach ($key in (Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $state = $null
            try { $state = (Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction Stop).DeviceState } catch { continue }
            if ([int]$state -ne 1) { continue }
            $props = $null
            try { $props = Get-ItemProperty -LiteralPath (Join-Path $key.PSPath 'Properties') -ErrorAction Stop } catch { $props = $null }
            $name = ''
            $desc = ''
            if ($null -ne $props) {
                $nameProp = $props.PSObject.Properties['{a45c254e-df1c-4efd-8020-67d146a850e0},2']
                $descProp = $props.PSObject.Properties['{b3f8fa53-0004-438e-9003-51a46e139bfc},6']
                if ($null -ne $nameProp) { $name = [string]$nameProp.Value }
                if ($null -ne $descProp) { $desc = [string]$descProp.Value }
            }
            $guid = $key.PSChildName
            $deviceId = '{0.0.0.00000000}.' + $guid
            $label = if (-not [string]::IsNullOrWhiteSpace($desc) -and -not [string]::IsNullOrWhiteSpace($name)) { "$name ($desc)" }
                elseif (-not [string]::IsNullOrWhiteSpace($desc)) { $desc }
                elseif (-not [string]::IsNullOrWhiteSpace($name)) { $name }
                else { $guid }
            $list.Add([ordered]@{
                deviceId             = $deviceId
                guid                 = $guid
                name                 = $name
                description          = $desc
                label                = $label
                isDefault            = ($defaults.console -ieq $deviceId)
                isDefaultCommunication = ($defaults.communications -ieq $deviceId)
            }) | Out-Null
        }
    }
    return @($list.ToArray() | Sort-Object @{ Expression = { if ($_.isDefault) { 0 } else { 1 } } }, label)
}

function Get-TbgAudioActivityMap {
    param(
        [object[]]$Endpoints,
        [int]$Samples = 8,
        [int]$IntervalMs = 60
    )
    $ids = @($Endpoints | ForEach-Object { [string]$_.deviceId })
    $max = @{}
    foreach ($id in $ids) { $max[$id] = 0.0 }
    if ($ids.Count -eq 0) { return $max }
    for ($i = 0; $i -lt $Samples; $i++) {
        $peaks = [TbgAudioNative]::GetPeaks([string[]]$ids)
        for ($j = 0; $j -lt $ids.Count; $j++) {
            $peak = [double]$peaks[$j]
            if ($peak -gt $max[$ids[$j]]) { $max[$ids[$j]] = $peak }
        }
        if ($i -lt ($Samples - 1)) { Start-Sleep -Milliseconds $IntervalMs }
    }
    return $max
}

if ($null -eq $script:TbgAudioLastSeen) { $script:TbgAudioLastSeen = @{} }
$script:TbgAudioAudibleHoldSeconds = 3.0

function Get-TbgAudioEngineConfig {
    param([string]$ConfigPath = '')
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        if (-not [string]::IsNullOrWhiteSpace($env:TBG_ENGINE_CONFIG_PATH)) { $ConfigPath = $env:TBG_ENGINE_CONFIG_PATH }
        elseif (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) { $ConfigPath = Join-Path $env:USERPROFILE 'Documents\Mount and Blade II Bannerlord\Configs\engine_config.txt' }
        else { $ConfigPath = Join-Path $HOME 'Documents/Mount and Blade II Bannerlord/Configs/engine_config.txt' }
    }
    $exists = Test-Path -LiteralPath $ConfigPath -PathType Leaf
    $values = @{ disable_sound = $null; sound_device = $null; keep_sounds_when_focused_out = $null }
    if ($exists) {
        try {
            foreach ($line in [IO.File]::ReadAllLines($ConfigPath)) {
                if ($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
                    $key = $Matches[1]
                    if ($values.ContainsKey($key)) { $values[$key] = $Matches[2] }
                }
            }
        }
        catch { }
    }
    $disableSound = $null; $soundDevice = $null; $keepSounds = $null
    $parsed = 0
    if ($null -ne $values.disable_sound -and [int]::TryParse([string]$values.disable_sound, [ref]$parsed)) { $disableSound = $parsed }
    $parsed = 0
    if ($null -ne $values.sound_device -and [int]::TryParse([string]$values.sound_device, [ref]$parsed)) { $soundDevice = $parsed }
    $parsed = 0
    if ($null -ne $values.keep_sounds_when_focused_out -and [int]::TryParse([string]$values.keep_sounds_when_focused_out, [ref]$parsed)) { $keepSounds = $parsed }
    return [ordered]@{
        path                      = $ConfigPath
        exists                    = [bool]$exists
        disableSound              = $disableSound
        soundDevice               = $soundDevice
        keepSoundsWhenFocusedOut  = $keepSounds
    }
}

function Test-TbgAudioEndpointKeyword {
    param($Endpoint, [string]$Keyword)
    if ($null -eq $Endpoint -or [string]::IsNullOrWhiteSpace($Keyword)) { return $false }
    $needle = $Keyword.Trim().ToLowerInvariant()
    foreach ($field in @([string]$Endpoint.description, [string]$Endpoint.name, [string]$Endpoint.label)) {
        if ($field -and $field.ToLowerInvariant().Contains($needle)) { return $true }
    }
    return $false
}

function Get-TbgAudioAutoPreference {
    param(
        [object[]]$Endpoints,
        [string]$PreferredOutput = 'headphones',
        [string]$HeadphonesKeyword = 'Yeti',
        [string]$BluetoothKeyword = 'SineAudio'
    )
    $preferred = ([string]$PreferredOutput).Trim().ToLowerInvariant()
    if ($preferred -notin @('headphones', 'bluetooth')) { $preferred = 'headphones' }
    $headphones = @($Endpoints | Where-Object { Test-TbgAudioEndpointKeyword -Endpoint $_ -Keyword $HeadphonesKeyword }) | Select-Object -First 1
    $bluetooth = @($Endpoints | Where-Object { Test-TbgAudioEndpointKeyword -Endpoint $_ -Keyword $BluetoothKeyword }) | Select-Object -First 1
    $preferredDevice = if ($preferred -eq 'bluetooth') { $bluetooth } else { $headphones }
    $fallbackDevice = if ($preferred -eq 'bluetooth') { $headphones } else { $bluetooth }
    $recommended = if ($null -ne $preferredDevice) { $preferredDevice } else { $fallbackDevice }
    $preferredName = if ($preferred -eq 'bluetooth') { 'Bluetooth speaker' } else { 'Yeti headphones' }
    $fallbackName = if ($preferred -eq 'bluetooth') { 'Yeti headphones' } else { 'Bluetooth speaker' }
    $reason = ''
    if ($null -ne $preferredDevice) {
        if ($preferred -eq 'bluetooth') {
            $reason = "Default output is the Bluetooth speaker ($($bluetooth.label))."
        }
        else {
            $reason = "Default output is the headphones ($($headphones.label))."
        }
    }
    elseif ($null -ne $fallbackDevice) {
        $reason = "$preferredName is not an active output; use the $fallbackName ($($fallbackDevice.label)) instead."
    }
    else {
        $reason = 'Neither the Yeti headphones nor the Bluetooth speaker is an active output.'
    }
    return [ordered]@{
        preferredOutput   = $preferred
        headphonesPresent = ($null -ne $headphones)
        bluetoothPresent  = ($null -ne $bluetooth)
        headphonesKeyword = $HeadphonesKeyword
        bluetoothKeyword  = $BluetoothKeyword
        headphonesLabel   = if ($null -ne $headphones) { [string]$headphones.label } else { '' }
        bluetoothLabel    = if ($null -ne $bluetooth) { [string]$bluetooth.label } else { '' }
        recommendedDeviceId = if ($null -ne $recommended) { [string]$recommended.deviceId } else { '' }
        recommendedLabel  = if ($null -ne $recommended) { [string]$recommended.label } else { '' }
        reason            = $reason
    }
}

function Get-TbgAudioPreferredOutputSetting {
    try {
        if (Get-Command Get-TbgHomePaths -ErrorAction SilentlyContinue) {
            $paths = Get-TbgHomePaths
            $settings = Read-TbgHomeJsonFile -Path $paths.settings
            if ($null -ne $settings) {
                $value = ([string](Get-TbgObjectProperty $settings 'audioPreferredOutput' 'headphones')).Trim().ToLowerInvariant()
                if ($value -in @('headphones', 'bluetooth')) { return $value }
            }
        }
    }
    catch { }
    return 'headphones'
}

function Get-TbgAudioGameDeviceHint {
    param($Endpoint)
    if ($null -eq $Endpoint) { return '' }
    $desc = ([string]$Endpoint.description).Trim()
    if (-not [string]::IsNullOrWhiteSpace($desc)) { return $desc }
    $name = ([string]$Endpoint.name).Trim()
    if (-not [string]::IsNullOrWhiteSpace($name)) { return $name }
    return ([string]$Endpoint.label).Trim()
}

function Set-TbgAudioGameSoundDevice {
    param(
        [Parameter(Mandatory = $true)]$Endpoint,
        [Parameter(Mandatory = $true)][string]$BannerlordRoot,
        [Parameter(Mandatory = $true)][string]$RepoRoot,
        [switch]$DryRun
    )
    $hint = Get-TbgAudioGameDeviceHint -Endpoint $Endpoint
    if ([string]::IsNullOrWhiteSpace($hint)) {
        throw 'The picked output device has no name to match Bannerlord sound devices.'
    }
    $commandText = "tbg.sound_device set $hint"
    if ($DryRun) {
        return [ordered]@{
            ok        = $true
            dryRun    = $true
            attempted = $false
            hint      = $hint
            command   = $commandText
            detail    = "Preview: would send '$commandText' to the running Bannerlord mod."
        }
    }
    if (-not (Get-Command Send-TbgNativeConsoleBackend -ErrorAction SilentlyContinue)) {
        . (Join-Path $PSScriptRoot 'TbgNativeConsoleTransport.ps1')
    }
    $backend = Send-TbgNativeConsoleBackend -Commands @($commandText) -Source 'TBG Home audio apply' -BannerlordRoot $BannerlordRoot -RepoRoot $RepoRoot -TimeoutSec 10 -ResultGraceSec 4
    $entry = @($backend.commands) | Select-Object -First 1
    $detail = if ($null -ne $entry -and -not [string]::IsNullOrWhiteSpace([string]$entry.output)) { [string]$entry.output } else { [string]$backend.detail }
    return [ordered]@{
        ok        = $true
        dryRun    = $false
        attempted = $true
        hint      = $hint
        command   = $commandText
        detail    = $detail
        status    = [string]$backend.status
    }
}

function Get-TbgAudioState {
    param(
        [switch]$NoActivity,
        [string]$PreferredOutput = ''
    )
    $defaults = Get-TbgAudioDefaultIds
    $endpoints = @(Get-TbgAudioEndpoints)
    if ([string]::IsNullOrWhiteSpace($PreferredOutput)) { $PreferredOutput = Get-TbgAudioPreferredOutputSetting }
    $now = [DateTime]::UtcNow
    $activity = $null
    if (-not $NoActivity) { $activity = Get-TbgAudioActivityMap -Endpoints $endpoints }
    foreach ($endpoint in $endpoints) {
        $id = [string]$endpoint.deviceId
        $endpoint.endpointMuted = $false
        $endpoint.endpointVolume = 0.0
        try {
            $ev = [TbgAudioNative]::GetEndpointVolumeInfo($id)
            $endpoint.endpointMuted = [bool]$ev.Muted
            $endpoint.endpointVolume = [math]::Round([double]$ev.Volume, 2)
        }
        catch { }
        $apps = New-Object System.Collections.Generic.List[object]
        try {
            foreach ($s in @([TbgAudioNative]::GetSessions($id))) {
                if ($null -eq $s -or [int]$s.State -ne 1) { continue }
                $name = if ($s.IsGame) { 'Bannerlord' } else { [string]$s.ProcessName }
                if ([string]::IsNullOrWhiteSpace($name)) { continue }
                $apps.Add([ordered]@{
                    processId = [int]$s.ProcessId
                    name      = $name
                    muted     = [bool]$s.Muted
                    volume    = [math]::Round([double]$s.Volume, 2)
                    isGame    = [bool]$s.IsGame
                }) | Out-Null
            }
        }
        catch { }
        $endpoint.activeApps = @($apps.ToArray())
        if (-not $NoActivity) {
            $peak = 0.0
            if ($null -ne $activity -and $activity.ContainsKey($id)) { $peak = [double]$activity[$id] }
            $endpoint.peak = [math]::Round($peak, 4)
            $live = ($peak -ge 0.001)
            if ($live) { $script:TbgAudioLastSeen[$id] = $now }
            $age = -1.0
            if ($script:TbgAudioLastSeen.ContainsKey($id)) {
                $age = ($now - [DateTime]$script:TbgAudioLastSeen[$id]).TotalSeconds
                if ($age -gt 30) { $script:TbgAudioLastSeen.Remove($id); $age = -1.0 }
            }
            $endpoint.isAudible = ($live -or ($age -ge 0 -and $age -le $script:TbgAudioAudibleHoldSeconds))
            $endpoint.lastAudibleSecondsAgo = if ($age -ge 0) { [math]::Round($age, 1) } else { -1 }
        }
    }
    $default = $endpoints | Where-Object { $_.isDefault } | Select-Object -First 1
    $comm = $endpoints | Where-Object { $_.isDefaultCommunication } | Select-Object -First 1
    $playing = @($endpoints | Where-Object { $_.isAudible })
    $mainLabel = if ($null -ne $default) { [string]$default.label } else { '' }

    # Game sound check: which device does Bannerlord really play on, and will the user hear it?
    $gamePids = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'TaleWorlds.MountAndBlade*' -or $_.ProcessName -like '*Bannerlord*' } | ForEach-Object { [int]$_.Id })
    $foregroundPid = 0
    try { $foregroundPid = [int][TbgAudioNative]::GetForegroundProcessId() } catch { }
    $gameFocused = ($foregroundPid -gt 0 -and ($gamePids -contains $foregroundPid))
    $engineConfig = Get-TbgAudioEngineConfig
    $gameSessions = New-Object System.Collections.Generic.List[object]
    foreach ($endpoint in $endpoints) {
        foreach ($app in @($endpoint.activeApps)) {
            if (-not [bool]$app.isGame) { continue }
            $gameSessions.Add([ordered]@{
                deviceId       = [string]$endpoint.deviceId
                label          = [string]$endpoint.label
                processId      = [int]$app.processId
                processName    = [string]$app.name
                muted          = [bool]$app.muted
                volume         = [double]$app.volume
                endpointMuted  = [bool]$endpoint.endpointMuted
                endpointVolume = [double]$endpoint.endpointVolume
                peak           = [double]$endpoint.peak
            }) | Out-Null
        }
    }
    $running = ($gamePids.Count -gt 0)
    $onMain = @($gameSessions | Where-Object { [string]$_.deviceId -ieq [string]$defaults.console })
    $offMain = @($gameSessions | Where-Object { [string]$_.deviceId -ine [string]$defaults.console })
    $mutedOnMain = @($onMain | Where-Object { $_.muted -or $_.volume -le 0.001 -or $_.endpointMuted -or $_.endpointVolume -le 0.001 })
    $sendToLabels = @($gameSessions | ForEach-Object { [string]$_.label } | Select-Object -Unique)
    $ok = $null
    $code = 'GAME_NOT_RUNNING'
    $message = 'Bannerlord is not running. Start the game and play some sound, then run the check again.'
    if (-not $running) {
        $ok = $null
    }
    elseif ($engineConfig.disableSound -eq 1) {
        $ok = $false; $code = 'SOUND_DISABLED'
        $message = 'Sound is off in engine_config.txt (disable_sound = 1). Close Bannerlord and press the fix button to set disable_sound = 0, then start the game again.'
    }
    elseif (-not $gameFocused -and $engineConfig.keepSoundsWhenFocusedOut -eq 0) {
        $ok = $false; $code = 'UNFOCUSED_SILENT'
        $where = if ($sendToLabels.Count -gt 0) { " Bannerlord sound goes to $($sendToLabels -join ', ')." } else { '' }
        $message = "Bannerlord stops sound while another window has focus. engine_config.txt has keep_sounds_when_focused_out = 0.$where Click the Bannerlord window to test the sound. Close the game and press the fix button to keep sound when you switch windows."
    }
    elseif ($onMain.Count -eq 0 -and $offMain.Count -gt 0) {
        $ok = $false; $code = 'GAME_ON_OTHER_DEVICE'
        $message = "Bannerlord sends sound to $($sendToLabels -join ', '), not to your main output $mainLabel. Press Apply to move the running game with the TBG sound device command, or pick the device in Bannerlord Options > Audio > Sound Device."
    }
    elseif ($onMain.Count -gt 0 -and $mutedOnMain.Count -gt 0) {
        $ok = $false; $code = 'GAME_MUTED'
        $message = "Bannerlord sound on $mainLabel is muted or at zero volume. Raise the game volume and the Windows device volume."
    }
    elseif ($onMain.Count -gt 0) {
        $peakMain = 0.0
        foreach ($s in $onMain) { if ([double]$s.peak -gt $peakMain) { $peakMain = [double]$s.peak } }
        if ($peakMain -lt 0.001) {
            $ok = $null; $code = 'QUIET'
            $message = "Bannerlord is connected to $mainLabel, but no sound level is measured right now. Play some sound in the game and run the check again."
        }
        else {
            $ok = $true; $code = 'OK'
            $message = "Bannerlord sound is going to $mainLabel."
        }
    }
    else {
        $ok = $null; $code = 'NO_ACTIVE_SOUND'
        $message = 'Bannerlord is running but sends no active sound to any device right now. Start or load a game so Bannerlord plays sound, then run the check again.'
    }

    return [ordered]@{
        schema                   = 'tbg.audio.state.v1'
        endpoints                = $endpoints
        defaultDeviceId          = [string]$defaults.console
        defaultMultimediaDeviceId = [string]$defaults.multimedia
        defaultCommunicationDeviceId = [string]$defaults.communications
        defaultDevice            = $default
        defaultCommunicationDevice = $comm
        aligned                  = ($null -ne $defaults.console -and $defaults.console -ieq $defaults.communications)
        playingNow               = @($playing | ForEach-Object { [string]$_.label })
        multiplePlaying          = ($playing.Count -gt 1)
        autoPreference           = Get-TbgAudioAutoPreference -Endpoints $endpoints -PreferredOutput $PreferredOutput
        activityWindowMs         = if ($NoActivity) { 0 } else { 480 }
        gameAudio                = [ordered]@{
            running                   = [bool]$running
            processIds                = @($gamePids)
            focused                   = [bool]$gameFocused
            mainOutputDeviceId        = [string]$defaults.console
            mainOutputLabel           = $mainLabel
            sendToLabels              = @($sendToLabels)
            activeDevices             = @($gameSessions | ForEach-Object { [ordered]@{ deviceId = [string]$_.deviceId; label = [string]$_.label; muted = [bool]$_.muted; volume = [double]$_.volume; endpointMuted = [bool]$_.endpointMuted; endpointVolume = [double]$_.endpointVolume } })
            engineConfig              = $engineConfig
            keepSoundsWhenFocusedOut  = $engineConfig.keepSoundsWhenFocusedOut
            ok                        = $ok
            code                      = $code
            message                   = $message
        }
    }
}

function Set-TbgAudioDefaultDevice {
    param(
        [Parameter(Mandatory = $true)][string]$DeviceId,
        [switch]$DryRun
    )
    $wanted = $DeviceId.Trim()
    $before = Get-TbgAudioState
    $target = $before.endpoints | Where-Object { $_.deviceId -ieq $wanted } | Select-Object -First 1
    if ($null -eq $target) {
        throw "Playback device '$wanted' is not an active output device. Refresh the audio device list and try again."
    }
    $applied = $false
    if (-not $DryRun) {
        foreach ($role in 0, 1, 2) {
            $hr = [TbgAudioNative]::SetDefault($target.deviceId, $role)
            if ($hr -ne 0) {
                throw ("Windows refused to set '{0}' as the default output device (HRESULT 0x{1:X8})." -f $target.label, $hr)
            }
        }
        $applied = $true
    }
    $after = if ($DryRun) { $before } else { Get-TbgAudioState }
    $nowDefault = $after.defaultDevice
    $verb = if ($DryRun) { 'Preview' } elseif ($nowDefault -and $nowDefault.deviceId -ieq $target.deviceId) { 'Set' } else { 'Requested' }
    $output = "{0} Windows output device: {1}. Default and communications now use the same device." -f $verb, $target.label
    return [ordered]@{
        ok           = $true
        dryRun       = [bool]$DryRun
        applied      = $applied
        device       = $target
        audio        = $after
        aligned      = [bool]$after.aligned
        defaultDevice = $nowDefault
        output       = $output
        proofCeiling = if ($DryRun) { 'LOCAL_DRYRUN_NO_AUDIO_CHANGE' } else { 'LOCAL_WINDOWS_DEFAULT_OUTPUT_CHANGE' }
    }
}

function Set-TbgAudioSelectedDevices {
    param(
        [Parameter(Mandatory = $true)][string[]]$DeviceIds,
        [switch]$DryRun
    )
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($raw in @($DeviceIds)) {
        $id = ([string]$raw).Trim()
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        if (-not $ids.Contains($id)) { $ids.Add($id) | Out-Null }
    }
    if ($ids.Count -eq 0) { throw 'Pick at least one output device.' }
    $snapshot = Get-TbgAudioState -NoActivity
    $byId = @{}
    foreach ($ep in @($snapshot.endpoints)) { $byId[[string]$ep.deviceId] = $ep }
    foreach ($id in $ids) {
        if (-not $byId.ContainsKey($id)) {
            throw "Playback device '$id' is not an active output device. Refresh the audio device list and try again."
        }
    }
    $primary = [string]$ids[0]
    $result = Set-TbgAudioDefaultDevice -DeviceId $primary -DryRun:$DryRun
    $devices = @($ids | ForEach-Object { $byId[$_] })
    $result.deviceIds = @($ids)
    $result.primaryDeviceId = $primary
    $result.selectedDevices = @($devices | ForEach-Object { [ordered]@{ deviceId = [string]$_.deviceId; label = [string]$_.label } })
    $result.multiple = ($ids.Count -gt 1)
    if ($result.multiple) {
        $labels = @($devices | ForEach-Object { [string]$_.label })
        $others = @($labels | Select-Object -Skip 1)
        $result.output = $result.output + (" You picked {0} devices: {1}. Windows sends new sound to one main output ({2}) at a time. {3} plays only when an app sends sound to it, for example Bannerlord with Sound Device set in game Options. To play the same sound on two devices at once, you need an audio mixer app outside TBG Home." -f $ids.Count, ($labels -join ', '), [string]$result.device.label, ($others -join ', '))
    }
    return $result
}

function Set-TbgAudioEngineConfig {
    param(
        [switch]$DryRun,
        [bool]$GameRunning = $false,
        [string]$ConfigPath = ''
    )
    $config = Get-TbgAudioEngineConfig -ConfigPath $ConfigPath
    $path = $config.path
    if (-not $config.exists) {
        throw "Bannerlord engine_config.txt was not found at $path. Start Bannerlord once and exit normally to create it."
    }
    if (-not $DryRun) {
        # Same engine_config write boundary as the game screen change: never while the game runs.
        if (-not (Get-Command Get-TbgInteropGateDecision -ErrorAction SilentlyContinue)) {
            . (Join-Path $PSScriptRoot 'TbgInterop.ps1')
        }
        $soundGateRequest = [pscustomobject]@{
            schema      = 'tbg.interop-gate.request/v1'
            lifecycle   = 'game-screen-config'
            primitive   = 'SET_GAME_SCREEN'
            entryPoint  = 'TbgAudioSettings.ps1'
            gameRunning = [bool]$GameRunning
        }
        $soundGate = Get-TbgInteropGateDecision -Request $soundGateRequest -LiveProbe
        if (-not [bool]$soundGate.allowed) {
            if ([bool]$GameRunning) {
                throw "Bannerlord is running. Close the game before you change sound settings in engine_config.txt. ($($soundGate.state))"
            }
            throw ("Sound config blocked by interoperability gate: {0}. {1}" -f $soundGate.state, (($soundGate.reasons | Select-Object -First 1)))
        }
    }
    $rawBytes = [IO.File]::ReadAllBytes($path)
    $hasBom = ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF)
    $offset = if ($hasBom) { 3 } else { 0 }
    $text = (New-Object System.Text.UTF8Encoding($false)).GetString($rawBytes, $offset, $rawBytes.Length - $offset)
    $wanted = [ordered]@{
        keep_sounds_when_focused_out = '1'
        disable_sound                = '0'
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
    $soundDevice = $config.soundDevice
    $soundNote = if ($null -eq $soundDevice) { 'sound_device is not set.' } elseif ($soundDevice -eq 0) { 'sound_device = 0. In Bannerlord options, set Options > Audio > Sound Device to Default so the game follows the Windows output that you pick in TBG Home.' } else { "sound_device = $soundDevice. In Bannerlord options, set Options > Audio > Sound Device to Default so the game follows the Windows output that you pick in TBG Home." }
    $output = "{0} Bannerlord sound settings: {1}. {2} Config: {3}" -f $verb, $changeText, $soundNote, $path
    $updated = if ($DryRun) { $config } else { Get-TbgAudioEngineConfig -ConfigPath $ConfigPath }
    return [ordered]@{
        ok           = $true
        dryRun       = [bool]$DryRun
        applied      = $applied
        changes      = @($changes.ToArray())
        soundDevice  = $soundDevice
        engineConfig = $updated
        configPath   = $path
        output       = $output
        proofCeiling = if ($DryRun) { 'LOCAL_DRYRUN_NO_CONFIG_WRITE' } else { 'LOCAL_CONFIG_WRITE_NOT_LIVE_SOUND_PROOF' }
    }
}
