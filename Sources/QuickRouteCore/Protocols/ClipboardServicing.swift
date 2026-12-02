import Foundation

/// 系统剪贴板读写抽象协议，用于在无 UI/AppKit 环境下隔离 `NSPasteboard` 依赖。
public protocol ClipboardServicing: Sendable {
    /// 将纯文本写入剪贴板。
    func writeText(_ text: String) throws

    /// 将指定本地图片文件内容写入剪贴板。
    func writeImage(at url: URL) throws

    /// 将内存中的图片二进制数据（如 PNG）写入剪贴板。
    func writeImageData(_ data: Data) throws

    /// 按需同时将文本与可选首图写入剪贴板。
    func writeTextAndImage(text: String, imageURL: URL?) throws

    /// 读取当前剪贴板中的图片二进制数据列表。
    func readImages() -> [Data]
}
