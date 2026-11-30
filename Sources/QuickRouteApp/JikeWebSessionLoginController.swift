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
    /// 现代 macOS Safari User-Agent，避免即刻网页版因 `WKWebView` 默认 UA 缺少 `Version/x.y Safari/...` 而拦截为旧版浏览器。
    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Safari/605.1.15"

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
        await cancelAndCleanup()

        let dataStore = WKWebsiteDataStore.nonPersistent()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: Self.tokenCaptureUserScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = Self.safariUserAgent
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

        await cleanupSessionResources()

        do {
            try keychain.set(tokens.accessToken, forKey: accessTokenKeychainKey)
            if let refreshToken = tokens.refreshToken {
                try keychain.set(refreshToken, forKey: refreshTokenKeychainKey)
            }
        } catch {
            throw JikeWebSessionLoginError.failedToSaveCredentials(error.localizedDescription)
        }

        return tokens
    }

    /// 主动取消当前进行中的扫码登录会话并清理临时 WebView 数据。
    func cancel() {
        let continuation = activeContinuation
        activeContinuation = nil
        let detachedDataStore = detachSessionResourcesImmediately()
        continuation?.resume(throwing: JikeWebSessionLoginError.userCancelled)
        if let detachedDataStore {
            Task { @MainActor in
                let types = WKWebsiteDataStore.allWebsiteDataTypes()
                await detachedDataStore.removeData(ofTypes: types, modifiedSince: .distantPast)
            }
        }
    }

    private func cancelAndCleanup() async {
        let continuation = activeContinuation
        activeContinuation = nil
        let detachedDataStore = detachSessionResourcesImmediately()
        continuation?.resume(throwing: JikeWebSessionLoginError.userCancelled)
        if let detachedDataStore {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            await detachedDataStore.removeData(ofTypes: types, modifiedSince: .distantPast)
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow, closingWindow == loginWindow else {
            return
        }
        if let continuation = activeContinuation {
            activeContinuation = nil
            let detachedDataStore = detachSessionResourcesImmediately()
            continuation.resume(throwing: JikeWebSessionLoginError.userCancelled)
            if let detachedDataStore {
                Task { @MainActor in
                    let types = WKWebsiteDataStore.allWebsiteDataTypes()
                    await detachedDataStore.removeData(ofTypes: types, modifiedSince: .distantPast)
                }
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

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        statusLabel?.stringValue = "页面加载失败：\(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        statusLabel?.stringValue = "无法连接到即刻网页版：\(error.localizedDescription)"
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

        if let webView,
           let jsonString = try? await webView.evaluateJavaScript(Self.tokenExtractionScript) as? String,
           let data = jsonString.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            accessToken = JikeWebSessionTokenParser.cleanToken(dict["access"] as? String)
            refreshToken = JikeWebSessionTokenParser.cleanToken(dict["refresh"] as? String)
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

    /// 页面加载前注入的轻量捕获脚本：监听 `fetch` / `XMLHttpRequest` 请求头与响应头中的即刻会话 Token。
    private static let tokenCaptureUserScript = #"""
    (() => {
      if (window.__dandriftJikeHookInstalled) return;
      window.__dandriftJikeHookInstalled = true;
      const store = window.__dandriftJikeTokens || (window.__dandriftJikeTokens = { access: null, refresh: null });

      const recordHeader = (name, value) => {
        if (!name || typeof value !== 'string' || !value.trim()) return;
        const lower = String(name).toLowerCase();
        if (lower === 'x-jike-access-token') store.access = value;
        if (lower === 'x-jike-refresh-token') store.refresh = value;
      };

      const scanHeaders = (headers) => {
        if (!headers) return;
        try {
          if (typeof headers.forEach === 'function') {
            headers.forEach((v, k) => recordHeader(k, v));
          } else if (Array.isArray(headers)) {
            for (const pair of headers) {
              if (Array.isArray(pair) && pair.length >= 2) recordHeader(pair[0], pair[1]);
            }
          } else if (typeof headers === 'object') {
            for (const k of Object.keys(headers)) recordHeader(k, headers[k]);
          }
        } catch (_) {}
      };

      const scanObject = (obj, depth) => {
        if (!obj || typeof obj !== 'object' || depth > 4) return;
        for (const k of Object.keys(obj)) {
          const val = obj[k];
          const norm = k.toLowerCase().replace(/[-_]/g, '');
          if (typeof val === 'string' && val.trim()) {
            if (norm === 'xjikeaccesstoken' || norm === 'accesstoken') store.access = val;
            else if (norm === 'xjikerefreshtoken' || norm === 'refreshtoken') store.refresh = val;
          } else if (val && typeof val === 'object') {
            scanObject(val, depth + 1);
          }
        }
      };

      if (typeof window.fetch === 'function') {
        const origFetch = window.fetch.bind(window);
        window.fetch = function(input, init) {
          try {
            if (init && init.headers) scanHeaders(init.headers);
            if (input && typeof input === 'object' && input.headers) scanHeaders(input.headers);
          } catch (_) {}
          const promise = origFetch.apply(this, arguments);
          try {
            promise.then((res) => {
              try {
                if (res && res.headers) {
                  recordHeader('x-jike-access-token', res.headers.get('x-jike-access-token'));
                  recordHeader('x-jike-refresh-token', res.headers.get('x-jike-refresh-token'));
                }
                const url = (res && res.url) ? String(res.url) : '';
                if ((!store.access || !store.refresh) && url.includes('ruguoapp.com') && typeof res.clone === 'function') {
                  res.clone().json().then((body) => scanObject(body, 0)).catch(() => {});
                }
              } catch (_) {}
            }).catch(() => {});
          } catch (_) {}
          return promise;
        };
      }

      if (window.XMLHttpRequest && window.XMLHttpRequest.prototype) {
        const proto = window.XMLHttpRequest.prototype;
        const origSetHeader = proto.setRequestHeader;
        proto.setRequestHeader = function(name, value) {
          try { recordHeader(name, value); } catch (_) {}
          return origSetHeader.apply(this, arguments);
        };
        const origSend = proto.send;
        proto.send = function() {
          try {
            this.addEventListener('load', () => {
              try {
                recordHeader('x-jike-access-token', this.getResponseHeader('x-jike-access-token'));
                recordHeader('x-jike-refresh-token', this.getResponseHeader('x-jike-refresh-token'));
              } catch (_) {}
            });
          } catch (_) {}
          return origSend.apply(this, arguments);
        };
      }
    })();
    """#

    /// 从页面运行时拦截缓存、`localStorage` 与 `sessionStorage`（含嵌套 JSON）提取双 Token，返回 JSON 字符串。
    private static let tokenExtractionScript = #"""
    (() => {
      let access = null;
      let refresh = null;

      const assign = (kind, val) => {
        if (typeof val !== 'string') return;
        const trimmed = val.trim();
        if (!trimmed || trimmed === 'null' || trimmed === 'undefined') return;
        if (kind === 'access' && !access) access = trimmed;
        if (kind === 'refresh' && !refresh) refresh = trimmed;
      };

      const scanObject = (obj, depth) => {
        if (!obj || typeof obj !== 'object' || depth > 5) return;
        for (const k of Object.keys(obj)) {
          const val = obj[k];
          const norm = k.toLowerCase().replace(/[-_]/g, '');
          if (typeof val === 'string') {
            if (norm === 'xjikeaccesstoken' || norm === 'accesstoken') assign('access', val);
            else if (norm === 'xjikerefreshtoken' || norm === 'refreshtoken') assign('refresh', val);
          } else if (val && typeof val === 'object') {
            scanObject(val, depth + 1);
          }
        }
      };

      try {
        if (window.__dandriftJikeTokens) {
          assign('access', window.__dandriftJikeTokens.access);
          assign('refresh', window.__dandriftJikeTokens.refresh);
        }
      } catch (_) {}

      const scanStorage = (storage) => {
        if (!storage) return;
        try {
          assign('access', storage.getItem('x-jike-access-token'));
          assign('refresh', storage.getItem('x-jike-refresh-token'));
          if (access && refresh) return;
          for (let i = 0; i < storage.length; i++) {
            const key = storage.key(i);
            if (!key) continue;
            const raw = storage.getItem(key);
            if (typeof raw !== 'string' || !raw.trim()) continue;
            const norm = key.toLowerCase().replace(/[-_]/g, '');
            if (norm.includes('accesstoken')) assign('access', raw);
            else if (norm.includes('refreshtoken')) assign('refresh', raw);
            const t = raw.trim();
            if ((!access || !refresh) && t.startsWith('{') && t.endsWith('}')) {
              try {
                scanObject(JSON.parse(t), 0);
              } catch (_) {}
            }
            if (access && refresh) break;
          }
        } catch (_) {}
      };

      scanStorage(window.localStorage);
      if (!access || !refresh) scanStorage(window.sessionStorage);

      return JSON.stringify({ access: access || '', refresh: refresh || '' });
    })()
    """#

    /// 同步分离并释放当前会话的轮询、WebView 与窗口，返回待异步清理的 `WKWebsiteDataStore`。
    private func detachSessionResourcesImmediately() -> WKWebsiteDataStore? {
        pollingTask?.cancel()
        pollingTask = nil

        if let webView {
            webView.stopLoading()
            webView.navigationDelegate = nil
            self.webView = nil
        }

        let detachedDataStore = websiteDataStore
        self.websiteDataStore = nil

        if let window = loginWindow {
            self.loginWindow = nil
            window.delegate = nil
            window.orderOut(nil)
            window.close()
        }
        self.statusLabel = nil
        return detachedDataStore
    }

    private func cleanupSessionResources() async {
        if let detachedDataStore = detachSessionResourcesImmediately() {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            await detachedDataStore.removeData(ofTypes: types, modifiedSince: .distantPast)
        }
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
