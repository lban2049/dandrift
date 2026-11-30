import Foundation
import QuickRouteCore
import Testing

@Suite("LaunchAtLoginState & System Sync Tests")
struct LaunchAtLoginStateTests {
    @Test("TC-LAUNCH-01: Enables and disables launch at login cleanly")
    @MainActor
    func enableAndDisableSuccess() {
        let mock = MockLaunchAtLoginManager(initialStatus: .notRegistered)
        let state = LaunchAtLoginState(manager: mock)

        #expect(state.status == .notRegistered)
        #expect(state.isToggleOn == false)
        #expect(state.persistedLaunchAtLoginFlag == false)
        #expect(state.statusBadgeText == "未开启")
        #expect(state.errorMessage == nil)

        let enabledResult = state.setEnabled(true)
        #expect(enabledResult == true)
        #expect(mock.registerCallCount == 1)
        #expect(state.status == .enabled)
        #expect(state.isToggleOn == true)
        #expect(state.persistedLaunchAtLoginFlag == true)
        #expect(state.requiresUserApproval == false)
        #expect(state.statusBadgeText == "已开启")
        #expect(state.guidanceMessage == nil)
        #expect(state.errorMessage == nil)

        let disabledResult = state.setEnabled(false)
        #expect(disabledResult == true)
        #expect(mock.unregisterCallCount == 1)
        #expect(state.status == .notRegistered)
        #expect(state.isToggleOn == false)
        #expect(state.persistedLaunchAtLoginFlag == false)
        #expect(state.statusBadgeText == "未开启")
        #expect(state.errorMessage == nil)
    }

    @Test("TC-LAUNCH-02: Handles requiresApproval guidance, opens System Settings, and supports unregistering")
    @MainActor
    func requiresApprovalFlow() {
        let mock = MockLaunchAtLoginManager(initialStatus: .notRegistered)
        mock.setRegisterHandler { status in
            status = .requiresApproval
            throw LaunchAtLoginError.launchDeniedByUser
        }
        let state = LaunchAtLoginState(manager: mock)

        let registerResult = state.setEnabled(true)
        #expect(registerResult == false)
        #expect(state.status == .requiresApproval)
        #expect(state.requiresUserApproval == true)
        #expect(state.isToggleOn == true)
        #expect(state.persistedLaunchAtLoginFlag == false)
        #expect(state.statusBadgeText == "需系统批准")
        #expect(state.guidanceMessage?.contains("登录项") == true)
        #expect(state.errorMessage == nil)

        let opened = state.openSystemSettingsLoginItems()
        #expect(opened == true)
        #expect(mock.openSystemSettingsCallCount == 1)
        #expect(state.errorMessage == nil)

        let unregisterResult = state.setEnabled(false)
        #expect(unregisterResult == true)
        #expect(mock.unregisterCallCount == 1)
        #expect(state.status == .notRegistered)
        #expect(state.requiresUserApproval == false)
        #expect(state.isToggleOn == false)
        #expect(state.guidanceMessage == nil)
    }

    @Test("TC-LAUNCH-03: Rolls back state on register/unregister errors and handles idempotent transitions")
    @MainActor
    func failureRollbackAndIdempotency() {
        let mock = MockLaunchAtLoginManager(initialStatus: .notRegistered)
        mock.setRegisterHandler { status in
            status = .notRegistered
            throw LaunchAtLoginError.registrationFailed(reason: "签名无效")
        }
        let state = LaunchAtLoginState(manager: mock)

        #expect(state.setEnabled(true) == false)
        #expect(state.status == .notRegistered)
        #expect(state.isToggleOn == false)
        #expect(state.errorMessage?.contains("签名无效") == true)

        // Idempotent enable when already enabled
        mock.setRegisterHandler(nil)
        mock.setStatus(.enabled)
        #expect(state.setEnabled(true) == true)
        #expect(state.status == .enabled)
        #expect(state.isToggleOn == true)
        #expect(state.errorMessage == nil)

        // Unregister failure rolls back to .enabled
        mock.setUnregisterHandler { status in
            status = .enabled
            throw LaunchAtLoginError.unregistrationFailed(reason: "IPC 超时")
        }
        #expect(state.setEnabled(false) == false)
        #expect(state.status == .enabled)
        #expect(state.isToggleOn == true)
        #expect(state.errorMessage?.contains("IPC 超时") == true)

        // Idempotent disable when externally already unregistered
        mock.setUnregisterHandler { status in
            status = .notRegistered
            throw LaunchAtLoginError.jobNotFound
        }
        #expect(state.setEnabled(false) == true)
        #expect(state.status == .notRegistered)
        #expect(state.isToggleOn == false)
        #expect(state.errorMessage == nil)
    }

    @Test("TC-LAUNCH-04: Refresh syncs external System Settings changes and clears stale errors")
    @MainActor
    func externalSystemChangeSync() {
        let mock = MockLaunchAtLoginManager(initialStatus: .requiresApproval)
        let state = LaunchAtLoginState(manager: mock)
        #expect(state.status == .requiresApproval)
        #expect(state.persistedLaunchAtLoginFlag == false)

        // User approves in System Settings externally
        mock.setStatus(.enabled)
        let refreshedEnabled = state.refresh()
        #expect(refreshedEnabled == .enabled)
        #expect(state.status == .enabled)
        #expect(state.isToggleOn == true)
        #expect(state.persistedLaunchAtLoginFlag == true)
        #expect(state.requiresUserApproval == false)

        // Simulate transient error, then external removal in System Settings
        mock.setUnregisterHandler { _ in
            throw LaunchAtLoginError.unregistrationFailed(reason: "模拟异常")
        }
        #expect(state.setEnabled(false) == false)
        #expect(state.errorMessage != nil)

        mock.setStatus(.notRegistered)
        let refreshedRemoved = state.refresh()
        #expect(refreshedRemoved == .notRegistered)
        #expect(state.isToggleOn == false)
        #expect(state.persistedLaunchAtLoginFlag == false)
        #expect(state.errorMessage == nil)
    }

    @Test("TC-LAUNCH-05: Degrades gracefully in non-.app bundle environment and .notFound status")
    @MainActor
    func nonAppBundleAndNotFoundDegradation() {
        #expect(
            LaunchAtLoginBundleSupport.isSupportedAppBundle(
                bundleURL: URL(fileURLWithPath: "/Applications/Dandrift.app"),
                bundleIdentifier: "com.quickroute.app"
            ) == true
        )
        #expect(
            LaunchAtLoginBundleSupport.isSupportedAppBundle(
                bundleURL: URL(fileURLWithPath: "/tmp/build/Dandrift-Dev.app"),
                bundleIdentifier: "com.quickroute.app.dev"
            ) == true
        )
        #expect(
            LaunchAtLoginBundleSupport.isSupportedAppBundle(
                bundleURL: URL(fileURLWithPath: "/tmp/.build/debug"),
                bundleIdentifier: nil
            ) == false
        )
        #expect(
            LaunchAtLoginBundleSupport.isSupportedAppBundle(
                bundleURL: URL(fileURLWithPath: "/Applications/Dandrift.app"),
                bundleIdentifier: "  "
            ) == false
        )

        let bareMock = MockLaunchAtLoginManager(
            isBundleEnvironmentSupported: false,
            initialStatus: .notFound
        )
        let bareState = LaunchAtLoginState(manager: bareMock)

        #expect(bareState.isBundleEnvironmentSupported == false)
        #expect(bareState.statusBadgeText == "非应用包环境")
        #expect(bareState.guidanceMessage?.contains(".app") == true)
        #expect(bareState.setEnabled(true) == false)
        #expect(bareMock.registerCallCount == 0)
        #expect(bareState.isToggleOn == false)
        #expect(bareState.errorMessage != nil)

        let bundleNotFoundMock = MockLaunchAtLoginManager(
            isBundleEnvironmentSupported: true,
            initialStatus: .notFound
        )
        bundleNotFoundMock.setRegisterHandler { status in
            status = .notFound
        }
        let bundleNotFoundState = LaunchAtLoginState(manager: bundleNotFoundMock)
        #expect(bundleNotFoundState.statusBadgeText == "不可用")
        #expect(bundleNotFoundState.guidanceMessage?.contains("notFound") == true)
        #expect(bundleNotFoundState.setEnabled(true) == false)
        #expect(bundleNotFoundState.isToggleOn == false)
        #expect(bundleNotFoundState.errorMessage != nil)
    }

    @Test("TC-LAUNCH-06: Reports failure when opening System Settings fails and syncs AppSettings with ConfigStore")
    @MainActor
    func openSystemSettingsFailureAndConfigSync() async throws {
        let tempDir = try TestTempDirectory(prefix: "quickroute-launch-sync")
        defer { tempDir.cleanup() }

        let configStore = ConfigStore(directoryURL: tempDir.url, keychain: InMemoryKeychainStore())
        var initialConfig = StoredConfiguration(
            settings: AppSettings(launchAtLogin: true),
            destinations: []
        )
        try await configStore.save(initialConfig)

        let mock = MockLaunchAtLoginManager(
            initialStatus: .notRegistered,
            openSettingsResult: false
        )
        let state = LaunchAtLoginState(manager: mock)

        #expect(state.openSystemSettingsLoginItems() == false)
        #expect(mock.openSystemSettingsCallCount == 1)
        #expect(state.errorMessage?.contains("系统设置") == true)

        // Sync drift: config.json says true, system says .notRegistered
        var loadedSettings = try await configStore.loadSettings()
        let changedFromRefresh = state.syncSettingsIfNeeded(&loadedSettings)
        #expect(changedFromRefresh == true)
        #expect(loadedSettings.launchAtLogin == false)
        try await configStore.saveSettings(loadedSettings)

        // Enable and sync back to ConfigStore
        #expect(state.setEnabled(true) == true)
        let changedAfterEnable = state.syncSettingsIfNeeded(&loadedSettings)
        #expect(changedAfterEnable == true)
        #expect(loadedSettings.launchAtLogin == true)
        try await configStore.saveSettings(loadedSettings)

        let persisted = try await configStore.loadSettings()
        #expect(persisted.launchAtLogin == true)
        initialConfig.settings.launchAtLogin = true
        #expect(persisted == initialConfig.settings)
    }
}
