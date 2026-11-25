import AppKit
import AuthenticationServices
import CryptoKit
import Foundation
import QuickRouteAdapters
import QuickRouteCore

/// X OAuth 2.0 PKCE 授权会话错误。
enum XOAuthSessionError: Error, LocalizedError, Equatable, Sendable {
    case userCancelled
    case invalidCallbackURL
    case stateMismatch
    case missingAuthorizationCode
    case authorizationDenied(message: String)
    case sessionStartFailed

    var errorDescription: String? {
        switch self {
        case .userCancelled:
            return "已取消 X OAuth 授权。"
        case .invalidCallbackURL:
            return "X OAuth 回调地址格式无效。"
        case .stateMismatch:
            return "X OAuth 回调 state 校验失败，已中止授权。"
        case .missingAuthorizationCode:
            return "X OAuth 回调缺少授权码 (code)。"
        case let .authorizationDenied(message):
            return message
        case .sessionStartFailed:
            return "无法启动系统网页授权会话，请检查系统浏览器设置。"
        }
    }
}

/// 基于系统原生 `ASWebAuthenticationSession` 与 `XOAuthPKCE` 的 X OAuth 2.0 PKCE 授权控制器。
@MainActor
final class XOAuthSessionController: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var activeSession: ASWebAuthenticationSession?
    private weak var presentationWindow: NSWindow?

    /// 发起 X OAuth 2.0 PKCE 网页授权登录，校验 `state` 后换取 Token 并写入 `KeychainStoring`。
    func authorize(
        clientID: String,
        redirectURI: String,
        httpTransport: any HTTPTransport,
        keychain: any KeychainStoring,
        accessTokenKeychainKey: String = XOAuthPKCE.defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = XOAuthPKCE.defaultRefreshTokenKeychainKey,
        presentationWindow: NSWindow? = nil
    ) async throws -> XOAuthTokenResponse {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRedirect = redirectURI.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedClientID.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "X OAuth 2.0 Client ID 不能为空。")
        }
        guard let redirectComponents = URLComponents(string: trimmedRedirect),
              let callbackScheme = redirectComponents.scheme?.trimmingCharacters(in: .whitespacesAndNewlines),
              !callbackScheme.isEmpty
        else {
            throw AdapterError.invalidConfiguration(reason: "X OAuth 回调 URI 格式无效。")
        }

        let pkcePair = XOAuthPKCE.generatePair()
        let expectedState = Self.generateRandomState()
        let authorizationURL = try XOAuthPKCE.buildAuthorizationURL(
            clientID: trimmedClientID,
            redirectURI: trimmedRedirect,
            state: expectedState,
            codeChallenge: pkcePair.codeChallenge
        )

        activeSession?.cancel()
        activeSession = nil
        self.presentationWindow = presentationWindow

        defer {
            self.activeSession = nil
            self.presentationWindow = nil
        }

        let callbackURL = try await runWebAuthenticationSession(
            authorizationURL: authorizationURL,
            callbackScheme: callbackScheme
        )

        let code = try Self.validateAndExtractCode(from: callbackURL, expectedState: expectedState)

        return try await XOAuthPKCE.exchangeAuthorizationCode(
            code,
            clientID: trimmedClientID,
            redirectURI: trimmedRedirect,
            codeVerifier: pkcePair.codeVerifier,
            httpTransport: httpTransport,
            keychain: keychain,
            accessTokenKeychainKey: accessTokenKeychainKey,
            refreshTokenKeychainKey: refreshTokenKeychainKey
        )
    }

    /// 取消当前进行中的授权会话。
    func cancel() {
        activeSession?.cancel()
        activeSession = nil
        presentationWindow = nil
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let presentationWindow, presentationWindow.isVisible {
            return presentationWindow
        }
        if let keyWindow = NSApp.keyWindow {
            return keyWindow
        }
        if let mainWindow = NSApp.mainWindow {
            return mainWindow
        }
        if let visibleWindow = NSApp.windows.first(where: { $0.isVisible }) {
            return visibleWindow
        }
        return ASPresentationAnchor()
    }

    // MARK: - Private Helpers

    private func runWebAuthenticationSession(
        authorizationURL: URL,
        callbackScheme: String
    ) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let completionHandler: @Sendable (URL?, (any Error)?) -> Void = { callbackURL, error in
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == ASWebAuthenticationSessionError.errorDomain,
                       nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(throwing: XOAuthSessionError.userCancelled)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }

                guard let callbackURL else {
                    continuation.resume(throwing: XOAuthSessionError.invalidCallbackURL)
                    return
                }
                continuation.resume(returning: callbackURL)
            }

            let session: ASWebAuthenticationSession
            if #available(macOS 14.4, *) {
                session = ASWebAuthenticationSession(
                    url: authorizationURL,
                    callback: .customScheme(callbackScheme),
                    completionHandler: completionHandler
                )
            } else {
                session = ASWebAuthenticationSession(
                    url: authorizationURL,
                    callbackURLScheme: callbackScheme,
                    completionHandler: completionHandler
                )
            }

            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session

            if !session.start() {
                self.activeSession = nil
                continuation.resume(throwing: XOAuthSessionError.sessionStartFailed)
            }
        }
    }

    private static func validateAndExtractCode(from callbackURL: URL, expectedState: String) throws -> String {
        guard let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw XOAuthSessionError.invalidCallbackURL
        }
        let queryItems = components.queryItems ?? []

        if let errorCode = queryItems.first(where: { $0.name == "error" })?.value,
           !errorCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let description = queryItems.first(where: { $0.name == "error_description" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let message = (description?.isEmpty == false)
                ? "X 拒绝授权：\(description!)"
                : "X 拒绝授权（\(errorCode)）。"
            throw XOAuthSessionError.authorizationDenied(message: message)
        }

        let returnedState = queryItems.first(where: { $0.name == "state" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !returnedState.isEmpty, returnedState == expectedState else {
            throw XOAuthSessionError.stateMismatch
        }

        let code = queryItems.first(where: { $0.name == "code" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !code.isEmpty else {
            throw XOAuthSessionError.missingAuthorizationCode
        }
        return code
    }

    private static func generateRandomState() -> String {
        let key = SymmetricKey(size: .bits128)
        let data = key.withUnsafeBytes { Data($0) }
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
