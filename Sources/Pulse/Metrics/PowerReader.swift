import Foundation

/// Apple Silicon 功耗：IOReport "Energy Model" 组（与 powermetrics/macmon 同源，无需 sudo）。
final class PowerReader {
    private typealias CopyChannelsInGroupFn = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> UnsafeMutableRawPointer?
    private typealias CreateSubscriptionFn = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary,
                                                             UnsafeMutablePointer<UnsafeMutableRawPointer?>,
                                                             UInt64, UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
    private typealias CreateSamplesFn = @convention(c) (UnsafeMutableRawPointer, CFMutableDictionary,
                                                        UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
    private typealias CreateSamplesDeltaFn = @convention(c) (CFDictionary, CFDictionary,
                                                             UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
    private typealias GetStringFn = @convention(c) (CFDictionary) -> UnsafeMutableRawPointer?
    private typealias SimpleGetIntegerFn = @convention(c) (CFDictionary, Int32) -> Int64

    private var createSamples: CreateSamplesFn?
    private var createDelta: CreateSamplesDeltaFn?
    private var getName: GetStringFn?
    private var getUnit: GetStringFn?
    private var getInteger: SimpleGetIntegerFn?

    private var channels: CFMutableDictionary?
    private var subscribed: CFMutableDictionary?
    private var subscription: UnsafeMutableRawPointer?
    private var previous: CFDictionary?
    private var previousTime: Double = 0

    struct Result: Sendable {
        var cpu: Double   // 瓦
        var gpu: Double
        var ane: Double
        var total: Double { cpu + gpu + ane }

        static func field(for name: String) -> WritableKeyPath<Result, Double>? {
            if name == "CPU Energy" { return \.cpu }
            if name == "GPU Energy" { return \.gpu }
            if name.hasPrefix("ANE") { return \.ane }
            return nil
        }
    }

    init() {
        let h = Frameworks.ioReport
        guard let copyChannels = loadSymbol(h, "IOReportCopyChannelsInGroup", as: CopyChannelsInGroupFn.self),
              let createSubscription = loadSymbol(h, "IOReportCreateSubscription", as: CreateSubscriptionFn.self) else { return }
        createSamples = loadSymbol(h, "IOReportCreateSamples", as: CreateSamplesFn.self)
        createDelta = loadSymbol(h, "IOReportCreateSamplesDelta", as: CreateSamplesDeltaFn.self)
        getName = loadSymbol(h, "IOReportChannelGetChannelName", as: GetStringFn.self)
        getUnit = loadSymbol(h, "IOReportChannelGetUnitLabel", as: GetStringFn.self)
        getInteger = loadSymbol(h, "IOReportSimpleGetIntegerValue", as: SimpleGetIntegerFn.self)

        guard let channelsRaw = copyChannels("Energy Model" as CFString, nil, 0, 0, 0) else { return }
        let channels = Unmanaged<CFMutableDictionary>.fromOpaque(channelsRaw).takeRetainedValue()
        func subscribe(_ request: CFMutableDictionary) -> Bool {
            var subscribedRaw: UnsafeMutableRawPointer?
            guard let sub = createSubscription(nil, request, &subscribedRaw, 0, nil),
                  let subscribedRaw else { return false }
            self.channels = request
            subscription = sub
            // 所有权语义不明确，取 unretained（最多泄漏一次，避免过度释放）
            subscribed = Unmanaged<CFMutableDictionary>.fromOpaque(subscribedRaw).takeUnretainedValue()
            return true
        }

        // 只为展示的通道采样和计算差值。若通道结构变化或精简订阅失败，回退到完整组。
        if let request = selectedChannels(channels), subscribe(request) { return }
        _ = subscribe(channels)
    }

    private func selectedChannels(_ channels: CFMutableDictionary) -> CFMutableDictionary? {
        guard let getName,
              let items = (channels as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return nil }
        let selected = NSMutableArray()
        for item in items {
            guard let raw = getName(item as CFDictionary) else { return nil }
            let name = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
            if Result.field(for: name) != nil { selected.add(item) }
        }
        guard selected.count > 0, selected.count < items.count,
              let request = (channels as NSDictionary).mutableCopy() as? NSMutableDictionary else { return nil }
        request["IOReportChannels"] = selected
        return request as CFMutableDictionary
    }

    func read() -> Result? {
        guard let subscription, let subscribed, let createSamples, let createDelta,
              let getName, let getUnit, let getInteger,
              let currentRaw = createSamples(subscription, subscribed, nil) else { return nil }
        let current = Unmanaged<CFDictionary>.fromOpaque(currentRaw).takeRetainedValue()
        let now = monotonicSeconds()
        defer { previous = current; previousTime = now }

        guard let previous, now > previousTime,
              let deltaRaw = createDelta(previous, current, nil) else { return nil }
        let delta = Unmanaged<CFDictionary>.fromOpaque(deltaRaw).takeRetainedValue() as NSDictionary
        guard let items = delta["IOReportChannels"] as? [NSDictionary] else { return nil }

        let dt = now - previousTime
        var result = Result(cpu: 0, gpu: 0, ane: 0)
        for item in items {
            let cf = item as CFDictionary
            guard let nameRaw = getName(cf) else { continue }
            let name = Unmanaged<CFString>.fromOpaque(nameRaw).takeUnretainedValue() as String
            guard let field = Result.field(for: name) else { continue }
            var unit = "mJ"
            if let unitRaw = getUnit(cf) {
                unit = Unmanaged<CFString>.fromOpaque(unitRaw).takeUnretainedValue() as String
            }
            result[keyPath: field] += Double(getInteger(cf, 0)) / Self.divisor(unit) / dt
        }
        return result
    }

    private static func divisor(_ unit: String) -> Double {
        switch unit.trimmingCharacters(in: .whitespaces) {
        case "nJ": return 1_000_000_000
        case "uJ", "µJ": return 1_000_000
        case "mJ": return 1_000
        default: return 1
        }
    }
}
