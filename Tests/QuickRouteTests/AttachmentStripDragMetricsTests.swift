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

    @Test("TC-UI-09: Grab offset clamping and visual offset keep dragged card anchored under pointer across slot swaps")
    func grabAndVisualOffsetContinuity() {
        // Card 0 origin is 1, width 72.
        #expect(AttachmentStripDragMetrics.grabOffsetInCard(
            startLocationX: 25,
            slotOriginX: 1,
            cardWidth: cardWidth
        ) == 24)
        #expect(AttachmentStripDragMetrics.grabOffsetInCard(
            startLocationX: -10,
            slotOriginX: 1,
            cardWidth: cardWidth
        ) == 0)
        #expect(AttachmentStripDragMetrics.grabOffsetInCard(
            startLocationX: 120,
            slotOriginX: 1,
            cardWidth: cardWidth
        ) == 72)

        // Suppose pointer starts at x = 25 (grabOffset = 24) on card 0 (origin 1).
        // Dragging right to pointer x = 121 -> desired origin = 97 -> dragged center = 97 + 36 = 133 -> swaps to slot 1 (origin 83).
        // Visual offset from new slot 1 origin (83) must be 97 - 83 = 14 so card does not jump under cursor.
        let grabOffset = AttachmentStripDragMetrics.grabOffsetInCard(
            startLocationX: 25,
            slotOriginX: AttachmentStripDragMetrics.slotOriginX(
                at: 0,
                leadingPadding: leadingPadding,
                cardWidth: cardWidth,
                spacing: spacing
            ),
            cardWidth: cardWidth
        )
        let pointerX = 121.0
        let desiredOriginBeforeSwap = pointerX - grabOffset
        let draggedCenter = desiredOriginBeforeSwap + cardWidth / 2.0
        let newIndex = AttachmentStripDragMetrics.targetIndex(
            forDraggedCenterX: draggedCenter,
            currentIndex: 0,
            itemCount: 3,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing,
            hysteresisOffset: hysteresis
        )
        #expect(newIndex == 1)

        let newSlotOrigin = AttachmentStripDragMetrics.slotOriginX(
            at: newIndex,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        )
        let visualOffset = AttachmentStripDragMetrics.visualOffsetX(
            currentLocationX: pointerX,
            grabOffsetInCard: grabOffset,
            currentSlotOriginX: newSlotOrigin
        )
        #expect(visualOffset == 14)
        #expect(newSlotOrigin + visualOffset == desiredOriginBeforeSwap)
    }
}
