import Darwin
import Foundation

/// 与「活动监视器」口径一致：已用 = App 内存 + 联动(wired) + 压缩。
final class MemoryReader {
    private let host = mach_host_self()
    private let pageSize = UInt64(vm_kernel_page_size)
    let total = ProcessInfo.processInfo.physicalMemory

    struct Result: Sendable {
        var used: UInt64
        var app: UInt64
        var wired: UInt64
        var compressed: UInt64
        var total: UInt64
        var swapUsed: UInt64
        /// 1 正常, 2 警告, 4 严重
        var pressure: Int32
    }

    func read() -> Result? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let app = (internalPages > purgeable ? internalPages - purgeable : 0) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)

        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)

        return Result(used: app + wired + compressed, app: app, wired: wired, compressed: compressed,
                      total: total, swapUsed: swap.xsu_used, pressure: level)
    }
}
