import Darwin
import Foundation

/// 按 App 聚合的资源占用。用 proc_listallpids + proc_pid_rusage，不调用 ps/top。
/// 只在面板「应用」页可见时采样。无法读取的进程（其他用户/root 进程）会被跳过。
final class ProcessReader {
    struct AppUsage: Sendable, Identifiable, Equatable {
        let id: String           // 聚合键：.app 路径或进程名
        let name: String
        let bundlePath: String?
        var cpu: Double          // 100 = 占满一个核心（与活动监视器一致）
        var memory: UInt64       // phys_footprint，即活动监视器的「内存」
        var processCount: Int
    }

    struct Result: Sendable {
        var topCPU: [AppUsage]
        var topMemory: [AppUsage]
    }

    private struct Identity {
        let key: String
        let name: String
        let bundlePath: String?
    }

    private let ticksToNanos: Double
    private var prevCPU: [pid_t: UInt64] = [:]
    private var prevTime: Double = 0
    private var identities: [pid_t: Identity] = [:]
    private var pids = [pid_t](repeating: 0, count: 2048)
    private var pathBuffer = [CChar](repeating: 0, count: 4096)

    init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        ticksToNanos = tb.denom == 0 ? 1 : Double(tb.numer) / Double(tb.denom)
    }

    func read(limit: Int = 8) -> Result {
        let needed = Int(proc_listallpids(nil, 0))
        if needed + 64 > pids.count { pids = [pid_t](repeating: 0, count: needed + 256) }
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))

        let now = monotonicSeconds()
        let dt = now - prevTime
        var currentCPU: [pid_t: UInt64] = [:]
        currentCPU.reserveCapacity(count)
        var groups: [String: AppUsage] = [:]

        for i in 0..<max(count, 0) {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var info = rusage_info_v4()
            let rc = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard rc == 0 else { continue }

            // Apple Silicon 上 ri_user/system_time 是 mach tick，需要换算成纳秒
            let cpuNanos = UInt64(Double(info.ri_user_time &+ info.ri_system_time) * ticksToNanos)
            currentCPU[pid] = cpuNanos
            var cpu = 0.0
            if prevTime > 0, dt > 0, let prev = prevCPU[pid], cpuNanos >= prev {
                cpu = Double(cpuNanos - prev) / (dt * 1_000_000_000) * 100
            }

            guard let identity = identity(for: pid) else { continue }
            if var g = groups[identity.key] {
                g.cpu += cpu
                g.memory += info.ri_phys_footprint
                g.processCount += 1
                groups[identity.key] = g
            } else {
                groups[identity.key] = AppUsage(id: identity.key, name: identity.name, bundlePath: identity.bundlePath,
                                                cpu: cpu, memory: info.ri_phys_footprint, processCount: 1)
            }
        }

        // 清理已退出进程的缓存
        if identities.count > currentCPU.count + 64 {
            identities = identities.filter { currentCPU[$0.key] != nil }
        }
        prevCPU = currentCPU
        prevTime = now

        let all = Array(groups.values)
        let topCPU = all.sorted { $0.cpu > $1.cpu }.prefix(limit)
        let topMemory = all.sorted { $0.memory > $1.memory }.prefix(limit)
        return Result(topCPU: Array(topCPU), topMemory: Array(topMemory))
    }

    private func identity(for pid: pid_t) -> Identity? {
        if let cached = identities[pid] { return cached }
        let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        guard len > 0 else { return nil }
        let path = String(cString: pathBuffer)
        let identity: Identity
        // 归属到最外层的 .app（Helper、Renderer 等子进程会合并到主 App）
        if let range = path.range(of: ".app/") {
            let bundlePath = String(path[..<range.lowerBound]) + ".app"
            let name = (bundlePath as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            identity = Identity(key: bundlePath, name: name, bundlePath: bundlePath)
        } else {
            let name = (path as NSString).lastPathComponent
            identity = Identity(key: "proc:" + name, name: name, bundlePath: nil)
        }
        identities[pid] = identity
        return identity
    }
}
