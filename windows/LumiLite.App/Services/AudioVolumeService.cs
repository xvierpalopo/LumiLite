using System.Runtime.InteropServices;

namespace LumiLite.App.Services;

public sealed record VolumeSnapshot(int Percent, bool IsMuted);

/// <summary>
/// System volume through Windows Core Audio: <c>IMMDeviceEnumerator</c> → default render endpoint →
/// <c>IAudioEndpointVolume</c> with an <c>IAudioEndpointVolumeCallback</c>. Volume changes arrive as COM
/// callbacks; default-device changes come from <c>IMMNotificationClient</c>. No polling, no subprocess.
/// </summary>
public sealed class AudioVolumeService : IDisposable
{
    private readonly VolumeCallback _volumeCallback;
    private readonly DeviceCallback _deviceCallback;
    private IMMDeviceEnumerator? _enumerator;
    private IAudioEndpointVolume? _endpoint;

    public AudioVolumeService()
    {
        _volumeCallback = new VolumeCallback(this);
        _deviceCallback = new DeviceCallback(this);
    }

    public event Action<VolumeSnapshot>? Changed;

    public VolumeSnapshot? Current { get; private set; }

    public void Start()
    {
        try
        {
            _enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
            _enumerator.RegisterEndpointNotificationCallback(_deviceCallback);
            AttachDefaultEndpoint();
        }
        catch (COMException)
        {
            _enumerator = null; // No audio stack (e.g. Server Core): the volume chip just stays hidden.
        }
    }

    public void SetPercent(int percent)
    {
        if (_endpoint is null) return;
        var guid = Guid.Empty;
        _endpoint.SetMasterVolumeLevelScalar(Math.Clamp(percent, 0, 100) / 100f, ref guid);
    }

    public void ToggleMute()
    {
        if (_endpoint is null) return;
        _endpoint.GetMute(out var muted);
        var guid = Guid.Empty;
        _endpoint.SetMute(!muted, ref guid);
    }

    private void AttachDefaultEndpoint()
    {
        DetachEndpoint();
        if (_enumerator is null) return;
        try
        {
            _enumerator.GetDefaultAudioEndpoint(EDataFlow.Render, ERole.Multimedia, out var device);
            var iid = typeof(IAudioEndpointVolume).GUID;
            device.Activate(ref iid, ClsCtx.All, IntPtr.Zero, out var obj);
            _endpoint = (IAudioEndpointVolume)obj;
            _endpoint.RegisterControlChangeNotify(_volumeCallback);
            _endpoint.GetMasterVolumeLevelScalar(out var level);
            _endpoint.GetMute(out var muted);
            Publish(level, muted);
        }
        catch (COMException)
        {
            _endpoint = null;
        }
    }

    private void DetachEndpoint()
    {
        if (_endpoint is null) return;
        try
        {
            _endpoint.UnregisterControlChangeNotify(_volumeCallback);
        }
        catch (COMException)
        {
            // Device already gone.
        }

        Marshal.FinalReleaseComObject(_endpoint);
        _endpoint = null;
    }

    private void Publish(float level, bool muted)
    {
        Current = new VolumeSnapshot((int)Math.Round(level * 100), muted);
        Changed?.Invoke(Current);
    }

    public void Dispose()
    {
        DetachEndpoint();
        if (_enumerator is not null)
        {
            try
            {
                _enumerator.UnregisterEndpointNotificationCallback(_deviceCallback);
            }
            catch (COMException)
            {
                // Ignore during shutdown.
            }

            Marshal.FinalReleaseComObject(_enumerator);
            _enumerator = null;
        }
    }

    [ComVisible(true)]
    private sealed class VolumeCallback(AudioVolumeService owner) : IAudioEndpointVolumeCallback
    {
        public int OnNotify(IntPtr notifyData)
        {
            var data = Marshal.PtrToStructure<AudioVolumeNotificationData>(notifyData);
            owner.Publish(data.fMasterVolume, data.bMuted);
            return 0;
        }
    }

    [ComVisible(true)]
    private sealed class DeviceCallback(AudioVolumeService owner) : IMMNotificationClient
    {
        public int OnDefaultDeviceChanged(EDataFlow flow, ERole role, [MarshalAs(UnmanagedType.LPWStr)] string? defaultDeviceId)
        {
            if (flow == EDataFlow.Render && role == ERole.Multimedia) owner.AttachDefaultEndpoint();
            return 0;
        }

        public int OnDeviceStateChanged([MarshalAs(UnmanagedType.LPWStr)] string deviceId, int newState) => 0;
        public int OnDeviceAdded([MarshalAs(UnmanagedType.LPWStr)] string deviceId) => 0;
        public int OnDeviceRemoved([MarshalAs(UnmanagedType.LPWStr)] string deviceId) => 0;
        public int OnPropertyValueChanged([MarshalAs(UnmanagedType.LPWStr)] string deviceId, PropertyKey key) => 0;
    }

    public enum EDataFlow
    {
        Render = 0,
        Capture = 1,
        All = 2,
    }

    public enum ERole
    {
        Console = 0,
        Multimedia = 1,
        Communications = 2,
    }

    [Flags]
    public enum ClsCtx : uint
    {
        All = 0x17,
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct PropertyKey
    {
        public Guid FormatId;
        public int PropertyId;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct AudioVolumeNotificationData
    {
        public Guid guidEventContext;
        [MarshalAs(UnmanagedType.Bool)] public bool bMuted;
        public float fMasterVolume;
        public uint nChannels;
        public float afChannelVolumes;
    }

    [ComImport]
    [Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    private class MMDeviceEnumeratorComObject;

    [ComImport]
    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(EDataFlow dataFlow, int stateMask, out IntPtr devices);
        void GetDefaultAudioEndpoint(EDataFlow dataFlow, ERole role, out IMMDevice endpoint);
        [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
        void RegisterEndpointNotificationCallback(IMMNotificationClient client);
        void UnregisterEndpointNotificationCallback(IMMNotificationClient client);
    }

    [ComImport]
    [Guid("D666063F-1587-4E43-81F1-B948E807363F")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IMMDevice
    {
        void Activate(ref Guid iid, ClsCtx clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object anInterface);
    }

    [ComImport]
    [Guid("7991EEC9-7E89-4D85-8390-6C703CEC60C0")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IMMNotificationClient
    {
        [PreserveSig] int OnDeviceStateChanged([MarshalAs(UnmanagedType.LPWStr)] string deviceId, int newState);
        [PreserveSig] int OnDeviceAdded([MarshalAs(UnmanagedType.LPWStr)] string deviceId);
        [PreserveSig] int OnDeviceRemoved([MarshalAs(UnmanagedType.LPWStr)] string deviceId);
        [PreserveSig] int OnDefaultDeviceChanged(EDataFlow flow, ERole role, [MarshalAs(UnmanagedType.LPWStr)] string? defaultDeviceId);
        [PreserveSig] int OnPropertyValueChanged([MarshalAs(UnmanagedType.LPWStr)] string deviceId, PropertyKey key);
    }

    [ComImport]
    [Guid("657804FA-D6AD-4496-8A60-352752AF4F89")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IAudioEndpointVolumeCallback
    {
        [PreserveSig] int OnNotify(IntPtr notifyData);
    }

    [ComImport]
    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IAudioEndpointVolume
    {
        void RegisterControlChangeNotify(IAudioEndpointVolumeCallback notify);
        void UnregisterControlChangeNotify(IAudioEndpointVolumeCallback notify);
        void GetChannelCount(out uint channelCount);
        void SetMasterVolumeLevel(float levelDb, ref Guid eventContext);
        void SetMasterVolumeLevelScalar(float level, ref Guid eventContext);
        void GetMasterVolumeLevel(out float levelDb);
        void GetMasterVolumeLevelScalar(out float level);
        void SetChannelVolumeLevel(uint channel, float levelDb, ref Guid eventContext);
        void SetChannelVolumeLevelScalar(uint channel, float level, ref Guid eventContext);
        void GetChannelVolumeLevel(uint channel, out float levelDb);
        void GetChannelVolumeLevelScalar(uint channel, out float level);
        void SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid eventContext);
        void GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }
}
