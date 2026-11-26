import QuickRouteCore
import Testing

@Suite("AttachmentStripDragMetrics Geometry Tests")
struct AttachmentStripDragMetricsTests {
    private let leadingPadding: Double = 1
    private let cardWidth: Double = 72
    private let spacing: Double = 10
    private let hysteresis: Double = 22

    @Test("TC-UI-09: Slot origin and center coordinates match card spacing geometry")
    func slotOriginAndCenter() {
        #expect(AttachmentStripDragMetrics.slotOriginX(
            at: 0,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 1)
        #expect(AttachmentStripDragMetrics.slotCenterX(
            at: 0,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 37)

        #expect(AttachmentStripDragMetrics.slotOriginX(
            at: 2,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 165)
        #expect(AttachmentStripDragMetrics.slotCenterX(
            at: 2,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 201)
    }

    @Test("TC-UI-09: Forward, backward, multi-slot jump, and hysteresis deadzone behave deterministically")
    func targetIndexWithHysteresis() {
        // Slot centers for 5 items: 37, 119, 201, 283, 365
        // From index 0 -> 1 threshold is 119 - 22 = 97
        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 96,
            currentIndex: 0,
            itemCount: 5,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing,
            hysteresisOffset: hysteresis
        ) == 0)

        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 97,
            currentIndex: 0,
            itemCount: 5,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing,
            hysteresisOffset: hysteresis
        ) == 1)

        // Once at index 1, staying inside hysteresis deadzone (59 < x < 179) does not oscillate back to 0 or jump to 2
        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 97,
            currentIndex: 1,
            itemCount: 5,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing,
            hysteresisOffset: hysteresis
        ) == 1)

        // Crossing back left threshold (37 + 22 = 59) moves back to index 0
        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 59,
            currentIndex: 1,
            itemCount: 5,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing,
            hysteresisOffset: hysteresis
        ) == 0)

        // Fast drag from index 0 past slot 3 threshold (283 - 22 = 261) jumps directly to index 3
        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 265,
            currentIndex: 0,
            itemCount: 5,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing,
            hysteresisOffset: hysteresis
        ) == 3)

        // Fast drag backward from index 4 past slot 1 threshold (119 + 22 = 141) jumps directly to index 1
        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 135,
            currentIndex: 4,
            itemCount: 5,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing,
            hysteresisOffset: hysteresis
        ) == 1)
    }

    @Test("TC-UI-09: Guards single-item, empty-strip, and out-of-range indices")
    func boundaryGuards() {
        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 300,
            currentIndex: 0,
            itemCount: 1,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 0)

        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 100,
            currentIndex: 0,
            itemCount: 0,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 0)

        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: 999,
            currentIndex: 2,
            itemCount: 4,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 3)

        #expect(AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: -200,
            currentIndex: 2,
            itemCount: 4,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) == 0)
    }

    @Test("TC-UI-09: Protected non-movable regions isolate thumbnail strip from window background drag")
    func protectedRegionHitTesting() {
        let regions = [
            AttachmentStripDragMetrics.RegionRect(x: 16, y: 140, width: 440, height: 66),
            AttachmentStripDragMetrics.RegionRect(x: 466, y: 148, width: 78, height: 42)
        ]

        // Inside thumbnail strip -> protected (must NOT move window)
        #expect(AttachmentStripDragMetrics.isPointInProtectedRegions(x: 50, y: 170, regions: regions) == true)
        #expect(AttachmentStripDragMetrics.isPointInProtectedRegions(x: 455, y: 205, regions: regions) == true)

        // Top header bar & empty padding -> NOT protected (window drag allowed)
        #expect(AttachmentStripDragMetrics.isPointInProtectedRegions(x: 200, y: 24, regions: regions) == false)
        #expect(AttachmentStripDragMetrics.isPointInProtectedRegions(x: 8, y: 170, regions: regions) == false)
        #expect(AttachmentStripDragMetrics.isPointInProtectedRegions(x: 461, y: 170, regions: regions) == false)
    }
}
