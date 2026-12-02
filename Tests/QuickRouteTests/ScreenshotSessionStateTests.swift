import CoreGraphics
import Foundation
import QuickRouteCapture
import Testing

@Suite("ScreenshotSessionState & Geometry Tests")
struct ScreenshotSessionStateTests {
    private static let primaryDisplay = ScreenshotDisplayDescriptor(
        id: 1,
        bounds: SelectionRect(x: 0, y: 0, width: 1440, height: 900),
        backingScaleFactor: 2.0
    )

    private static let secondaryDisplay = ScreenshotDisplayDescriptor(
        id: 2,
        bounds: SelectionRect(x: 0, y: 0, width: 1920, height: 1080),
        backingScaleFactor: 1.0
    )

    @Test("TC-CAP-01: Phase transitions idle -> selecting -> adjusting -> committed/cancelled with reverse drag normalization and tiny click reset")
    func phaseTransitionsAndNormalization() {
        var session = ScreenshotSessionState(displays: [Self.primaryDisplay])
        #expect(session.phase == .idle)
        #expect(session.selection == nil)
        #expect(session.isToolbarVisible == false)

        // Commit before selection is rejected
        #expect(session.commit(action: .sendToCapturePanel) == false)
        #expect(session.phase == .idle)

        // Tiny accidental click (< minimumSelectionSize) resets cleanly to idle
        session.beginSelection(displayID: 1, at: ScreenshotPoint(x: 200, y: 200))
        #expect(session.phase == .selecting)
        #expect(session.isToolbarVisible == false)
        session.updateSelection(to: ScreenshotPoint(x: 202, y: 202))
        session.finishSelection()
        #expect(session.phase == .idle)
        #expect(session.selection == nil)
        #expect(session.activeDisplayID == nil)

        // Reverse drag (bottom-right to top-left) normalizes rect and enters adjusting
        session.beginSelection(displayID: 1, at: ScreenshotPoint(x: 300, y: 400))
        session.updateSelection(to: ScreenshotPoint(x: 100, y: 150))
        #expect(session.phase == .selecting)
        #expect(session.selection == SelectionRect(x: 100, y: 150, width: 200, height: 250))

        session.finishSelection()
        #expect(session.phase == .adjusting)
        #expect(session.interaction == .none)
        #expect(session.isToolbarVisible == true)
        #expect(session.activePixelSize == ScreenshotPixelSize(width: 400, height: 500))

        // Starting a new selection from adjusting works cleanly
        session.beginSelection(displayID: 1, at: ScreenshotPoint(x: 50, y: 60))
        #expect(session.phase == .selecting)
        session.updateSelection(to: ScreenshotPoint(x: 250, y: 260))
        session.endInteraction()
        #expect(session.phase == .adjusting)
        #expect(session.selection == SelectionRect(x: 50, y: 60, width: 200, height: 200))

        // Commit transitions to committed and hides toolbar
        #expect(session.commit(action: .copyToClipboard) == true)
        #expect(session.phase == .committed(.copyToClipboard))
        #expect(session.isToolbarVisible == false)

        // Cancel from adjusting transitions to cancelled
        var cancelSession = ScreenshotSessionState(displays: [Self.primaryDisplay])
        cancelSession.beginSelection(displayID: 1, at: ScreenshotPoint(x: 10, y: 10))
        cancelSession.updateSelection(to: ScreenshotPoint(x: 110, y: 110))
        cancelSession.finishSelection()
        cancelSession.cancel()
        #expect(cancelSession.phase == .cancelled)
        #expect(cancelSession.isToolbarVisible == false)
    }

    @Test("TC-CAP-02: All 8 resize handles resize cleanly with opposite-anchor stability, minimum size guard, and display clamping")
    func eightHandleResizeWithGuards() {
        let initial = SelectionRect(x: 100, y: 100, width: 200, height: 150)

        func makeAdjustingSession() -> ScreenshotSessionState {
            var session = ScreenshotSessionState(displays: [Self.primaryDisplay], minimumSelectionSize: 8)
            session.beginSelection(displayID: 1, at: ScreenshotPoint(x: initial.minX, y: initial.minY))
            session.updateSelection(to: ScreenshotPoint(x: initial.maxX, y: initial.maxY))
            session.finishSelection()
            return session
        }

        // topLeft moves minX/minY while anchoring maxX(300)/maxY(250)
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .topLeft)
            #expect(s.isToolbarVisible == false)
            s.updateResize(to: ScreenshotPoint(x: 60, y: 70))
            #expect(s.selection == SelectionRect(x: 60, y: 70, width: 240, height: 180))
            s.endInteraction()
            #expect(s.isToolbarVisible == true)
        }

        // top moves only minY
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .top)
            s.updateResize(to: ScreenshotPoint(x: 999, y: 40))
            #expect(s.selection == SelectionRect(x: 100, y: 40, width: 200, height: 210))
        }

        // topRight moves maxX and minY
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .topRight)
            s.updateResize(to: ScreenshotPoint(x: 380, y: 50))
            #expect(s.selection == SelectionRect(x: 100, y: 50, width: 280, height: 200))
        }

        // left moves only minX
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .left)
            s.updateResize(to: ScreenshotPoint(x: 20, y: 500))
            #expect(s.selection == SelectionRect(x: 20, y: 100, width: 280, height: 150))
        }

        // right moves only maxX
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .right)
            s.updateResize(to: ScreenshotPoint(x: 450, y: 500))
            #expect(s.selection == SelectionRect(x: 100, y: 100, width: 350, height: 150))
        }

        // bottomLeft moves minX and maxY
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .bottomLeft)
            s.updateResize(to: ScreenshotPoint(x: 80, y: 310))
            #expect(s.selection == SelectionRect(x: 80, y: 100, width: 220, height: 210))
        }

        // bottom moves only maxY
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .bottom)
            s.updateResize(to: ScreenshotPoint(x: 0, y: 350))
            #expect(s.selection == SelectionRect(x: 100, y: 100, width: 200, height: 250))
        }

        // bottomRight moves maxX and maxY
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .bottomRight)
            s.updateResize(to: ScreenshotPoint(x: 400, y: 350))
            #expect(s.selection == SelectionRect(x: 100, y: 100, width: 300, height: 250))
        }

        // Dragging past opposite edge enforces minimumSelectionSize without inverting
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .topLeft)
            s.updateResize(to: ScreenshotPoint(x: 500, y: 500))
            #expect(s.selection == SelectionRect(x: 292, y: 242, width: 8, height: 8))
        }

        // Dragging outside display bounds clamps cleanly to display edges
        do {
            var s = makeAdjustingSession()
            s.beginResize(handle: .bottomRight)
            s.updateResize(to: ScreenshotPoint(x: 2000, y: 1500))
            #expect(s.selection == SelectionRect(x: 100, y: 100, width: 1340, height: 800))
        }
    }

    @Test("TC-CAP-03: Interior panning clamps inside display bounds, multi-display scale matches, and hit-test prioritizes handles")
    func panClampingMultiDisplayScaleAndHitTest() {
        var session = ScreenshotSessionState(displays: [Self.primaryDisplay, Self.secondaryDisplay])
        session.beginSelection(displayID: 1, at: ScreenshotPoint(x: 100, y: 100))
        session.updateSelection(to: ScreenshotPoint(x: 300, y: 250))
        session.finishSelection()

        // Hit-test priorities: corner handle > edge handle > interior > outside
        #expect(session.hitTest(at: ScreenshotPoint(x: 100, y: 100), on: 1) == .handle(.topLeft))
        #expect(session.hitTest(at: ScreenshotPoint(x: 200, y: 100), on: 1) == .handle(.top))
        #expect(session.hitTest(at: ScreenshotPoint(x: 300, y: 250), on: 1) == .handle(.bottomRight))
        #expect(session.hitTest(at: ScreenshotPoint(x: 200, y: 175), on: 1) == .interior)
        #expect(session.hitTest(at: ScreenshotPoint(x: 20, y: 20), on: 1) == .outside)
        #expect(session.hitTest(at: ScreenshotPoint(x: 200, y: 175), on: 2) == .outside)

        // Pan inside display and clamp at top-left and bottom-right edges without shrinking size
        session.beginMove(at: ScreenshotPoint(x: 150, y: 140))
        session.updateMove(to: ScreenshotPoint(x: -100, y: -50))
        #expect(session.selection == SelectionRect(x: 0, y: 0, width: 200, height: 150))

        session.updateMove(to: ScreenshotPoint(x: 2000, y: 2000))
        #expect(session.selection == SelectionRect(x: 1240, y: 750, width: 200, height: 150))
        session.endInteraction()

        // Switch active selection to secondary 1x display and verify pixel size reflects 1.0 backing scale
        session.beginSelection(displayID: 2, at: ScreenshotPoint(x: 10, y: 20))
        session.updateSelection(to: ScreenshotPoint(x: 310, y: 220))
        session.finishSelection()
        #expect(session.activeDisplayID == 2)
        #expect(session.activePixelSize == ScreenshotPixelSize(width: 300, height: 200))
        #expect(session.activePixelSize?.displayText == "300 × 200")
    }

    @Test("TC-CAP-04: Toolbar placement flips above or inside bottom near screen edges and clamps horizontally")
    func toolbarAndSizeBadgeLayout() {
        let displayBounds = SelectionRect(x: 0, y: 0, width: 1440, height: 900)
        let toolbarSize = ScreenshotSize(width: 340, height: 40)
        let badgeSize = ScreenshotSize(width: 96, height: 22)

        // 1. Standard mid-screen selection places toolbar below, right-aligned
        let normalSelection = SelectionRect(x: 400, y: 200, width: 420, height: 260)
        let normalResult = ScreenshotToolbarLayout.computeToolbarFrame(
            for: normalSelection,
            toolbarSize: toolbarSize,
            in: displayBounds
        )
        #expect(normalResult.placement == .below)
        #expect(normalResult.frame.y == 470) // 200 + 260 + 10
        #expect(normalResult.frame.x == 480) // 820 - 340

        // 2. Near bottom edge flips toolbar above selection
        let bottomSelection = SelectionRect(x: 400, y: 650, width: 420, height: 230)
        let flippedResult = ScreenshotToolbarLayout.computeToolbarFrame(
            for: bottomSelection,
            toolbarSize: toolbarSize,
            in: displayBounds
        )
        #expect(flippedResult.placement == .above)
        #expect(flippedResult.frame.y == 600) // 650 - 10 - 40

        // 3. Full-height selection falls back to insideBottom
        let fullHeightSelection = SelectionRect(x: 100, y: 5, width: 1000, height: 890)
        let insideResult = ScreenshotToolbarLayout.computeToolbarFrame(
            for: fullHeightSelection,
            toolbarSize: toolbarSize,
            in: displayBounds
        )
        #expect(insideResult.placement == .insideBottom)
        #expect(insideResult.frame.maxY <= displayBounds.maxY - 12)
        #expect(insideResult.frame.minY >= fullHeightSelection.minY)

        // 4. Narrow left-edge selection clamps toolbar horizontally within screen margin
        let leftEdgeSelection = SelectionRect(x: 4, y: 200, width: 80, height: 120)
        let leftResult = ScreenshotToolbarLayout.computeToolbarFrame(
            for: leftEdgeSelection,
            toolbarSize: toolbarSize,
            in: displayBounds
        )
        #expect(leftResult.frame.x == 12)

        // 5. Pixel size badge sits above top-left normally, or inside top-left near screen top
        let normalBadge = ScreenshotToolbarLayout.computeSizeBadgeFrame(
            for: normalSelection,
            badgeSize: badgeSize,
            in: displayBounds
        )
        #expect(normalBadge.maxY < normalSelection.minY)

        let topEdgeSelection = SelectionRect(x: 100, y: 4, width: 300, height: 200)
        let topEdgeBadge = ScreenshotToolbarLayout.computeSizeBadgeFrame(
            for: topEdgeSelection,
            badgeSize: badgeSize,
            in: displayBounds
        )
        #expect(topEdgeBadge.minY >= topEdgeSelection.minY)
    }

    @Test("TC-CAP-10: Hover snap preview, click-to-snap, drag-to-detach freeform selection, and shadow intact tracking")
    func windowHoverClickSnapDragDetachAndShadowToggle() {
        let displayRegion = ScreenshotDisplaySnapRegion(
            displayID: 1,
            localBounds: Self.primaryDisplay.bounds,
            globalBoundsInQuartz: Self.primaryDisplay.bounds
        )
        let windowBounds = SelectionRect(x: 200, y: 120, width: 640, height: 420)
        let snapResolver = WindowSnapResolver(
            displays: [displayRegion],
            windows: [
                CapturableWindowInfo(
                    windowID: 77,
                    ownerPID: 500,
                    ownerName: "Safari",
                    title: "Example",
                    boundsInGlobalSpace: windowBounds,
                    layer: 0,
                    alpha: 1.0,
                    isOnScreen: true,
                    zOrder: 0
                )
            ]
        )

        var session = ScreenshotSessionState(
            displays: [Self.primaryDisplay],
            snapResolver: snapResolver,
            dragThreshold: 4.0,
            initialWindowShadowEnabled: true
        )

        // 1. Hover in idle highlights window and exposes pixel size
        session.updateHover(displayID: 1, at: ScreenshotPoint(x: 400, y: 300))
        #expect(session.hoveredWindow?.windowID == 77)
        #expect(session.hoverPreviewTarget?.bounds == windowBounds)
        #expect(session.hoverPreviewPixelSize == ScreenshotPixelSize(width: 1280, height: 840))

        // Hover outside windows clears preview
        session.updateHover(displayID: 1, at: ScreenshotPoint(x: 20, y: 20))
        #expect(session.hoveredWindow == nil)
        #expect(session.hoverPreviewTarget == nil)

        // 2. Click with tiny micro-jitter (< dragThreshold) snaps directly to window
        session.updateHover(displayID: 1, at: ScreenshotPoint(x: 400, y: 300))
        session.beginSelection(displayID: 1, at: ScreenshotPoint(x: 400, y: 300))
        #expect(session.phase == .selecting)
        #expect(session.pendingSnapWindow?.windowID == 77)
        session.updateSelection(to: ScreenshotPoint(x: 402, y: 301)) // distance ~2.24 < 4.0
        #expect(session.pendingSnapWindow?.windowID == 77)
        session.finishSelection()

        #expect(session.phase == .adjusting)
        #expect(session.selection == windowBounds)
        #expect(session.snappedWindow?.windowID == 77)
        #expect(session.isWindowSnapIntact == true)
        #expect(session.canToggleWindowShadow == true)
        #expect(session.isWindowShadowEnabled == true)
        #expect(session.activeShadowStyle != nil)

        // 3. Toggling shadow off/on updates activeShadowStyle without breaking snap
        session.toggleWindowShadow()
        #expect(session.isWindowShadowEnabled == false)
        #expect(session.activeShadowStyle == nil)
        #expect(session.canToggleWindowShadow == true)
        session.toggleWindowShadow()
        #expect(session.isWindowShadowEnabled == true)
        #expect(session.activeShadowStyle != nil)

        // 4. Double-click interior simulation (beginMove without movement + endInteraction) preserves snap
        session.beginMove(at: ScreenshotPoint(x: 400, y: 300))
        session.endInteraction()
        #expect(session.isWindowSnapIntact == true)
        #expect(session.activeShadowStyle != nil)

        // 5. Resizing via handle breaks intact window snap and deactivates window shadow
        session.beginResize(handle: .right)
        session.updateResize(to: ScreenshotPoint(x: 900, y: 300))
        session.endInteraction()
        #expect(session.selection == SelectionRect(x: 200, y: 120, width: 700, height: 420))
        #expect(session.isWindowSnapIntact == false)
        #expect(session.canToggleWindowShadow == false)
        #expect(session.activeShadowStyle == nil)

        // 6. Dragging from inside window past dragThreshold detaches snap and creates freeform selection
        session.beginSelection(displayID: 1, at: ScreenshotPoint(x: 250, y: 150))
        #expect(session.pendingSnapWindow?.windowID == 77)
        session.updateSelection(to: ScreenshotPoint(x: 350, y: 270))
        #expect(session.pendingSnapWindow == nil)
        session.finishSelection()

        #expect(session.phase == .adjusting)
        #expect(session.selection == SelectionRect(x: 250, y: 150, width: 100, height: 120))
        #expect(session.snappedWindow == nil)
        #expect(session.isWindowSnapIntact == false)
        #expect(session.canToggleWindowShadow == false)
        #expect(session.activeShadowStyle == nil)
    }
}
