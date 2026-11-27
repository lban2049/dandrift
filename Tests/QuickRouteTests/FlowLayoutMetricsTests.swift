import QuickRouteCore
import Testing

@Suite("FlowLayoutMetrics Geometry Tests")
struct FlowLayoutMetricsTests {
    @Test("TC-UI-07: Empty items return zero dimensions and zero lines")
    func emptyItems() {
        let result = FlowLayoutMetrics.layout(
            itemSizes: [],
            maxWidth: 492,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )

        #expect(result.totalWidth == 0)
        #expect(result.totalHeight == 0)
        #expect(result.lineCount == 0)
        #expect(result.placements.isEmpty)
    }

    @Test("TC-UI-07: Items fitting exact boundary stay on one line; 1pt overflow wraps cleanly")
    func exactBoundaryFitAndWrap() {
        let items = [
            FlowLayoutItemSize(width: 100, height: 26),
            FlowLayoutItemSize(width: 100, height: 26)
        ]

        let exactFit = FlowLayoutMetrics.layout(
            itemSizes: items,
            maxWidth: 206,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )
        #expect(exactFit.lineCount == 1)
        #expect(exactFit.totalWidth == 206)
        #expect(exactFit.totalHeight == 26)
        #expect(exactFit.placements == [
            FlowLayoutPlacement(x: 0, y: 0, width: 100, height: 26),
            FlowLayoutPlacement(x: 106, y: 0, width: 100, height: 26)
        ])

        let wrapped = FlowLayoutMetrics.layout(
            itemSizes: items,
            maxWidth: 205,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )
        #expect(wrapped.lineCount == 2)
        #expect(wrapped.totalWidth == 100)
        #expect(wrapped.totalHeight == 58)
        #expect(wrapped.placements == [
            FlowLayoutPlacement(x: 0, y: 0, width: 100, height: 26),
            FlowLayoutPlacement(x: 0, y: 32, width: 100, height: 26)
        ])
    }

    @Test("TC-UI-07: Five or more destination chips wrap across rows and accumulate vertical height")
    func multiRowWrappingWithFivePlusChips() {
        // Simulates 560px panel inner width (528px) minus "出口:" label + spacing (~36px) = 492px
        let items = [
            FlowLayoutItemSize(width: 112, height: 25),
            FlowLayoutItemSize(width: 88, height: 25),
            FlowLayoutItemSize(width: 72, height: 25),
            FlowLayoutItemSize(width: 94, height: 25),
            FlowLayoutItemSize(width: 126, height: 25),
            FlowLayoutItemSize(width: 140, height: 30)
        ]
        // Row 1: 112 + 6 + 88 + 6 + 72 + 6 + 94 = 384; + 6 + 126 = 516 > 492 -> wraps at index 4
        // Row 2: 126 + 6 + 140 = 272 <= 492 (line height = max(25, 30) = 30)

        let result = FlowLayoutMetrics.layout(
            itemSizes: items,
            maxWidth: 492,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )

        #expect(result.lineCount == 2)
        #expect(result.totalWidth == 384)
        #expect(result.totalHeight == 25 + 6 + 30)
        #expect(result.placements[4] == FlowLayoutPlacement(x: 0, y: 31, width: 126, height: 25))
        #expect(result.placements[5] == FlowLayoutPlacement(x: 132, y: 31, width: 140, height: 30))
    }

    @Test("TC-UI-07: Oversized single item clamps to maxWidth and zero-width probe wraps every item")
    func oversizedItemAndZeroWidthProbe() {
        let items = [
            FlowLayoutItemSize(width: 600, height: 25),
            FlowLayoutItemSize(width: 90, height: 25)
        ]

        let clamped = FlowLayoutMetrics.layout(
            itemSizes: items,
            maxWidth: 492,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )
        #expect(clamped.lineCount == 2)
        #expect(clamped.placements[0] == FlowLayoutPlacement(x: 0, y: 0, width: 492, height: 25))
        #expect(clamped.placements[1] == FlowLayoutPlacement(x: 0, y: 31, width: 90, height: 25))

        let zeroWidthProbe = FlowLayoutMetrics.layout(
            itemSizes: [
                FlowLayoutItemSize(width: 80, height: 25),
                FlowLayoutItemSize(width: 80, height: 25),
                FlowLayoutItemSize(width: 80, height: 25)
            ],
            maxWidth: 0,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )
        #expect(zeroWidthProbe.lineCount == 3)
        #expect(zeroWidthProbe.totalHeight == 25 * 3 + 6 * 2)
    }

    @Test("TC-UI-13: Unified control bar fits typical 3-4 destination capsules on one row beside screenshot action and wraps 5+ cleanly")
    func unifiedToolbarFlowWidthWithTrailingScreenshotAction() {
        // 560px panel - 32px horizontal padding = 528px inner width
        // Minus trailing divider + spacing + "+ 截图" capsule (~96px) = ~432px for FlowLayout
        let typicalFourChips = [
            FlowLayoutItemSize(width: 96, height: 26),  // Markdown
            FlowLayoutItemSize(width: 72, height: 26),  // flomo
            FlowLayoutItemSize(width: 54, height: 26),  // X
            FlowLayoutItemSize(width: 102, height: 26)  // Memo Inbox
        ]
        // 96 + 6 + 72 + 6 + 54 + 6 + 102 = 342 <= 432 -> single row
        let singleRow = FlowLayoutMetrics.layout(
            itemSizes: typicalFourChips,
            maxWidth: 432,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )
        #expect(singleRow.lineCount == 1)
        #expect(singleRow.totalHeight == 26)
        #expect(singleRow.totalWidth == 342)

        // Adding a 5th chip (68pt) still fits on row 1 (342 + 6 + 68 = 416 <= 432); 6th chip (118pt) wraps onto row 2 cleanly
        let sixChips = typicalFourChips + [
            FlowLayoutItemSize(width: 68, height: 26),
            FlowLayoutItemSize(width: 118, height: 26)
        ]
        let wrappedRows = FlowLayoutMetrics.layout(
            itemSizes: sixChips,
            maxWidth: 432,
            horizontalSpacing: 6,
            verticalSpacing: 6
        )
        #expect(wrappedRows.lineCount == 2)
        #expect(wrappedRows.totalHeight == 26 + 6 + 26)
        #expect(wrappedRows.placements[4] == FlowLayoutPlacement(x: 348, y: 0, width: 68, height: 26))
        #expect(wrappedRows.placements[5] == FlowLayoutPlacement(x: 0, y: 32, width: 118, height: 26))
    }
}
