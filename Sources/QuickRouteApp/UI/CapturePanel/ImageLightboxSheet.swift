import AppKit
import QuickRouteCore
import SwiftUI

/// `P3` 图片放大预览弹窗：支持查看原图细节、复制图片到剪贴板或移除该附件。
struct ImageLightboxSheet: View {
    let image: AttachmentImage
    let onCopyImage: (AttachmentImage) -> Void
    let onDeleteImage: (AttachmentImage) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(image.localURL.lastPathComponent)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(imageMetadataSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("关闭 (Esc)") {
                    onClose()
                }
                .keyboardShortcut(.escape, modifiers: [])
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider()

            Group {
                if let nsImage = NSImage(contentsOf: image.localURL) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 480, maxHeight: 320)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    ContentUnavailableView(
                        "无法加载图片",
                        systemImage: "photo.badge.exclamationmark",
                        description: Text("本地临时文件可能已被移除")
                    )
                    .frame(width: 360, height: 220)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 10) {
                Button(role: .destructive) {
                    onDeleteImage(image)
                    onClose()
                } label: {
                    Label("删除附件", systemImage: "trash")
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    onCopyImage(image)
                } label: {
                    Label("复制图片", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private var imageMetadataSummary: String {
        let byteCount = (try? FileManager.default.attributesOfItem(atPath: image.localURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
        return "\(image.mimeType) · \(sizeText)"
    }
}
