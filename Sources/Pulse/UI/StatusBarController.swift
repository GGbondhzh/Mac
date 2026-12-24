import AppKit
import SwiftUI

/// 菜单栏的多份快照共用排好版的文本，数字等宽时无需重新布局按钮。
@MainActor
final class StatusTextView: NSView {
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private var line: CTLine?
    private var width: CGFloat = 0
    private lazy var icon = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Pulse")?
        .withSymbolConfiguration(.init(paletteColors: [.labelColor]))
    private lazy var awakeIcon = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "保持唤醒")?
        .withSymbolConfiguration(.init(paletteColors: [.labelColor]))
    private(set) var keepingAwake = false
    private let iconSpacing: CGFloat = 22

    func update(_ title: String, keepingAwake: Bool) -> CGFloat {
        self.keepingAwake = keepingAwake
        needsDisplay = true
        if title.isEmpty {
            line = nil
            return NSStatusBar.system.thickness
        }
        let text = NSAttributedString(string: title, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ])
        let line = CTLineCreateWithAttributedString(text)
        self.line = line
        width = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
        return width + 12 + (keepingAwake ? iconSpacing : 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        if keepingAwake || line == nil {
            let x = line == nil ? bounds.midX - 9 : 6
            let image = keepingAwake ? awakeIcon : icon
            image?.draw(in: NSRect(x: x, y: bounds.midY - 9, width: 18, height: 18))
        }
        guard let line, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: floor((bounds.width - width + (keepingAwake ? iconSpacing : 0)) / 2),
                                   y: floor((bounds.height - font.capHeight) / 2))
        NSColor.labelColor.setFill()
        CTLineDraw(line, ctx)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if #available(macOS 27, *) { return super.hitTest(point) }
        return nil // 旧版系统由父按钮接收点击。
    }
}

/// 菜单栏图标 + 弹出面板。菜单栏文字用 AppKit 直接绘制（比 SwiftUI 更省）。
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let textView = StatusTextView()
    private let monitor: Monitor
    private let displays: DisplayManager
    private let settings: Settings
    private let keepAwake: KeepAwakeController
    private let mouse: MouseController
    private var lastTitle: String?
    private var refresh = MenuRefresh()
    private var lastSnapshot = Snapshot()
    private var settingsObserver: NSObjectProtocol?

    // 只看菜单栏时不创建 SwiftUI 视图树。首次打开后保留选中的页面和操作状态。
    private lazy var popover: NSPopover = {
        let hosting = NSHostingController(rootView: PanelView(
            monitor: monitor, displays: displays, keepAwake: keepAwake, mouse: mouse, uninstaller: Uninstaller(),
            updater: Updater(), settings: settings, ui: PanelUIState()
        ))
        hosting.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.delegate = self
        return popover
    }()

    init(monitor: Monitor, displays: DisplayManager, settings: Settings, keepAwake: KeepAwakeController,
         mouse: MouseController) {
        self.monitor = monitor
        self.displays = displays
        self.settings = settings
        self.keepAwake = keepAwake
        self.mouse = mouse
        super.init()

        if #available(macOS 27, *) {
            textView.frame = NSRect(x: 0, y: 0, width: 24, height: NSStatusBar.system.thickness)
            item.view = textView
            item.target = self
            item.action = #selector(togglePopover(_:))
        } else if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
            textView.autoresizingMask = [.width, .height]
            textView.frame = button.bounds
            button.addSubview(textView)
        }

        monitor.onUpdate = { [weak self] snap in self?.render(snap) }
        keepAwake.onActivityChanged = { [weak self] in
            guard let self else { return }
            self.render(self.lastSnapshot, immediate: true)
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pulseSettingsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.render(self.lastSnapshot, immediate: true)
            }
        }
        render(Snapshot())
    }

    @objc private func togglePopover(_ sender: Any) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            if mouse.options.enabled { mouse.refresh() }
            monitor.panelVisible = true
            NSApp.activate()   // 让面板里的搜索框能接收键盘输入
            popover.show(relativeTo: textView.bounds, of: textView, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        monitor.panelVisible = false
    }

    private func render(_ s: Snapshot, immediate: Bool = false) {
        lastSnapshot = s
        let used = s.memory.map { Double($0.used) / Double(max($0.total, 1)) }
        let reading = MenuRefresh.Reading(cpu: settings.showCPU ? s.cpu : nil,
                                          memory: settings.showMemory ? used : nil,
                                          temperature: settings.showTemperature ? s.cpuTemp : nil)
        let coalesce = settings.coalesceMenuUpdates && !monitor.panelVisible && !immediate
            && !settings.showNetwork && !settings.showPower
        guard refresh.shouldDisplay(reading, coalesce: coalesce) else { return }
        var parts: [String] = []
        if settings.showCPU { parts.append("CPU \(Fmt.percent(s.cpu))") }
        if settings.showMemory { parts.append("MEM \(Fmt.percent(used))") }
        if settings.showNetwork {
            parts.append("↓\(Fmt.rate(s.netIn, compact: true)) ↑\(Fmt.rate(s.netOut, compact: true))")
        }
        if settings.showTemperature { parts.append(Fmt.temperature(s.cpuTemp)) }
        if settings.showPower { parts.append(s.power.map { String(format: "%.1fW", $0.total) } ?? "–W") }

        let title = parts.joined(separator: "  ")
        let awake = keepAwake.isActive
        guard title != lastTitle || awake != textView.keepingAwake else { return }
        let length = textView.update(title, keepingAwake: awake)
        if item.length != length {
            textView.setFrameSize(NSSize(width: length, height: NSStatusBar.system.thickness))
            item.length = length
        }
        let label = title.isEmpty ? "Pulse" : title
        (item.button as NSView? ?? textView).setAccessibilityLabel(awake ? "\(label)，保持唤醒已开启" : label)
        lastTitle = title
    }
}
