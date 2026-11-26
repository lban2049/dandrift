import Foundation
import QuickRouteCore
import Security
import Testing

/// 线程安全的内存 KeychainBackend 测试替身，用于统计底层访问次数、预置旧记录及注入系统授权错误。
private final class MockKeychainBackend: KeychainBackend, @unchecked Sendable {
    struct Key: Hashable {
        let service: String
        let account: String
    }

    private let lock = NSLock()
    private var storage: [Key: Data] = [:]
    private(set) var loadCalls: [Key] = []
    private(set) var saveCalls: [Key] = []
    private(set) var deleteCalls: [Key] = []

    var loadErrorHandler: (@Sendable (String, String) -> KeychainStoreError?)?
    var saveErrorHandler: (@Sendable (String, String) -> KeychainStoreError?)?
    var deleteErrorHandler: (@Sendable (String, String) -> KeychainStoreError?)?

    init(initialItems: [(service: String, account: String, data: Data)] = []) {
        for item in initialItems {
            storage[Key(service: item.service, account: item.account)] = item.data
        }
    }

    func loadData(service: String, account: String) throws -> Data? {
        try lock.withLock {
            let key = Key(service: service, account: account)
            loadCalls.append(key)
            if let error = loadErrorHandler?(service, account) {
                throw error
            }
            return storage[key]
        }
    }

    func saveData(_ data: Data, service: String, account: String) throws {
        try lock.withLock {
            let key = Key(service: service, account: account)
            saveCalls.append(key)
            if let error = saveErrorHandler?(service, account) {
                throw error
            }
            storage[key] = data
        }
    }

    func deleteData(service: String, account: String) throws {
        try lock.withLock {
            let key = Key(service: service, account: account)
            deleteCalls.append(key)
            if let error = deleteErrorHandler?(service, account) {
                throw error
            }
            storage.removeValue(forKey: key)
        }
    }

    func storedData(service: String, account: String) -> Data? {
        lock.withLock {
            storage[Key(service: service, account: account)]
        }
    }

    func allAccounts(forService service: String) -> Set<String> {
        lock.withLock {
            Set(storage.keys.filter { $0.service == service }.map(\.account))
        }
    }

    func resetCallCounts() {
        lock.withLock {
            loadCalls.removeAll()
            saveCalls.removeAll()
            deleteCalls.removeAll()
        }
    }
}

@Suite("KeychainStore and ConfigStore Security Isolation Tests")
struct KeychainStoreTests {
    // MARK: - InMemoryKeychainStore CRUD contract

    @Test("InMemoryKeychainStore supports set, get, overwrite, and delete")
    func inMemoryKeychainCRUD() throws {
        let keychain = InMemoryKeychainStore()

        #expect(try keychain.get(forKey: "quickroute.test.key") == nil)

        try keychain.set("test-secret-alpha", forKey: "quickroute.test.key")
        #expect(try keychain.get(forKey: "quickroute.test.key") == "test-secret-alpha")

        try keychain.set("test-secret-beta", forKey: "quickroute.test.key")
        #expect(try keychain.get(forKey: "quickroute.test.key") == "test-secret-beta")

        try keychain.delete(forKey: "quickroute.test.key")
        #expect(try keychain.get(forKey: "quickroute.test.key") == nil)

        // Deleting non-existent key should be idempotent
        try keychain.delete(forKey: "quickroute.test.nonexistent")
    }

    // MARK: - TC-STORE-05: Keychain secret isolation in ConfigStore

    @Test("TC-STORE-05: Strips secret header values from config.json and stores them in KeychainStoring")
    func configStoreRedactsSecretHeadersToKeychain() async throws {
        let tempDir = try TestTempDirectory(prefix: "config-store-05")
        defer { tempDir.cleanup() }

        let keychain = InMemoryKeychainStore()
        let configStore = ConfigStore(directoryURL: tempDir.url, keychain: keychain)

        let secretToken = "Bearer test-token-placeholder-999"
        let publicHeaderValue = "QuickRoute-Client/1.0"
        let explicitKeychainKey = "quickroute.webhook.cms.auth"

        let webhookDestination = DestinationConfig(
            kind: .customWebhook,
            name: "Example CMS",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 0,
            settings: .customWebhook(
                CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://api.example.com/api/v1/contents",
                    headers: [
                        CustomWebhookSettings.HeaderEntry(
                            key: "Authorization",
                            value: secretToken,
                            isSecret: true,
                            keychainKey: explicitKeychainKey
                        ),
                        CustomWebhookSettings.HeaderEntry(
                            key: "X-Api-Key",
                            value: "second-secret-placeholder",
                            isSecret: true,
                            keychainKey: nil
                        ),
                        CustomWebhookSettings.HeaderEntry(
                            key: "User-Agent",
                            value: publicHeaderValue,
                            isSecret: false,
                            keychainKey: nil
                        )
                    ]
                )
            )
        )

        var settings = AppSettings()
        settings.hasCompletedOnboarding = true

        let savedConfig = try await configStore.save(
            StoredConfiguration(settings: settings, destinations: [webhookDestination])
        )

        // Disk config.json must never contain plaintext secret values
        let rawJSON = try String(contentsOf: configStore.configFileURL, encoding: .utf8)
        #expect(!rawJSON.contains(secretToken))
        #expect(!rawJSON.contains("second-secret-placeholder"))
        #expect(rawJSON.contains(explicitKeychainKey))
        #expect(rawJSON.contains(publicHeaderValue))

        // Reload from fresh ConfigStore instance sharing the same KeychainStoring
        let reloadedStore = ConfigStore(directoryURL: tempDir.url, keychain: keychain)
        let loaded = try await reloadedStore.load()
        #expect(loaded == savedConfig)
        #expect(loaded.settings == settings)

        guard case let .customWebhook(loadedWebhook) = loaded.destinations.first?.settings else {
            Issue.record("Expected customWebhook settings")
            return
        }

        #expect(loadedWebhook.headers.count == 3)
        #expect(loadedWebhook.headers[0].value.isEmpty)
        #expect(loadedWebhook.headers[0].keychainKey == explicitKeychainKey)
        #expect(try await reloadedStore.resolveHeaderValue(loadedWebhook.headers[0]) == secretToken)

        let autoGeneratedKey = try #require(loadedWebhook.headers[1].keychainKey)
        #expect(!autoGeneratedKey.isEmpty)
        #expect(loadedWebhook.headers[1].value.isEmpty)
        #expect(try await reloadedStore.resolveHeaderValue(loadedWebhook.headers[1]) == "second-secret-placeholder")

        #expect(loadedWebhook.headers[2].value == publicHeaderValue)
        #expect(try await reloadedStore.resolveHeaderValue(loadedWebhook.headers[2]) == publicHeaderValue)
    }

    @Test("TC-R2-05: AppSettings decodes legacy JSON without mediaHosting and never stores R2 secrets in config.json")
    func appSettingsMediaHostingBackwardCompatibilityAndSecretIsolation() async throws {
        // Legacy AppSettings JSON missing mediaHosting
        let legacyJSON = """
        {
          "launchAtLogin": true,
          "rememberPrivateSelection": false,
          "resetPublicSelectionOnOpen": true,
          "cleanupTempMediaOnSuccess": true,
          "lastPrivateSelectedIDs": [],
          "lastPublicSelectedIDs": [],
          "hasCompletedOnboarding": true
        }
        """
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.launchAtLogin == true)
        #expect(decodedLegacy.rememberPrivateSelection == false)
        #expect(decodedLegacy.hasCompletedOnboarding == true)
        #expect(decodedLegacy.mediaHosting == MediaHostingSettings())
        #expect(decodedLegacy.mediaHosting.isEnabled == false)
        #expect(decodedLegacy.mediaHosting.region == "auto")

        // Save AppSettings with mediaHosting + store R2 credentials in Keychain
        let tempDir = try TestTempDirectory(prefix: "config-r2-05")
        defer { tempDir.cleanup() }
        let keychain = InMemoryKeychainStore()
        let configStore = ConfigStore(directoryURL: tempDir.url, keychain: keychain)

        let r2AccessKey = "test-r2-ak-never-in-json"
        let r2SecretKey = "test-r2-sk-never-in-json"
        var settings = AppSettings()
        settings.mediaHosting = MediaHostingSettings(
            isEnabled: true,
            endpointURL: "https://acc123.r2.cloudflarestorage.com",
            bucketName: "quickroute-bucket",
            publicBaseURL: "https://img.example.com",
            keyPrefix: "quickroute/",
            region: "auto"
        )
        try keychain.set(r2AccessKey, forKey: settings.mediaHosting.accessKeyIDKeychainKey)
        try keychain.set(r2SecretKey, forKey: settings.mediaHosting.secretAccessKeyKeychainKey)
        try await configStore.saveSettings(settings)

        let rawJSON = try String(contentsOf: configStore.configFileURL, encoding: .utf8)
        #expect(!rawJSON.contains(r2AccessKey))
        #expect(!rawJSON.contains(r2SecretKey))
        #expect(rawJSON.contains("https://img.example.com"))

        let reloadedSettings = try await configStore.loadSettings()
        #expect(reloadedSettings == settings)
    }

    // MARK: - TC-STORE-06..09: Single Vault Aggregation, Caching, Lazy Migration & Error Propagation

    @Test("TC-STORE-06: Aggregates multiple secrets into a single vault item isolated per service")
    func singleVaultAggregationAndServiceIsolation() throws {
        let backend = MockKeychainBackend()
        let devStore = KeychainStore(service: "com.quickroute.app.dev", backend: backend)
        let releaseStore = KeychainStore(service: "com.quickroute.app", backend: backend)

        try devStore.set("dev-flomo-webhook", forKey: "quickroute.flomo.webhook")
        try devStore.set("dev-buffer-key", forKey: "quickroute.x.buffer.api_key")
        try devStore.set("dev-r2-ak", forKey: "quickroute.media.r2.access_key_id")
        try releaseStore.set("release-flomo-webhook", forKey: "quickroute.flomo.webhook")

        #expect(backend.allAccounts(forService: "com.quickroute.app.dev") == [KeychainStore.defaultVaultAccount])
        #expect(backend.allAccounts(forService: "com.quickroute.app") == [KeychainStore.defaultVaultAccount])

        // Re-instantiating stores against same backend reads all keys cleanly from single vault
        let reopenedDev = KeychainStore(service: "com.quickroute.app.dev", backend: backend)
        let reopenedRelease = KeychainStore(service: "com.quickroute.app", backend: backend)
        #expect(try reopenedDev.get(forKey: "quickroute.flomo.webhook") == "dev-flomo-webhook")
        #expect(try reopenedDev.get(forKey: "quickroute.x.buffer.api_key") == "dev-buffer-key")
        #expect(try reopenedDev.get(forKey: "quickroute.media.r2.access_key_id") == "dev-r2-ak")
        #expect(try reopenedRelease.get(forKey: "quickroute.flomo.webhook") == "release-flomo-webhook")
    }

    @Test("TC-STORE-07: In-process cache prevents repeated backend reads and avoids redundant writes")
    func inProcessCacheHitsAndWriteSync() throws {
        let vaultJSON = Data(#"{"quickroute.flomo.webhook":"https://flomoapp.com/iwh/cached"}"#.utf8)
        let service = "com.quickroute.app.dev"
        let backend = MockKeychainBackend(initialItems: [
            (service: service, account: KeychainStore.defaultVaultAccount, data: vaultJSON)
        ])
        let store = KeychainStore(service: service, backend: backend)

        // Before first access, pure memory cache lookup must not hit backend
        #expect(store.cacheLookup(forKey: "quickroute.flomo.webhook") == .notCached)
        #expect(backend.loadCalls.isEmpty)

        // First read loads vault once
        #expect(try store.get(forKey: "quickroute.flomo.webhook") == "https://flomoapp.com/iwh/cached")
        #expect(backend.loadCalls.count == 1)

        // Subsequent reads & cache lookups hit memory only
        #expect(store.cacheLookup(forKey: "quickroute.flomo.webhook") == .hit("https://flomoapp.com/iwh/cached"))
        #expect(try store.get(forKey: "quickroute.flomo.webhook") == "https://flomoapp.com/iwh/cached")
        #expect(try store.get(forKey: "quickroute.flomo.webhook") == "https://flomoapp.com/iwh/cached")
        #expect(backend.loadCalls.count == 1)

        // First read of missing key checks legacy once, then caches negative lookup
        #expect(try store.get(forKey: "quickroute.missing.key") == nil)
        #expect(backend.loadCalls.count == 2)
        #expect(store.cacheLookup(forKey: "quickroute.missing.key") == .knownMissing)
        #expect(try store.get(forKey: "quickroute.missing.key") == nil)
        #expect(backend.loadCalls.count == 2)

        // Writing identical value skips redundant backend write
        backend.resetCallCounts()
        try store.set("https://flomoapp.com/iwh/cached", forKey: "quickroute.flomo.webhook")
        #expect(backend.saveCalls.isEmpty)

        // Writing new value updates cache & persists once
        try store.set("https://flomoapp.com/iwh/updated", forKey: "quickroute.flomo.webhook")
        #expect(backend.saveCalls.count == 1)
        #expect(store.cacheLookup(forKey: "quickroute.flomo.webhook") == .hit("https://flomoapp.com/iwh/updated"))

        // Deleting removes from cache & persists
        try store.delete(forKey: "quickroute.flomo.webhook")
        #expect(backend.saveCalls.count == 2)
        #expect(store.cacheLookup(forKey: "quickroute.flomo.webhook") == .knownMissing)
        #expect(try store.get(forKey: "quickroute.flomo.webhook") == nil)
    }

    @Test("TC-STORE-08: Lazily migrates legacy per-key items on demand without batch probing untouched keys")
    func lazyOnDemandLegacyMigration() throws {
        let service = "com.quickroute.app.dev"
        let backend = MockKeychainBackend(initialItems: [
            (service: service, account: "quickroute.flomo.webhook", data: Data("legacy-flomo".utf8)),
            (service: service, account: "quickroute.x.buffer.api_key", data: Data("legacy-buffer".utf8)),
            (service: service, account: "quickroute.x.typefully.api_key", data: Data("legacy-typefully".utf8))
        ])

        let store = KeychainStore(service: service, backend: backend)

        // Read only flomo -> must NOT read buffer or typefully legacy records
        let flomo = try store.get(forKey: "quickroute.flomo.webhook")
        #expect(flomo == "legacy-flomo")
        let loadedAccounts = Set(backend.loadCalls.map(\.account))
        #expect(loadedAccounts == [KeychainStore.defaultVaultAccount, "quickroute.flomo.webhook"])
        #expect(!loadedAccounts.contains("quickroute.x.buffer.api_key"))
        #expect(!loadedAccounts.contains("quickroute.x.typefully.api_key"))
        #expect(backend.storedData(service: service, account: "quickroute.flomo.webhook") == nil)

        // Read buffer next -> migrates buffer into the same vault
        #expect(try store.get(forKey: "quickroute.x.buffer.api_key") == "legacy-buffer")
        #expect(backend.storedData(service: service, account: "quickroute.x.buffer.api_key") == nil)

        // Delete typefully before ever reading it -> cleans legacy item so it never resurrects
        try store.delete(forKey: "quickroute.x.typefully.api_key")
        #expect(backend.storedData(service: service, account: "quickroute.x.typefully.api_key") == nil)

        // Fresh KeychainStore instance loads only 1 vault record to read migrated keys
        backend.resetCallCounts()
        let nextSession = KeychainStore(service: service, backend: backend)
        #expect(try nextSession.get(forKey: "quickroute.flomo.webhook") == "legacy-flomo")
        #expect(try nextSession.get(forKey: "quickroute.x.buffer.api_key") == "legacy-buffer")
        #expect(backend.loadCalls.map(\.account) == [KeychainStore.defaultVaultAccount])
        #expect(try nextSession.get(forKey: "quickroute.x.typefully.api_key") == nil)
    }

    @Test("TC-STORE-09: Propagates errSecUserCanceled and errSecAuthFailed without masking as nil or overwriting vault")
    func propagatesAuthorizationErrorsAndProtectsVault() throws {
        let service = "com.quickroute.app.dev"
        let vaultJSON = Data(#"{"quickroute.flomo.webhook":"existing-secret"}"#.utf8)
        let backend = MockKeychainBackend(initialItems: [
            (service: service, account: KeychainStore.defaultVaultAccount, data: vaultJSON)
        ])

        final class Flag: @unchecked Sendable {
            var errorToThrow: KeychainStoreError?
        }
        let flag = Flag()
        flag.errorToThrow = .unexpectedStatus(errSecUserCanceled)
        backend.loadErrorHandler = { _, _ in flag.errorToThrow }

        let store = KeychainStore(service: service, backend: backend)

        // 1) Read failure throws and readResult returns .failed (never .notFound)
        #expect(throws: KeychainStoreError.unexpectedStatus(errSecUserCanceled)) {
            _ = try store.get(forKey: "quickroute.flomo.webhook")
        }
        let canceledResult = store.readResult(forKey: "quickroute.flomo.webhook")
        #expect(canceledResult == .failed(.unexpectedStatus(errSecUserCanceled)))
        #expect(canceledResult.error?.isAuthorizationDenied == true)

        // 2) errSecAuthFailed is also surfaced as authorization denied
        flag.errorToThrow = .unexpectedStatus(errSecAuthFailed)
        let authFailedResult = store.readResult(forKey: "quickroute.flomo.webhook")
        #expect(authFailedResult == .failed(.unexpectedStatus(errSecAuthFailed)))
        #expect(authFailedResult.error?.isAuthorizationDenied == true)

        // 3) Attempting set while vault load fails must abort and never overwrite existing vault
        #expect(throws: KeychainStoreError.unexpectedStatus(errSecAuthFailed)) {
            try store.set("new-secret", forKey: "quickroute.x.buffer.api_key")
        }
        #expect(backend.saveCalls.isEmpty)
        #expect(backend.storedData(service: service, account: KeychainStore.defaultVaultAccount) == vaultJSON)

        // 4) Once authorization succeeds, retry loads existing vault cleanly
        flag.errorToThrow = nil
        #expect(store.readResult(forKey: "quickroute.flomo.webhook") == .found("existing-secret"))
        #expect(store.readResult(forKey: "quickroute.missing.key") == .notFound)
    }
}
