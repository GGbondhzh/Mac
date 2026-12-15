import AppKit
import SwiftUI

/// 菜单栏图标 + 弹出面板。菜单栏文字用 AppKit 直接绘制（比 SwiftUI 更省）。
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let monitor: Monitor
    private let settings: Settings
    private var lastTitle = ""
    private var lastSnapshot = Snapshot()
    private var settingsObserver: NSObjectProtocol?

    private let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private lazy var icon: NSImage? = {
        let image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "Pulse")
        image?.isTemplate = true
        return image
    }()

    init(monitor: Monitor, displays: DisplayManager, settings: Settings) {
        self.monitor = monitor
        self.settings = settings
        super.init()

        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }

        let hosting = NSHostingController(rootView: PanelView(monitor: monitor, displays: displays, uninstaller: Uninstaller(), updater: Updater(), settings: settings, ui: PanelUIState()))
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        monitor.onUpdate = { [weak self] snap in self?.render(snap) }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pulseSettingsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.render(self.lastSnapshot)
            }
        }
        render(Snapshot())
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            monitor.panelVisible = true
            NSApp.activate()   // 让面板里的搜索框能接收键盘输入
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        monitor.panelVisible = false
    }

    private func render(_ s: Snapshot) {
        lastSnapshot = s
        var parts: [String] = []
        if settings.showCPU { parts.append("CPU \(Fmt.percent(s.cpu))") }
        if settings.showMemory {
            let used = s.memory.map { Double($0.used) / Double(max($0.total, 1)) }
            parts.append("MEM \(Fmt.percent(used))")
        }
        if settings.showNetwork {
            parts.append("↓\(Fmt.rate(s.netIn, compact: true)) ↑\(Fmt.rate(s.netOut, compact: true))")
        }
        if settings.showTemperature { parts.append(Fmt.temperature(s.cpuTemp)) }
        if settings.showPower { parts.append(s.power.map { String(format: "%.1fW", $0.total) } ?? "–W") }

        let title = parts.joined(separator: "  ")
        guard title != lastTitle || item.button?.image == nil && title.isEmpty else { return }
        lastTitle = title
        guard let button = item.button else { return }
        if title.isEmpty {
            button.image = icon
            button.attributedTitle = NSAttributedString()
        } else {
            button.image = nil
            button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font])
        }
    }
}
