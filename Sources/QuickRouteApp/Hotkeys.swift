import AppKit
@preconcurrency import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// 全局文字捕捉快捷键（默认 `Option+Space`）。
    static let textCapture = Self(
        "textCapture",
        default: Shortcut(.space, modifiers: [.option])
    )

    /// 全局截图捕捉快捷键（默认 `Option+Shift+S`）。
    static let screenshotCapture = Self(
        "screenshotCapture",
        default: Shortcut(.s, modifiers: [.option, .shift])
    )
}

/// 全局快捷键展示辅助工具。
enum HotkeyFormatter {
    /// 返回指定快捷键当前用户配置的可读展示文本（未设置时返回 `"未设置"`）。
    @MainActor
    static func displayText(for name: KeyboardShortcuts.Name) -> String {
        name.shortcut?.description ?? "未设置"
    }
}
