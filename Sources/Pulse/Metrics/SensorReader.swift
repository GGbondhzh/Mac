import Foundation

/// Apple Silicon 温度：通过 IOHIDEventSystemClient（私有 API）读取 PMU 温度传感器。
/// 所有符号用 dlsym 加载，失败时静默返回 nil。
final class SensorReader {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
    private typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?
    private typealias CopyPropertyFn = @convention(c) (UnsafeMutableRawPointer, CFString) -> UnsafeMutableRawPointer?
    private typealias CopyEventFn = @convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
    private typealias GetFloatFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Double

    private static let eventTypeTemperature: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16

    private enum Kind { case cpu, gpu, other }
    private struct Sensor {
        let service: AnyObject
        let kind: Kind
    }

    private var client: AnyObject?
    private var sensors: [Sensor] = []
    private let copyEvent: CopyEventFn?
    private let getFloat: GetFloatFn?

    struct Result: Sendable {
        var cpu: Double?
        var gpu: Double?
    }

    init() {
        let h = Frameworks.iokit
        copyEvent = loadSymbol(h, "IOHIDServiceClientCopyEvent", as: CopyEventFn.self)
        getFloat = loadSymbol(h, "IOHIDEventGetFloatValue", as: GetFloatFn.self)
        guard let create = loadSymbol(h, "IOHIDEventSystemClientCreate", as: CreateFn.self),
              let setMatching = loadSymbol(h, "IOHIDEventSystemClientSetMatching", as: SetMatchingFn.self),
              let copyServices = loadSymbol(h, "IOHIDEventSystemClientCopyServices", as: CopyServicesFn.self),
              let copyProperty = loadSymbol(h, "IOHIDServiceClientCopyProperty", as: CopyPropertyFn.self),
              let clientRaw = create(kCFAllocatorDefault) else { return }

        client = Unmanaged<AnyObject>.fromOpaque(clientRaw).takeRetainedValue()
        let matching: NSDictionary = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
        _ = setMatching(clientRaw, matching as CFDictionary)

        guard let servicesRaw = copyServices(clientRaw) else { return }
        let services = Unmanaged<CFArray>.fromOpaque(servicesRaw).takeRetainedValue() as NSArray as [AnyObject]
        for service in services {
            let ptr = Unmanaged.passUnretained(service).toOpaque()
            var name = ""
            if let nameRaw = copyProperty(ptr, "Product" as CFString) {
                name = (Unmanaged<AnyObject>.fromOpaque(nameRaw).takeRetainedValue() as? String) ?? ""
            }
            sensors.append(Sensor(service: service, kind: Self.classify(name)))
        }
    }

    private static func classify(_ name: String) -> Kind {
        let n = name.lowercased()
        if n.contains("gpu") { return .gpu }
        if n.contains("tdie") || n.contains("pacc") || n.contains("eacc") || n.contains("cpu") { return .cpu }
        return .other
    }

    func read() -> Result? {
        guard client != nil, let copyEvent, let getFloat, !sensors.isEmpty else { return nil }
        var cpuSum = 0.0, cpuN = 0
        var gpuSum = 0.0, gpuN = 0
        var otherMax: Double?
        for sensor in sensors {
            let ptr = Unmanaged.passUnretained(sensor.service).toOpaque()
            guard let eventRaw = copyEvent(ptr, Self.eventTypeTemperature, 0, 0) else { continue }
            let event = Unmanaged<AnyObject>.fromOpaque(eventRaw).takeRetainedValue()
            let t = getFloat(Unmanaged.passUnretained(event).toOpaque(), Self.temperatureField)
            guard t > 0, t < 150 else { continue }
            switch sensor.kind {
            case .cpu: cpuSum += t; cpuN += 1
            case .gpu: gpuSum += t; gpuN += 1
            case .other: otherMax = max(otherMax ?? t, t)
            }
        }
        let cpu = cpuN > 0 ? cpuSum / Double(cpuN) : otherMax
        let gpu = gpuN > 0 ? gpuSum / Double(gpuN) : nil
        return Result(cpu: cpu, gpu: gpu)
    }
}
