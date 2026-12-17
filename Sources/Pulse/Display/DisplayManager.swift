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
    @ObservationIgnored private var lastExternalCount = -1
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
        // 唤醒后显示器列表可能已变化（拔线时机器可能进入了睡眠）
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRestoreChecks() }
            })
        }
        CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, nil)
        refresh()
        evaluateAutomation()
        updateWatchdog()
        refreshDDC()
    }

    // MARK: - 状态

    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        // 重配置会连续回调多次，合并后再处理；同时等待 NSScreen 更新
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.refresh()
                self?.evaluateAutomation()
                self?.refreshDDC()
            }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func refresh() {
        let maxDisplays: UInt32 = 16
        var online = [CGDirectDisplayID](repeating: 0, count: Int(maxDisplays))
        var onlineCount: UInt32 = 0
        CGGetOnlineDisplayList(maxDisplays, &online, &onlineCount)
        var active = [CGDirectDisplayID](repeating: 0, count: Int(maxDisplays))
        var activeCount: UInt32 = 0
        CGGetActiveDisplayList(maxDisplays, &active, &activeCount)

        let activeSet = Set(active.prefix(Int(activeCount)))
        var ids = Set(online.prefix(Int(onlineCount))).union(activeSet)
        if let builtinID { ids.insert(builtinID) }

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
            if CGDisplayIsBuiltin(id) != 0, builtinID != id {
                builtinID = id
                defaults.set(NSNumber(value: id), forKey: "builtinDisplayID")
            }
            let name = names[id] ?? (isBuiltin ? "内建显示器" : "显示器 \(id)")
            result.append(Display(id: id, name: name, isBuiltin: isBuiltin,
                                  isActive: activeSet.contains(id), isMain: id == mainID))
        }
        result.sort { ($0.isBuiltin ? 0 : 1, $0.id) < ($1.isBuiltin ? 0 : 1, $1.id) }

        displays = result
        builtinActive = builtinID.map { activeSet.contains($0) } ?? false
        externalCount = activeSet.filter { Self.isPhysicalExternal($0, builtinID: builtinID) }.count
        if builtinActive {
            disabledByUs = false
        } else if externalCount > 0, !disabledByUs, builtinID != nil, !Self.isLidClosed() {
            // 开盖时内建屏被系统关掉了（通常是系统记住了之前 Pulse 关屏的配置）：
            // 也当作我们关的，这样拔线后一定会恢复
            DisplayLog.write("builtin off with lid open and external connected; adopting as disabledByUs")
            disabledByUs = true
        }
        updateWatchdog()
    }

    // MARK: - 自动化

    private func evaluateAutomation() {
        let ext = externalCount
        defer { lastExternalCount = ext }

        // 安全兜底：没有外接屏且内建屏处于关闭状态时，立即恢复内建屏
        if restoreBuiltinIfNeeded() { return }
        // 外接屏从无到有（或启动时已连接）时自动关闭内建屏
        if settings.autoDisableBuiltin, ext > 0, lastExternalCount <= 0, builtinActive {
            setBuiltin(enabled: false)
        }
    }

    // MARK: - 内建屏恢复兜底

    /// 直接查询 CoreGraphics（不用缓存的状态）：没有任何外接屏处于活动状态，
    /// 而内建屏是被我们关掉的（或此刻一块活动屏幕都没有），就重新打开内建屏。
    /// 返回 true 表示进行了恢复尝试。
    @discardableResult
    private func restoreBuiltinIfNeeded() -> Bool {
        guard let builtinID else { return false }
        var active = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &active, &count)
        let activeIDs = active.prefix(Int(count))
        let hasExternal = activeIDs.contains { Self.isPhysicalExternal($0, builtinID: builtinID) }
        if hasExternal { return false }
        let lidClosed = Self.isLidClosed()
        if activeIDs.contains(builtinID) { return false }
        // 开盖且没有真实外接屏：内建屏无论是谁关的都应该亮着。
        // 合盖时等开盖再恢复（看门狗会继续检查）
        guard !lidClosed || count == 0 else { return false }
        DisplayLog.write("restore: active=\(activeIDs.map { "\($0) \(Self.describe($0))" }) builtin=\(builtinID) disabledByUs=\(disabledByUs) lidClosed=\(lidClosed)")
        setBuiltin(enabled: true)
        return true
    }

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

    /// 显示器被移除后系统状态可能还没稳定：立刻检查一次，再分几次复查
    private func scheduleRestoreChecks() {
        restoreChecks.forEach { $0.cancel() }
        restoreChecks = [0, 0.3, 1, 2.5, 5].map { delay in
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.restoreBuiltinIfNeeded() { self.refresh() }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    /// 内建屏被我们关闭期间，每 2 秒做一次轻量检查（只读两个显示器列表），
    /// 这样即使错过了重配置回调或恢复失败，也会自动重试。
    /// 同时阻止 App Nap 推迟这个定时器。
    private func updateWatchdog() {
        let needed = disabledByUs
        if needed, watchdog == nil {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.restoreBuiltinIfNeeded() { self.refresh() }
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
        if !enabled, externalCount == 0 {
            lastError = "没有外接显示器时不能关闭内建屏"
            return false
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
