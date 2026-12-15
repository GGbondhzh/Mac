import Darwin

/// 通过 host_processor_info 读取每个核心的 tick 计数，计算占用率。
final class CPUReader {
    private let host = mach_host_self()
    private var previous: [UInt32] = []

    struct Result: Sendable {
        var total: Double
        var cores: [Double]
    }

    func read() -> Result? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_,
                          vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let n = Int(cpuCount)
        let stride = Int(CPU_STATE_MAX)
        var current = [UInt32](repeating: 0, count: n * stride)
        for i in 0..<(n * stride) {
            current[i] = UInt32(bitPattern: info[i])
        }
        defer { previous = current }
        guard previous.count == current.count else { return nil }

        let user = Int(CPU_STATE_USER), system = Int(CPU_STATE_SYSTEM)
        let idle = Int(CPU_STATE_IDLE), nice = Int(CPU_STATE_NICE)

        var cores = [Double]()
        cores.reserveCapacity(n)
        var busyAll: UInt64 = 0
        var totalAll: UInt64 = 0
        for c in 0..<n {
            let b = c * stride
            let u = UInt64(current[b + user] &- previous[b + user])
            let s = UInt64(current[b + system] &- previous[b + system])
            let nc = UInt64(current[b + nice] &- previous[b + nice])
            let i = UInt64(current[b + idle] &- previous[b + idle])
            let busy = u + s + nc
            let total = busy + i
            busyAll += busy
            totalAll += total
            cores.append(total > 0 ? Double(busy) / Double(total) : 0)
        }
        return Result(total: totalAll > 0 ? Double(busyAll) / Double(totalAll) : 0, cores: cores)
    }
}
