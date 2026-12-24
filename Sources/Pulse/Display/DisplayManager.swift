import AppKit
import CoreGraphics
import IOKit
import Observation

extension Notification.Name {
    static let pulseDisplaysChanged = Notification.Name("PulseDisplaysChanged")
    /// 有显示器被移除：需要立即检查是否要恢复内建屏
    static let pulseDisplayRemoved = Notification.Name("PulseDisplayRemoved")
}

/// CoreGraphics 显示器重配置回调（C 函数指针，不能捕获上下文，用通知转发）
private func displayReconfigurationCallback(_ display: CGDirectDisplayID,
                                            _ flags: CGDisplayChangeSummaryFlags,
                                            _ userInfo: UnsafeMutableRawPointer?) {
    if flags.contains(.beginConfigurationFlag) { return }
    DisplayLog.write("reconfig display=\(display) flags=0x\(String(flags.rawValue, radix: 16)) \(DisplayManager.describe(display))")
    let removed = flags.contains(.removeFlag) || flags.contains(.disabledFlag)
    DispatchQueue.main.async {
        if removed {
            NotificationCenter.default.post(name: .pulseDisplayRemoved, object: nil)
        }
        NotificationCenter.default.post(name: .pulseDisplaysChanged, object: nil)
    }
}

/// 类似 BetterDisplay 的内建屏开关：通过 SkyLight 私有 API CGSConfigureDisplayEnabled
/// 把内建屏从显示配置中「断开」，外接屏成为唯一屏幕（不是调暗，是真正关闭）。
@MainActor
@Observable
final class DisplayManager {
    struct Display: Identifiable, Equatable {
        let id: CGDirectDisplayID
        let name: String
        let isBuiltin: Bool
        let isActive: Bool
        let isMain: Bool
    }

    private(set) var displays: [Display] = []
    private(set) var builtinID: CGDirectDisplayID?
    private(set) var builtinActive = true
    private(set) var externalCount = 0
    private(set) var lastError: String?
    private(set) var ddcAvailable = false

    var hasExternal: Bool { externalCount > 0 }
    var canControlBuiltin: Bool { configureEnabled != nil && builtinID != nil }

    @ObservationIgnored let ddc = DDCController()
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var automation = DisplayAutomation()
    @ObservationIgnored private var pendingRefresh: DispatchWorkItem?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var watchdog: DispatchSourceTimer?
    @ObservationIgnored private var napActivity: NSObjectProtocol?
    @ObservationIgnored private var restoreChecks: [DispatchWorkItem] = []

    private typealias ConfigureDisplayEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
    @ObservationIgnored private let configureEnabled: ConfigureDisplayEnabledFn? = {
        loadSymbol(Frameworks.coreGraphics, "CGSConfigureDisplayEnabled", as: ConfigureDisplayEnabledFn.self)
            ?? loadSymbol(Frameworks.skyLight, "SLSConfigureDisplayEnabled", as: ConfigureDisplayEnabledFn.self)
    }()

    /// 记录内建屏是否由本 App 关闭（崩溃后重启也能恢复）
    private var disabledByUs: Bool {
        get { defaults.bool(forKey: "builtinDisabledByPulse") }
        set { defaults.set(newValue, forKey: "builtinDisabledByPulse") }
    }

    init(settings: Settings) {
        self.settings = settings
        if let saved = defaults.object(forKey: "builtinDisplayID") as? NSNumber {
            builtinID = saved.uint32Value
        }
    }

    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .pulseDisplaysChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        })
        observers.append(center.addObserver(
            forName: .pulseEmergencyBuiltinOn, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                DisplayLog.write("emergency hotkey pressed")
                self?.setBuiltin(enabled: true)
            }
        })
        EmergencyHotKey.register()
        observers.append(center.addObserver(
            forName: .pulseDisplayRemoved, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRestoreChecks() }
        })
        // 仅显示器休眠时 Mac 仍会运行，也需要暂停看门狗。
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.powerChanged(name) }
            })
        }
        CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, nil)
        checkDisplays()
        updateWatchdog()
        refreshDDC()
    }

    // MARK: - 状态

    private func powerChanged(_ name: Notification.Name) {
        automation.powerChanged(name, builtinDisabled: disabledByUs, now: ProcessInfo.processInfo.systemUptime)
        DisplayLog.write("power=\(name.rawValue) asleep=\(automation.isAsleep) disabledByUs=\(disabledByUs)")
        if automation.isAsleep {
            pendingRefresh?.cancel()
            restoreChecks.forEach { $0.cancel() }
        }
        if automation.canCheckDisplays {
            scheduleRestoreChecks()
            scheduleRefresh()
        }
        updateWatchdog()
    }

    private func scheduleRefresh() {
        guard automation.canCheckDisplays else { return }
        pendingRefresh?.cancel()
        // 重配置会连续回调多次，合并后再处理；同时等待 NSScreen 更新
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.checkDisplays()
                self?.refreshDDC()
            }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private static func activeDisplays() -> Set<CGDirectDisplayID>? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return nil }
        return Set(ids.prefix(Int(count)))
    }

    /// 重配置、唤醒复查和看门狗共用同一套判断，查询失败不当成拔线。
    private func checkDisplays(watchdogTick: Bool = false) {
        guard automation.canCheckDisplays, let activeSet = Self.activeDisplays() else { return }
        let external = activeSet.filter { Self.isPhysicalExternal($0, builtinID: builtinID) }
        if watchdogTick, !external.isEmpty, let builtinID, !activeSet.contains(builtinID) { return }

        var online = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &online, &count) == .success else { return }
        var ids = Set(online.prefix(Int(count))).union(activeSet)
        if let id = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }), builtinID != id {
            builtinID = id
            defaults.set(NSNumber(value: id), forKey: "builtinDisplayID")
        }
        if let builtinID { ids.insert(builtinID) }

        let active = builtinID.map { activeSet.contains($0) } ?? false
        // 睡眠通知可能晚到。休眠中的屏幕仍然在线，但不在活动列表里。
        let externalAsleep = online.prefix(Int(count)).contains {
            CGDisplayIsAsleep($0) != 0 && Self.isPhysicalExternal($0, builtinID: builtinID)
        }
        let action = automation.evaluate(hasExternal: !external.isEmpty, builtinActive: active,
                                         externalAsleep: externalAsleep, autoDisable: settings.autoDisableBuiltin,
                                         now: ProcessInfo.processInfo.systemUptime)
        guard action != .wait else { return }

        builtinActive = active
        externalCount = external.count
        updateDisplays(ids: ids, activeSet: activeSet)
        guard let builtinID else { return }
        if builtinActive {
            disabledByUs = false
        } else if hasExternal, !disabledByUs, !Self.isLidClosed() {
            // 系统可能记住了上次的关屏配置，开盖时同样需要监控拔线。
            DisplayLog.write("builtin off with lid open and external connected; adopting as disabledByUs")
            disabledByUs = true
        }
        updateWatchdog()

        switch action {
        case .restore:
            // 合盖时等开盖再恢复，除非已没有任何活动屏幕。
            guard activeSet.isEmpty || !Self.isLidClosed() else { return }
            guard Self.activeDisplays() == activeSet else { return }
            DisplayLog.write("restore: active=\(activeSet.map { "\($0) \(Self.describe($0))" }) builtin=\(builtinID) disabledByUs=\(disabledByUs)")
            configureBuiltin(enabled: true)
        case .disable:
            configureBuiltin(enabled: false)
        case .unchanged, .wait:
            break
        }
    }

    private func updateDisplays(ids: Set<CGDirectDisplayID>, activeSet: Set<CGDirectDisplayID>) {
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[number.uint32Value] = screen.localizedName
            }
        }

        let mainID = CGMainDisplayID()
        var result: [Display] = []
        for id in ids.sorted() {
            let isBuiltin = CGDisplayIsBuiltin(id) != 0 || id == builtinID
            let name = names[id] ?? (isBuiltin ? "内建显示器" : "显示器 \(id)")
            result.append(Display(id: id, name: name, isBuiltin: isBuiltin,
                                  isActive: activeSet.contains(id), isMain: id == mainID))
        }
        result.sort { ($0.isBuiltin ? 0 : 1, $0.id) < ($1.isBuiltin ? 0 : 1, $1.id) }

        displays = result
    }

    // MARK: - 内建屏恢复兜底

    /// 真实的外接显示器。内建屏关闭时拔掉最后一块外接屏，macOS 会自动生成一块
    /// 虚拟（headless）屏幕并设为主屏，屏幕实际是黑的；它没有 EDID：
    /// 厂商号为 0 或 'unkn'，物理尺寸为 0。这种屏幕不算外接屏。
    nonisolated static func isPhysicalExternal(_ id: CGDirectDisplayID, builtinID: CGDirectDisplayID?) -> Bool {
        if id == builtinID || CGDisplayIsBuiltin(id) != 0 { return false }
        let vendor = CGDisplayVendorNumber(id)
        if vendor == 0 || vendor == 0x756E_6B6E || vendor == 0xFFFF_FFFF { return false }
        let size = CGDisplayScreenSize(id)
        return size.width > 0 && size.height > 0
    }

    nonisolated static func describe(_ id: CGDirectDisplayID) -> String {
        let size = CGDisplayScreenSize(id)
        return "builtin=\(CGDisplayIsBuiltin(id) != 0) vendor=0x\(String(CGDisplayVendorNumber(id), radix: 16)) model=0x\(String(CGDisplayModelNumber(id), radix: 16)) size=\(Int(size.width))x\(Int(size.height))mm"
    }

    /// 合盖状态（IOPMrootDomain 的 AppleClamshellState）
    static func isLidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString,
                                                    kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (value as? Bool) ?? false
    }

    /// 唤醒或拔线时显示配置可能还没稳定，立刻检查一次，再分几次复查。
    private func scheduleRestoreChecks() {
        guard automation.canCheckDisplays else { return }
        restoreChecks.forEach { $0.cancel() }
        restoreChecks = DisplayAutomation.checkDelays.map { delay in
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.checkDisplays()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    /// 内建屏被我们关闭期间，每 2 秒做一次轻量检查，屏幕休眠时暂停。
    /// 这样即使错过了重配置回调或恢复失败，也会自动重试。
    /// 同时阻止 App Nap 推迟这个定时器。
    private func updateWatchdog() {
        let needed = disabledByUs && !automation.isAsleep
        if needed, watchdog == nil {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.checkDisplays(watchdogTick: true)
                }
            }
            timer.resume()
            watchdog = timer
            napActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Pulse 监控外接显示器，以便及时恢复内建屏")
        } else if !needed, let timer = watchdog {
            timer.cancel()
            watchdog = nil
            if let napActivity { ProcessInfo.processInfo.endActivity(napActivity) }
            napActivity = nil
        }
    }

    /// 用户刚打开「自动关闭」开关时，若外接屏已连接则立即生效
    func applyAutomationNow() {
        if settings.autoDisableBuiltin, externalCount > 0, builtinActive {
            setBuiltin(enabled: false)
        }
    }

    func prepareForQuit() {
        if settings.restoreBuiltinOnQuit, disabledByUs, !builtinActive {
            setBuiltin(enabled: true)
        }
    }

    // MARK: - 控制

    @discardableResult
    func setBuiltin(enabled: Bool) -> Bool {
        if enabled { automation.userEnabledBuiltin() }
        return configureBuiltin(enabled: enabled)
    }

    @discardableResult
    private func configureBuiltin(enabled: Bool) -> Bool {
        lastError = nil
        defer {
            DisplayLog.write("setBuiltin(\(enabled)) builtin=\(builtinID.map(String.init) ?? "nil") ext=\(externalCount) error=\(lastError ?? "none")")
        }
        guard let configureEnabled else {
            lastError = "无法加载 CGSConfigureDisplayEnabled"
            return false
        }
        guard let builtinID else {
            lastError = "未找到内建显示器"
            return false
        }
        if !enabled {
            guard !automation.isAsleep, let active = Self.activeDisplays(),
                  active.contains(where: { Self.isPhysicalExternal($0, builtinID: builtinID) }) else {
                lastError = "没有外接显示器时不能关闭内建屏"
                return false
            }
        }

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else {
            lastError = "CGBeginDisplayConfiguration 失败"
            return false
        }
        let err = configureEnabled(config, builtinID, enabled)
        guard err == .success else {
            CGCancelDisplayConfiguration(config)
            lastError = "切换失败（CGError \(err.rawValue)）"
            return false
        }
        // forSession：注销/重启后自动恢复，避免永久黑屏
        let complete = CGCompleteDisplayConfiguration(config, .forSession)
        guard complete == .success else {
            lastError = "应用配置失败（CGError \(complete.rawValue)）"
            return false
        }
        disabledByUs = !enabled
        builtinActive = enabled
        updateWatchdog()
        scheduleRefresh()
        return true
    }

    // MARK: - DDC

    private func refreshDDC() {
        ddc.refresh { [weak self] available in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.ddcAvailable = available }
            }
        }
    }

    func setExternalBrightness(_ value: Double) {
        ddc.setBrightness(Int(value.rounded()))
    }
}
