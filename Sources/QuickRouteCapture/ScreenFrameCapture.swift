import AppKit
import CoreGraphics
import Foundation
import ImageIO
import QuickRouteCore
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

/// 单块显示器的全屏定格帧快照。
public struct CapturedDisplayFrame: Sendable {
    /// 对应系统的 `CGDirectDisplayID`。
    public let displayID: UInt32
    /// 显示器在 AppKit 全局屏幕坐标系（原点在主屏左下角）中的位置与尺寸。
    public let frameInGlobalScreenSpace: SelectionRect
    /// 显示器本地逻辑尺寸（点）。
    public let logicalSize: ScreenshotSize
    /// 显示器 Retina 缩放倍率。
    public let backingScaleFactor: Double
    /// 抓取到的完整屏幕定格图像（物理像素）。
    public let image: CGImage

    /// 创建一个显示器定格帧快照。
    public init(
        displayID: UInt32,
        frameInGlobalScreenSpace: SelectionRect,
        logicalSize: ScreenshotSize,
        backingScaleFactor: Double,
        image: CGImage
    ) {
        self.displayID = displayID
        self.frameInGlobalScreenSpace = frameInGlobalScreenSpace
        self.logicalSize = logicalSize
        self.backingScaleFactor = (backingScaleFactor.isFinite && backingScaleFactor > 0) ? backingScaleFactor : 1.0
        self.image = image
    }

    /// 转换为状态机使用的本地显示器几何描述符（原点 `(0, 0)`）。
    public var displayDescriptor: ScreenshotDisplayDescriptor {
        ScreenshotDisplayDescriptor(
            id: displayID,
            bounds: SelectionRect(x: 0, y: 0, width: logicalSize.width, height: logicalSize.height),
            backingScaleFactor: backingScaleFactor
        )
    }
}

/// 屏幕定格帧抓取协议，用于在单元测试中注入内存帧替身而避免触发真实录屏。
public protocol ScreenFrameCapturing: Sendable {
    /// 抓取当前全部在线显示器的全屏定格帧。
    /// - Parameter excludingProcessID: 可选需要排除的进程 PID（用于避免把自身过渡窗口拍进定格帧）。
    func captureAllDisplays(excludingProcessID: Int32?) async throws -> [CapturedDisplayFrame]
}

/// 基于 macOS 14+ `ScreenCaptureKit`（`SCShareableContent` + `SCScreenshotManager`）的屏幕定格捕获器。
public struct ScreenCaptureKitFrameCapturer: ScreenFrameCapturing {
    /// 创建默认的 `ScreenCaptureKit` 定格捕获器。
    public init() {}

    /// 抓取全部在线显示器的原生高清定格帧。
    public func captureAllDisplays(excludingProcessID: Int32?) async throws -> [CapturedDisplayFrame] {
        let shareableContent: SCShareableContent
        do {
            shareableContent = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            throw Self.mapCaptureError(error)
        }

        let excludedApps: [SCRunningApplication]
        if let excludingProcessID {
            excludedApps = shareableContent.applications.filter { $0.processID == excludingProcessID }
        } else {
            excludedApps = []
        }

        let screenMetrics = await MainActor.run {
            Self.collectNSScreenMetrics()
        }

        var capturedFrames: [CapturedDisplayFrame] = []
        capturedFrames.reserveCapacity(shareableContent.displays.count)

        for display in shareableContent.displays {
            let displayID = display.displayID
            let metrics = screenMetrics[displayID]
            let globalFrame = metrics?.frameInGlobalScreenSpace
                ?? SelectionRect(
                    x: Double(display.frame.origin.x),
                    y: Double(display.frame.origin.y),
                    width: Double(display.width),
                    height: Double(display.height)
                )
            let logicalWidth = metrics?.logicalSize.width ?? Double(display.width)
            let logicalHeight = metrics?.logicalSize.height ?? Double(display.height)
            let scale = metrics?.backingScaleFactor ?? 1.0

            let filter = SCContentFilter(
                display: display,
                excludingApplications: excludedApps,
                exceptingWindows: []
            )
            let config = SCStreamConfiguration()
            config.width = max(1, Int((logicalWidth * scale).rounded()))
            config.height = max(1, Int((logicalHeight * scale).rounded()))
            config.showsCursor = false
            config.capturesAudio = false

            let cgImage: CGImage
            do {
                cgImage = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
            } catch {
                throw Self.mapCaptureError(error)
            }

            capturedFrames.append(
                CapturedDisplayFrame(
                    displayID: displayID,
                    frameInGlobalScreenSpace: globalFrame,
                    logicalSize: ScreenshotSize(width: logicalWidth, height: logicalHeight),
                    backingScaleFactor: scale,
                    image: cgImage
                )
            )
        }

        guard !capturedFrames.isEmpty else {
            throw AdapterError.handoffFailed(reason: "未检测到可用于截图的显示器。")
        }

        return capturedFrames
    }

    private struct ScreenMetric: Sendable {
        let frameInGlobalScreenSpace: SelectionRect
        let logicalSize: ScreenshotSize
        let backingScaleFactor: Double
    }

    @MainActor
    private static func collectNSScreenMetrics() -> [UInt32: ScreenMetric] {
        var result: [UInt32: ScreenMetric] = [:]
        for screen in NSScreen.screens {
            guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            let displayID = screenNumber.uint32Value
            let frame = screen.frame
            result[displayID] = ScreenMetric(
                frameInGlobalScreenSpace: SelectionRect(frame),
                logicalSize: ScreenshotSize(width: Double(frame.width), height: Double(frame.height)),
                backingScaleFactor: Double(screen.backingScaleFactor)
            )
        }
        return result
    }

    private static func mapCaptureError(_ error: Error) -> AdapterError {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain,
           nsError.code == SCStreamError.userDeclined.rawValue {
            return .unauthorized(message: "未授予「屏幕录制」权限，无法定格抓取屏幕内容。")
        }
        return .handoffFailed(reason: "抓取屏幕定格画面失败：\(error.localizedDescription)")
    }
}

/// 交互式定格截图的最终执行结果封装。
public enum InteractiveScreenshotOutcome: Equatable, Sendable {
    /// 已导出临时 PNG 至 `TempMediaStore`，准备传入发布浮窗。
    case sendToCapturePanel(AttachmentImage)
    /// 已将裁剪结果写入系统剪贴板，不打开主发布浮窗。
    case copiedToClipboard(pixelSize: ScreenshotPixelSize)
    /// 已保存到用户指定的本地路径。
    case savedToFile(url: URL, pixelSize: ScreenshotPixelSize)
    /// 用户取消本次截图。
    case cancelled
}

/// 负责将选区精确裁剪为 Retina PNG 并按指定出口导出（`TempMediaStore` / 剪贴板 / 本地文件）。
public struct ScreenshotExportService: Sendable {
    private let tempMediaStore: TempMediaStore
    private let clipboardService: any ClipboardServicing
    private let dateProvider: any DateProviding

    /// 创建截图裁剪与多出口导出服务。
    public init(
        tempMediaStore: TempMediaStore = TempMediaStore(),
        clipboardService: any ClipboardServicing,
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.tempMediaStore = tempMediaStore
        self.clipboardService = clipboardService
        self.dateProvider = dateProvider
    }

    /// 按逻辑选区与定格帧实际像素比率精确裁剪 `CGImage`；先经 `AnnotationRenderer` 在裁剪区域渲染全部标注，传入 `shadowStyle` 时再自动合成透明边距、圆角与柔和 macOS 投影。
    public func cropImage(
        from frame: CapturedDisplayFrame,
        selection: SelectionRect,
        annotations: [AnnotationItem] = [],
        shadowStyle: ScreenshotShadowStyle? = nil
    ) throws -> CGImage {
        guard !selection.isEmpty,
              frame.logicalSize.width > 0,
              frame.logicalSize.height > 0,
              frame.image.width > 0,
              frame.image.height > 0 else {
            throw AdapterError.invalidConfiguration(reason: "截图选区为空或显示帧尺寸无效。")
        }

        let clampedSelection = selection.clamped(
            to: SelectionRect(x: 0, y: 0, width: frame.logicalSize.width, height: frame.logicalSize.height)
        )
        guard !clampedSelection.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "截图选区超出显示器有效范围。")
        }

        let scaleX = Double(frame.image.width) / frame.logicalSize.width
        let scaleY = Double(frame.image.height) / frame.logicalSize.height

        let rawPixelX = Int((clampedSelection.x * scaleX).rounded())
        let rawPixelY = Int((clampedSelection.y * scaleY).rounded())
        let pixelX = min(max(0, rawPixelX), frame.image.width - 1)
        let pixelY = min(max(0, rawPixelY), frame.image.height - 1)

        let rawPixelW = max(1, Int((clampedSelection.width * scaleX).rounded()))
        let rawPixelH = max(1, Int((clampedSelection.height * scaleY).rounded()))
        let pixelW = min(rawPixelW, frame.image.width - pixelX)
        let pixelH = min(rawPixelH, frame.image.height - pixelY)

        let cropRect = CGRect(x: pixelX, y: pixelY, width: pixelW, height: pixelH)
        guard let rawCropped = frame.image.cropping(to: cropRect) else {
            throw AdapterError.encodingError(reason: "裁剪截图像素区域失败。")
        }

        let annotated = try AnnotationRenderer.render(
            onto: rawCropped,
            selection: clampedSelection,
            scaleX: scaleX,
            scaleY: scaleY,
            annotations: annotations
        )

        guard let shadowStyle else {
            return annotated
        }

        let effectiveScale = max(1.0, (scaleX + scaleY) / 2.0)
        return try renderWithWindowShadow(annotated, style: shadowStyle, scale: effectiveScale)
    }

    private func renderWithWindowShadow(
        _ cropped: CGImage,
        style: ScreenshotShadowStyle,
        scale: Double
    ) throws -> CGImage {
        let paddingPx = max(0, Int((style.padding * scale).rounded()))
        let canvasWidth = cropped.width + paddingPx * 2
        let canvasHeight = cropped.height + paddingPx * 2

        let rgbColorSpace: CGColorSpace = {
            if let sourceSpace = cropped.colorSpace, sourceSpace.model == .rgb {
                return sourceSpace
            }
            return CGColorSpaceCreateDeviceRGB()
        }()

        guard let context = CGContext(
            data: nil,
            width: canvasWidth,
            height: canvasHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgbColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw AdapterError.encodingError(reason: "初始化窗口阴影合成画布失败。")
        }

        let canvasRect = CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        context.clear(canvasRect)

        let contentRect = CGRect(
            x: paddingPx,
            y: paddingPx,
            width: cropped.width,
            height: cropped.height
        )
        let cornerRadiusPx = min(
            CGFloat(style.cornerRadius * scale),
            min(CGFloat(cropped.width), CGFloat(cropped.height)) / 2.0
        )
        let roundedPath = CGPath(
            roundedRect: contentRect,
            cornerWidth: cornerRadiusPx,
            cornerHeight: cornerRadiusPx,
            transform: nil
        )

        let shadowColor = CGColor(
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            components: [0, 0, 0, CGFloat(style.shadowOpacity)]
        ) ?? CGColor(gray: 0, alpha: CGFloat(style.shadowOpacity))

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -CGFloat(style.shadowOffsetY * scale)),
            blur: CGFloat(style.shadowBlurRadius * scale),
            color: shadowColor
        )
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.addPath(roundedPath)
        context.clip()
        context.draw(cropped, in: contentRect)
        context.endTransparencyLayer()
        context.restoreGState()

        guard let rendered = context.makeImage() else {
            throw AdapterError.encodingError(reason: "生成窗口阴影合成图像失败。")
        }
        return rendered
    }

    /// 将 `CGImage` 无损编码为 PNG 二进制数据（保留原色彩配置文件）。
    public func encodePNG(image: CGImage) throws -> Data {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw AdapterError.encodingError(reason: "初始化 PNG 编码器失败。")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw AdapterError.encodingError(reason: "编码截图 PNG 数据失败。")
        }
        return mutableData as Data
    }

    /// 裁剪并合成标注后落盘至 `TempMediaStore`，生成供发布浮窗使用的 `AttachmentImage`。
    public func exportToCapturePanel(
        from frame: CapturedDisplayFrame,
        selection: SelectionRect,
        annotations: [AnnotationItem] = [],
        shadowStyle: ScreenshotShadowStyle? = nil
    ) async throws -> InteractiveScreenshotOutcome {
        let cropped = try cropImage(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: shadowStyle
        )
        let pngData = try encodePNG(image: cropped)
        let url = try await tempMediaStore.saveTemporaryImage(
            data: pngData,
            fileExtension: "png",
            preferredFileName: "screenshot-\(UUID().uuidString).png"
        )
        let attachment = AttachmentImage(
            localURL: url,
            mimeType: "image/png",
            createdAt: dateProvider.now
        )
        return .sendToCapturePanel(attachment)
    }

    /// 裁剪并合成标注后直接写入剪贴板，不向 `TempMediaStore` 写入临时文件。
    public func exportToClipboard(
        from frame: CapturedDisplayFrame,
        selection: SelectionRect,
        annotations: [AnnotationItem] = [],
        shadowStyle: ScreenshotShadowStyle? = nil
    ) throws -> InteractiveScreenshotOutcome {
        let cropped = try cropImage(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: shadowStyle
        )
        let pngData = try encodePNG(image: cropped)
        try clipboardService.writeImageData(pngData)
        return .copiedToClipboard(
            pixelSize: ScreenshotPixelSize(width: cropped.width, height: cropped.height)
        )
    }

    /// 裁剪并合成标注后原子写入用户指定的本地 PNG 文件路径。
    public func exportToFile(
        from frame: CapturedDisplayFrame,
        selection: SelectionRect,
        destinationURL: URL,
        annotations: [AnnotationItem] = [],
        shadowStyle: ScreenshotShadowStyle? = nil
    ) throws -> InteractiveScreenshotOutcome {
        let cropped = try cropImage(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: shadowStyle
        )
        let pngData = try encodePNG(image: cropped)
        do {
            try FileManager.default.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try pngData.write(to: destinationURL, options: .atomic)
        } catch {
            throw AdapterError.fileSystemError(reason: "保存截图到本地失败：\(error.localizedDescription)")
        }
        return .savedToFile(
            url: destinationURL,
            pixelSize: ScreenshotPixelSize(width: cropped.width, height: cropped.height)
        )
    }

    /// 生成 `NSSavePanel` 默认建议文件名（如 `Dandrift-Screenshot-2026-12-02-173000.png`）。
    public func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "Dandrift-Screenshot-\(formatter.string(from: dateProvider.now)).png"
    }
}
