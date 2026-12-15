import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // 无 Dock 图标、无主窗口
    withExtendedLifetime(delegate) {
        app.run()
    }
}
