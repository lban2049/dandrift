import QuickRouteAdapters
import QuickRouteCapture
import QuickRouteCore
import Testing

@Suite("QuickRoute Smoke Tests")
struct QuickRouteSmokeTests {
    @Test("Core module metadata is accessible")
    func coreModuleAccessible() {
        #expect(QuickRouteCoreInfo.moduleName == "QuickRouteCore")
        #expect(QuickRouteCoreInfo.version == "0.1.1")
    }

    @Test("Capture module links Core module")
    func captureModuleAccessible() {
        #expect(QuickRouteCaptureInfo.moduleName == "QuickRouteCapture")
        #expect(QuickRouteCaptureInfo.coreModuleName == "QuickRouteCore")
    }

    @Test("Adapters module links Core module")
    func adaptersModuleAccessible() {
        #expect(QuickRouteAdaptersInfo.moduleName == "QuickRouteAdapters")
        #expect(QuickRouteAdaptersInfo.coreModuleName == "QuickRouteCore")
    }
}
