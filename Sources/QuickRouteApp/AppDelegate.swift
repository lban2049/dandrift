import AppKit

/// macOS 应用生命周期代理：配置纯菜单栏运行模式、初始化主控制器与处理 `quickroute://` URL 回调。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppController.shared.bootstrapIfNeeded()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        AppController.shared.handleIncomingURLs(urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppController.shared.prepareForTermination()
    }
}
