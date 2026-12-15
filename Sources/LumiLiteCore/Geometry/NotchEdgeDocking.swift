import CoreGraphics
import Foundation

// MARK: - 4-Edge Magnetic Docking

public enum NotchDockEdge: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case top
    case bottom
    case left
    case right

    public var id: String { rawValue }

    public var dockMode: NotchDockMode {
        switch self {
        case .top: return .topDocked
        case .bottom: return .bottomDocked
        case .left: return .sideDocked(-1)
        case .right: return .sideDocked(1)
        }
    }

    public var expandDirection: NotchExpandDirection {
        switch self {
        case .top: return .down
        case .bottom: return .up
        case .left: return .right
        case .right: return .left
        }
    }
}

public enum NotchExpandDirection: String, Equatable, Sendable {
    case down
    case up
    case right
    case left
}

public struct NotchEdgeSnapResult: Equatable, Sendable {
    public let edge: NotchDockEdge
    public let offset: Double
    public let snappedToPhysicalNotch: Bool
    public let indicatorFrame: CGRect

    public init(
        edge: NotchDockEdge,
        offset: Double,
        snappedToPhysicalNotch: Bool,
        indicatorFrame: CGRect
    ) {
        self.edge = edge
        self.offset = offset
        self.snappedToPhysicalNotch = snappedToPhysicalNotch
        self.indicatorFrame = indicatorFrame
    }
}

// MARK: - Deterministic Click vs Drag Pointer Tracker

public enum NotchPointerInteractionAction: Equatable, Sendable {
    case none
    case beginDrag(startScreenPoint: CGPoint, currentScreenPoint: CGPoint)
    case updateDrag(currentScreenPoint: CGPoint)
    case endDrag(endScreenPoint: CGPoint)
    case directExpandClick
}

public struct NotchPointerInteractionTracker: Equatable, Sendable {
    public static let defaultDragThreshold: CGFloat = 6.0

    public let dragThreshold: CGFloat
    public private(set) var isTracking: Bool = false
    public private(set) var isDragging: Bool = false
    public private(set) var mouseDownPoint: CGPoint? = nil

    public init(dragThreshold: CGFloat = NotchPointerInteractionTracker.defaultDragThreshold) {
        self.dragThreshold = max(1.0, dragThreshold)
    }

    public mutating func handleMouseDown(at screenPoint: CGPoint) -> NotchPointerInteractionAction {
        isTracking = true
        isDragging = false
        mouseDownPoint = screenPoint
        return .none
    }

    public mutating func handleMouseDragged(to screenPoint: CGPoint) -> NotchPointerInteractionAction {
        guard isTracking, let start = mouseDownPoint else { return .none }
        if isDragging {
            return .updateDrag(currentScreenPoint: screenPoint)
        }
        let dist = hypot(screenPoint.x - start.x, screenPoint.y - start.y)
        if dist > dragThreshold {
            isDragging = true
            return .beginDrag(startScreenPoint: start, currentScreenPoint: screenPoint)
        }
        return .none
    }

    public mutating func handleMouseUp(at screenPoint: CGPoint) -> NotchPointerInteractionAction {
        guard isTracking else { return .none }
        let wasDragging = isDragging
        isTracking = false
        isDragging = false
        mouseDownPoint = nil
        return wasDragging ? .endDrag(endScreenPoint: screenPoint) : .directExpandClick
    }

    public mutating func cancel() {
        isTracking = false
        isDragging = false
        mouseDownPoint = nil
    }
}

// MARK: - NotchGeometryEngine 4-Edge & Inclusive Hitbox Extensions

extension NotchGeometryEngine {
    public static let topEdgeMagneticPullThreshold: CGFloat = 32

    public static func expandDirection(for dockMode: NotchDockMode) -> NotchExpandDirection {
        switch dockMode {
        case .topDocked, .floating:
            return .down
        case .bottomDocked:
            return .up
        case .sideDocked(let side):
            return side < 0 ? .right : .left
        }
    }

    /// Inclusive hitbox check with screen-edge tolerance so cursors pushed flush
    /// against `maxY`, `minY`, `minX`, or `maxX` never fail `CGRect.contains` half-open bounds.
    public static func isPointInsideHitbox(
        _ point: CGPoint,
        rect: CGRect,
        dockEdge: NotchDockEdge,
        edgeTolerance: CGFloat = 2.0,
        innerTolerance: CGFloat = 0.5
    ) -> Bool {
        guard !rect.isEmpty else { return false }
        let minXTol = dockEdge == .left ? edgeTolerance : innerTolerance
        let maxXTol = dockEdge == .right ? edgeTolerance : innerTolerance
        let minYTol = dockEdge == .bottom ? edgeTolerance : innerTolerance
        let maxYTol = dockEdge == .top ? edgeTolerance : innerTolerance

        return point.x >= rect.minX - minXTol
            && point.x <= rect.maxX + maxXTol
            && point.y >= rect.minY - minYTol
            && point.y <= rect.maxY + maxYTol
    }

    public static func snapToNearestEdge(
        capsuleCenter: CGPoint,
        capsuleSize: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        notchSnapThreshold: CGFloat = topEdgeMagneticPullThreshold
    ) -> NotchEdgeSnapResult {
        let clampedX = min(max(capsuleCenter.x, screenFrame.minX), screenFrame.maxX)
        let clampedY = min(max(capsuleCenter.y, screenFrame.minY), screenFrame.maxY)

        let distTop = screenFrame.maxY - clampedY
        let distBottom = clampedY - screenFrame.minY
        let distLeft = clampedX - screenFrame.minX
        let distRight = screenFrame.maxX - clampedX

        let candidates: [(NotchDockEdge, CGFloat)] = [
            (.top, distTop),
            (.bottom, distBottom),
            (.left, distLeft),
            (.right, distRight)
        ]

        var bestEdge: NotchDockEdge = .top
        var bestDist = distTop
        for (edge, dist) in candidates where dist < bestDist {
            bestEdge = edge
            bestDist = dist
        }

        let rawOffset: Double
        switch bestEdge {
        case .top, .bottom:
            rawOffset = Double(clampedX - screenFrame.midX)
        case .left, .right:
            rawOffset = Double(clampedY - screenFrame.midY)
        }

        var finalOffset = clampStoredEdgePosition(
            edge: bestEdge,
            offset: rawOffset,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )

        var snappedToNotch = false
        if bestEdge == .top, abs(finalOffset) <= Double(notchSnapThreshold) {
            finalOffset = 0
            snappedToNotch = true
        }

        let indicatorThickness: CGFloat = 6
        let capsuleLength = (bestEdge == .top || bestEdge == .bottom) ? capsuleSize.width : capsuleSize.height
        let indicatorLength = min(220, max(110, capsuleLength))

        let indicatorFrame: CGRect
        switch bestEdge {
        case .top:
            let cx = screenFrame.midX + CGFloat(finalOffset)
            indicatorFrame = CGRect(
                x: (cx - indicatorLength / 2.0).rounded(),
                y: screenFrame.maxY - indicatorThickness,
                width: indicatorLength,
                height: indicatorThickness
            )
        case .bottom:
            let cx = screenFrame.midX + CGFloat(finalOffset)
            indicatorFrame = CGRect(
                x: (cx - indicatorLength / 2.0).rounded(),
                y: screenFrame.minY,
                width: indicatorLength,
                height: indicatorThickness
            )
        case .left:
            let cy = screenFrame.midY + CGFloat(finalOffset)
            indicatorFrame = CGRect(
                x: screenFrame.minX,
                y: (cy - indicatorLength / 2.0).rounded(),
                width: indicatorThickness,
                height: indicatorLength
            )
        case .right:
            let cy = screenFrame.midY + CGFloat(finalOffset)
            indicatorFrame = CGRect(
                x: screenFrame.maxX - indicatorThickness,
                y: (cy - indicatorLength / 2.0).rounded(),
                width: indicatorThickness,
                height: indicatorLength
            )
        }

        return NotchEdgeSnapResult(
            edge: bestEdge,
            offset: finalOffset,
            snappedToPhysicalNotch: snappedToNotch,
            indicatorFrame: indicatorFrame
        )
    }

    public static func clampStoredEdgePosition(
        edge: NotchDockEdge,
        offset: Double,
        capsuleSize: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> Double {
        switch edge {
        case .top, .bottom:
            let halfW = capsuleSize.width / 2.0 + 12.0
            let minCX = visibleFrame.minX + halfW
            let maxCX = visibleFrame.maxX - halfW
            let rawCX = screenFrame.midX + CGFloat(offset)
            let clampedCX = minCX <= maxCX ? min(max(rawCX, minCX), maxCX) : visibleFrame.midX
            return Double((clampedCX - screenFrame.midX).rounded())

        case .left, .right:
            let halfH = min(max(capsuleSize.height / 2.0, 48.0), max(48.0, visibleFrame.height * 0.35))
            let minCY = visibleFrame.minY + halfH
            let maxCY = visibleFrame.maxY - halfH
            let rawCY = screenFrame.midY + CGFloat(offset)
            let clampedCY = minCY <= maxCY ? min(max(rawCY, minCY), maxCY) : visibleFrame.midY
            return Double((clampedCY - screenFrame.midY).rounded())
        }
    }
}
