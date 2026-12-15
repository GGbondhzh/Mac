import Foundation
import IOKit

/// 外接显示器 DDC/CI 亮度（Apple Silicon，IOAVService 私有 API）。
/// 只写不读：亮度值由 App 记住。所有 I2C 操作都在后台串行队列上执行。
final class DDCController: @unchecked Sendable {
    private typealias CreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> UnsafeMutableRawPointer?
    private typealias WriteI2CFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32,
                                                   UnsafeMutableRawPointer, UInt32) -> IOReturn

    private let queue = DispatchQueue(label: "pulse.ddc", qos: .userInitiated)
    private let createWithService = loadSymbol(Frameworks.iokit, "IOAVServiceCreateWithService", as: CreateWithServiceFn.self)
    private let writeI2C = loadSymbol(Frameworks.iokit, "IOAVServiceWriteI2C", as: WriteI2CFn.self)

    private var services: [AnyObject] = []
    private var pending: DispatchWorkItem?

    func refresh(completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            services = findExternalServices()
            completion(!services.isEmpty)
        }
    }

    private func findExternalServices() -> [AnyObject] {
        guard let createWithService else { return [] }
        var found: [AnyObject] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            let location = IORegistryEntryCreateCFProperty(service, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            guard location == "External", let raw = createWithService(kCFAllocatorDefault, service) else { continue }
            found.append(Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue())
        }
        return found
    }

    /// 0...100，拖动滑块时防抖 120ms
    func setBrightness(_ value: Int) {
        let v = UInt16(min(max(value, 0), 100))
        queue.async { [self] in
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.write(vcp: 0x10, value: v) }
            pending = work
            queue.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    private func write(vcp: UInt8, value: UInt16) {
        guard let writeI2C else { return }
        // DDC/CI Set VCP: [0x84, 0x03, vcp, hi, lo, checksum]，checksum = 0x6E ^ 0x51 ^ 前面所有字节
        var packet: [UInt8] = [0x84, 0x03, vcp, UInt8(value >> 8), UInt8(value & 0xFF), 0]
        var checksum: UInt8 = 0x6E ^ 0x51
        for b in packet.dropLast() { checksum ^= b }
        packet[5] = checksum
        for service in services {
            let ptr = Unmanaged.passUnretained(service).toOpaque()
            // 部分显示器第一次写入会丢，按 MonitorControl 的做法写两次
            for _ in 0..<2 {
                _ = packet.withUnsafeMutableBytes { buf in
                    writeI2C(ptr, 0x37, 0x51, buf.baseAddress!, UInt32(buf.count))
                }
                usleep(10_000)
            }
        }
    }
}
