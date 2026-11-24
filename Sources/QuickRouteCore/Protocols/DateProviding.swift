import Foundation

/// 当前时间注入协议，便于单元测试中控制确定性时间戳。
public protocol DateProviding: Sendable {
    /// 返回当前时刻。
    var now: Date { get }
}

/// 使用系统当前时间的默认 `DateProviding` 实现。
public struct SystemDateProvider: DateProviding {
    /// 创建系统时间提供者。
    public init() {}

    /// 当前系统时间。
    public var now: Date {
        Date()
    }
}
