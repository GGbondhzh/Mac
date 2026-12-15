import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings.shared
    private var monitor: Monitor!
    private var displays: DisplayManager!
    private var statusBar: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor = Monitor(settings: settings)
        displays = DisplayManager(settings: settings)
        statusBar = StatusBarController(monitor: monitor, displays: displays, settings: settings)
        displays.start()
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        displays?.prepareForQuit()
    }
}
