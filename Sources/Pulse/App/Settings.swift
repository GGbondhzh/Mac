import Foundation
import Observation
import ServiceManagement

extension Notification.Name {
    static let pulseSettingsChanged = Notification.Name("PulseSettingsChanged")
}

/// 所有用户设置，持久化到 UserDefaults。修改后广播 `.pulseSettingsChanged`。
@MainActor
@Observable
final class Settings {
    static let shared = Settings()

    @ObservationIgnored private let defaults = UserDefaults.standard

    /// 面板关闭时的采样间隔（秒）。面板打开时固定 1 秒。
    var interval: Double { didSet { save(interval, "interval") } }
    var coalesceMenuUpdates: Bool { didSet { save(coalesceMenuUpdates, "coalesceMenuUpdates") } }

    // 菜单栏显示项
    var showCPU: Bool { didSet { save(showCPU, "showCPU") } }
    var showMemory: Bool { didSet { save(showMemory, "showMemory") } }
    var showNetwork: Bool { didSet { save(showNetwork, "showNetwork") } }
    var showTemperature: Bool { didSet { save(showTemperature, "showTemperature") } }
    var showPower: Bool { didSet { save(showPower, "showPower") } }

    // 显示器
    var autoDisableBuiltin: Bool { didSet { save(autoDisableBuiltin, "autoDisableBuiltin") } }
    var restoreBuiltinOnQuit: Bool { didSet { save(restoreBuiltinOnQuit, "restoreBuiltinOnQuit") } }
    var externalBrightness: Double { didSet { save(externalBrightness, "externalBrightness") } }

    var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("Pulse: launch at login failed: \(error)")
            }
        }
    }

    private init() {
        defaults.register(defaults: [
            "interval": 2.0,
            "coalesceMenuUpdates": true,
            "showCPU": true,
            "showMemory": true,
            "showNetwork": false,
            "showTemperature": false,
            "showPower": false,
            "autoDisableBuiltin": false,
            "restoreBuiltinOnQuit": true,
            "externalBrightness": 50.0,
        ])
        interval = defaults.double(forKey: "interval")
        coalesceMenuUpdates = defaults.bool(forKey: "coalesceMenuUpdates")
        showCPU = defaults.bool(forKey: "showCPU")
        showMemory = defaults.bool(forKey: "showMemory")
        showNetwork = defaults.bool(forKey: "showNetwork")
        showTemperature = defaults.bool(forKey: "showTemperature")
        showPower = defaults.bool(forKey: "showPower")
        autoDisableBuiltin = defaults.bool(forKey: "autoDisableBuiltin")
        restoreBuiltinOnQuit = defaults.bool(forKey: "restoreBuiltinOnQuit")
        externalBrightness = defaults.double(forKey: "externalBrightness")
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .pulseSettingsChanged, object: nil)
    }
}
