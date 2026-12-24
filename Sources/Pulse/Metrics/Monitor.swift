import AppKit
import Observation

/// panel 为 nil 表示面板已关闭，空集表示当前页只需要更新菜单栏。
struct SamplingPlan: Equatable {
    let needs: MetricNeeds
    let interval: TimeInterval

    init?(menu: MetricNeeds, panel: MetricNeeds?, interval: TimeInterval, screensAsleep: Bool) {
        needs = menu.union(panel ?? [])
        guard !screensAsleep, !needs.isEmpty else { return nil }
        self.interval = panel == nil ? max(interval, 0.5) : 1
    }
}

@MainActor
@Observable
final class Monitor {
    private(set) var snapshot = Snapshot()

    @ObservationIgnored var onUpdate: ((Snapshot) -> Void)?
    @ObservationIgnored var panelVisible = false {
        didSet {
            guard panelVisible != oldValue else { return }
            // 睡眠中拔线可能漏掉屏幕唤醒通知，用户打开面板时一定要恢复采样。
            if panelVisible { screensAsleep = false }
            reschedule()
        }
    }
    @ObservationIgnored var panelNeeds: MetricNeeds = .all {
        didSet { if panelVisible, panelNeeds != oldValue { reschedule() } }
    }

    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let sampler = Sampler()
    @ObservationIgnored private let queue = DispatchQueue(label: "pulse.sampler", qos: .utility)
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var plan: SamplingPlan?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var screensAsleep = false

    init(settings: Settings) {
        self.settings = settings
    }

    func start() {
        observers.append(NotificationCenter.default.addObserver(
            forName: .pulseSettingsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule() }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.screensAsleep = name == NSWorkspace.screensDidSleepNotification
                    self?.reschedule()
                }
            })
        }
        reschedule()
    }

    private var menuNeeds: MetricNeeds {
        var n: MetricNeeds = []
        if settings.showCPU { n.insert(.cpu) }
        if settings.showMemory { n.insert(.memory) }
        if settings.showNetwork { n.insert(.network) }
        if settings.showTemperature { n.insert(.sensors) }
        if settings.showPower { n.insert(.power) }
        return n
    }

    private func reschedule() {
        let next = SamplingPlan(menu: menuNeeds, panel: panelVisible ? panelNeeds : nil,
                                interval: settings.interval, screensAsleep: screensAsleep)
        // 亮度滑块等无关设置变化时，不重启定时器或触发额外采样。
        guard plan != next else { return }
        plan = next
        timer?.cancel()
        timer = nil
        guard let next else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: next.interval, leeway: .milliseconds(Int(next.interval * 100)))
        let sampler = self.sampler
        t.setEventHandler { [weak self] in
            let snap = sampler.sample(next.needs)
            DispatchQueue.main.async {
                guard let self, self.plan == next else { return }
                if self.panelVisible, !self.panelNeeds.isEmpty { self.snapshot = snap }
                self.onUpdate?(snap)
            }
        }
        t.resume()
        timer = t
    }
}
