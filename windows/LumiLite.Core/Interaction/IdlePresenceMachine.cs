namespace LumiLite.Core.Interaction;

public enum PresenceState
{
    Online,
    Idle,
    Dnd,
    Invisible,
}

/// <summary>
/// Auto-idle rules (lumi-social-spec §4.2): online → idle at ≥ 300 s without input,
/// idle → online once input is seen again (&lt; 10 s). Idle seconds come from Win32
/// <c>GetLastInputInfo</c>, which Lumi for Windows also imports.
/// </summary>
public static class IdlePresenceMachine
{
    public const double IdleAfterSeconds = 300;
    public const double ActiveBelowSeconds = 10;
    public static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(15);

    public static PresenceState Next(PresenceState current, double idleSeconds) => current switch
    {
        PresenceState.Online when idleSeconds >= IdleAfterSeconds => PresenceState.Idle,
        PresenceState.Idle when idleSeconds < ActiveBelowSeconds => PresenceState.Online,
        _ => current,
    };

    public static string ToWire(PresenceState state) => state switch
    {
        PresenceState.Online => "online",
        PresenceState.Idle => "idle",
        PresenceState.Dnd => "dnd",
        _ => "invisible",
    };
}
