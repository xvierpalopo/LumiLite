using Windows.System.Power;

namespace LumiLite.App.Services;

public sealed record BatterySnapshot(int Percent, bool IsCharging, bool IsPluggedIn, bool HasBattery)
{
    public bool IsLow => HasBattery && !IsPluggedIn && Percent <= 20;
}

/// <summary>Event-driven battery state (WinRT <c>PowerManager</c>), no <c>GetSystemPowerStatus</c> polling.</summary>
public sealed class PowerService
{
    public event Action<BatterySnapshot>? Changed;

    public BatterySnapshot Current => new(
        PowerManager.RemainingChargePercent,
        PowerManager.BatteryStatus == BatteryStatus.Charging,
        PowerManager.PowerSupplyStatus != PowerSupplyStatus.NotPresent,
        PowerManager.BatteryStatus != BatteryStatus.NotPresent);

    public void Start()
    {
        PowerManager.RemainingChargePercentChanged += (_, _) => Changed?.Invoke(Current);
        PowerManager.BatteryStatusChanged += (_, _) => Changed?.Invoke(Current);
        PowerManager.PowerSupplyStatusChanged += (_, _) => Changed?.Invoke(Current);
    }
}
