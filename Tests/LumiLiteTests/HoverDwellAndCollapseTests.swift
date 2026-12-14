import Foundation
import Testing
@testable import LumiLiteCore

@Suite("HoverDwellAndCollapse")
@MainActor
struct HoverDwellAndCollapseTests {
    @Test("Default hoverDwellDelay is 1.0s and decodes backward-compatibly when omitted from JSON")
    func defaultHoverDwellDelayAndBackwardCompatibleDecode() throws {
        let defaults = LumiSettings()
        #expect(abs(defaults.hoverDwellDelay - 1.0) < 0.001)

        let legacyJSON = Data("{\"hoverPeek\":true}".utf8)
        let decoded = try JSONDecoder().decode(LumiSettings.self, from: legacyJSON)
        #expect(decoded.hoverPeek == true)
        #expect(abs(decoded.hoverDwellDelay - 1.0) < 0.001)

        let customJSON = Data("{\"hoverPeek\":true,\"hoverDwellDelay\":1.35}".utf8)
        let customDecoded = try JSONDecoder().decode(LumiSettings.self, from: customJSON)
        #expect(abs(customDecoded.hoverDwellDelay - 1.35) < 0.001)

        let clampedLow = NotchHoverPolicy(dwellDelay: 0.01)
        #expect(clampedLow.dwellDelay == NotchHoverPolicy.minDwellDelay)
        let clampedHigh = NotchHoverPolicy(dwellDelay: 9.0)
        #expect(clampedHigh.dwellDelay == NotchHoverPolicy.maxDwellDelay)
    }

    @Test("Brief pass-through shorter than dwell threshold cancels dwell and stays in flat thin idle mode")
    func briefPassThroughStaysIdle() {
        var machine = NotchHoverStateMachine()
        let policy = NotchHoverPolicy(dwellDelay: 1.0, autoCollapseDelay: 0.40)
        let idleContext = NotchHoverContext(hoverPeekEnabled: true, isExpanded: false, isPeeking: false)

        let enterAction = machine.handleMouseEntered(context: idleContext, policy: policy)
        guard case .scheduleDwell(let delay, let token) = enterAction else {
            Issue.record("Expected scheduleDwell on mouseEntered, got \(enterAction)")
            return
        }
        #expect(abs(delay - 1.0) < 0.001)
        #expect(machine.isHovering == true)

        // Cursor exits before 1.0s dwell completes
        let exitAction = machine.handleMouseExited(context: idleContext, policy: policy)
        #expect(exitAction == .cancelPendingTimers)
        #expect(machine.isHovering == false)
        #expect(machine.pendingDwellToken == nil)

        // Even if a stale work item fires after exit, it is ignored
        let staleFire = machine.handleDwellTimerFired(
            token: token,
            isPointerStillInsideHitbox: true,
            context: idleContext
        )
        #expect(staleFire == .none)
    }

    @Test("Point-in-time hitbox check aborts peek if cursor already left when dwell timer fires")
    func missedMouseExitedAbortedByPointInTimeCheck() {
        var machine = NotchHoverStateMachine()
        let policy = NotchHoverPolicy(dwellDelay: 1.0, autoCollapseDelay: 0.40)
        let idleContext = NotchHoverContext(hoverPeekEnabled: true, isExpanded: false, isPeeking: false)

        let enterAction = machine.handleMouseEntered(context: idleContext, policy: policy)
        guard case .scheduleDwell(_, let token) = enterAction else {
            Issue.record("Expected scheduleDwell, got \(enterAction)")
            return
        }

        // AppKit missed mouseExited during fast swipe; 1x point-in-time check sees cursor outside
        let fireAction = machine.handleDwellTimerFired(
            token: token,
            isPointerStillInsideHitbox: false,
            context: idleContext
        )
        #expect(fireAction == .cancelPendingTimers)
        #expect(machine.isHovering == false)
    }

    @Test("Sustained deliberate hover inside hitbox for at least dwellDelay enters peek")
    func sustainedDeliberateHoverEntersPeek() {
        var machine = NotchHoverStateMachine()
        let policy = NotchHoverPolicy(dwellDelay: 1.0, autoCollapseDelay: 0.40)
        let idleContext = NotchHoverContext(hoverPeekEnabled: true, isExpanded: false, isPeeking: false)

        let enterAction = machine.handleMouseEntered(context: idleContext, policy: policy)
        guard case .scheduleDwell(let delay, let token) = enterAction else {
            Issue.record("Expected scheduleDwell, got \(enterAction)")
            return
        }
        #expect(abs(delay - 1.0) < 0.001)

        let fireAction = machine.handleDwellTimerFired(
            token: token,
            isPointerStillInsideHitbox: true,
            context: idleContext
        )
        #expect(fireAction == .enterPeek)
        #expect(machine.pendingDwellToken == nil)
    }

    @Test("Cursor exit from peek schedules short auto-collapse and re-enter cancels it")
    func peekAutoCollapseAndReenterCancel() {
        var machine = NotchHoverStateMachine()
        let policy = NotchHoverPolicy(dwellDelay: 1.0, autoCollapseDelay: 0.40)
        let peekingContext = NotchHoverContext(hoverPeekEnabled: true, isExpanded: false, isPeeking: true)

        let exitAction = machine.handleMouseExited(context: peekingContext, policy: policy)
        guard case .scheduleAutoCollapse(let delay, let token1) = exitAction else {
            Issue.record("Expected scheduleAutoCollapse on peek exit, got \(exitAction)")
            return
        }
        #expect(delay >= 0.35 && delay <= 0.45)

        // Re-entering before delay cancels auto-collapse
        let reenterAction = machine.handleMouseEntered(context: peekingContext, policy: policy)
        #expect(reenterAction == .cancelPendingTimers)
        #expect(machine.handleAutoCollapseTimerFired(token: token1, isPointerStillInsideHitbox: false, context: peekingContext) == .none)

        // Exiting again and letting timer fire collapses cleanly back to idle
        let secondExit = machine.handleMouseExited(context: peekingContext, policy: policy)
        guard case .scheduleAutoCollapse(_, let token2) = secondExit else {
            Issue.record("Expected second scheduleAutoCollapse, got \(secondExit)")
            return
        }
        let collapseAction = machine.handleAutoCollapseTimerFired(
            token: token2,
            isPointerStillInsideHitbox: false,
            context: peekingContext
        )
        #expect(collapseAction == .collapseToIdle(resetHover: true))
    }

    @Test("Expanded panel auto-collapses on mouse exit unless pinned, typing, or dragging")
    func expandedAutoCollapseAndBlockers() {
        var machine = NotchHoverStateMachine()
        let policy = NotchHoverPolicy(dwellDelay: 1.0, autoCollapseDelay: 0.40)

        let expandedOpen = NotchHoverContext(isExpanded: true)
        let exitAction = machine.handleMouseExited(context: expandedOpen, policy: policy)
        guard case .scheduleAutoCollapse(let delay, let token) = exitAction else {
            Issue.record("Expected scheduleAutoCollapse for expanded panel, got \(exitAction)")
            return
        }
        #expect(abs(delay - 0.40) < 0.001)

        let collapseAction = machine.handleAutoCollapseTimerFired(
            token: token,
            isPointerStillInsideHitbox: false,
            context: expandedOpen
        )
        #expect(collapseAction == .collapseToIdle(resetHover: true))

        // Blockers must prevent auto-collapse
        let blockers: [NotchHoverContext] = [
            NotchHoverContext(isExpanded: true, isPinnedOpen: true),
            NotchHoverContext(isExpanded: true, isEditingTextInput: true),
            NotchHoverContext(isExpanded: true, isDraggingFiles: true),
            NotchHoverContext(isExpanded: true, isDraggingPanel: true)
        ]
        for blockedContext in blockers {
            let blockedExit = machine.handleMouseExited(context: blockedContext, policy: policy)
            #expect(blockedExit == .cancelPendingTimers)
            #expect(machine.pendingCollapseToken == nil)
        }
    }

    @Test("External deactivation (other app active, Space switch, resignKey) returns to flat idle without getting stuck")
    func externalDeactivationCollapsesCleanly() {
        var machine = NotchHoverStateMachine()
        let policy = NotchHoverPolicy(dwellDelay: 1.0, autoCollapseDelay: 0.40)

        // 1. Pending dwell cancelled on external deactivation
        let idle = NotchHoverContext(hoverPeekEnabled: true, isExpanded: false, isPeeking: false)
        _ = machine.handleMouseEntered(context: idle, policy: policy)
        #expect(machine.pendingDwellToken != nil)
        #expect(machine.handleExternalDeactivation(context: idle) == .cancelPendingTimers)
        #expect(machine.pendingDwellToken == nil)
        #expect(machine.isHovering == false)

        // 2. Peeking collapses immediately
        let peeking = NotchHoverContext(hoverPeekEnabled: true, isExpanded: false, isPeeking: true)
        #expect(machine.handleExternalDeactivation(context: peeking) == .collapseToIdle(resetHover: true))

        // 3. Unpinned expanded collapses immediately
        let expanded = NotchHoverContext(isExpanded: true, isPinnedOpen: false)
        #expect(machine.handleExternalDeactivation(context: expanded) == .collapseToIdle(resetHover: true))

        // 4. Pinned expanded stays open
        let pinned = NotchHoverContext(isExpanded: true, isPinnedOpen: true)
        #expect(machine.handleExternalDeactivation(context: pinned) == .cancelPendingTimers)
    }
}
