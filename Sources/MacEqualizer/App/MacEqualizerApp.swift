import AppKit
import SwiftUI

@main
struct MacEqualizerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = EqualizerController()

    var body: some Scene {
        MenuBarExtra {
            EqualizerPanel()
                .environmentObject(controller)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    controller.shutdown()
                }
        } label: {
            Image(systemName: controller.isEnabled ? "slider.vertical.3" : "speaker.wave.2")
                .accessibilityLabel("Equalizer")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon (also set via LSUIElement in Info.plist).
        NSApp.setActivationPolicy(.accessory)
    }
}
