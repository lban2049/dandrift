import Foundation

/// 外部 URL / 浏览器打开抽象协议，用于在测试中隔离 `NSWorkspace.shared.open`。
public protocol WorkspaceOpening: Sendable {
    /// 尝试使用系统默认方式打开指定 URL。
    @discardableResult
    func open(_ url: URL) -> Bool
}
