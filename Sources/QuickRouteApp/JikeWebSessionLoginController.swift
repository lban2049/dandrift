import AppKit
import Foundation
import QuickRouteAdapters
import QuickRouteCore
import SwiftUI
@preconcurrency import WebKit

/// 即刻内置扫码登录会话错误。
enum JikeWebSessionLoginError: Error, LocalizedError, Equatable, Sendable {
    case userCancelled
    case failedToSaveCredentials(String)

    var errorDescription: String? {
        switch self {
        case .userCancelled:
            return "已取消即刻扫码登录。"
        case let .failedToSaveCredentials(reason):
            return "保存即刻登录凭据失败：\(reason)"
        }
    }
}

/// 扫码登录成功后提取的即刻会话凭据对。
struct JikeWebSessionTokens: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
}

/// 基于系统原生 `WKWebView` 与非持久 `WKWebsiteDataStore` 的即刻扫码登录控制器。
///
/// 在独立非持久会话中打开 `https://web.okjike.com` 供用户扫码登录，
/// 登录后自动从 `localStorage`（并兜底检查 `WKHTTPCookieStore`）提取 `x-jike-access-token` 与 `x-jike-refresh-token`，
/// 写入 `KeychainStoring` 后立即关闭登录窗口并清理临时浏览器数据。
@MainActor
final class JikeWebSessionLoginController: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private static let loginURL = JikeAdapter.webURL

    private var loginWindow: NSWindow?
    private var webView: WKWebView?
    private var websiteDataStore: WKWebsiteDataStore?
    private var pollingTask: Task<Void, Never>?
    private var activeContinuation: CheckedContinuation<JikeWebSessionTokens, Error>?
    private var statusLabel: NSTextField?

    /// 打开隔离 `WKWebView` 窗口等待用户扫码登录，并在提取到 Token 后写入 Keychain。
    func login(
        keychain: any KeychainStoring,
        accessTokenKeychainKey: String = JikeDestinationSettings.defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = JikeDestinationSettings.defaultRefreshTokenKeychainKey,
        presentationWindow: NSWindow? = nil
    ) async throws -> JikeWebSessionTokens {
        cancel()

        let dataStore = WKWebsiteDataStore.nonPersistent()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false

        let container = buildContainerView(webView: webView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "扫码登录即刻 · web.okjike.com"
        window.minSize = NSSize(width: 720, height: 540)
        window.contentView = container
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.level = .floating

        if let presentationWindow, presentationWindow.isVisible {
            let parentFrame = presentationWindow.frame
            let x = parentFrame.midX - window.frame.width / 2
            let y = parentFrame.midY - window.frame.height / 2
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }

        self.websiteDataStore = dataStore
        self.webView = webView
        self.loginWindow = window

        let tokens: JikeWebSessionTokens = try await withCheckedThrowingContinuation { continuation in
            self.activeContinuation = continuation

            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            webView.load(URLRequest(url: Self.loginURL))
            startTokenPolling()
        }

        do {
            try keychain.set(tokens.accessToken, forKey: accessTokenKeychainKey)
            if let refreshToken = tokens.refreshToken {
                try keychain.set(refreshToken, forKey: refreshTokenKeychainKey)
            }
        } catch {
            await cleanupSessionResources()
            throw JikeWebSessionLoginError.failedToSaveCredentials(error.localizedDescription)
        }

        await cleanupSessionResources()
        return tokens
    }

    /// 主动取消当前进行中的扫码登录会话并清理临时 WebView 数据。
    func cancel() {
        let continuation = activeContinuation
        activeContinuation = nil
        continuation?.resume(throwing: JikeWebSessionLoginError.userCancelled)
        Task { @MainActor in
            await cleanupSessionResources()
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow, closingWindow == loginWindow else {
            return
        }
        if let continuation = activeContinuation {
            activeContinuation = nil
            continuation.resume(throwing: JikeWebSessionLoginError.userCancelled)
            Task { @MainActor in
                await cleanupSessionResources()
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        statusLabel?.stringValue = "请使用即刻 App 扫描网页二维码登录，登录完成后将自动关闭窗口"
        Task { @MainActor [weak self] in
            await self?.checkForExtractedTokens(allowAccessWithoutRefresh: false)
        }
    }

    // MARK: - Private Polling & Extraction

    private func startTokenPolling() {
        pollingTask?.cancel()
        pollingTask = Task { @MainActor [weak self] in
            var ticksWithAccessOnly = 0
            while !Task.isCancelled {
                guard let self, self.activeContinuation != nil else {
                    return
                }
                let result = await self.extractCurrentTokens()
                if let access = result.accessToken {
                    if result.refreshToken != nil || ticksWithAccessOnly >= 2 {
                        self.completeLogin(with: JikeWebSessionTokens(
                            accessToken: access,
                            refreshToken: result.refreshToken
                        ))
                        return
                    }
                    ticksWithAccessOnly += 1
                } else {
                    ticksWithAccessOnly = 0
                }
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    private func checkForExtractedTokens(allowAccessWithoutRefresh: Bool) async {
        guard activeContinuation != nil else { return }
        let extracted = await extractCurrentTokens()
        if let access = extracted.accessToken,
           extracted.refreshToken != nil || allowAccessWithoutRefresh {
            completeLogin(with: JikeWebSessionTokens(
                accessToken: access,
                refreshToken: extracted.refreshToken
            ))
        }
    }

    private func completeLogin(with tokens: JikeWebSessionTokens) {
        pollingTask?.cancel()
        pollingTask = nil
        guard let continuation = activeContinuation else {
            return
        }
        activeContinuation = nil
        continuation.resume(returning: tokens)
    }

    private func extractCurrentTokens() async -> (accessToken: String?, refreshToken: String?) {
        var accessToken: String?
        var refreshToken: String?

        if let webView {
            let script = """
            (() => {
              try {
                return {
                  access: window.localStorage.getItem("x-jike-access-token"),
                  refresh: window.localStorage.getItem("x-jike-refresh-token")
                };
              } catch (e) {
                return { access: null, refresh: null };
              }
            })()
            """
            if let dict = try? await webView.evaluateJavaScript(script) as? [String: Any] {
                accessToken = JikeWebSessionTokenParser.cleanToken(dict["access"] as? String)
                refreshToken = JikeWebSessionTokenParser.cleanToken(dict["refresh"] as? String)
            }
        }

        // 兜底检查 WKHTTPCookieStore
        if (accessToken == nil || refreshToken == nil), let cookieStore = websiteDataStore?.httpCookieStore {
            let cookies = await cookieStore.allCookies()
            for cookie in cookies {
                let lowerName = cookie.name.lowercased()
                if accessToken == nil, lowerName == "x-jike-access-token" {
                    accessToken = JikeWebSessionTokenParser.cleanToken(cookie.value)
                } else if refreshToken == nil, lowerName == "x-jike-refresh-token" {
                    refreshToken = JikeWebSessionTokenParser.cleanToken(cookie.value)
                }
            }
        }

        return (accessToken, refreshToken)
    }

    private func cleanupSessionResources() async {
        pollingTask?.cancel()
        pollingTask = nil

        if let webView {
            webView.stopLoading()
            webView.navigationDelegate = nil
            self.webView = nil
        }

        if let dataStore = websiteDataStore {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            await dataStore.removeData(ofTypes: types, modifiedSince: .distantPast)
            self.websiteDataStore = nil
        }

        if let window = loginWindow {
            window.delegate = nil
            window.orderOut(nil)
            window.close()
            self.loginWindow = nil
        }
        self.statusLabel = nil
    }

    // MARK: - View Construction

    private func buildContainerView(webView: WKWebView) -> NSView {
        let root = NSView()

        let headerBar = NSView()
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: "正在加载即刻网页版（https://web.okjike.com）...")
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        self.statusLabel = label

        let cancelButton = NSButton(title: "取消", target: self, action: #selector(handleCancelClicked))
        cancelButton.bezelStyle = .rounded
        cancelButton.controlSize = .small
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        headerBar.addSubview(label)
        headerBar.addSubview(cancelButton)

        root.addSubview(headerBar)
        root.addSubview(divider)
        root.addSubview(webView)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: root.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 40),

            label.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cancelButton.leadingAnchor, constant: -12),

            cancelButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -14),
            cancelButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            divider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            webView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        return root
    }

    @objc
    private func handleCancelClicked() {
        cancel()
    }
}
