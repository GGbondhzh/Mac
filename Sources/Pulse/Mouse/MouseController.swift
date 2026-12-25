import AppKit
import ApplicationServices
import Observation

@MainActor
@Observable
final class MouseController {
    enum Status { case off, idle, needsPermission, running, failed }

    private(set) var status: Status = .off
    var options: MouseOptions {
        didSet {
            guard options != oldValue else { return }
            defaults.set(try? PropertyListEncoder().encode(options), forKey: Self.key)
            stopTimer()
            filter.cancelScroll()
            apply(prompt: oldValue.eventMask == 0 && options.eventMask != 0)
        }
    }

    private static let key = "mouseOptions"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let trusted: (Bool) -> Bool
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var activeMask: CGEventMask = 0
    @ObservationIgnored private var filter = MouseEventFilter()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var permissionCheck: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, trusted: @escaping (Bool) -> Bool = { prompt in
        guard prompt else { return AXIsProcessTrusted() }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }) {
        self.defaults = defaults
        self.trusted = trusted
        options = defaults.data(forKey: Self.key).flatMap {
            try? PropertyListDecoder().decode(MouseOptions.self, from: $0)
        } ?? MouseOptions()
    }

    deinit {
        timer?.invalidate()
        permissionCheck?.cancel()
        if let source { CFRunLoopSourceInvalidate(source) }
        if let tap { CFMachPortInvalidate(tap) }
    }

    /// 启动、从系统设置返回或手动重试时静默检查。
    func refresh() { apply(prompt: false) }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
            waitForPermission()
        }
    }

    private func waitForPermission() {
        // 授权窗口会关闭菜单栏面板。只在用户主动申请后短暂等待，不常驻轮询。
        permissionCheck?.cancel()
        permissionCheck = Task { [weak self] in
            for _ in 0..<60 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.status == .needsPermission else { return }
                if self.trusted(false) {
                    self.refresh()
                    return
                }
            }
        }
    }

    private func apply(prompt: Bool) {
        let mask = options.eventMask
        guard mask != 0 else {
            stop()
            status = options.enabled ? .idle : .off
            return
        }
        guard trusted(prompt) else {
            if tap != nil { stop() }
            status = .needsPermission
            if prompt { waitForPermission() }
            return
        }
        if let tap, mask == activeMask, CGEvent.tapIsEnabled(tap: tap) { return }

        stop()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: mouseCallback, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            status = .failed
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            status = .failed
            return
        }
        tap = port
        self.source = source
        activeMask = mask
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else {
            stop()
            status = .failed
            return
        }
        status = .running
    }

    func stop() {
        permissionCheck?.cancel()
        permissionCheck = nil
        stopTimer()
        filter = MouseEventFilter()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { CFRunLoopSourceInvalidate(source) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil
        activeMask = 0
        status = .off
    }

    fileprivate func consume(_ type: CGEventType, event: CGEvent, proxy: CGEventTapProxy) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout, let tap {
                stopTimer()
                filter = MouseEventFilter()
                CGEvent.tapEnable(tap: tap, enable: true)
                if CGEvent.tapIsEnabled(tap: tap) { return false }
            }
            stop()
            status = .failed
            return false
        }

        let consumed = filter.handle(event, options: options, at: ProcessInfo.processInfo.systemUptime) { output in
            // 让系统在分发给前台应用前处理调度中心和空间快捷键。tap 不监听键盘。
            if (output.type == .keyDown || output.type == .keyUp), output.flags.contains(.maskControl) {
                output.post(tap: .cghidEventTap)
            } else {
                output.tapPostEvent(proxy)
            }
        }
        if filter.isScrolling, timer == nil {
            let screen = NSScreen.screens.first { $0.frame.contains(event.unflippedLocation) }
            let fps = min(120, max(60, screen?.maximumFramesPerSecond ?? 60))
            let timer = Timer(timeInterval: 1 / Double(fps), repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sendFrame() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else if timer != nil, !filter.isScrolling {
            stopTimer()
        }
        return consumed
    }

    private func sendFrame() {
        filter.frame(at: ProcessInfo.processInfo.systemUptime)?.post(tap: .cgSessionEventTap)
        if !filter.isScrolling { stopTimer() }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

private func mouseCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                           _ context: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let context else { return .passUnretained(event) }
    // 仅将 tap 挂到主 RunLoop，确保事件、设置变更和清理串行执行。
    return MainActor.assumeIsolated {
        let mouse = Unmanaged<MouseController>.fromOpaque(context).takeUnretainedValue()
        return mouse.consume(type, event: event, proxy: proxy) ? nil : .passUnretained(event)
    }
}
