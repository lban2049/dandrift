import AppKit
import QuickRouteCore
import SwiftUI

/// `P1` 纯菜单栏常驻入口（`LSUIElement = true`，无 Dock 图标）。
@main
struct QuickRouteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var controller = AppController.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(controller: controller)
        } label: {
            if controller.environment.isDevelopment || controller.displayPendingRetryCount > 0 {
                HStack(spacing: 3) {
                    Image(nsImage: DandriftBrandIcon.menuBarImage())
                    if controller.environment.isDevelopment {
                        Text("DEV")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                    }
                    if controller.displayPendingRetryCount > 0 {
                        Text("\(controller.displayPendingRetryCount)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                }
                .accessibilityLabel(controller.environment.displayName)
            } else {
                Image(nsImage: DandriftBrandIcon.menuBarImage())
                    .accessibilityLabel(controller.environment.displayName)
            }
        }
        .menuBarExtraStyle(.window)
    }
}
