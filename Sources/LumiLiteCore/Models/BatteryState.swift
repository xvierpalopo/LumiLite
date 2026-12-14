import Foundation

public struct BatteryState: Equatable, Sendable {
    public var percentage: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    public var isCharged: Bool
    public var timeRemainingMinutes: Int?
    public var hasBattery: Bool

    public init(
        percentage: Int = 100,
        isCharging: Bool = false,
        isPluggedIn: Bool = true,
        isCharged: Bool = false,
        timeRemainingMinutes: Int? = nil,
        hasBattery: Bool = true
    ) {
        self.percentage = min(max(percentage, 0), 100)
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.isCharged = isCharged
        self.timeRemainingMinutes = timeRemainingMinutes
        self.hasBattery = hasBattery
    }
}
