import AppKit
import QuickRouteCore
import SwiftUI
import UniformTypeIdentifiers

/// `P2` 快速捕捉主悬浮窗视图：毛玻璃容器、正文输入区、图片缩略图条、出口芯片栏、内联确认及回执反馈。
struct CapturePanelView: View {
    private static let attachmentStripCoordinateSpaceName = "capturePanelAttachmentStrip"
    private static let thumbnailCardWidth: CGFloat = 72
    private static let thumbnailCardHeight: CGFloat = 58
    private static let thumbnailSpacing: CGFloat = 10
    private static let thumbnailLeadingPadding: CGFloat = 1

    @Bindable var controller: AppController
    @State private var measuredTextHeight: CGFloat = CaptureTextEditor.minHeight
    @State private var hoveredImageID: UUID?
    @State private var isScreenshotHovered = false
    @State private var dragSession: ThumbnailDragSession?
    @State private var isDropTargeted = false

    private var state: CapturePanelState {
        controller.panelState
    }

    private var currentMaxEditorHeight: CGFloat {
        let baseHeight = CGFloat(
            CaptureEditorResizeMetrics.resolvedHeight(
                measuredTextHeight: Double(measuredTextHeight),
                manualHeight: state.manualEditorHeight
            )
        )
        return controller.availableMaxEditorHeight(currentEditorHeight: baseHeight)
    }

    private var resolvedEditorHeight: CGFloat {
        CGFloat(
            state.resolvedEditorHeight(
                measuredTextHeight: Double(measuredTextHeight),
                maxHeight: Double(currentMaxEditorHeight)
            )
        )
    }

    var body: some View {
        panelMainContent
            .onDisappear {
                dragSession = nil
            }
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
            .modifier(
                CapturePanelSizeSyncModifier(
                    controller: controller,
                    state: state,
                    resolvedEditorHeight: resolvedEditorHeight,
                    onClearDragSession: { dragSession = nil }
                )
            )
    }

    private var panelMainContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if let permissionMessage = controller.permissionGuidanceMessage {
                permissionBanner(message: permissionMessage)
            }

            if let toastMessage = controller.transientToastMessage {
                toastBanner(message: toastMessage)
            }

            textEditorSection

            if !state.images.isEmpty {
                attachmentTraySection
            }

            destinationAndCaptureSection

            statusAndFeedbackSection

            if state.pendingDiscardConfirmation {
                discardConfirmationBar
            }

            Divider()
                .opacity(0.45)

            footerActionBar
        }
        .padding(16)
        .frame(width: CapturePanelWindow.panelWidth)
        .background(
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, state: .active)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.12),
                    lineWidth: isDropTargeted ? 2 : 1
                )
        )
        .overlay {
            if isDropTargeted {
                dropTargetedOverlay
            }
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                DandriftLogoBadgeView(size: 20)
                    .allowsHitTesting(false)

                Text("Dandrift")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .allowsHitTesting(false)
            }
            .background(
                WindowDragHandle()
                    .padding(.top, -16)
                    .padding(.leading, -16)
                    .padding(.bottom, -6)
            )

            if controller.environment.isDevelopment {
                DevEnvironmentBadge(compact: true)
                    .help("开发环境 · 数据独立存于 \(controller.environment.applicationSupportDirectoryName)")
            }

            if controller.displayPendingRetryCount > 0 {
                Button {
                    controller.isQueuePopoverPresented.toggle()
                } label: {
                    StatusPill(text: "待重试 \(controller.displayPendingRetryCount)", color: .orange)
                }
                .buttonStyle(.plain)
                .help("查看待重试队列与最近回执")
                .popover(isPresented: $controller.isQueuePopoverPresented, arrowEdge: .bottom) {
                    QueuePopoverView(controller: controller)
                }
            }

            Color.clear
                .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20)
                .background(
                    WindowDragHandle()
                        .padding(.top, -16)
                        .padding(.bottom, -6)
                )

            if !controller.permissionManager.hasScreenRecordingAccess {
                Button {
                    controller.permissionGuidanceMessage = "未授予「屏幕录制」权限，无法框选截图；文字捕捉与 Cmd+V 贴图仍可正常使用。"
                } label: {
                    Image(systemName: "video.slash")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .help("屏幕录制权限未授权")
            }

            if controller.displayPendingRetryCount == 0 && !controller.recentReceipts.isEmpty {
                Button {
                    controller.isQueuePopoverPresented.toggle()
                } label: {
                    Image(systemName: "tray.full")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("最近回执")
                .popover(isPresented: $controller.isQueuePopoverPresented, arrowEdge: .bottom) {
                    QueuePopoverView(controller: controller)
                }
            }

            Button {
                controller.openSettingsWindow()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("设置与权限 (⌘,)")
        }
    }

    private func permissionBanner(message: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 13))

            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button("打开系统设置") {
                controller.permissionManager.openScreenRecordingSettings()
            }
            .controlSize(.small)
            .buttonStyle(.bordered)

            Button("重新检测") {
                controller.refreshPermissionAndClearNoticeIfGranted()
            }
            .controlSize(.small)
            .buttonStyle(.bordered)

            Button {
                controller.permissionGuidanceMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func toastBanner(message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var textEditorSection: some View {
        VStack(spacing: 0) {
            CaptureTextEditor(
                text: Bindable(state).text,
                measuredHeight: $measuredTextHeight,
                isEditable: state.phase != .submitting,
                onPasteImageIfAvailable: { controller.pasteImageFromClipboardIfAvailable() },
                onPastePlainText: { controller.pastePlainTextIntoFocusedEditor() },
                onEscape: { controller.handleEscapeInPanel() },
                onSubmit: { controller.submitPanel() }
            )
            .frame(height: resolvedEditorHeight)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)

            EditorResizeHandle(
                currentHeight: resolvedEditorHeight,
                maxHeight: currentMaxEditorHeight,
                isEnabled: state.phase != .submitting,
                onDragChanged: { newHeight in
                    controller.updateManualEditorHeight(newHeight, currentEditorHeight: resolvedEditorHeight)
                },
                onDragEnded: { finalHeight in
                    controller.commitManualEditorHeight(finalHeight, currentEditorHeight: resolvedEditorHeight)
                },
                onDoubleClickReset: {
                    controller.resetManualEditorHeight()
                }
            )
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.038))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.085), lineWidth: 1)
        )
    }

    private var attachmentTraySection: some View {
        HStack(alignment: .center, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Self.thumbnailSpacing) {
                    ForEach(Array(state.images.enumerated()), id: \.element.id) { index, image in
                        attachmentThumbnailCard(for: image, index: index)
                    }
                }
                .padding(.top, 5)
                .padding(.trailing, 5)
                .padding(.leading, Self.thumbnailLeadingPadding)
                .padding(.bottom, 2)
                .coordinateSpace(name: Self.attachmentStripCoordinateSpaceName)
            }
            .frame(height: 65)

            if state.images.count > 1 {
                Text("共 \(state.images.count) 张")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.055))
                    )
                    .fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.032))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.075), lineWidth: 1)
        )
    }

    private var screenshotAddButton: some View {
        Button {
            controller.triggerScreenshotCapture()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 11.5))
                Text("+ 截图")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Color.primary.opacity(0.86))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(isScreenshotHovered ? 0.105 : 0.055))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        Color.primary.opacity(isScreenshotHovered ? 0.14 : 0.075),
                        lineWidth: 0.75
                    )
            )
            .fixedSize()
        }
        .buttonStyle(.plain)
        .disabled(state.phase == .submitting)
        .onHover { hovering in
            isScreenshotHovered = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isScreenshotHovered)
        .help("框选截图 (\(HotkeyFormatter.displayText(for: .screenshotCapture))) · 支持 ⌘V 贴图或拖入图片")
    }

    private var dropTargetedOverlay: some View {
        VStack {
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 12, weight: .semibold))
                Text("松开即可添加图片附件")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)
            .padding(.bottom, 14)
        }
        .allowsHitTesting(false)
    }

    private func attachmentThumbnailCard(for image: AttachmentImage, index: Int) -> some View {
        let isDragging = dragSession?.imageID == image.id
        let isReorderDragEnabled = state.phase != .submitting && state.images.count > 1
        let dragOffsetX = visualDragOffsetX(for: image.id, at: index)

        return ZStack(alignment: .topTrailing) {
            Group {
                if let nsImage = NSImage(contentsOf: controller.resolvedDisplayURL(for: image)) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: Self.thumbnailCardWidth, height: Self.thumbnailCardHeight)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.black.opacity(0.68))
                    .clipShape(Capsule())
                    .padding(4)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isDragging ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.12),
                        lineWidth: isDragging ? 1.5 : 1
                    )
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard dragSession == nil else { return }
                controller.openImagePreview(for: image)
            }
            .help("点击查看大图（水平拖拽可调整顺序）")
            .gesture(
                thumbnailDragGesture(for: image),
                including: isReorderDragEnabled ? .all : .subviews
            )

            if hoveredImageID == image.id && state.phase != .submitting && dragSession == nil {
                Button {
                    controller.removeImage(id: image.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white, Color.black.opacity(0.75))
                }
                .buttonStyle(.plain)
                .offset(x: 5, y: -5)
                .help("移除此图片")
            }
        }
        .scaleEffect(isDragging ? 1.04 : 1.0)
        .shadow(color: Color.black.opacity(isDragging ? 0.24 : 0), radius: isDragging ? 6 : 0, y: isDragging ? 3 : 0)
        .opacity(isDragging ? 0.94 : 1.0)
        .offset(x: dragOffsetX, y: 0)
        .zIndex(isDragging ? 10 : 0)
        .animation(.easeInOut(duration: 0.18), value: state.images.map(\.id))
        .transaction { transaction in
            if isDragging {
                transaction.animation = nil
            }
        }
        .onHover { isHovering in
            hoveredImageID = isHovering ? image.id : (hoveredImageID == image.id ? nil : hoveredImageID)
        }
    }

    private func visualDragOffsetX(for imageID: UUID, at index: Int) -> CGFloat {
        guard let session = dragSession, session.imageID == imageID else {
            return 0
        }
        let currentOrigin = AttachmentStripDragMetrics.slotOriginX(
            at: index,
            leadingPadding: Double(Self.thumbnailLeadingPadding),
            cardWidth: Double(Self.thumbnailCardWidth),
            spacing: Double(Self.thumbnailSpacing)
        )
        return CGFloat(
            AttachmentStripDragMetrics.visualOffsetX(
                currentLocationX: Double(session.currentLocationX),
                grabOffsetInCard: Double(session.grabOffsetInCard),
                currentSlotOriginX: currentOrigin
            )
        )
    }

    private func thumbnailDragGesture(for image: AttachmentImage) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.attachmentStripCoordinateSpaceName))
            .onChanged { value in
                guard state.phase != .submitting,
                      let currentIndex = state.images.firstIndex(where: { $0.id == image.id }) else {
                    return
                }

                if dragSession?.imageID != image.id {
                    let initialOrigin = AttachmentStripDragMetrics.slotOriginX(
                        at: currentIndex,
                        leadingPadding: Double(Self.thumbnailLeadingPadding),
                        cardWidth: Double(Self.thumbnailCardWidth),
                        spacing: Double(Self.thumbnailSpacing)
                    )
                    let grabOffset = CGFloat(
                        AttachmentStripDragMetrics.grabOffsetInCard(
                            startLocationX: Double(value.startLocation.x),
                            slotOriginX: initialOrigin,
                            cardWidth: Double(Self.thumbnailCardWidth)
                        )
                    )
                    dragSession = ThumbnailDragSession(
                        imageID: image.id,
                        grabOffsetInCard: grabOffset,
                        currentLocationX: value.location.x
                    )
                } else {
                    dragSession?.currentLocationX = value.location.x
                }

                guard let session = dragSession else { return }
                let desiredOrigin = Double(value.location.x - session.grabOffsetInCard)
                let draggedCenter = desiredOrigin + Double(Self.thumbnailCardWidth) / 2.0
                let targetIndex = AttachmentStripDragMetrics.targetIndex(
                    forDraggedCenterX: draggedCenter,
                    currentIndex: currentIndex,
                    itemCount: state.images.count,
                    leadingPadding: Double(Self.thumbnailLeadingPadding),
                    cardWidth: Double(Self.thumbnailCardWidth),
                    spacing: Double(Self.thumbnailSpacing)
                )

                if targetIndex != currentIndex, state.images.indices.contains(targetIndex) {
                    let targetID = state.images[targetIndex].id
                    withAnimation(.easeInOut(duration: 0.18)) {
                        _ = controller.reorderImage(draggingID: image.id, targetID: targetID)
                    }
                }
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                    dragSession = nil
                }
            }
    }

    private var destinationAndCaptureSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    if state.enabledDestinations.isEmpty {
                        Text("未启用出口，请在设置中开启")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 5)
                    } else {
                        FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(state.enabledDestinations) { destination in
                                DestinationChipButton(
                                    destination: destination,
                                    isSelected: state.isDestinationSelected(destination.id),
                                    isSucceeded: state.succeededDestinationIDs.contains(destination.id),
                                    isFailed: state.failedDestinationErrors[destination.id] != nil,
                                    isSubmitting: state.phase == .submitting,
                                    isLocked: state.isDestinationLocked(destination.id),
                                    onToggle: { controller.toggleDestination(id: destination.id) }
                                )
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .center, spacing: 8) {
                    if !state.enabledDestinations.isEmpty {
                        Capsule()
                            .fill(Color.primary.opacity(0.12))
                            .frame(width: 1, height: 14)
                    }

                    screenshotAddButton
                }
            }

            if state.isXSelected || !state.imageDegradedDestinationNames.isEmpty || state.isDirectJikeSelected || selectedJikeClipboardHint != nil || selectedXWebIntentSemanticHint != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if state.isDirectJikeSelected {
                        jikeTopicSelectorStrip
                    }

                    if state.isXSelected {
                        xCounterHintRow
                    }

                    if !state.imageDegradedDestinationNames.isEmpty {
                        imageDegradationNoticeRow(destinations: state.imageDegradedDestinationNames)
                    }

                    if let xIntentHint = selectedXWebIntentSemanticHint {
                        Label(xIntentHint, systemImage: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    if let jikeHint = selectedJikeClipboardHint {
                        Label(jikeHint, systemImage: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var jikeTopicSelectorStrip: some View {
        HStack(alignment: .top, spacing: 6) {
            HStack(spacing: 3) {
                Image(systemName: "number.circle")
                    .font(.system(size: 10.5))
                Text("圈子")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(.top, 3)

            FlowLayout(spacing: 5, lineSpacing: 5) {
                JikeTopicChipButton(
                    title: "不选圈子",
                    isSelected: state.selectedJikeTopicID == nil,
                    isDisabled: state.phase == .submitting,
                    action: { controller.selectJikeTopic(id: nil) }
                )

                ForEach(state.displayedJikeTopics) { topic in
                    JikeTopicChipButton(
                        title: topic.displayName,
                        isSelected: state.selectedJikeTopicID == topic.id,
                        isDisabled: state.phase == .submitting,
                        action: { controller.selectJikeTopic(id: topic.id) }
                    )
                }

                if state.isLoadingJikeTopics {
                    ProgressView()
                        .controlSize(.mini)
                        .padding(.leading, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var xCounterHintRow: some View {
        let count = state.xTextCount
        let counterState = state.xThreadCounterState

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(spacing: 4) {
                Text("X 字符权重:")
                    .foregroundStyle(.secondary)
                Text("\(count.weightedLength)/\(count.limit)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(xCounterValueColor(for: counterState))
            }
            .fixedSize()

            if let suffix = xCounterSuffix(for: counterState) {
                Text(suffix.text)
                    .font(.system(size: 11.5, weight: suffix.isEmphasized ? .medium : .regular))
                    .foregroundStyle(suffix.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
    }

    private func xCounterSuffix(
        for counterState: CapturePanelState.XThreadCounterState
    ) -> (text: String, color: Color, isEmphasized: Bool)? {
        switch counterState {
        case .withinLimit:
            return nil
        case let .autoThread(segmentCount):
            return ("· 将自动拆分为 \(segmentCount) 条 Thread", .accentColor, true)
        case let .singlePostWithFallback(segmentCount):
            return ("· 将优先单条长文发布（不支持时自动拆分为 \(segmentCount) 条 Thread）", .accentColor, true)
        case .singlePostOnly:
            return ("· 将以单条长文发布（需 X Premium）", .accentColor, true)
        case .unsupportedOverLimit:
            return ("· 网页 Intent 模式不支持自动拆分 Thread", .red, false)
        case let .mixedOverLimit(segmentCount):
            return ("· API 模式将拆分为 \(segmentCount) 条 Thread（网页 Intent 仍为单条）", .orange, false)
        case let .mixedStrategiesOverLimit(segmentCount, includesWebIntent):
            let text = includesWebIntent
                ? "· 各 X 出口长文策略不同，将按各自配置发布（网页 Intent 仍为单条）"
                : "· 各 X 出口长文策略不同（拆条时预计 \(segmentCount) 条 Thread）"
            return (text, .orange, false)
        }
    }

    private func xCounterValueColor(for state: CapturePanelState.XThreadCounterState) -> Color {
        switch state {
        case .withinLimit, .autoThread, .singlePostWithFallback, .singlePostOnly:
            return .secondary
        case .unsupportedOverLimit:
            return .red
        case .mixedOverLimit, .mixedStrategiesOverLimit:
            return .orange
        }
    }

    private func imageDegradationNoticeRow(destinations: [String]) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(.orange)

            Text("未配置 R2 图床，发往 \(destinations.joined(separator: "、")) 将仅发文字")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button("配置 R2") {
                controller.openSettingsWindow(selecting: .mediaHosting)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .fixedSize()
        }
    }

    @ViewBuilder
    private var statusAndFeedbackSection: some View {
        switch state.phase {
        case .editing, .submitting:
            EmptyView()
        case let .allSucceeded(summary):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(summary)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("即将自动收起")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(Color.green.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                ForEach(controller.lastWarningNotices, id: \.self) { warning in
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(warning)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        case .partialFailure:
            VStack(alignment: .leading, spacing: 4) {
                ForEach(state.enabledDestinations.filter { state.failedDestinationErrors[$0.id] != nil }) { dest in
                    if let errorText = state.failedDestinationErrors[dest.id] {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.octagon.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                            Text("\(dest.name): \(errorText)")
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var discardConfirmationBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "questionmark.circle.fill")
                .foregroundStyle(.orange)
            Text("当前有未发送内容，是否丢弃草稿？")
                .font(.system(size: 12, weight: .medium))

            Spacer()

            Button("丢弃", role: .destructive) {
                controller.confirmDiscardDraft()
            }
            .controlSize(.small)
            .buttonStyle(.bordered)

            Button("保留继续") {
                state.cancelDiscard()
                controller.focusPanelEditor()
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var footerActionBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                shortcutHint(key: "Esc", label: "关闭")
            }
            .allowsHitTesting(false)
            .background(
                WindowDragHandle()
                    .padding(.leading, -16)
                    .padding(.top, -6)
                    .padding(.bottom, -16)
            )

            Color.clear
                .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22)
                .background(
                    WindowDragHandle()
                        .padding(.top, -6)
                        .padding(.bottom, -16)
                )

            if case .partialFailure = state.phase {
                Button("暂存队列并关闭") {
                    controller.stashFailedToQueueAndClose()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            Button {
                controller.submitPanel()
            } label: {
                HStack(spacing: 5) {
                    if state.phase == .submitting {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(primaryButtonDisplayTitle)
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!state.isSubmittable)
        }
    }

    private func shortcutHint(key: String, label: String) -> some View {
        HStack(spacing: 4) {
            KeycapBadge(text: key, fontSize: 10)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    // MARK: - Helper Computed Properties & Methods

    private var primaryButtonDisplayTitle: String {
        switch state.phase {
        case .editing, .allSucceeded:
            return "发送 (⌘↩)"
        case .submitting:
            return "发送中..."
        case let .partialFailure(failedCount):
            return "重试失败项 (\(failedCount))"
        }
    }

    private var selectedJikeSettings: JikeDestinationSettings? {
        for dest in state.enabledDestinations where dest.kind == .jike && state.isDestinationSelected(dest.id) {
            if case let .jike(jikeSettings) = dest.settings {
                return jikeSettings
            }
        }
        return nil
    }

    private var selectedJikeClipboardHint: String? {
        guard let jikeSettings = selectedJikeSettings,
              jikeSettings.mode == .clipboardHandoff else {
            return nil
        }
        if jikeSettings.autoOpenBrowser {
            return "即刻：提交后复制内容并打开 web.okjike.com"
        }
        return "即刻：提交后仅复制内容到剪贴板（不自动打开网页）"
    }

    private var selectedXWebIntentSemanticHint: String? {
        let hasSelectedWebIntentX = state.enabledDestinations.contains { dest in
            guard dest.kind == .x,
                  state.isDestinationSelected(dest.id),
                  case let .x(xSettings) = dest.settings else {
                return false
            }
            return xSettings.mode == .webIntent
        }
        guard hasSelectedWebIntentX else {
            return nil
        }
        if !state.images.isEmpty {
            return "X (Intent)：提交后打开 x.com 发帖页并复制首图"
        }
        return "X (Intent)：提交后打开 x.com 发帖页并预填正文"
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else {
                        resolvedURL = nil
                    }
                    guard let resolvedURL else { return }
                    Task { @MainActor in
                        await controller.importDroppedImageFile(at: resolvedURL)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        await controller.importDroppedImageData(data)
                    }
                }
            }
        }

        return accepted
    }
}

/// 轻盈精致的出口胶囊开关：采用 `Capsule` 形态、柔和悬停反馈与高对比选中态，避免厚重边框堆砌。
private struct DestinationChipButton: View {
    let destination: DestinationConfig
    let isSelected: Bool
    let isSucceeded: Bool
    let isFailed: Bool
    let isSubmitting: Bool
    let isLocked: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 5) {
                if isSubmitting && isSelected && !isSucceeded {
                    ProgressView()
                        .controlSize(.mini)
                } else if isSucceeded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                } else if isFailed {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                } else {
                    Image(systemName: DestinationVisuals.iconName(for: destination.kind))
                        .font(.system(size: 11))
                }

                Text(destination.name)
                    .font(.system(size: 12, weight: isSelected || isSucceeded ? .semibold : .regular))
                    .lineLimit(1)

                if case let .jike(jikeSettings) = destination.settings,
                   jikeSettings.mode == .clipboardHandoff {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10, weight: .medium))
                        .opacity(0.82)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(backgroundColor))
            .foregroundStyle(foregroundColor)
            .overlay(
                Capsule()
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .opacity(isSubmitting && isSelected ? 0.8 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
        .onHover { hovering in
            isHovered = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var backgroundColor: Color {
        if isSucceeded {
            return Color.green.opacity(0.15)
        }
        if isFailed {
            return Color.red.opacity(0.14)
        }
        if isSelected {
            return Color(nsColor: .labelColor)
        }
        return Color.primary.opacity(isHovered && !isLocked ? 0.095 : 0.05)
    }

    private var foregroundColor: Color {
        if isSucceeded {
            return .green
        }
        if isFailed {
            return .red
        }
        if isSelected {
            return Color(nsColor: .windowBackgroundColor)
        }
        return Color.primary.opacity(0.84)
    }

    private var borderColor: Color {
        if isSucceeded {
            return Color.green.opacity(0.36)
        }
        if isFailed {
            return Color.red.opacity(0.38)
        }
        if isSelected {
            return Color(nsColor: .labelColor)
        }
        return Color.primary.opacity(isHovered && !isLocked ? 0.12 : 0.06)
    }
}

private struct CapturePanelSizeSyncModifier: ViewModifier {
    @Bindable var controller: AppController
    let state: CapturePanelState
    let resolvedEditorHeight: CGFloat
    let onClearDragSession: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: resolvedEditorHeight) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: state.images.count) { _, _ in
                onClearDragSession()
                controller.syncPanelSize()
            }
            .onChange(of: state.phase) { _, newPhase in
                if newPhase == .submitting {
                    onClearDragSession()
                }
                controller.syncPanelSize()
            }
            .onChange(of: state.pendingDiscardConfirmation) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: controller.permissionGuidanceMessage) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: controller.transientToastMessage) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: state.selectedDestinationIDs) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: state.enabledDestinations) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: state.isMediaHostConfigured) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: state.text) { _, _ in
                controller.handleCaptureTextChangedForJikeTopics()
            }
            .onChange(of: state.isDirectJikeSelected) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: state.displayedJikeTopics) { _, _ in
                controller.syncPanelSize()
            }
            .onChange(of: state.isLoadingJikeTopics) { _, _ in
                controller.syncPanelSize()
            }
    }
}

private struct JikeTopicChipButton: View {
    let title: String
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(
                        isSelected
                            ? Color.accentColor.opacity(0.18)
                            : Color.primary.opacity(isHovered && !isDisabled ? 0.09 : 0.045)
                    )
                )
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.84))
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                        lineWidth: 0.75
                    )
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .focusable(false)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct ThumbnailDragSession: Equatable {
    let imageID: UUID
    let grabOffsetInCard: CGFloat
    var currentLocationX: CGFloat
}

/// 仅用于显式拖窗的非按钮区域原生手柄：禁止 AppKit 背景自动拖窗，改为在 `mouseDown` 主动触发 `performDrag(with:)`。
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragHandleNSView {
        WindowDragHandleNSView()
    }

    func updateNSView(_ nsView: WindowDragHandleNSView, context: Context) {}
}

private final class WindowDragHandleNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

/// 输入框底部克制的原生拖拽调高控件：悬停显示上下缩放指针，基于屏幕坐标拖拽避免窗体缩放反馈抖动，双击恢复自动高度。
private struct EditorResizeHandle: View {
    let currentHeight: CGFloat
    let maxHeight: CGFloat
    let isEnabled: Bool
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: (CGFloat) -> Void
    let onDoubleClickReset: () -> Void

    @State private var isHovered = false
    @State private var isDragging = false

    var body: some View {
        ZStack {
            Capsule()
                .fill(Color.primary.opacity(isDragging ? 0.42 : (isHovered ? 0.30 : 0.14)))
                .frame(width: isDragging ? 36 : 28, height: 3)
                .animation(.easeOut(duration: 0.14), value: isHovered || isDragging)

            EditorResizeHandleRepresentable(
                currentHeight: currentHeight,
                maxHeight: maxHeight,
                isEnabled: isEnabled,
                onDraggingChanged: { isDragging = $0 },
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded,
                onDoubleClickReset: onDoubleClickReset
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: 11)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .help("上下拖拽调整输入框高度 · 双击恢复自动高度")
    }
}

private struct EditorResizeHandleRepresentable: NSViewRepresentable {
    let currentHeight: CGFloat
    let maxHeight: CGFloat
    let isEnabled: Bool
    let onDraggingChanged: (Bool) -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: (CGFloat) -> Void
    let onDoubleClickReset: () -> Void

    func makeNSView(context: Context) -> EditorResizeHandleNSView {
        let view = EditorResizeHandleNSView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: EditorResizeHandleNSView, context: Context) {
        sync(nsView)
        nsView.window?.invalidateCursorRects(for: nsView)
    }

    private func sync(_ view: EditorResizeHandleNSView) {
        view.currentHeight = currentHeight
        view.maxHeight = maxHeight
        view.isEnabled = isEnabled
        view.onDraggingChanged = onDraggingChanged
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onDoubleClickReset = onDoubleClickReset
    }
}

private final class EditorResizeHandleNSView: NSView {
    var currentHeight: CGFloat = CaptureTextEditor.minHeight
    var maxHeight: CGFloat = CGFloat(CaptureEditorResizeMetrics.defaultManualMaxHeight)
    var isEnabled: Bool = true
    var onDraggingChanged: ((Bool) -> Void)?
    var onDragChanged: ((CGFloat) -> Void)?
    var onDragEnded: ((CGFloat) -> Void)?
    var onDoubleClickReset: (() -> Void)?

    private var dragStartScreenY: CGFloat?
    private var dragStartHeight: CGFloat?
    private var hasPushedResizeCursor = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            popResizeCursorIfNeeded()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }

        if event.clickCount >= 2 {
            resetDragSession()
            onDoubleClickReset?()
            return
        }

        dragStartScreenY = NSEvent.mouseLocation.y
        dragStartHeight = currentHeight
        onDraggingChanged?(true)
        if !hasPushedResizeCursor {
            NSCursor.resizeUpDown.push()
            hasPushedResizeCursor = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled,
              let startScreenY = dragStartScreenY,
              let startHeight = dragStartHeight else {
            return
        }
        let nextHeight = resolvedDraggedHeight(startHeight: startHeight, startScreenY: startScreenY)
        onDragChanged?(nextHeight)
    }

    override func mouseUp(with event: NSEvent) {
        guard let startScreenY = dragStartScreenY,
              let startHeight = dragStartHeight else {
            resetDragSession()
            return
        }
        let finalHeight = resolvedDraggedHeight(startHeight: startHeight, startScreenY: startScreenY)
        resetDragSession()
        if isEnabled {
            onDragEnded?(finalHeight)
        }
    }

    private func resolvedDraggedHeight(startHeight: CGFloat, startScreenY: CGFloat) -> CGFloat {
        CGFloat(
            CaptureEditorResizeMetrics.draggedHeight(
                startHeight: Double(startHeight),
                startScreenY: Double(startScreenY),
                currentScreenY: Double(NSEvent.mouseLocation.y),
                maxHeight: Double(maxHeight)
            )
        )
    }

    private func resetDragSession() {
        dragStartScreenY = nil
        dragStartHeight = nil
        onDraggingChanged?(false)
        popResizeCursorIfNeeded()
    }

    private func popResizeCursorIfNeeded() {
        if hasPushedResizeCursor {
            NSCursor.pop()
            hasPushedResizeCursor = false
        }
    }
}
