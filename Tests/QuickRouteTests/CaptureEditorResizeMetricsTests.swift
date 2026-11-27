import Foundation
import QuickRouteCore
import Testing

@Suite("CaptureEditorResizeMetrics & Editor Resize State Tests")
struct CaptureEditorResizeMetricsTests {
    @Test("TC-UI-12: Default auto-sizing mode clamps measured text height to [68, 184] and guards non-finite values")
    func autoHeightClamping() {
        #expect(CaptureEditorResizeMetrics.defaultMinHeight == 68)
        #expect(CaptureEditorResizeMetrics.defaultAutoMaxHeight == 184)
        #expect(CaptureEditorResizeMetrics.defaultManualMaxHeight == 420)

        #expect(CaptureEditorResizeMetrics.clampAutoHeight(24) == 68)
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(68) == 68)
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(120) == 120)
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(184) == 184)
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(320) == 184)

        // Non-finite and extreme inputs
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(-50) == 68)
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(.nan) == 68)
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(-.infinity) == 68)
        #expect(CaptureEditorResizeMetrics.clampAutoHeight(.infinity) == 184)
    }

    @Test("TC-UI-12: Manual drag height clamps cleanly across downward/upward drag and screen-Y coordinates")
    func manualDragHeightAndScreenYMapping() {
        // Downward drag (positive delta) expands beyond autoMaxHeight up to manualMaxHeight
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 68,
            deltaYDownward: 140
        ) == 208)

        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 208,
            deltaYDownward: 500
        ) == 420)

        // Upward drag (negative delta) shrinks down to minHeight
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 260,
            deltaYDownward: -120
        ) == 140)

        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 140,
            deltaYDownward: -200
        ) == 68)

        // AppKit screen Y increases upward: moving pointer down decreases currentScreenY -> grows editor
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 80,
            startScreenY: 700,
            currentScreenY: 550
        ) == 230)

        // Moving pointer up increases currentScreenY -> shrinks editor
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 230,
            startScreenY: 550,
            currentScreenY: 740
        ) == 68)

        // Extreme / invalid inputs degrade safely
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: .nan,
            deltaYDownward: 50
        ) == 68)
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 150,
            deltaYDownward: .nan
        ) == 150)
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 150,
            startScreenY: .infinity,
            currentScreenY: 500
        ) == 150)
        #expect(CaptureEditorResizeMetrics.draggedHeight(
            startHeight: 100,
            deltaYDownward: 50,
            minHeight: 120,
            maxHeight: 90
        ) == 120)
    }

    @Test("TC-UI-12: resolvedHeight switches cleanly between auto mode and manual height")
    func resolvedHeightBehavior() {
        // Auto mode when manualHeight is nil
        #expect(CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: 112,
            manualHeight: nil
        ) == 112)
        #expect(CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: 260,
            manualHeight: nil
        ) == 184)

        // Manual height overrides auto height (both larger and smaller than measuredTextHeight)
        #expect(CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: 68,
            manualHeight: 280
        ) == 280)
        #expect(CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: 184,
            manualHeight: 96
        ) == 96)

        // Out-of-bounds or NaN manual height
        #expect(CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: 90,
            manualHeight: 999
        ) == 420)
        #expect(CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: 90,
            manualHeight: 12
        ) == 68)
        #expect(CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: 110,
            manualHeight: .nan
        ) == 110)
    }

    @Test("TC-UI-12: availableMaxHeight protects against screen overflow on compact displays or tall attachments")
    func availableMaxHeightScreenBounds() {
        // Large display (visible 1000 * 0.8 = 800; non-editor 160 -> 640, capped to preferredMax 420)
        #expect(CaptureEditorResizeMetrics.availableMaxHeight(
            visibleScreenHeight: 1000,
            nonEditorContentHeight: 160
        ) == 420)

        // Compact display with attachments/notices (visible 600 * 0.8 = 480; non-editor 220 -> 260)
        #expect(CaptureEditorResizeMetrics.availableMaxHeight(
            visibleScreenHeight: 600,
            nonEditorContentHeight: 220
        ) == 260)

        // Extremely tight screen never drops below minHeight
        #expect(CaptureEditorResizeMetrics.availableMaxHeight(
            visibleScreenHeight: 300,
            nonEditorContentHeight: 260
        ) == 68)

        // Invalid screen height falls back to preferredMaxHeight
        #expect(CaptureEditorResizeMetrics.availableMaxHeight(
            visibleScreenHeight: 0,
            nonEditorContentHeight: 160
        ) == 420)
        #expect(CaptureEditorResizeMetrics.availableMaxHeight(
            visibleScreenHeight: .nan,
            nonEditorContentHeight: 160
        ) == 420)
    }

    @Test("TC-UI-12: AppSettings backward-compatible decoding and CapturePanelState manual height persistence/reset")
    @MainActor
    func panelStateAndSettingsPersistence() throws {
        // Legacy JSON without preferredEditorHeight decodes as nil
        let legacyJSON = """
        {
          "launchAtLogin": false,
          "rememberPrivateSelection": true,
          "resetPublicSelectionOnOpen": true,
          "cleanupTempMediaOnSuccess": true,
          "lastPrivateSelectedIDs": [],
          "lastPublicSelectedIDs": [],
          "hasCompletedOnboarding": true
        }
        """
        let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.preferredEditorHeight == nil)

        // Roundtrip with preferredEditorHeight
        var settings = AppSettings(preferredEditorHeight: 256)
        let encoded = try JSONEncoder().encode(settings)
        let roundtripped = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundtripped.preferredEditorHeight == 256)

        // CapturePanelState initializes from settings, clamps, updates, and resets
        let state = CapturePanelState(settings: settings)
        #expect(state.manualEditorHeight == 256)
        #expect(state.resolvedEditorHeight(measuredTextHeight: 68) == 256)

        // Setting beyond maxHeight clamps properly
        state.setManualEditorHeight(600, maxHeight: 310)
        #expect(state.manualEditorHeight == 310)
        #expect(state.settings.preferredEditorHeight == 310)
        #expect(state.resolvedEditorHeight(measuredTextHeight: 68, maxHeight: 310) == 310)

        // Starting a new session without overriding settings keeps user's preferred height
        state.beginNewSession()
        #expect(state.manualEditorHeight == 310)

        // Resetting restores auto-sizing mode
        state.resetManualEditorHeight()
        #expect(state.manualEditorHeight == nil)
        #expect(state.settings.preferredEditorHeight == nil)
        #expect(state.resolvedEditorHeight(measuredTextHeight: 105) == 105)

        // Passing updated settings syncs preference
        settings.preferredEditorHeight = 195
        state.beginNewSession(settings: settings)
        #expect(state.manualEditorHeight == 195)
    }

    @Test("TC-UI-13: Compact unified toolbar non-editor height budget and attachment tray height clamping")
    func compactPanelNonEditorHeightBudget() {
        #expect(CaptureEditorResizeMetrics.defaultPanelMinHeight == 160)
        #expect(CaptureEditorResizeMetrics.defaultCompactNonEditorHeight == 172)
        #expect(CaptureEditorResizeMetrics.defaultAttachmentTrayIncrement == 86)

        let emptyNonEditor = CaptureEditorResizeMetrics.estimatedNonEditorHeight(hasAttachments: false)
        let attachedNonEditor = CaptureEditorResizeMetrics.estimatedNonEditorHeight(hasAttachments: true)
        #expect(emptyNonEditor == 172)
        #expect(attachedNonEditor == 258)

        // Extra banners/rows accumulate cleanly while guarding negative or non-finite inputs
        #expect(CaptureEditorResizeMetrics.estimatedNonEditorHeight(hasAttachments: false, extraHeight: 32) == 204)
        #expect(CaptureEditorResizeMetrics.estimatedNonEditorHeight(hasAttachments: false, extraHeight: -20) == 172)
        #expect(CaptureEditorResizeMetrics.estimatedNonEditorHeight(hasAttachments: true, extraHeight: .nan) == 258)

        // On a compact screen (visible 540 * 0.8 = 432), adding attachments tightens max editor height smoothly
        let emptyMax = CaptureEditorResizeMetrics.availableMaxHeight(
            visibleScreenHeight: 540,
            nonEditorContentHeight: emptyNonEditor
        )
        let attachedMax = CaptureEditorResizeMetrics.availableMaxHeight(
            visibleScreenHeight: 540,
            nonEditorContentHeight: attachedNonEditor
        )
        #expect(emptyMax == 260)
        #expect(attachedMax == 174)
    }
}
