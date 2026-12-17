import Foundation

/// Lumi `rail`: a vertical mouse wheel scrolls the bottom dock horizontally.
public enum DockWheelMapping {
    /// The horizontal delta to use instead, or nil when the event is already horizontal (trackpad swipe, shift-wheel)
    /// or carries no movement, so it passes through untouched.
    public static func horizontalDelta(dx: Double, dy: Double) -> Double? {
        guard dy != 0, abs(dy) > abs(dx) else { return nil }
        return dy
    }
}
