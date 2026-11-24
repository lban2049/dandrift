import AppKit
@preconcurrency import KeyboardShortcuts
import QuickRouteAdapters
import QuickRouteCapture
import QuickRouteCore
import SwiftUI

extension KeyboardShortcuts.Name {
    static let toggleTextCapture = Self("toggleTextCapture")
}

@main
struct QuickRouteApp: App {
    var body: some Scene {
        MenuBarExtra("QuickRoute", systemImage: "paperplane.fill") {
            Text("QuickRoute v\(QuickRouteCoreInfo.version)")
            Text("Modules: \(QuickRouteCaptureInfo.moduleName), \(QuickRouteAdaptersInfo.moduleName)")
                .font(.caption)
            Divider()
            Button("退出 QuickRoute") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
