# TBG Home audio output bridge.
# Lists active Windows playback devices (from the MMDevices registry) and switches the
# Windows default output device (console, multimedia, and communications roles) on request.
# Bannerlord follows the Windows default output while its in-game Sound Device is Default.

$script:TbgAudioNativeSource = @'
using System;
using System.Runtime.InteropServices;

public static class TbgAudioNative
{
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

function Get-TbgAudioState {
    param([switch]$NoActivity)
    $defaults = Get-TbgAudioDefaultIds
    $endpoints = @(Get-TbgAudioEndpoints)
    $now = [DateTime]::UtcNow
    if (-not $NoActivity) {
        $activity = Get-TbgAudioActivityMap -Endpoints $endpoints
        foreach ($endpoint in $endpoints) {
            $id = [string]$endpoint.deviceId
            $peak = 0.0
            if ($activity.ContainsKey($id)) { $peak = [double]$activity[$id] }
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
        activityWindowMs         = if ($NoActivity) { 0 } else { 480 }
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
