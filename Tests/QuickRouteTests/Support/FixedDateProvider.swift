import Foundation
import QuickRouteCore

/// 确定性时间提供者，用于存储与防抖状态的单元测试。
final class FixedDateProvider: DateProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var currentDate: Date

    init(now: Date = Date(timeIntervalSince1970: 1_732_450_000)) {
        self.currentDate = now
    }

    var now: Date {
        lock.withLock {
            currentDate
        }
    }

    func set(_ date: Date) {
        lock.withLock {
            currentDate = date
        }
    }

    func advance(by interval: TimeInterval) {
        lock.withLock {
            currentDate = currentDate.addingTimeInterval(interval)
        }
    }
}
