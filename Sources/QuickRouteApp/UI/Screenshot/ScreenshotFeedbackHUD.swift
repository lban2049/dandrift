import AppKit
import SwiftUI

/// 非抢占轻量桌面 HUD 提示条：用于在“仅复制到剪贴板”或“保存到本地”后提供即时视觉反馈而无需打开主发布浮窗。
@MainActor
final class ScreenshotFeedbackHUD {
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func show(message: String, systemImage: String = "checkmark.circle.fill", onScreenFrame: NSRect? = nil) {
        dismissTask?.cancel()
        panel?.orderOut(nil)

        let hudView = HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemGreen))
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, state: .active)
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )

        let hosting = NSHostingView(rootView: hudView)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        let targetScreen = Self.resolveScreen(matching: onScreenFrame)
        let visible = targetScreen.visibleFrame
        let originX = visible.midX - size.width / 2
        let originY = visible.minY + max(48, visible.height * 0.12)

        let hudPanel = NSPanel(
            contentRect: NSRect(origin: CGPoint(x: originX, y: originY), size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        hudPanel.level = .statusBar
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hudPanel.isOpaque = false
        hudPanel.backgroundColor = .clear
        hudPanel.hasShadow = true
        hudPanel.ignoresMouseEvents = true
        hudPanel.isReleasedWhenClosed = false
        hudPanel.alphaValue = 0
        hudPanel.contentView = hosting
        hudPanel.orderFrontRegardless()

        self.panel = hudPanel

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            hudPanel.animator().alphaValue = 1
        }

        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled, let self else { return }
            guard let activePanel = self.panel else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                activePanel.animator().alphaValue = 0
            } completionHandler: {
                Task { @MainActor [weak self, weak activePanel] in
                    activePanel?.orderOut(nil)
                    if self?.panel === activePanel {
                        self?.panel = nil
                    }
                }
            }
        }
    }

    private static func resolveScreen(matching frame: NSRect?) -> NSScreen {
        if let frame,
           let matched = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            return matched
        }
        let mouse = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return mouseScreen
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }
}
