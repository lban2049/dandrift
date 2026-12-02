import CoreGraphics
import Foundation
import QuickRouteCapture
import Testing

@Suite("WindowSnapResolver & Multi-Display Snap Tests")
struct ScreenshotWindowSnapTests {
    private static func makeSyntheticFrame(
        displayID: UInt32,
        appKitFrame: SelectionRect,
        scale: Double
    ) throws -> CapturedDisplayFrame {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 32,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            fatalError("Failed to create synthetic test CGImage")
        }
        return CapturedDisplayFrame(
            displayID: displayID,
            frameInGlobalScreenSpace: appKitFrame,
            logicalSize: ScreenshotSize(width: appKitFrame.width, height: appKitFrame.height),
            backingScaleFactor: scale,
            image: image
        )
    }

    @Test("TC-CAP-08: Filters self, offscreen, invisible, non-standard layer, and tiny helper windows, and resolves top Z-order hit")
    func filtersInvalidWindowsAndResolvesZOrderHit() throws {
        let primaryFrame = try Self.makeSyntheticFrame(
            displayID: 1,
            appKitFrame: SelectionRect(x: 0, y: 0, width: 1440, height: 900),
            scale: 2.0
        )

        let ownPID: Int32 = 9999
        let windows: [CapturableWindowInfo] = [
            // 0. Dandrift own overlay / settings window -> must be excluded
            CapturableWindowInfo(
                windowID: 100,
                ownerPID: ownPID,
                ownerName: "Dandrift",
                title: "Dandrift Overlay",
                boundsInGlobalSpace: SelectionRect(x: 0, y: 0, width: 1440, height: 900),
                layer: 0,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 0
            ),
            // 1. Window Server shield (non-zero layer) -> excluded
            CapturableWindowInfo(
                windowID: 101,
                ownerPID: 405,
                ownerName: "Window Server",
                title: "Display Shield",
                boundsInGlobalSpace: SelectionRect(x: 0, y: 0, width: 1440, height: 900),
                layer: 2_147_483_646,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 1
            ),
            // 2. Hidden / minimized window -> excluded
            CapturableWindowInfo(
                windowID: 102,
                ownerPID: 200,
                ownerName: "Notes",
                title: "Minimized",
                boundsInGlobalSpace: SelectionRect(x: 100, y: 100, width: 600, height: 500),
                layer: 0,
                alpha: 1.0,
                isOnScreen: false,
                zOrder: 2
            ),
            // 3. Zero-alpha invisible window -> excluded
            CapturableWindowInfo(
                windowID: 103,
                ownerPID: 201,
                ownerName: "Helper",
                title: "",
                boundsInGlobalSpace: SelectionRect(x: 100, y: 100, width: 600, height: 500),
                layer: 0,
                alpha: 0.0,
                isOnScreen: true,
                zOrder: 3
            ),
            // 4. Tiny 2x2 / 0x0 helper window -> excluded
            CapturableWindowInfo(
                windowID: 104,
                ownerPID: 202,
                ownerName: "BetterDisplay",
                title: "",
                boundsInGlobalSpace: SelectionRect(x: 300, y: 300, width: 2, height: 2),
                layer: 0,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 4
            ),
            CapturableWindowInfo(
                windowID: 105,
                ownerPID: 202,
                ownerName: "BetterDisplay",
                title: "",
                boundsInGlobalSpace: SelectionRect(x: 300, y: 300, width: 0, height: 200),
                layer: 0,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 5
            ),
            // 5. Frontmost valid window (Z-order 6)
            CapturableWindowInfo(
                windowID: 201,
                ownerPID: 301,
                ownerName: "Xcode",
                title: "Editor",
                boundsInGlobalSpace: SelectionRect(x: 200, y: 150, width: 500, height: 400),
                layer: 0,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 6
            ),
            // 6. Larger window behind Xcode (Z-order 7)
            CapturableWindowInfo(
                windowID: 202,
                ownerPID: 302,
                ownerName: "Safari",
                title: "Docs",
                boundsInGlobalSpace: SelectionRect(x: 100, y: 100, width: 900, height: 700),
                layer: 0,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 7
            )
        ]

        let resolver = WindowSnapResolver(
            frames: [primaryFrame],
            windows: windows,
            excludingProcessID: ownPID
        )

        let candidates = resolver.candidateTargets(on: 1)
        #expect(candidates.map(\.windowID) == [201, 202])

        // Overlap point (350, 300) hits frontmost Xcode (201)
        let overlapHit = resolver.hitTest(at: ScreenshotPoint(x: 350, y: 300), on: 1)
        #expect(overlapHit?.windowID == 201)
        #expect(overlapHit?.bounds == SelectionRect(x: 200, y: 150, width: 500, height: 400))

        // Exposed area of Safari (120, 120) hits Safari (202)
        let backHit = resolver.hitTest(at: ScreenshotPoint(x: 120, y: 120), on: 1)
        #expect(backHit?.windowID == 202)
        #expect(backHit?.bounds == SelectionRect(x: 100, y: 100, width: 900, height: 700))

        // Empty desktop area (20, 20) hits nil
        #expect(resolver.hitTest(at: ScreenshotPoint(x: 20, y: 20), on: 1) == nil)
    }

    @Test("TC-CAP-09: Converts AppKit/Quartz multi-display coordinates and clips windows spanning across screens or edges")
    func multiDisplayCoordinateFlipAndClipping() throws {
        // Primary display (id 2): 2048x1152 at AppKit (0, 0) -> Quartz (0, 0, 2048, 1152)
        // Secondary display (id 1): 1512x982 to the LEFT with vertical offset in AppKit (-1512, -65, 1512, 982)
        // In Quartz, secondary top is 1152 - (-65 + 982) = 235 -> Quartz (-1512, 235, 1512, 982)
        let primaryFrame = try Self.makeSyntheticFrame(
            displayID: 2,
            appKitFrame: SelectionRect(x: 0, y: 0, width: 2048, height: 1152),
            scale: 2.0
        )
        let secondaryFrame = try Self.makeSyntheticFrame(
            displayID: 1,
            appKitFrame: SelectionRect(x: -1512, y: -65, width: 1512, height: 982),
            scale: 2.0
        )

        let regions = Dictionary(
            uniqueKeysWithValues: WindowSnapResolver.displaySnapRegions(from: [primaryFrame, secondaryFrame])
                .map { ($0.displayID, $0) }
        )
        #expect(regions[2]?.globalBoundsInQuartz == SelectionRect(x: 0, y: 0, width: 2048, height: 1152))
        #expect(regions[1]?.globalBoundsInQuartz == SelectionRect(x: -1512, y: 235, width: 1512, height: 982))

        let windows: [CapturableWindowInfo] = [
            // Window spanning across Display 1 (left) and Display 2 (right):
            // x from -300 to +500 (width 800), y from 335 to 835 (height 500) in Quartz
            CapturableWindowInfo(
                windowID: 501,
                ownerPID: 400,
                ownerName: "Ghostty",
                title: "Spanning",
                boundsInGlobalSpace: SelectionRect(x: -300, y: 335, width: 800, height: 500),
                layer: 0,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 0
            ),
            // Window completely on Secondary display, partially off the left edge (-1612 .. -1012, y: 135 .. 735)
            CapturableWindowInfo(
                windowID: 502,
                ownerPID: 401,
                ownerName: "Zed",
                title: "LeftEdge",
                boundsInGlobalSpace: SelectionRect(x: -1612, y: 135, width: 600, height: 600),
                layer: 0,
                alpha: 1.0,
                isOnScreen: true,
                zOrder: 1
            )
        ]

        let resolver = WindowSnapResolver(frames: [primaryFrame, secondaryFrame], windows: windows)

        // Display 1 (left): window 501 clips to Quartz (-300, 335, 300, 500) -> local (1212, 100, 300, 500)
        let hitSpanLeft = resolver.hitTest(at: ScreenshotPoint(x: 1300, y: 200), on: 1)
        #expect(hitSpanLeft?.windowID == 501)
        #expect(hitSpanLeft?.bounds == SelectionRect(x: 1212, y: 100, width: 300, height: 500))

        // Display 2 (primary): window 501 clips to Quartz (0, 335, 500, 500) -> local (0, 335, 500, 500)
        let hitSpanRight = resolver.hitTest(at: ScreenshotPoint(x: 100, y: 400), on: 2)
        #expect(hitSpanRight?.windowID == 501)
        #expect(hitSpanRight?.bounds == SelectionRect(x: 0, y: 335, width: 500, height: 500))

        // Window 502 must NOT appear on Display 2
        #expect(resolver.candidateTargets(on: 2).contains(where: { $0.windowID == 502 }) == false)

        // Window 502 on Display 1 clips off-screen top & left:
        // Quartz (-1612..-1012, 135..735) clipped to (-1512..0, 235..1217) -> (-1512..-1012, 235..735)
        // Local on Display 1: (0, 0, 500, 500)
        let hitLeftEdge = resolver.hitTest(at: ScreenshotPoint(x: 100, y: 100), on: 1)
        #expect(hitLeftEdge?.windowID == 502)
        #expect(hitLeftEdge?.bounds == SelectionRect(x: 0, y: 0, width: 500, height: 500))
    }
}
