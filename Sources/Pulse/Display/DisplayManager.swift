import AppKit
import CoreGraphics
import Observation

extension Notification.Name {
    static let pulseDisplaysChanged = Notification.Name("PulseDisplaysChanged")
}

/// CoreGraphics 显示器重配置回调（C 函数指针，不能捕获上下文，用通知转发）
private func displayReconfigurationCallback(_ display: CGDirectDisplayID,
                                            _ flags: CGDisplayChangeSummaryFlags,
                                            _ userInfo: UnsafeMutableRawPointer?) {
    if flags.contains(.beginConfigurationFlag) { return }
    DispatchQueue.main.async {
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
    @ObservationIgnored private var observer: NSObjectProtocol?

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
        observer = NotificationCenter.default.addObserver(
            forName: .pulseDisplaysChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
        CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, nil)
        refresh()
        evaluateAutomation()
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
        externalCount = activeSet.filter { $0 != builtinID && CGDisplayIsBuiltin($0) == 0 }.count
        if builtinActive { disabledByUs = false }
    }

    // MARK: - 自动化

    private func evaluateAutomation() {
        let ext = externalCount
        defer { lastExternalCount = ext }

        // 安全兜底：没有外接屏且内建屏处于关闭状态时，立即恢复内建屏
        if ext == 0, !builtinActive, disabledByUs {
            setBuiltin(enabled: true)
            return
        }
        // 外接屏从无到有（或启动时已连接）时自动关闭内建屏
        if settings.autoDisableBuiltin, ext > 0, lastExternalCount <= 0, builtinActive {
            setBuiltin(enabled: false)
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
