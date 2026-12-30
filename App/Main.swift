import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { AppModel.shared.start() }
    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.stop() }
    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach { AppModel.shared.open($0) } }
}

@main struct DeskGlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        MenuBarExtra("DeskGlow", systemImage: "sun.max") { MenuView(model: AppModel.shared) }
            .menuBarExtraStyle(.window)
    }
}

@MainActor enum SettingsWindow {
    private static var window: NSWindow?
    static func show() {
        let w = window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        if window == nil {
            w.title = "DeskGlow Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(model: AppModel.shared))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
