import CoreGraphics
import Foundation

/// 桌面可吸附窗口的原始采集元数据（坐标采用 Quartz 全局屏幕坐标系：主屏左上角为原点，+y 向下）。
public struct CapturableWindowInfo: Equatable, Hashable, Sendable {
    public let windowID: UInt32
    public let ownerPID: Int32
    public let ownerName: String
    public let title: String
    /// 窗口在 Quartz 全局屏幕坐标系中的外接矩形。
    public let boundsInGlobalSpace: SelectionRect
    public let layer: Int
    public let alpha: Double
    public let isOnScreen: Bool
    /// 窗口在当前窗口栈中的前后顺序（`0` 表示最顶层）。
    public let zOrder: Int

    /// 创建桌面窗口采集元数据。
    public init(
        windowID: UInt32,
        ownerPID: Int32,
        ownerName: String = "",
        title: String = "",
        boundsInGlobalSpace: SelectionRect,
        layer: Int = 0,
        alpha: Double = 1.0,
        isOnScreen: Bool = true,
        zOrder: Int
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.title = title
        self.boundsInGlobalSpace = boundsInGlobalSpace
        self.layer = layer
        self.alpha = alpha.isFinite ? alpha : 0.0
        self.isOnScreen = isOnScreen
        self.zOrder = zOrder
    }
}

/// 窗口在指定显示器上的命中吸附目标（坐标已转换并裁剪至该显示器本地逻辑坐标）。
public struct WindowSnapTarget: Equatable, Hashable, Sendable {
    public let windowID: UInt32
    public let displayID: UInt32
    /// 窗口裁剪到当前显示器后的本地逻辑坐标矩形（显示器左上角为原点，+y 向下）。
    public let bounds: SelectionRect
    public let ownerName: String
    public let title: String

    /// 创建窗口吸附命中目标。
    public init(
        windowID: UInt32,
        displayID: UInt32,
        bounds: SelectionRect,
        ownerName: String = "",
        title: String = ""
    ) {
        self.windowID = windowID
        self.displayID = displayID
        self.bounds = bounds
        self.ownerName = ownerName
        self.title = title
    }
}

/// 单块显示器用于窗口坐标转换与跨屏裁剪的本地/Quartz 全局边界映射。
public struct ScreenshotDisplaySnapRegion: Equatable, Hashable, Sendable {
    public let displayID: UInt32
    public let localBounds: SelectionRect
    public let globalBoundsInQuartz: SelectionRect

    /// 创建显示器吸附几何区域。
    public init(
        displayID: UInt32,
        localBounds: SelectionRect,
        globalBoundsInQuartz: SelectionRect
    ) {
        self.displayID = displayID
        self.localBounds = localBounds
        self.globalBoundsInQuartz = globalBoundsInQuartz
    }
}

/// 可见窗口列表采集协议，便于在单元测试中注入可控窗口集合而无需依赖真实桌面环境。
public protocol WindowListProviding: Sendable {
    /// 按屏幕 Z-order（从前到后）采集当前可见窗口元数据。
    /// - Parameter excludingProcessID: 需要排除的进程 PID（例如 Dandrift 自身进程）。
    func visibleWindows(excludingProcessID: Int32?) -> [CapturableWindowInfo]
}

/// 基于 `CoreGraphics` (`CGWindowListCopyWindowInfo`) 的默认系统可见窗口采集器。
public struct CGWindowListProvider: WindowListProviding {
    /// 创建默认系统窗口列表采集器。
    public init() {}

    /// 采集当前在屏非桌面元素窗口列表（自动保留系统提供的从前到后 Z-order）。
    public func visibleWindows(excludingProcessID: Int32?) -> [CapturableWindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var result: [CapturableWindowInfo] = []
        result.reserveCapacity(rawList.count)

        for (index, entry) in rawList.enumerated() {
            let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            if let excludingProcessID, pid == excludingProcessID {
                continue
            }

            let windowID = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            let ownerName = entry[kCGWindowOwnerName as String] as? String ?? ""
            let title = entry[kCGWindowName as String] as? String ?? ""
            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true

            var cgBounds = CGRect.zero
            if let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary {
                CGRectMakeWithDictionaryRepresentation(boundsDict, &cgBounds)
            }

            result.append(
                CapturableWindowInfo(
                    windowID: windowID,
                    ownerPID: pid,
                    ownerName: ownerName,
                    title: title,
                    boundsInGlobalSpace: SelectionRect(cgBounds),
                    layer: layer,
                    alpha: alpha,
                    isOnScreen: isOnScreen,
                    zOrder: index
                )
            )
        }

        return result
    }
}

/// 纯 Swift、`Sendable` 的多显示器窗口过滤、Z-order 命中与跨屏边界裁剪解析器。
public struct WindowSnapResolver: Equatable, Sendable {
    /// 过滤零宽高或极小辅助窗口的默认最小尺寸（pt）。
    public static let defaultMinimumWindowSize: Double = 24.0

    /// 不包含任何候选窗口的空解析器。
    public static let empty = WindowSnapResolver(displays: [], windows: [])

    public let minimumWindowSize: Double
    private let targetsByDisplayID: [UInt32: [WindowSnapTarget]]

    /// 使用显示器映射区域与窗口列表构造吸附解析器。
    public init(
        displays: [ScreenshotDisplaySnapRegion],
        windows: [CapturableWindowInfo],
        excludingProcessID: Int32? = nil,
        minimumWindowSize: Double = WindowSnapResolver.defaultMinimumWindowSize
    ) {
        let minSize = max(1.0, minimumWindowSize.isFinite ? minimumWindowSize : Self.defaultMinimumWindowSize)
        self.minimumWindowSize = minSize

        let orderedValidWindows = windows
            .enumerated()
            .filter { _, window in
                Self.isCapturable(window, excludingProcessID: excludingProcessID, minimumWindowSize: minSize)
            }
            .sorted { lhs, rhs in
                if lhs.element.zOrder == rhs.element.zOrder {
                    return lhs.offset < rhs.offset
                }
                return lhs.element.zOrder < rhs.element.zOrder
            }
            .map(\.element)

        var grouped: [UInt32: [WindowSnapTarget]] = [:]
        for region in displays {
            var displayTargets: [WindowSnapTarget] = []
            for window in orderedValidWindows {
                guard let clippedQuartz = Self.intersection(
                    window.boundsInGlobalSpace,
                    region.globalBoundsInQuartz
                ) else {
                    continue
                }

                let localRect = SelectionRect(
                    x: clippedQuartz.x - region.globalBoundsInQuartz.x + region.localBounds.x,
                    y: clippedQuartz.y - region.globalBoundsInQuartz.y + region.localBounds.y,
                    width: clippedQuartz.width,
                    height: clippedQuartz.height
                ).clamped(to: region.localBounds)

                guard localRect.width >= minSize, localRect.height >= minSize else {
                    continue
                }

                displayTargets.append(
                    WindowSnapTarget(
                        windowID: window.windowID,
                        displayID: region.displayID,
                        bounds: localRect,
                        ownerName: window.ownerName,
                        title: window.title
                    )
                )
            }
            grouped[region.displayID] = displayTargets
        }
        self.targetsByDisplayID = grouped
    }

    /// 从多屏定格帧快照直接构造吸附解析器（自动将 AppKit 全局坐标转换为 Quartz 全局坐标）。
    public init(
        frames: [CapturedDisplayFrame],
        windows: [CapturableWindowInfo],
        excludingProcessID: Int32? = nil,
        minimumWindowSize: Double = WindowSnapResolver.defaultMinimumWindowSize
    ) {
        self.init(
            displays: Self.displaySnapRegions(from: frames),
            windows: windows,
            excludingProcessID: excludingProcessID,
            minimumWindowSize: minimumWindowSize
        )
    }

    /// 返回指定显示器上按 Z-order 从前到后排列的可吸附窗口列表。
    public func candidateTargets(on displayID: UInt32) -> [WindowSnapTarget] {
        targetsByDisplayID[displayID] ?? []
    }

    /// 根据当前显示器上的本地坐标点，按 Z-order 从前到后返回命中的最顶层窗口。
    public func hitTest(at point: ScreenshotPoint, on displayID: UInt32) -> WindowSnapTarget? {
        guard let targets = targetsByDisplayID[displayID] else {
            return nil
        }
        return targets.first(where: { $0.bounds.contains(point) })
    }

    /// 由 AppKit 全局坐标系（主屏左下角为原点）的定格帧集合计算各显示器的 Quartz 全局区域。
    public static func displaySnapRegions(from frames: [CapturedDisplayFrame]) -> [ScreenshotDisplaySnapRegion] {
        guard !frames.isEmpty else { return [] }

        let primaryHeight: Double = {
            if let primary = frames.first(where: {
                abs($0.frameInGlobalScreenSpace.x) < 0.5 && abs($0.frameInGlobalScreenSpace.y) < 0.5
            }) {
                return primary.frameInGlobalScreenSpace.height
            }
            return frames[0].frameInGlobalScreenSpace.maxY
        }()

        return frames.map { frame in
            ScreenshotDisplaySnapRegion(
                displayID: frame.displayID,
                localBounds: frame.displayDescriptor.bounds,
                globalBoundsInQuartz: quartzGlobalBounds(
                    fromAppKitFrame: frame.frameInGlobalScreenSpace,
                    primaryDisplayHeight: primaryHeight
                )
            )
        }
    }

    /// 将 AppKit 全局矩形（原点主屏左下角，+y 向上）转换为 Quartz 全局矩形（原点主屏左上角，+y 向下）。
    public static func quartzGlobalBounds(
        fromAppKitFrame appKitFrame: SelectionRect,
        primaryDisplayHeight: Double
    ) -> SelectionRect {
        let safePrimaryHeight = primaryDisplayHeight.isFinite ? primaryDisplayHeight : appKitFrame.maxY
        return SelectionRect(
            x: appKitFrame.x,
            y: safePrimaryHeight - appKitFrame.maxY,
            width: appKitFrame.width,
            height: appKitFrame.height
        )
    }

    private static func isCapturable(
        _ window: CapturableWindowInfo,
        excludingProcessID: Int32?,
        minimumWindowSize: Double
    ) -> Bool {
        if let excludingProcessID, window.ownerPID == excludingProcessID {
            return false
        }
        guard window.isOnScreen, window.alpha > 0.01 else {
            return false
        }
        guard window.layer == 0 else {
            return false
        }
        guard window.boundsInGlobalSpace.width >= minimumWindowSize,
              window.boundsInGlobalSpace.height >= minimumWindowSize else {
            return false
        }
        return true
    }

    private static func intersection(_ lhs: SelectionRect, _ rhs: SelectionRect) -> SelectionRect? {
        let left = max(lhs.minX, rhs.minX)
        let top = max(lhs.minY, rhs.minY)
        let right = min(lhs.maxX, rhs.maxX)
        let bottom = min(lhs.maxY, rhs.maxY)
        guard right > left, bottom > top else {
            return nil
        }
        return SelectionRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
