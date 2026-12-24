import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings.shared
    private let keepAwake = KeepAwakeController()
    private let mouse = MouseController()
    private var monitor: Monitor!
    private var displays: DisplayManager!
    private var statusBar: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor = Monitor(settings: settings)
        displays = DisplayManager(settings: settings)
        statusBar = StatusBarController(monitor: monitor, displays: displays, settings: settings,
                                        keepAwake: keepAwake, mouse: mouse)
        displays.start()
        monitor.start()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        mouse.refresh()
    }

    // 休眠前清掉滚动余量和按住的侧键。唤醒后按原设置恢复，不弹出授权提示。
    @objc private func willSleep(_ notification: Notification) { mouse.stop() }
    @objc private func didWake(_ notification: Notification) { mouse.refresh() }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        mouse.stop()
        keepAwake.setEnabled(false)
        displays?.prepareForQuit()
    }
}
