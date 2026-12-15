import Foundation
import Observation

/// 调度采样：面板打开时 1 秒全量采样；关闭时只采菜单栏需要的指标，
/// 菜单栏只显示图标时完全停止定时器（零开销）。
@MainActor
@Observable
final class Monitor {
    private(set) var snapshot = Snapshot()

    @ObservationIgnored var onUpdate: ((Snapshot) -> Void)?
    @ObservationIgnored var panelVisible = false {
        didSet { if panelVisible != oldValue { reschedule() } }
    }

    /// 面板「应用」页可见时才采集进程信息
    @ObservationIgnored var processesVisible = false {
        didSet { if processesVisible != oldValue, panelVisible { reschedule() } }
    }

    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let sampler = Sampler()
    @ObservationIgnored private let queue = DispatchQueue(label: "pulse.sampler", qos: .utility)
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var settingsObserver: NSObjectProtocol?

    init(settings: Settings) {
        self.settings = settings
    }

    func start() {
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pulseSettingsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule() }
        }
        reschedule()
    }

    private var needs: MetricNeeds {
        if panelVisible { return processesVisible ? MetricNeeds.all.union(.processes) : .all }
        var n: MetricNeeds = []
        if settings.showCPU { n.insert(.cpu) }
        if settings.showMemory { n.insert(.memory) }
        if settings.showNetwork { n.insert(.network) }
        if settings.showTemperature { n.insert(.sensors) }
        if settings.showPower { n.insert(.power) }
        return n
    }

    func reschedule() {
        timer?.cancel()
        timer = nil
        let needs = self.needs
        guard !needs.isEmpty else {
            onUpdate?(snapshot)
            return
        }
        let interval = panelVisible ? 1.0 : max(settings.interval, 0.5)
        let t = DispatchSource.makeTimerSource(queue: queue)
        // 10% 容差，让系统合并唤醒，降低能耗
        t.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(Int(interval * 100)))
        let sampler = self.sampler
        t.setEventHandler { [weak self] in
            let snap = sampler.sample(needs)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.publish(snap) }
            }
        }
        t.resume()
        timer = t
    }

    private func publish(_ snap: Snapshot) {
        if panelVisible { snapshot = snap }
        onUpdate?(snap)
    }
}
