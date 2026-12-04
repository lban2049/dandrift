import Foundation
import QuickRouteCore
import Testing

@Suite("RuntimeEnvironment Isolation Tests")
struct RuntimeEnvironmentTests {
    @Test("Resolves development bundle identifier to .development environment")
    func resolvesDevelopmentBundleIdentifier() {
        let env = QuickRouteEnvironment.resolve(
            bundleIdentifier: "com.quickroute.app.dev",
            environment: [:]
        )

        #expect(env == .development)
        #expect(env.isDevelopment == true)
        #expect(env.displayName == "Dandrift Dev")
        #expect(env.bundleIdentifier == "com.quickroute.app.dev")
        #expect(env.applicationSupportDirectoryName == "QuickRoute-Dev")
        #expect(env.cachesDirectoryName == "QuickRoute-Dev")
        #expect(env.keychainService == "com.quickroute.app.dev")
    }

    @Test("Resolves release bundle identifier without override to .release environment")
    func resolvesReleaseBundleIdentifier() {
        let env = QuickRouteEnvironment.resolve(
            bundleIdentifier: "com.quickroute.app",
            environment: [:]
        )

        #expect(env == .release)
        #expect(env.isDevelopment == false)
        #expect(env.displayName == "Dandrift")
        #expect(env.bundleIdentifier == "com.quickroute.app")
        #expect(env.applicationSupportDirectoryName == "QuickRoute")
        #expect(env.cachesDirectoryName == "QuickRoute")
        #expect(env.keychainService == "com.quickroute.app")
    }

    @Test("Environment variable QUICKROUTE_ENV overrides bundle identifier")
    func environmentVariableOverridesBundleIdentifier() {
        #expect(
            QuickRouteEnvironment.resolve(
                bundleIdentifier: "com.quickroute.app",
                environment: ["QUICKROUTE_ENV": "dev"]
            ) == .development
        )
        #expect(
            QuickRouteEnvironment.resolve(
                bundleIdentifier: "com.quickroute.app",
                environment: ["QUICKROUTE_ENV": "development"]
            ) == .development
        )
        #expect(
            QuickRouteEnvironment.resolve(
                bundleIdentifier: "com.quickroute.app.dev",
                environment: ["QUICKROUTE_ENV": "release"]
            ) == .release
        )
        #expect(
            QuickRouteEnvironment.resolve(
                bundleIdentifier: "com.quickroute.app.dev",
                environment: ["QUICKROUTE_ENV": "prod"]
            ) == .release
        )
    }

    @Test("Bare executable without bundle identifier defaults to .development")
    func bareExecutableDefaultsToDevelopment() {
        #expect(
            QuickRouteEnvironment.resolve(
                bundleIdentifier: nil,
                environment: [:]
            ) == .development
        )
        #expect(
            QuickRouteEnvironment.resolve(
                bundleIdentifier: "",
                environment: [:]
            ) == .development
        )
        #expect(
            QuickRouteEnvironment.resolve(
                bundleIdentifier: "com.apple.dt.xctest.tool",
                environment: [:]
            ) == .development
        )
    }

    @Test("Development and release directory URLs are completely isolated and non-overlapping")
    func directoryURLsDoNotOverlap() {
        let baseAppSupport = URL(fileURLWithPath: "/tmp/quickroute-env-test/ApplicationSupport", isDirectory: true)
        let baseCaches = URL(fileURLWithPath: "/tmp/quickroute-env-test/Caches", isDirectory: true)

        let devSupport = QuickRouteEnvironment.development.applicationSupportDirectoryURL(baseAppSupportURL: baseAppSupport)
        let relSupport = QuickRouteEnvironment.release.applicationSupportDirectoryURL(baseAppSupportURL: baseAppSupport)
        #expect(devSupport != relSupport)
        #expect(devSupport.lastPathComponent == "QuickRoute-Dev")
        #expect(relSupport.lastPathComponent == "QuickRoute")

        let devCaches = QuickRouteEnvironment.development.cachesDirectoryURL(baseCachesURL: baseCaches)
        let relCaches = QuickRouteEnvironment.release.cachesDirectoryURL(baseCachesURL: baseCaches)
        #expect(devCaches != relCaches)
        #expect(devCaches.lastPathComponent == "QuickRoute-Dev")
        #expect(relCaches.lastPathComponent == "QuickRoute")

        let devTmpMedia = QuickRouteEnvironment.development.tmpMediaDirectoryURL(baseCachesURL: baseCaches)
        let relTmpMedia = QuickRouteEnvironment.release.tmpMediaDirectoryURL(baseCachesURL: baseCaches)
        #expect(devTmpMedia != relTmpMedia)
        #expect(devTmpMedia.path == "/tmp/quickroute-env-test/Caches/QuickRoute-Dev/tmp-media")
        #expect(relTmpMedia.path == "/tmp/quickroute-env-test/Caches/QuickRoute/tmp-media")

        let devRetryMedia = QuickRouteEnvironment.development.retryMediaDirectoryURL(baseAppSupportURL: baseAppSupport)
        let relRetryMedia = QuickRouteEnvironment.release.retryMediaDirectoryURL(baseAppSupportURL: baseAppSupport)
        #expect(devRetryMedia != relRetryMedia)
        #expect(devRetryMedia.path == "/tmp/quickroute-env-test/ApplicationSupport/QuickRoute-Dev/retry-media")
        #expect(relRetryMedia.path == "/tmp/quickroute-env-test/ApplicationSupport/QuickRoute/retry-media")

        let devSocket = QuickRouteEnvironment.development.agentSocketURL(baseAppSupportURL: baseAppSupport)
        let relSocket = QuickRouteEnvironment.release.agentSocketURL(baseAppSupportURL: baseAppSupport)
        #expect(devSocket != relSocket)
        #expect(devSocket.path == "/tmp/quickroute-env-test/ApplicationSupport/QuickRoute-Dev/agent.sock")
        #expect(relSocket.path == "/tmp/quickroute-env-test/ApplicationSupport/QuickRoute/agent.sock")
    }

    @Test("Packaging scripts keep dev builds out of Spotlight and prevent duplicate release bundles")
    func packagingScriptsPreventDuplicateAppIcons() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let buildScript = try String(
            contentsOf: repoRoot.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let installScript = try String(
            contentsOf: repoRoot.appendingPathComponent("scripts/install-app.sh"),
            encoding: .utf8
        )

        // Dev builds must live under a .noindex directory with a build/Dandrift-Dev.app symlink
        // and must not register with LaunchServices by default.
        #expect(buildScript.contains("build/dev.noindex"))
        #expect(buildScript.contains("SKIP_LSREGISTER"))
        #expect(buildScript.contains("\"${APP_ENV}\" == \"release\""))

        // Release installer must stage into a temporary directory with SKIP_LSREGISTER=1,
        // clean up legacy intermediate bundles under build/, and only lsregister DEST_APP.
        #expect(installScript.contains("mktemp -d"))
        #expect(installScript.contains("SKIP_LSREGISTER=1"))
        #expect(installScript.contains("OUTPUT_DIR=\"${STAGE_DIR}\""))
        #expect(installScript.contains("Dandrift.app"))
        #expect(installScript.contains("QuickRoute.app"))
        #expect(installScript.contains("QuickRoute-Dev.app"))
        #expect(installScript.contains("\"${LSREGISTER}\" -f \"${DEST_APP}\""))
    }

    @Test("TC-ENV-03: DMG packaging script stages isolated release build and writes dmg + sha256 without touching Applications")
    func dmgPackagingScriptStagesIsolatedReleaseBuild() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let dmgScript = try String(
            contentsOf: repoRoot.appendingPathComponent("scripts/package-dmg.sh"),
            encoding: .utf8
        )

        #expect(dmgScript.contains("mktemp -d"))
        #expect(dmgScript.contains("APP_ENV=release"))
        #expect(dmgScript.contains("BUILD_CONFIG=release"))
        #expect(dmgScript.contains("SKIP_LSREGISTER=1"))
        #expect(dmgScript.contains("OUTPUT_DIR="))
        #expect(dmgScript.contains("ln -s /Applications"))
        #expect(dmgScript.contains("hdiutil create"))
        #expect(dmgScript.contains("shasum -a 256"))
    }
}
