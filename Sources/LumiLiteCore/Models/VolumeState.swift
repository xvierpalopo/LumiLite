import Foundation

public struct VolumeState: Equatable, Sendable {
    public var level: Float
    public var isMuted: Bool
    public var deviceName: String

    public init(level: Float = 0.5, isMuted: Bool = false, deviceName: String = "Output") {
        self.level = min(max(level, 0), 1)
        self.isMuted = isMuted
        self.deviceName = deviceName
    }

    public var percentage: Int {
        Int((min(max(level, 0), 1) * 100).rounded())
    }
}
