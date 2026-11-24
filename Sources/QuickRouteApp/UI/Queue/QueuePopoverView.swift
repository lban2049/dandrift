import QuickRouteCore
import SwiftUI

/// `P4` 待重试与最近回执抽屉：上半区展示持久化 `PendingRetryItem` 列表，下半区展示内存态 `RecentReceiptRecord`。
struct QueuePopoverView: View {
    @Bindable var controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    pendingRetriesSection

                    Divider()

                    recentReceiptsSection
                }
                .padding(14)
            }
            .frame(maxHeight: 380)

            Divider()

            footerNotice
        }
        .frame(width: 390)
        .task {
            await controller.refreshRetryQueue()
        }
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.full")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            Text("待重试与最近回执")
                .font(.system(size: 13, weight: .semibold))

            if controller.displayPendingRetryCount > 0 {
                Text("\(controller.displayPendingRetryCount)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.orange.opacity(0.18))
                    .foregroundStyle(.orange)
                    .clipShape(Capsule())
            }

            Spacer()

            Button {
                Task {
                    await controller.refreshRetryQueue()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("刷新队列")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footerNotice: some View {
        HStack(spacing: 6) {
            Image(systemName: "memorychip")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text("仅本次运行内存保留，重启后清空")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Pending Retry Queue

    private var pendingRetriesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("待重试队列")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !controller.pendingRetryItems.isEmpty {
                    Text("\(controller.pendingRetryItems.count) 项")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            if controller.pendingRetryItems.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                    Text("暂无待重试项")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Text(previewText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !item.payload.images.isEmpty {
                    Label("\(item.payload.images.count)", systemImage: "photo")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(item.failedDestinations.enumerated()), id: \.offset) { _, failed in
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .padding(.top, 2)
                        Text("\(failed.destinationName)：\(failed.errorMessage)")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
            }

            HStack(spacing: 8) {
                Text(Self.timeFormatter.string(from: item.createdAt))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)

                if item.retryCount > 0 {
                    Text("已重试 \(item.retryCount) 次")
                        .font(.system(size: 10))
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
        .padding(10)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
        )
    }

    // MARK: - Recent Receipts (In-Memory)

    private var recentReceiptsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近回执")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !controller.recentReceipts.isEmpty {
                    Text("最多 10 条")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            if controller.recentReceipts.isEmpty {
                Text("本次运行暂无发送回执记录")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    ForEach(controller.recentReceipts) { record in
                        recentReceiptRow(record)
                    }
                }
            }
        }
    }

    private func recentReceiptRow(_ record: RecentReceiptRecord) -> some View {
        HStack(alignment: .center, spacing: 8) {
            statusIcon(for: record.status)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.destinationName)
                        .font(.system(size: 12, weight: .medium))
                    Text(statusText(for: record.status))
                        .font(.system(size: 11))
                        .foregroundStyle(statusColor(for: record.status))
                        .lineLimit(1)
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
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Helpers

    private func statusIcon(for status: PublishStatus) -> some View {
        switch status {
        case .published:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.green)
        case .handedOff:
            Image(systemName: "arrow.up.right.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
        }
    }

    private func statusText(for status: PublishStatus) -> String {
        switch status {
        case let .published(remoteURL):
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
