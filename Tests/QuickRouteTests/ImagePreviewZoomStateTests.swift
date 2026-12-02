import Foundation
import QuickRouteCore
import Testing

@Suite("ImagePreviewWindowMetrics & ImagePreviewZoomState Tests")
struct ImagePreviewZoomStateTests {
    @Test("TC-PREVIEW-01: Window frame calculation sizes to ~82% of visible screen, enforces min size, and guards invalid inputs")
    func windowFrameAndMinimumSizeCalculation() {
        // Standard 1440x900 visible frame with menu bar offset (y: 0, height: 875)
        let standardVisible = PreviewRect(x: 0, y: 0, width: 1440, height: 875)
        let standardFrame = ImagePreviewWindowMetrics.recommendedFrame(visibleScreenFrame: standardVisible)

        #expect(abs(standardFrame.width - 1440 * 0.82) < 0.001)
        #expect(abs(standardFrame.height - 875 * 0.82) < 0.001)
        #expect(standardFrame.width >= ImagePreviewWindowMetrics.defaultMinWidth)
        #expect(standardFrame.height >= ImagePreviewWindowMetrics.defaultMinHeight)
        #expect(abs((standardFrame.x + standardFrame.width / 2) - standardVisible.width / 2) < 0.001)
        #expect(abs((standardFrame.y + standardFrame.height / 2) - standardVisible.height / 2) < 0.001)

        // Secondary display with non-zero origin and Dock inset
        let secondaryVisible = PreviewRect(x: 1920, y: 48, width: 1000, height: 700)
        let secondaryFrame = ImagePreviewWindowMetrics.recommendedFrame(visibleScreenFrame: secondaryVisible)
        #expect(secondaryFrame.width == 820)
        #expect(secondaryFrame.height == 574)
        #expect(abs(secondaryFrame.x - (1920 + (1000 - 820) / 2)) < 0.001)
        #expect(abs(secondaryFrame.y - (48 + (700 - 574) / 2)) < 0.001)

        // Small screen where 82% is below default minSize (680x520) -> bumps up to minSize when screen fits
        let mediumCompact = PreviewRect(x: 0, y: 0, width: 760, height: 580)
        let mediumFrame = ImagePreviewWindowMetrics.recommendedFrame(visibleScreenFrame: mediumCompact)
        #expect(mediumFrame.width == 680)
        #expect(mediumFrame.height == 520)

        // Tiny screen smaller than default minSize -> clamps safely within visible screen
        let tinyVisible = PreviewRect(x: 10, y: 20, width: 600, height: 460)
        let tinyFrame = ImagePreviewWindowMetrics.recommendedFrame(visibleScreenFrame: tinyVisible)
        let tinyMin = ImagePreviewWindowMetrics.effectiveMinimumSize(visibleScreenFrame: tinyVisible)
        #expect(tinyMin.width == 600)
        #expect(tinyMin.height == 460)
        #expect(tinyFrame.width <= tinyVisible.width)
        #expect(tinyFrame.height <= tinyVisible.height)
        #expect(tinyFrame.x == 10)
        #expect(tinyFrame.y == 20)

        // Non-finite / negative / zero visible screen degrades safely to fallback defaults
        let invalidFrame = ImagePreviewWindowMetrics.recommendedFrame(
            visibleScreenFrame: PreviewRect(x: .nan, y: -.infinity, width: -100, height: .infinity)
        )
        #expect(invalidFrame.width == ImagePreviewWindowMetrics.defaultFallbackWidth)
        #expect(invalidFrame.height == ImagePreviewWindowMetrics.defaultFallbackHeight)
    }

    @Test("TC-PREVIEW-02: Fit scale adapts to large, small, and ultra-large images and follows viewport resizing in fit mode")
    func fitScaleAndViewportResizeSync() {
        // Large 2880x1800 screenshot in 1100x640 viewport -> width/height limited by height (640/1800 = 0.3555...)
        var largeState = ImagePreviewZoomState(
            imageSize: PreviewSize(width: 2880, height: 1800),
            viewportSize: PreviewSize(width: 1100, height: 640)
        )
        #expect(largeState.isFitMode)
        #expect(abs(largeState.fitScale - (640.0 / 1800.0)) < 0.0001)
        #expect(abs(largeState.effectiveScale - largeState.fitScale) < 0.0001)
        #expect(largeState.zoomPercentage == 36)
        #expect(largeState.panOffset == .zero)
        #expect(!largeState.canPan)

        // Resizing viewport in fit mode recomputes effectiveScale automatically
        largeState.updateViewportSize(PreviewSize(width: 1200, height: 900))
        #expect(largeState.isFitMode)
        #expect(abs(largeState.effectiveScale - (1200.0 / 2880.0)) < 0.0001)

        // Small 320x240 image in 1100x640 viewport caps fitScale at 1.0 (100%)
        let smallState = ImagePreviewZoomState(
            imageSize: PreviewSize(width: 320, height: 240),
            viewportSize: PreviewSize(width: 1100, height: 640)
        )
        #expect(smallState.fitScale == 1.0)
        #expect(smallState.effectiveScale == 1.0)
        #expect(smallState.zoomPercentage == 100)

        // Ultra-large 12000x9000 image allows minScale below defaultMinScale so fit never overflows
        let ultraLarge = ImagePreviewZoomState(
            imageSize: PreviewSize(width: 12000, height: 9000),
            viewportSize: PreviewSize(width: 800, height: 600)
        )
        #expect(abs(ultraLarge.fitScale - (800.0 / 12000.0)) < 0.0001)
        #expect(ultraLarge.minScale <= ultraLarge.fitScale)
        #expect(abs(ultraLarge.effectiveScale - ultraLarge.fitScale) < 0.0001)
    }

    @Test("TC-PREVIEW-03: Step zoom in/out, magnification factor, actual size 100%, and scale bounds clamping")
    func stepZoomMagnificationAndClamping() {
        var state = ImagePreviewZoomState(
            imageSize: PreviewSize(width: 2000, height: 1000),
            viewportSize: PreviewSize(width: 1000, height: 800)
        )
        // fitScale = 0.5
        #expect(abs(state.effectiveScale - 0.5) < 0.0001)
        #expect(state.canZoomIn)
        #expect(state.canZoomOut)

        // Step zoom in by default 1.25x
        state.zoomIn()
        #expect(!state.isFitMode)
        #expect(abs(state.effectiveScale - 0.625) < 0.0001)

        // Step zoom out returns cleanly to 0.5
        state.zoomOut()
        #expect(abs(state.effectiveScale - 0.5) < 0.0001)

        // Zoom to 1:1 actual pixels (100%)
        state.zoomToActualSize()
        #expect(state.isActualSizeMode)
        #expect(state.effectiveScale == 1.0)
        #expect(state.zoomPercentage == 100)
        #expect(state.canPan) // 2000x1000 overflows 1000x800 horizontally

        // Pinch / scroll magnification clamps cleanly to maxScale (8.0)
        state.applyMagnificationFactor(20.0)
        #expect(state.effectiveScale == ImagePreviewZoomState.defaultMaxScale)
        #expect(!state.canZoomIn)

        // Calling zoomIn at maxScale stays clamped
        state.zoomIn()
        #expect(state.effectiveScale == ImagePreviewZoomState.defaultMaxScale)

        // Extreme invalid scales and magnification factors are guarded
        state.setCustomScale(.nan)
        #expect(state.effectiveScale == ImagePreviewZoomState.defaultMaxScale)

        state.setCustomScale(-3.0)
        #expect(state.effectiveScale == state.minScale)
        #expect(!state.canZoomOut)

        state.applyMagnificationFactor(.nan)
        #expect(state.effectiveScale == state.minScale)

        state.applyMagnificationFactor(.infinity)
        #expect(state.effectiveScale == ImagePreviewZoomState.defaultMaxScale)
    }

    @Test("TC-PREVIEW-04: Double-click toggles cleanly between Fit and Zoomed (100% or 2x) and resets pan")
    func doubleClickToggleBehavior() {
        // Large image (fitScale = 0.4 < 0.8) toggles between fit and 100% actual size
        var large = ImagePreviewZoomState(
            imageSize: PreviewSize(width: 2500, height: 1500),
            viewportSize: PreviewSize(width: 1000, height: 800)
        )
        #expect(large.isFitMode)
        large.toggleDoubleClickZoom()
        #expect(large.isActualSizeMode)
        #expect(large.effectiveScale == 1.0)
        #expect(large.panOffset == .zero)

        large.translatePan(by: PreviewOffset(x: 120, y: -40))
        #expect(large.panOffset != .zero)

        // Double click again resets to fit AND clears pan offset
        large.toggleDoubleClickZoom()
        #expect(large.isFitMode)
        #expect(large.panOffset == .zero)

        // Medium/small image (fitScale >= 0.8) toggles between fit and 2x (200%)
        var medium = ImagePreviewZoomState(
            imageSize: PreviewSize(width: 1000, height: 600),
            viewportSize: PreviewSize(width: 900, height: 600)
        )
        #expect(medium.fitScale == 0.9)
        medium.toggleDoubleClickZoom()
        #expect(medium.effectiveScale == 2.0)
        #expect(medium.zoomPercentage == 200)

        medium.toggleDoubleClickZoom()
        #expect(medium.isFitMode)
        #expect(medium.panOffset == .zero)

        // Custom zoom scale (e.g. 320%) returns directly to fit on double-click
        medium.setCustomScale(3.2)
        medium.toggleDoubleClickZoom()
        #expect(medium.isFitMode)
    }

    @Test("TC-PREVIEW-05: Pan offset clamping handles non-overflowing, single-axis, dual-axis overflow, and zoom-out centering")
    func panOffsetClampingAndAxisBounds() {
        var state = ImagePreviewZoomState(
            imageSize: PreviewSize(width: 1000, height: 500),
            viewportSize: PreviewSize(width: 1000, height: 600)
        )
        // At fitScale = 1.0, rendered is 1000x500 inside 1000x600 -> cannot pan on either axis
        #expect(!state.canPan)
        state.setPanOffset(PreviewOffset(x: 200, y: 200))
        #expect(state.panOffset == .zero)

        // Zoom to 1.5x -> rendered is 1500x750 inside 1000x600 -> maxX = 250, maxY = 75
        state.setCustomScale(1.5)
        #expect(state.canPan)
        #expect(state.maxPanOffset == PreviewOffset(x: 250, y: 75))

        state.setPanOffset(PreviewOffset(x: 999, y: -999))
        #expect(state.panOffset == PreviewOffset(x: 250, y: -75))

        state.translatePan(by: PreviewOffset(x: -300, y: 50))
        #expect(state.panOffset == PreviewOffset(x: -50, y: -25))

        // Single-axis overflow: scale 1.1 -> rendered 1100x550 inside 1000x600 -> maxX = 50, maxY = 0
        state.setPanOffset(PreviewOffset(x: 40, y: 60))
        state.setCustomScale(1.1)
        #expect(state.maxPanOffset == PreviewOffset(x: 50, y: 0))
        #expect(state.panOffset == PreviewOffset(x: 40, y: 0))

        // Non-finite pan offset is ignored/sanitized safely
        state.setPanOffset(PreviewOffset(x: .nan, y: .infinity))
        #expect(state.panOffset == PreviewOffset(x: 0, y: 0))

        // Zooming back to fit resets pan offset to zero
        state.setCustomScale(2.0)
        state.setPanOffset(PreviewOffset(x: 200, y: 100))
        state.zoomToFit()
        #expect(state.panOffset == .zero)
    }

    @Test("TC-PREVIEW-06: Multi-image navigation, boundary guards, image deletion transitions, and zoom/pan reset")
    func multiImageNavigationAndDeletionReset() {
        let idA = UUID()
        let idB = UUID()
        let idC = UUID()

        var state = ImagePreviewZoomState(
            imageIDs: [idA, idB, idC],
            currentImageID: idB,
            imageSize: PreviewSize(width: 1600, height: 1200),
            viewportSize: PreviewSize(width: 1000, height: 700)
        )
        #expect(state.currentIndex == 1)
        #expect(state.canSelectPrevious)
        #expect(state.canSelectNext)

        // Zoom and pan on image B
        state.setCustomScale(2.5)
        state.setPanOffset(PreviewOffset(x: 150, y: -80))
        #expect(!state.isFitMode)
        #expect(state.panOffset != .zero)

        // Switch to next image C -> resets zoom to fit and pan to zero
        let movedNext = state.selectNext(newImageSize: PreviewSize(width: 2400, height: 1600))
        #expect(movedNext)
        #expect(state.currentImageID == idC)
        #expect(state.currentIndex == 2)
        #expect(state.isFitMode)
        #expect(state.panOffset == .zero)
        #expect(!state.canSelectNext)
        #expect(state.canSelectPrevious)

        // Attempting to move past last image returns false and keeps state
        state.setCustomScale(1.8)
        let movedPastEnd = state.selectNext()
        #expect(!movedPastEnd)
        #expect(state.currentImageID == idC)
        #expect(!state.isFitMode)

        // Switch back to previous image B -> resets zoom and pan
        let movedPrevToB = state.selectPrevious()
        #expect(movedPrevToB)
        #expect(state.currentImageID == idB)
        #expect(state.isFitMode)
        #expect(state.panOffset == .zero)

        // Switch to A and verify boundary
        let movedPrevToA = state.selectPrevious()
        #expect(movedPrevToA)
        #expect(state.currentImageID == idA)
        #expect(!state.canSelectPrevious)
        let movedPastStart = state.selectPrevious()
        #expect(!movedPastStart)

        // Reordering or removing a non-current image preserves currentImageID and zoom state
        state.selectImage(id: idB, newImageSize: PreviewSize(width: 1600, height: 1200))
        state.setCustomScale(2.0)
        state.setPanOffset(PreviewOffset(x: 50, y: 20))
        let keptID = state.syncImages([idB, idA, idC])
        #expect(keptID == idB)
        #expect(state.currentIndex == 0)
        #expect(state.effectiveScale == 2.0)
        #expect(state.panOffset == PreviewOffset(x: 50, y: 20))

        // Removing current image advances to adjacent remaining image and resets zoom/pan
        let nextAfterB = state.syncImages([idA, idC])
        #expect(nextAfterB == idA)
        #expect(state.currentImageID == idA)
        #expect(state.isFitMode)
        #expect(state.panOffset == .zero)

        // Removing middle image from [idA, idB, idC] advances to idC
        var middleDeleteState = ImagePreviewZoomState(
            imageIDs: [idA, idB, idC],
            currentImageID: idB,
            imageSize: PreviewSize(width: 1600, height: 1200),
            viewportSize: PreviewSize(width: 1000, height: 700)
        )
        middleDeleteState.setCustomScale(2.0)
        middleDeleteState.setPanOffset(PreviewOffset(x: 40, y: 20))
        let nextAfterMiddle = middleDeleteState.syncImages([idA, idC])
        #expect(nextAfterMiddle == idC)
        #expect(middleDeleteState.currentImageID == idC)
        #expect(middleDeleteState.isFitMode)
        #expect(middleDeleteState.panOffset == .zero)

        // Deterministic nextImageIDAfterRemoving helper
        #expect(ImagePreviewZoomState.nextImageIDAfterRemoving(idA, from: [idA, idB, idC]) == idB)
        #expect(ImagePreviewZoomState.nextImageIDAfterRemoving(idB, from: [idA, idB, idC]) == idC)
        #expect(ImagePreviewZoomState.nextImageIDAfterRemoving(idC, from: [idA, idB, idC]) == idB)
        #expect(ImagePreviewZoomState.nextImageIDAfterRemoving(idA, from: [idA]) == nil)

        // Syncing empty image list clears currentImageID and returns nil
        state.setCustomScale(2.0)
        let emptyResult = state.syncImages([])
        #expect(emptyResult == nil)
        #expect(state.currentImageID == nil)
        #expect(state.isFitMode)
        #expect(state.panOffset == .zero)
    }
}
