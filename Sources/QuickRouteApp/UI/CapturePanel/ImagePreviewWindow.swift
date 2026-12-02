import AppKit
import QuickRouteCore
import SwiftUI

/// `P3` 独立图片放大预览窗口（`NSPanel`）：
/// - 自适应当前屏幕可视区域约 `82%`（最小 `680 × 520`），支持拖拽调整窗口大小；
/// - 处于浮动层级之上并兼容全屏 Space，不触发桌面切换；
/// - 拦截预览快捷键（`+`/`-`/`⌘0`/`⌘1`/`←`/`→`/`⌘C`/`⌘W`/`Esc`），关闭后焦点自然归还捕捉浮窗。
@MainActor
final class ImagePreviewWindow: NSPanel, NSWindowDelegate {
    struct KeyActions {
        var onClose: () -> Void
        var onPreviousImage: () -> Void
        var onNextImage: () -> Void
        var onZoomIn: () -> Void
        var onZoomOut: () -> Void
        var onZoomToFit: () -> Void
        var onZoomToActualSize: () -> Void
        var onScrollZoom: (Double) -> Void
        var onCopyImage: () -> Void
        var onDeleteImage: () -> Void
    }

    private var keyActions: KeyActions
    private var hostingController: NSHostingController<AnyView>

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init<Content: View>(rootView: Content, keyActions: KeyActions) {
        self.keyActions = keyActions
        self.hostingController = NSHostingController(rootView: AnyView(rootView))

        super.init(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: ImagePreviewWindowMetrics.defaultFallbackWidth,
                height: ImagePreviewWindowMetrics.defaultFallbackHeight
            ),
            styleMask: [.nonactivatingPanel, .titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        self.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = false
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.animationBehavior = .utilityWindow
        self.title = "图片预览"
        self.delegate = self
        self.contentViewController = hostingController
    }

    func updateActions(_ actions: KeyActions) {
        self.keyActions = actions
    }

    func updateTitle(_ title: String) {
        self.title = title
    }

    /// 首次打开或当前未显示时，按目标屏幕可视区域约 82% 计算宽敞尺寸并居中弹出。
    func present(on preferredScreen: NSScreen?, title: String) {
        self.title = title
        let targetScreen = preferredScreen ?? Self.screenContainingMouse()
        let visible = targetScreen.visibleFrame
        let visibleRect = PreviewRect(
            x: Double(visible.origin.x),
            y: Double(visible.origin.y),
            width: Double(visible.width),
            height: Double(visible.height)
        )

        let minSize = ImagePreviewWindowMetrics.effectiveMinimumSize(visibleScreenFrame: visibleRect)
        self.contentMinSize = NSSize(width: minSize.width, height: minSize.height)

        if !isVisible {
            let recommended = ImagePreviewWindowMetrics.recommendedFrame(visibleScreenFrame: visibleRect)
            setFrame(
                NSRect(
                    x: recommended.x,
                    y: recommended.y,
                    width: recommended.width,
                    height: recommended.height
                ),
                display: true
            )
        }

        orderFrontRegardless()
        makeKeyAndOrderFront(nil)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        keyActions.onClose()
        return false
    }

    // MARK: - Event & Keyboard Routing

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, handleScrollWheel(event) {
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        keyActions.onClose()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handlePreviewShortcut(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if handlePreviewShortcut(event) {
            return
        }
        super.keyDown(with: event)
    }

    private func handlePreviewShortcut(_ event: NSEvent) -> Bool {
        let rawFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let baseFlags = rawFlags.subtracting([.numericPad, .function])
        let charsIgnoringMods = event.charactersIgnoringModifiers?.lowercased()
        let chars = event.characters

        // Esc 或 Cmd + W：关闭预览并归还焦点
        if event.keyCode == 53 && baseFlags.isEmpty {
            keyActions.onClose()
            return true
        }
        if baseFlags == .command && charsIgnoringMods == "w" {
            keyActions.onClose()
            return true
        }

        // 左右方向键切换上一张 / 下一张
        if event.keyCode == 123 && baseFlags.isEmpty {
            keyActions.onPreviousImage()
            return true
        }
        if event.keyCode == 124 && baseFlags.isEmpty {
            keyActions.onNextImage()
            return true
        }

        // 放大：+ / = / Cmd + + / Cmd + = / 小键盘 +
        let isZoomInKey = chars == "+"
            || charsIgnoringMods == "="
            || event.keyCode == 24
            || event.keyCode == 69
        if isZoomInKey && (baseFlags.isEmpty || baseFlags == .shift || baseFlags == .command || baseFlags == [.command, .shift]) {
            keyActions.onZoomIn()
            return true
        }

        // 缩小：- / Cmd + - / 小键盘 -
        let isZoomOutKey = charsIgnoringMods == "-"
            || event.keyCode == 27
            || event.keyCode == 78
        if isZoomOutKey && (baseFlags.isEmpty || baseFlags == .command) {
            keyActions.onZoomOut()
            return true
        }

        // Cmd + 0：适配窗口
        if baseFlags == .command && (charsIgnoringMods == "0" || event.keyCode == 29 || event.keyCode == 82) {
            keyActions.onZoomToFit()
            return true
        }

        // Cmd + 1：1:1 实际像素（100%）
        if baseFlags == .command && (charsIgnoringMods == "1" || event.keyCode == 18 || event.keyCode == 83) {
            keyActions.onZoomToActualSize()
            return true
        }

        // Cmd + C：复制图片
        if baseFlags == .command && charsIgnoringMods == "c" {
            keyActions.onCopyImage()
            return true
        }

        // Cmd + Delete：删除当前附件
        if baseFlags == .command && event.keyCode == 51 {
            keyActions.onDeleteImage()
            return true
        }

        return false
    }

    private func handleScrollWheel(_ event: NSEvent) -> Bool {
        guard isVisible,
              let rootView = contentView,
              let canvasAnchor = Self.findCanvasAnchorView(in: rootView) else {
            return false
        }

        let localPoint = canvasAnchor.convert(event.locationInWindow, from: nil)
        guard canvasAnchor.bounds.contains(localPoint) else {
            return false
        }

        if event.phase == .ended || event.phase == .cancelled {
            return false
        }

        let rawDelta = Double(event.scrollingDeltaY)
        guard rawDelta.isFinite, abs(rawDelta) > 0.01 else {
            return false
        }

        let sensitivity = event.hasPreciseScrollingDeltas ? 0.008 : 0.12
        let factor = exp(rawDelta * sensitivity)
        guard factor.isFinite, factor > 0 else {
            return false
        }

        keyActions.onScrollZoom(factor)
        return true
    }

    private static func findCanvasAnchorView(in view: NSView) -> PreviewCanvasAnchorView? {
        if let anchor = view as? PreviewCanvasAnchorView {
            return anchor
        }
        for subview in view.subviews {
            if let found = findCanvasAnchorView(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func screenContainingMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let matched = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return matched
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }
}

/// `P3` 独立图片预览视图：高清可缩放画布、顶部元信息栏、多图左右切换与底部缩放/操作工具栏。
struct ImagePreviewView: View {
    @Bindable var controller: AppController

    @State private var loadedImageID: UUID?
    @State private var loadedNSImage: NSImage?
    @State private var loadedPixelSize: PreviewSize = .zero
    @State private var loadedByteCount: Int64 = 0
    @State private var panDragStartOffset: PreviewOffset?
    @State private var pinchStartScale: Double?
    @State private var didCopyRecently = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    private var currentImage: AttachmentImage? {
        controller.currentPreviewImage
    }

    private var zoomState: ImagePreviewZoomState {
        controller.imagePreviewState
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()
                .opacity(0.45)

            previewCanvasSection

            Divider()
                .opacity(0.45)

            bottomToolbar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            reloadCurrentImageIfNeeded(force: true)
        }
        .onChange(of: controller.imagePreviewState.currentImageID) { _, _ in
            panDragStartOffset = nil
            pinchStartScale = nil
            reloadCurrentImageIfNeeded(force: true)
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            panDragStartOffset = nil
            pinchStartScale = nil
        }
    }

    // MARK: - Top Info Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(currentImage?.localURL.lastPathComponent ?? "图片预览")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(imageMetadataSummary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if zoomState.imageCount > 1, let index = zoomState.currentIndex {
                Text("\(index + 1) / \(zoomState.imageCount)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Zoomable & Pannable Canvas

    private var previewCanvasSection: some View {
        GeometryReader { proxy in
            let viewport = PreviewSize(
                width: max(1, Double(proxy.size.width)),
                height: max(1, Double(proxy.size.height))
            )

            ZStack {
                Color.clear
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .overlay {
                        if let nsImage = loadedNSImage {
                            let rendered = zoomState.renderedImageSize
                            let displayWidth = rendered.width > 0 ? CGFloat(rendered.width) : nsImage.size.width
                            let displayHeight = rendered.height > 0 ? CGFloat(rendered.height) : nsImage.size.height

                            Image(nsImage: nsImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: displayWidth, height: displayHeight)
                                .offset(
                                    x: CGFloat(zoomState.panOffset.x),
                                    y: CGFloat(zoomState.panOffset.y)
                                )
                                .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
                        } else if currentImage != nil {
                            ContentUnavailableView(
                                "无法加载图片",
                                systemImage: "photo.badge.exclamationmark",
                                description: Text("本地临时文件可能已被移除")
                            )
                        }
                    }
                    .clipped()
                    .contentShape(Rectangle())
                    .background(PreviewCanvasAnchorBridge())
                    .gesture(panGesture)
                    .simultaneousGesture(magnifyGesture)
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.16)) {
                            controller.togglePreviewDoubleClickZoom()
                        }
                    }
            }
            .onAppear {
                controller.updatePreviewViewportSize(viewport)
            }
            .onChange(of: proxy.size) { _, newSize in
                controller.updatePreviewViewportSize(
                    PreviewSize(
                        width: max(1, Double(newSize.width)),
                        height: max(1, Double(newSize.height))
                    )
                )
            }
            .overlay {
                if zoomState.imageCount > 1 {
                    navigationArrowsOverlay
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var navigationArrowsOverlay: some View {
        HStack {
            Button {
                controller.selectPreviousPreviewImage()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(.regularMaterial)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(!zoomState.canSelectPrevious)
            .opacity(zoomState.canSelectPrevious ? 0.92 : 0.3)
            .help("上一张 (←)")

            Spacer()

            Button {
                controller.selectNextPreviewImage()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(.regularMaterial)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(!zoomState.canSelectNext)
            .opacity(zoomState.canSelectNext ? 0.92 : 0.3)
            .help("下一张 (→)")
        }
        .padding(.horizontal, 14)
    }

    // MARK: - Bottom Toolbar

    private var bottomToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Button(role: .destructive) {
                    controller.deleteCurrentPreviewImage()
                } label: {
                    Label("删除附件", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(currentImage == nil)
                .help("删除当前图片附件 (⌘⌫)")

                Button {
                    triggerCopyCurrentImage()
                } label: {
                    Label(
                        didCopyRecently ? "已复制" : "复制图片",
                        systemImage: didCopyRecently ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(currentImage == nil)
                .help("复制图片到剪贴板 (⌘C)")
            }

            Spacer(minLength: 8)

            zoomControlsBar

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                if zoomState.imageCount > 1 {
                    HStack(spacing: 4) {
                        Button {
                            controller.selectPreviousPreviewImage()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!zoomState.canSelectPrevious)
                        .help("上一张 (←)")

                        Button {
                            controller.selectNextPreviewImage()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!zoomState.canSelectNext)
                        .help("下一张 (→)")
                    }
                }

                Button("关闭 (Esc)") {
                    controller.closeImagePreview(restorePanelFocus: true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var zoomControlsBar: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    controller.zoomOutPreview()
                }
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!zoomState.canZoomOut)
            .help("缩小 (- / ⌘-)")

            Text("\(zoomState.zoomPercentage)%")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .frame(minWidth: 46)
                .multilineTextAlignment(.center)
                .help("当前缩放倍率")

            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    controller.zoomInPreview()
                }
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!zoomState.canZoomIn)
            .help("放大 (+ / ⌘+)")

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 2)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    controller.zoomPreviewToFit()
                }
            } label: {
                Text("适配")
                    .font(.system(size: 11, weight: zoomState.isFitMode ? .semibold : .regular))
            }
            .buttonStyle(.bordered)
            .tint(zoomState.isFitMode ? .accentColor : nil)
            .controlSize(.small)
            .help("适配窗口尺寸 (⌘0)")

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    controller.zoomPreviewToActualSize()
                }
            } label: {
                Text("100%")
                    .font(.system(size: 11, weight: zoomState.isActualSizeMode ? .semibold : .regular, design: .monospaced))
            }
            .buttonStyle(.bordered)
            .tint(zoomState.isActualSizeMode ? .accentColor : nil)
            .controlSize(.small)
            .help("1:1 实际像素 (⌘1)")
        }
    }

    // MARK: - Gestures

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard zoomState.canPan else {
                    panDragStartOffset = nil
                    return
                }
                if panDragStartOffset == nil {
                    panDragStartOffset = zoomState.panOffset
                }
                let start = panDragStartOffset ?? .zero
                controller.setPreviewPanOffset(
                    PreviewOffset(
                        x: start.x + Double(value.translation.width),
                        y: start.y + Double(value.translation.height)
                    )
                )
            }
            .onEnded { _ in
                panDragStartOffset = nil
            }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStartScale == nil {
                    pinchStartScale = zoomState.effectiveScale
                }
                if let start = pinchStartScale {
                    controller.applyPreviewMagnification(
                        factor: Double(value.magnification),
                        baseScale: start
                    )
                }
            }
            .onEnded { _ in
                pinchStartScale = nil
            }
    }

    // MARK: - Helpers

    private var imageMetadataSummary: String {
        guard let image = currentImage else {
            return "无图片"
        }
        let sizeText = ByteCountFormatter.string(fromByteCount: loadedByteCount, countStyle: .file)
        if loadedPixelSize.width > 0 && loadedPixelSize.height > 0 {
            let pxW = Int(loadedPixelSize.width.rounded())
            let pxH = Int(loadedPixelSize.height.rounded())
            return "\(pxW) × \(pxH) px · \(image.mimeType) · \(sizeText)"
        }
        return "\(image.mimeType) · \(sizeText)"
    }

    private func reloadCurrentImageIfNeeded(force: Bool) {
        guard let image = currentImage else {
            loadedImageID = nil
            loadedNSImage = nil
            loadedPixelSize = .zero
            loadedByteCount = 0
            return
        }
        if !force && loadedImageID == image.id && loadedNSImage != nil {
            return
        }
        let resolvedURL = controller.resolvedDisplayURL(for: image)
        let nsImage = NSImage(contentsOf: resolvedURL)
        let pixelSize = nsImage.map(Self.extractPixelSize(from:)) ?? .zero
        let byteCount = (try? FileManager.default.attributesOfItem(atPath: resolvedURL.path)[.size] as? NSNumber)?.int64Value ?? 0

        loadedImageID = image.id
        loadedNSImage = nsImage
        loadedPixelSize = pixelSize
        loadedByteCount = byteCount
        controller.updatePreviewImageSize(pixelSize)
    }

    private func triggerCopyCurrentImage() {
        guard let image = currentImage else { return }
        controller.copyImageToClipboard(image)
        didCopyRecently = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            didCopyRecently = false
        }
    }

    static func extractPixelSize(from nsImage: NSImage) -> PreviewSize {
        let bestRep = nsImage.representations.max {
            ($0.pixelsWide * $0.pixelsHigh) < ($1.pixelsWide * $1.pixelsHigh)
        }
        if let bestRep, bestRep.pixelsWide > 0, bestRep.pixelsHigh > 0 {
            return PreviewSize(
                width: Double(bestRep.pixelsWide),
                height: Double(bestRep.pixelsHigh)
            )
        }
        return PreviewSize(
            width: Double(nsImage.size.width),
            height: Double(nsImage.size.height)
        )
    }
}

/// 用于标记独立预览画布区域在窗口坐标系内的命中范围，便于窗口精确拦截画布内滚轮缩放而不影响 SwiftUI 手势。
private struct PreviewCanvasAnchorBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> PreviewCanvasAnchorView {
        PreviewCanvasAnchorView()
    }

    func updateNSView(_ nsView: PreviewCanvasAnchorView, context: Context) {}
}

@MainActor
private final class PreviewCanvasAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
