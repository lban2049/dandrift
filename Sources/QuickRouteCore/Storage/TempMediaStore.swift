import Foundation

/// 管理临时截图文件与待重试媒体文件生命周期的 Actor。
///
/// - 临时截图与剪贴板导出图片默认保存在 `tmpDirectory`（`Caches/QuickRoute/tmp-media`）。
/// - 当发送产生失败项时，关联图片迁移至 `retryDirectory`（`Application Support/QuickRoute/retry-media`）以防止系统清理缓存误删。
/// - 删除文件前统一比对活跃引用集合，确保被多个待重试项或草稿共享的图片在最后一条引用移除后才会被清理。
public actor TempMediaStore {
    /// 默认临时媒体目录（`~/Library/Caches/QuickRoute/tmp-media`）。
    public static var defaultTmpDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
        return caches
            .appendingPathComponent("QuickRoute", isDirectory: true)
            .appendingPathComponent("tmp-media", isDirectory: true)
    }

    /// 默认待重试媒体保护目录（`~/Library/Application Support/QuickRoute/retry-media`）。
    public static var defaultRetryDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("QuickRoute", isDirectory: true)
            .appendingPathComponent("retry-media", isDirectory: true)
    }

    /// 临时截图存放目录。
    nonisolated public let tmpDirectory: URL

    /// 失败保护媒体存放目录。
    nonisolated public let retryDirectory: URL

    /// 创建媒体文件生命周期管理实例。
    /// - Parameters:
    ///   - tmpDirectory: 临时截图目录（单测应注入独立临时目录）。
    ///   - retryDirectory: 重试保护目录（单测应注入独立临时目录）。
    public init(
        tmpDirectory: URL = TempMediaStore.defaultTmpDirectory,
        retryDirectory: URL = TempMediaStore.defaultRetryDirectory
    ) {
        self.tmpDirectory = tmpDirectory
        self.retryDirectory = retryDirectory
    }

    /// 将内存中的图片数据写入 `tmpDirectory`，并返回生成的本地文件 URL。
    public func saveTemporaryImage(
        data: Data,
        fileExtension: String = "png",
        preferredFileName: String? = nil
    ) throws -> URL {
        try ensureDirectoryExists(tmpDirectory)

        let sanitizedExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let ext = sanitizedExt.isEmpty ? "png" : sanitizedExt
        let fileName: String
        if let preferredFileName, !preferredFileName.isEmpty {
            fileName = uniqueFileName(for: preferredFileName, in: tmpDirectory)
        } else {
            fileName = "\(UUID().uuidString).\(ext)"
        }

        let targetURL = tmpDirectory.appendingPathComponent(fileName, isDirectory: false)
        do {
            try data.write(to: targetURL, options: .atomic)
            return targetURL
        } catch {
            throw AdapterError.fileSystemError(reason: "写入临时图片失败：\(error.localizedDescription)")
        }
    }

    /// 将一批图片从临时目录迁移到 `retryDirectory`，返回 `[原路径: 迁移后路径]` 映射。
    public func moveToRetryStorage(_ imageURLs: [URL]) throws -> [URL: URL] {
        try ensureDirectoryExists(retryDirectory)
        let fileManager = FileManager.default
        let normalizedRetryDir = normalizeURL(retryDirectory)
        var mapping: [URL: URL] = [:]

        for sourceURL in imageURLs {
            if let existingTarget = mapping[sourceURL] {
                mapping[sourceURL] = existingTarget
                continue
            }

            let normalizedSource = normalizeURL(sourceURL)
            if normalizedSource.deletingLastPathComponent() == normalizedRetryDir {
                mapping[sourceURL] = sourceURL
                continue
            }

            let candidateInRetry = retryDirectory.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: false)
            if !fileManager.fileExists(atPath: sourceURL.path) {
                if fileManager.fileExists(atPath: candidateInRetry.path) {
                    mapping[sourceURL] = candidateInRetry
                    continue
                }
                throw AdapterError.fileSystemError(reason: "待迁移临时图片不存在：\(sourceURL.lastPathComponent)")
            }

            let destinationName = uniqueFileName(for: sourceURL.lastPathComponent, in: retryDirectory)
            let destinationURL = retryDirectory.appendingPathComponent(destinationName, isDirectory: false)

            do {
                try fileManager.moveItem(at: sourceURL, to: destinationURL)
                mapping[sourceURL] = destinationURL
            } catch {
                throw AdapterError.fileSystemError(reason: "迁移重试图片失败：\(error.localizedDescription)")
            }
        }

        return mapping
    }

    /// 迁移 `CapturePayload` 中的全部图片至 `retryDirectory`，并返回路径已更新的新载荷。
    public func movePayloadImagesToRetryStorage(_ payload: CapturePayload) throws -> CapturePayload {
        guard !payload.images.isEmpty else {
            return payload
        }

        let mapping = try moveToRetryStorage(payload.images.map(\.localURL))
        var updated = payload
        updated.images = payload.images.map { image in
            var copy = image
            if let newURL = mapping[image.localURL] {
                copy.localURL = newURL
            }
            return copy
        }
        return updated
    }

    /// 按“发送后清理”开关清理无引用的临时图片。
    ///
    /// 当 `cleanupEnabled == false` 时不删除任何文件；
    /// 当 `cleanupEnabled == true` 时，仅删除不在 `referencedURLs` 中的候选文件。
    public func cleanupTemporaryFiles(
        _ urls: [URL],
        referencedURLs: Set<URL>,
        cleanupEnabled: Bool
    ) throws {
        guard cleanupEnabled else {
            return
        }
        try cleanupMediaFiles(urls, referencedURLs: referencedURLs, cleanupEnabled: true)
    }

    /// 基于活跃引用集合安全删除不再被引用的媒体文件（支持 `tmp-media` 与 `retry-media`）。
    public func cleanupMediaFiles(
        _ urls: [URL],
        referencedURLs: Set<URL>,
        cleanupEnabled: Bool = true
    ) throws {
        guard cleanupEnabled else {
            return
        }

        let fileManager = FileManager.default
        let normalizedRefs = Set(referencedURLs.map(normalizeURL))
        var visited = Set<URL>()

        for url in urls {
            let normalized = normalizeURL(url)
            guard visited.insert(normalized).inserted else {
                continue
            }
            guard !normalizedRefs.contains(normalized) else {
                continue
            }
            guard fileManager.fileExists(atPath: url.path) else {
                continue
            }
            do {
                try fileManager.removeItem(at: url)
            } catch {
                throw AdapterError.fileSystemError(reason: "清理媒体文件失败：\(error.localizedDescription)")
            }
        }
    }

    private func ensureDirectoryExists(_ directory: URL) throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: directory.path) {
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw AdapterError.fileSystemError(reason: "创建媒体目录失败：\(error.localizedDescription)")
            }
        }
    }

    private func uniqueFileName(for preferred: String, in directory: URL) -> String {
        let fileManager = FileManager.default
        let candidate = directory.appendingPathComponent(preferred, isDirectory: false)
        if !fileManager.fileExists(atPath: candidate.path) {
            return preferred
        }

        let nsName = preferred as NSString
        let ext = nsName.pathExtension
        let stem = nsName.deletingPathExtension
        let suffix = UUID().uuidString.prefix(8)
        if ext.isEmpty {
            return "\(stem)-\(suffix)"
        }
        return "\(stem)-\(suffix).\(ext)"
    }

    private func normalizeURL(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }
}
