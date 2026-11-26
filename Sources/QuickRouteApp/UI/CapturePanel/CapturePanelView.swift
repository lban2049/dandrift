import AppKit
import QuickRouteCore
import SwiftUI
import UniformTypeIdentifiers

/// `P2` 快速捕捉主悬浮窗视图：毛玻璃容器、正文输入区、图片缩略图条、出口芯片栏、内联确认及回执反馈。
struct CapturePanelView: View {
    @Bindable var controller: AppController
    @State private var editorHeight: CGFloat = CaptureTextEditor.minHeight
    @State private var hoveredImageID: UUID?
    @State private var draggingImageID: UUID?
    @State private var isDropTargeted = false

    private var state: CapturePanelState {
        controller.panelState
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            headerBar

            if let permissionMessage = controller.permissionGuidanceMessage {
                permissionBanner(message: permissionMessage)
            }

            if let toastMessage = controller.transientToastMessage {
                toastBanner(message: toastMessage)
            }

            textEditorSection

            attachmentStripSection

            destinationChipsSection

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
                    isDropTargeted ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.12),
                    lineWidth: isDropTargeted ? 2 : 1
                )
        )
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .sheet(item: $controller.lightboxImage) { image in
            let displayURL = controller.resolvedDisplayURL(for: image)
            let displayImage = AttachmentImage(
                id: image.id,
                localURL: displayURL,
                mimeType: image.mimeType,
                createdAt: image.createdAt
            )
            ImageLightboxSheet(
                image: displayImage,
                onCopyImage: { controller.copyImageToClipboard($0) },
                onDeleteImage: { controller.removeImage(id: $0.id) },
                onClose: { controller.lightboxImage = nil }
            )
        }
        .onChange(of: editorHeight) { _, _ in
            controller.syncPanelSize()
        }
        .onChange(of: state.images.count) { _, _ in
            controller.syncPanelSize()
        }
        .onChange(of: state.phase) { _, newPhase in
            if newPhase == .submitting {
                draggingImageID = nil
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
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack(spacing: 8) {
            DandriftLogoBadgeView(size: 20)

            Text("Dandrift")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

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

            Spacer()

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
        CaptureTextEditor(
            text: Bindable(state).text,
            measuredHeight: $editorHeight,
            isEditable: state.phase != .submitting,
            onPasteImageIfAvailable: { controller.pasteImageFromClipboardIfAvailable() },
            onPastePlainText: { controller.pastePlainTextIntoFocusedEditor() },
            onEscape: { controller.handleEscapeInPanel() },
            onSubmit: { controller.submitPanel() }
        )
        .frame(height: editorHeight)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.038))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.085), lineWidth: 1)
        )
    }

    private var attachmentStripSection: some View {
        HStack(alignment: .center, spacing: 10) {
            if !state.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(state.images.enumerated()), id: \.element.id) { index, image in
                            attachmentThumbnailCard(for: image, orderNumber: index + 1)
                        }
                    }
                    .padding(.top, 5)
                    .padding(.trailing, 5)
                    .padding(.leading, 1)
                    .padding(.bottom, 1)
                }
                .frame(height: 66)
                .onDrop(
                    of: [.plainText],
                    delegate: AttachmentStripFallbackDropDelegate(
                        draggingImageID: $draggingImageID,
                        isSubmitting: state.phase == .submitting
                    )
                )
            }

            VStack(spacing: 4) {
                screenshotAddButton
                if state.images.count > 1 {
                    Text("共 \(state.images.count) 张")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .padding(.top, state.images.isEmpty ? 0 : 4)

            if state.images.isEmpty {
                Text("支持 Cmd+V 贴图或拖入图片")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Spacer()
            }
        }
        .onHover { _ in
            if draggingImageID != nil && NSEvent.pressedMouseButtons == 0 {
                draggingImageID = nil
            }
        }
    }

    private var screenshotAddButton: some View {
        Button {
            controller.triggerScreenshotCapture()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 12))
                Text("+ 截图")
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(height: state.images.isEmpty ? 30 : (state.images.count > 1 ? 42 : 60))
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(state.phase == .submitting)
        .help("框选截图 (\(HotkeyFormatter.displayText(for: .screenshotCapture)))")
    }

    private func attachmentThumbnailCard(for image: AttachmentImage, orderNumber: Int) -> some View {
        let cardContent = ZStack(alignment: .topTrailing) {
            Button {
                controller.lightboxImage = image
            } label: {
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
                .frame(width: 72, height: 60)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Text("\(orderNumber)")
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
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help("点击查看大图（可拖拽调整顺序）")

            if hoveredImageID == image.id && state.phase != .submitting {
                Button {
                    controller.removeImage(id: image.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white, Color.black.opacity(0.75))
                }
                .buttonStyle(.plain)
                .offset(x: 5, y: -5)
                .help("移除此图片 (⌘⌫ 删除末张)")
            }
        }
        .opacity(draggingImageID == image.id ? 0.55 : 1.0)
        .onHover { isHovering in
            if draggingImageID != nil && NSEvent.pressedMouseButtons == 0 {
                draggingImageID = nil
            }
            hoveredImageID = isHovering ? image.id : (hoveredImageID == image.id ? nil : hoveredImageID)
        }

        return Group {
            if state.phase != .submitting {
                cardContent
                    .onDrag {
                        draggingImageID = image.id
                        return NSItemProvider(object: image.id.uuidString as NSString)
                    }
                    .onDrop(
                        of: [.plainText],
                        delegate: ThumbnailReorderDropDelegate(
                            targetImageID: image.id,
                            draggingImageID: $draggingImageID,
                            isSubmitting: false,
                            onReorder: { draggingID, targetID in
                                _ = controller.reorderImage(draggingID: draggingID, targetID: targetID)
                            }
                        )
                    )
            } else {
                cardContent
            }
        }
    }

    private var destinationChipsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Text("出口:")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 5)
                    .fixedSize()

                FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(Array(state.enabledDestinations.enumerated()), id: \.element.id) { index, destination in
                        destinationChip(destination, shortcutIndex: index + 1)
                    }
                }
            }

            if state.isXSelected || !state.imageDegradedDestinationNames.isEmpty || isJikeSelected {
                VStack(alignment: .leading, spacing: 5) {
                    if state.isXSelected {
                        let count = state.xTextCount
                        HStack(spacing: 4) {
                            Text("X 字符权重:")
                                .foregroundStyle(.secondary)
                            Text("\(count.weightedLength)/\(count.limit)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(count.isOverLimit ? Color.red : Color.secondary)
                        }
                        .font(.system(size: 12))
                    }

                    if !state.imageDegradedDestinationNames.isEmpty {
                        imageDegradationNoticeRow(destinations: state.imageDegradedDestinationNames)
                    }

                    if let xIntentHint = selectedXWebIntentSemanticHint {
                        Label(xIntentHint, systemImage: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    if let jikeHint = selectedJikeSemanticHint {
                        Label(jikeHint, systemImage: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func imageDegradationNoticeRow(destinations: [String]) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(.orange)

            Text("未配置图床，发布至 \(destinations.joined(separator: "、")) 时将降级仅发送文字（不含图片），可在设置 → 图床与媒体中配置 R2 图床")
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

    private func destinationChip(_ destination: DestinationConfig, shortcutIndex: Int) -> some View {
        let isSelected = state.isDestinationSelected(destination.id)
        let isSucceeded = state.succeededDestinationIDs.contains(destination.id)
        let isFailed = state.failedDestinationErrors[destination.id] != nil
        let isLocked = state.isDestinationLocked(destination.id)

        return Button {
            controller.toggleDestination(id: destination.id)
        } label: {
            HStack(spacing: 5) {
                if state.phase == .submitting && isSelected && !isSucceeded {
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

                if destination.kind == .jike {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10, weight: .medium))
                        .opacity(0.85)
                }

                if shortcutIndex <= 9 {
                    Text("⌘\(shortcutIndex)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .opacity(0.7)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(chipBackground(isSelected: isSelected, isSucceeded: isSucceeded, isFailed: isFailed))
            .foregroundStyle(chipForeground(isSelected: isSelected, isSucceeded: isSucceeded, isFailed: isFailed))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(chipBorder(isSelected: isSelected, isSucceeded: isSucceeded, isFailed: isFailed), lineWidth: 1)
            )
            .opacity(state.phase == .submitting && isSelected ? 0.8 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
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
                shortcutHint(key: "⌘1~9", label: "出口")
                shortcutHint(key: "⌘⇧C", label: "备份")
                shortcutHint(key: "⌘⌫", label: "删图")
            }

            Spacer(minLength: 8)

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

    private var isJikeSelected: Bool {
        selectedJikeSettings != nil
    }

    private var selectedJikeSettings: JikeDestinationSettings? {
        for dest in state.enabledDestinations where dest.kind == .jike && state.isDestinationSelected(dest.id) {
            if case let .jike(jikeSettings) = dest.settings {
                return jikeSettings
            }
        }
        return nil
    }

    private var selectedJikeSemanticHint: String? {
        guard let jikeSettings = selectedJikeSettings else {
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

    private func chipBackground(isSelected: Bool, isSucceeded: Bool, isFailed: Bool) -> Color {
        if isSucceeded {
            return Color.green.opacity(0.16)
        }
        if isFailed {
            return Color.red.opacity(0.15)
        }
        if isSelected {
            return Color(nsColor: .labelColor)
        }
        return Color.primary.opacity(0.05)
    }

    private func chipForeground(isSelected: Bool, isSucceeded: Bool, isFailed: Bool) -> Color {
        if isSucceeded {
            return .green
        }
        if isFailed {
            return .red
        }
        if isSelected {
            return Color(nsColor: .windowBackgroundColor)
        }
        return .primary
    }

    private func chipBorder(isSelected: Bool, isSucceeded: Bool, isFailed: Bool) -> Color {
        if isSucceeded {
            return Color.green.opacity(0.42)
        }
        if isFailed {
            return Color.red.opacity(0.45)
        }
        if isSelected {
            return Color(nsColor: .labelColor)
        }
        return Color.primary.opacity(0.11)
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

private struct ThumbnailReorderDropDelegate: DropDelegate {
    let targetImageID: UUID
    @Binding var draggingImageID: UUID?
    let isSubmitting: Bool
    let onReorder: @MainActor (UUID, UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        !isSubmitting
            && draggingImageID != nil
            && !info.hasItemsConforming(to: [.fileURL, .image])
    }

    func dropEntered(info: DropInfo) {
        guard !isSubmitting,
              let draggingID = draggingImageID,
              draggingID != targetImageID,
              !info.hasItemsConforming(to: [.fileURL, .image]) else {
            return
        }
        withAnimation(.easeInOut(duration: 0.18)) {
            onReorder(draggingID, targetImageID)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard !isSubmitting,
              draggingImageID != nil,
              !info.hasItemsConforming(to: [.fileURL, .image]) else {
            return DropProposal(operation: .forbidden)
        }
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        let wasInternalDrag = draggingImageID != nil && !info.hasItemsConforming(to: [.fileURL, .image])
        draggingImageID = nil
        return wasInternalDrag
    }
}

private struct AttachmentStripFallbackDropDelegate: DropDelegate {
    @Binding var draggingImageID: UUID?
    let isSubmitting: Bool

    func validateDrop(info: DropInfo) -> Bool {
        !isSubmitting
            && draggingImageID != nil
            && !info.hasItemsConforming(to: [.fileURL, .image])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard !isSubmitting,
              draggingImageID != nil,
              !info.hasItemsConforming(to: [.fileURL, .image]) else {
            return DropProposal(operation: .forbidden)
        }
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        let wasInternalDrag = draggingImageID != nil && !info.hasItemsConforming(to: [.fileURL, .image])
        draggingImageID = nil
        return wasInternalDrag
    }
}
