import AppKit
import QuickRouteCore
import SwiftUI

/// `P1` 菜单栏现代 Popover 卡片（`MenuBarExtra(.window)`，`310px` 宽）。
struct MenuBarPopoverView: View {
    @Bindable var controller: AppController
    @Environment(\.dismiss) private var dismiss

    @State private var hoveredAction: CaptureAction?
    @State private var hoveredToolbarItem: ToolbarItem?

    private enum CaptureAction {
        case text
        case screenshot
    }

    private enum ToolbarItem {
        case settings
        case onboarding
        case quit
    }

    private var enabledDestinations: [DestinationConfig] {
        controller.destinations
            .filter(\.isEnabled)
            .sorted {
                if $0.sortOrder == $1.sortOrder {
                    return $0.id.uuidString < $1.id.uuidString
                }
                return $0.sortOrder < $1.sortOrder
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            brandHeader

            captureCardsRow

            enabledDestinationsCard

            queueAndReceiptsCard

            Divider()
                .opacity(0.45)

            bottomToolbar
        }
        .padding(14)
        .frame(width: 310)
        .onAppear {
            controller.permissionManager.refresh()
            Task {
                await controller.refreshRetryQueue()
            }
        }
    }

    // MARK: - Brand Header

    private var brandHeader: some View {
        HStack(spacing: 10) {
            DandriftLogoBadgeView(size: 26)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text("Dandrift")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    if controller.environment.isDevelopment {
                        DevEnvironmentBadge(compact: true)
                    }
                }

                Text("蒲絮 · 零云存储路由")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            if controller.permissionManager.hasScreenRecordingAccess {
                StatusPill(text: "就绪", color: .green)
                    .help("屏幕录制权限已授权")
            } else {
                Button {
                    dismiss()
                    controller.openSettingsWindow(selecting: .permissionsAndAbout)
                } label: {
                    StatusPill(text: "待授权", color: .orange)
                }
                .buttonStyle(.plain)
                .help("未授予屏幕录制权限，点击前往设置授权")
            }
        }
    }

    // MARK: - Capture Cards

    private var captureCardsRow: some View {
        HStack(spacing: 8) {
            captureActionCard(
                action: .text,
                title: "文字捕捉",
                systemImage: "square.and.pencil",
                shortcut: HotkeyFormatter.displayText(for: .textCapture)
            ) {
                dismiss()
                controller.openTextCapture()
            }

            captureActionCard(
                action: .screenshot,
                title: "截图捕捉",
                systemImage: "camera.viewfinder",
                shortcut: HotkeyFormatter.displayText(for: .screenshotCapture)
            ) {
                dismiss()
                controller.triggerScreenshotCapture()
            }
        }
    }

    private func captureActionCard(
        action: CaptureAction,
        title: String,
        systemImage: String,
        shortcut: String,
        perform: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredAction == action

        return Button(action: perform) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .opacity(isHovered ? 1 : 0)
                }

                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)

                KeycapBadge(text: shortcut, fontSize: 10)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.08 : 0.038))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isHovered ? 0.19 : 0.085), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredAction = hovering ? action : (hoveredAction == action ? nil : hoveredAction)
        }
    }

    // MARK: - Enabled Destinations

    private var enabledDestinationsCard: some View {
        DandriftCard(cornerRadius: 11, padding: 10) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("已启用出口")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("管理") {
                        dismiss()
                        let firstID = controller.destinations.sorted { $0.sortOrder < $1.sortOrder }.first?.id
                        controller.openSettingsWindow(selecting: firstID.map { .destination($0) })
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }

                if enabledDestinations.isEmpty {
                    Button {
                        dismiss()
                        let firstID = controller.destinations.sorted { $0.sortOrder < $1.sortOrder }.first?.id
                        controller.openSettingsWindow(selecting: firstID.map { .destination($0) })
                    } label: {
                        Text("尚未启用出口 · 点击前往设置配置")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    FlowLayout(spacing: 5, lineSpacing: 5) {
                        ForEach(Array(enabledDestinations.enumerated()), id: \.element.id) { index, destination in
                            Button {
                                dismiss()
                                controller.openSettingsWindow(selecting: .destination(destination.id))
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: DestinationVisuals.iconName(for: destination.kind))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)

                                    Text(destination.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    if index < 9 {
                                        Text("⌘\(index + 1)")
                                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(Color.primary.opacity(0.055))
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                            .help("前往设置编辑 \(destination.name)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Queue & Receipts

    @ViewBuilder
    private var queueAndReceiptsCard: some View {
        if controller.displayPendingRetryCount > 0 {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("有 \(controller.displayPendingRetryCount) 条内容待重试")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("失败项已离线保留，可随时重试")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Button("查看队列") {
                    dismiss()
                    controller.openQueueWindow()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.orange.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
            )
        } else if !controller.recentReceipts.isEmpty {
            DandriftCard(cornerRadius: 11, padding: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("最近回执")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("全部回执") {
                            dismiss()
                            controller.openQueueWindow()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    }

                    ForEach(controller.recentReceipts.prefix(2)) { record in
                        HStack(spacing: 7) {
                            Circle()
                                .fill(receiptDotColor(for: record.status))
                                .frame(width: 6, height: 6)

                            Text(record.destinationName)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(receiptSummary(for: record.status))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            Spacer()

                            Text(Self.timeFormatter.string(from: record.finishedAt))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        } else {
            Button {
                dismiss()
                controller.openQueueWindow()
            } label: {
                DandriftCard(cornerRadius: 11, padding: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.full")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)

                        Text("待重试与最近回执")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Bottom Toolbar

    private var bottomToolbar: some View {
        HStack(spacing: 4) {
            toolbarButton(item: .settings) {
                dismiss()
                controller.openSettingsWindow()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11.5))
                    Text("设置")
                        .font(.system(size: 12, weight: .medium))
                    KeycapBadge(text: "⌘,", fontSize: 9.5)
                }
            }
            .keyboardShortcut(",", modifiers: .command)

            toolbarButton(item: .onboarding) {
                dismiss()
                controller.openOnboardingWindow()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5))
                    Text("引导")
                        .font(.system(size: 12, weight: .medium))
                }
            }

            Spacer()

            toolbarButton(item: .quit) {
                NSApplication.shared.terminate(nil)
            } label: {
                HStack(spacing: 5) {
                    Text("退出")
                        .font(.system(size: 12, weight: .medium))
                    KeycapBadge(text: "⌘Q", fontSize: 9.5)
                }
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func toolbarButton<Label: View>(
        item: ToolbarItem,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        let isHovered = hoveredToolbarItem == item

        return Button(action: action) {
            label()
                .foregroundStyle(isHovered ? .primary : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.07 : 0))
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredToolbarItem = hovering ? item : (hoveredToolbarItem == item ? nil : hoveredToolbarItem)
        }
    }

    // MARK: - Helpers

    private func receiptDotColor(for status: PublishStatus) -> Color {
        switch status {
        case .published:
            return .green
        case .handedOff:
            return .accentColor
        case .warning:
            return .orange
        }
    }

    private func receiptSummary(for status: PublishStatus) -> String {
        switch status {
        case let .published(remoteURL):
            if let remoteURL, remoteURL.isFileURL {
                return "已写入"
            }
            return "已发送"
        case .handedOff:
            return "半自动移交"
        case let .warning(message):
            return message
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
