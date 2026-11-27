import QuickRouteCore
import SwiftUI

/// `P4` 待重试与最近回执抽屉：上半区展示持久化 `PendingRetryItem` 列表，下半区展示内存态 `RecentReceiptRecord`。
struct QueuePopoverView: View {
    @Bindable var controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            Divider()
                .opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    pendingRetriesSection

                    recentReceiptsSection
                }
                .padding(14)
            }
            .frame(maxHeight: 390)

            Divider()
                .opacity(0.45)

            footerNotice
        }
        .frame(width: 400)
        .task {
            await controller.refreshRetryQueue()
        }
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.full")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Text("待重试与最近回执")
                .font(.system(size: 13.5, weight: .semibold))

            if controller.displayPendingRetryCount > 0 {
                StatusPill(text: "\(controller.displayPendingRetryCount) 待重试", color: .orange)
            }

            Spacer()

            Button {
                Task {
                    await controller.refreshRetryQueue()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("刷新队列")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var footerNotice: some View {
        HStack(spacing: 6) {
            Image(systemName: "memorychip")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text("回执仅本次运行内存保留，重启后清空；待重试队列离线持久化")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Pending Retry Queue

    private var pendingRetriesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("待重试队列")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.3)

                Spacer()

                if !controller.pendingRetryItems.isEmpty {
                    Text("\(controller.pendingRetryItems.count) 项")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if controller.pendingRetryItems.isEmpty {
                DandriftCard(cornerRadius: 10, padding: 11) {
                    HStack(spacing: 8) {
                        StatusPill(text: "队列清空", color: .green)
                        Text("暂无待重试项")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(controller.pendingRetryItems) { item in
                        pendingRetryRow(item)
                    }
                }
            }
        }
    }

    private func pendingRetryRow(_ item: PendingRetryItem) -> some View {
        let isRetrying = controller.retryingQueueItemIDs.contains(item.id)
        let trimmedText = item.payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let previewText = trimmedText.isEmpty ? "（纯图片捕捉）" : trimmedText

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(previewText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !item.payload.images.isEmpty {
                    Label("\(item.payload.images.count)", systemImage: "photo")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(item.failedDestinations.enumerated()), id: \.offset) { _, failed in
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                            .padding(.top, 1.5)
                        Text("\(failed.destinationName)：\(failed.errorMessage)")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
            }

            HStack(spacing: 8) {
                Text(Self.timeFormatter.string(from: item.createdAt))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                if item.retryCount > 0 {
                    Text("已重试 \(item.retryCount) 次")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("删除", role: .destructive) {
                    Task {
                        await controller.deleteRetryQueueItem(id: item.id)
                    }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .disabled(isRetrying)

                Button {
                    Task {
                        await controller.retryQueueItem(id: item.id)
                    }
                } label: {
                    HStack(spacing: 4) {
                        if isRetrying {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(isRetrying ? "重试中" : "重试")
                    }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(isRetrying)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
        )
    }

    // MARK: - Recent Receipts (In-Memory)

    private var recentReceiptsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近回执")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.3)

                Spacer()

                if !controller.recentReceipts.isEmpty {
                    Text("最多 10 条")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            if controller.recentReceipts.isEmpty {
                DandriftCard(cornerRadius: 10, padding: 11) {
                    Text("本次运行暂无发送回执记录")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            } else {
                DandriftCard(cornerRadius: 10, padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(controller.recentReceipts.enumerated()), id: \.element.id) { index, record in
                            if index > 0 {
                                SettingsCardDivider()
                            }
                            recentReceiptRow(record)
                        }
                    }
                }
            }
        }
    }

    private func recentReceiptRow(_ record: RecentReceiptRecord) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(statusColor(for: record.status))
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(record.destinationName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)

                    StatusPill(
                        text: statusText(for: record),
                        color: statusColor(for: record.status)
                    )
                }

                if case let .published(remoteURL) = record.status, let remoteURL {
                    Button {
                        controller.openReceiptURL(remoteURL)
                    } label: {
                        HStack(spacing: 4) {
                            Text(remoteURL.isFileURL ? remoteURL.lastPathComponent : remoteURL.absoluteString)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help(remoteURL.path)
                }
            }

            Spacer()

            Text(Self.timeFormatter.string(from: record.finishedAt))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Helpers

    private func statusText(for record: RecentReceiptRecord) -> String {
        switch record.status {
        case let .published(remoteURL):
            if let detail = record.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                return detail
            }
            if let remoteURL, remoteURL.isFileURL {
                return "已写入"
            }
            return "已发送"
        case let .handedOff(message):
            return message
        case let .warning(message):
            return message
        }
    }

    private func statusColor(for status: PublishStatus) -> Color {
        switch status {
        case .published:
            return .green
        case .handedOff:
            return .accentColor
        case .warning:
            return .orange
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
