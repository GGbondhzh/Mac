import Darwin

/// 用 sysctl NET_RT_IFLIST2 读取 64 位网卡计数器（不会在 4GB 处回绕）。
/// 只统计 en* 物理接口，避免 VPN/utun 重复计数。
final class NetworkReader {
    private var buffer = [UInt8]()
    private var includeCache: [UInt16: Bool] = [:]
    private var prevIn: UInt64 = 0
    private var prevOut: UInt64 = 0
    private var prevTime: Double = 0

    struct Result: Sendable {
        var inRate: Double   // bytes/s
        var outRate: Double
    }

    func read() -> Result? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return nil }
        if buffer.count < len { buffer = [UInt8](repeating: 0, count: len + 1024) }
        guard sysctl(&mib, 6, &buffer, &len, nil, 0) == 0 else { return nil }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        let hdrSize = MemoryLayout<if_msghdr>.size
        let hdr2Size = MemoryLayout<if_msghdr2>.size
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + hdrSize <= len {
                let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let msgLen = Int(hdr.ifm_msglen)
                if msgLen == 0 { break }
                if Int32(hdr.ifm_type) == RTM_IFINFO2, offset + hdr2Size <= len {
                    let h2 = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if shouldInclude(index: h2.ifm_index, flags: h2.ifm_flags) {
                        totalIn &+= h2.ifm_data.ifi_ibytes
                        totalOut &+= h2.ifm_data.ifi_obytes
                    }
                }
                offset += msgLen
            }
        }

        let now = monotonicSeconds()
        defer { prevIn = totalIn; prevOut = totalOut; prevTime = now }
        let dt = now - prevTime
        guard prevTime > 0, dt > 0, totalIn >= prevIn, totalOut >= prevOut else {
            return Result(inRate: 0, outRate: 0)
        }
        return Result(inRate: Double(totalIn - prevIn) / dt, outRate: Double(totalOut - prevOut) / dt)
    }

    private func shouldInclude(index: UInt16, flags: Int32) -> Bool {
        if flags & IFF_LOOPBACK != 0 { return false }
        if let cached = includeCache[index] { return cached }
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
        let include: Bool
        if if_indextoname(UInt32(index), &name) != nil {
            include = String(cString: name).hasPrefix("en")
        } else {
            include = false
        }
        includeCache[index] = include
        return include
    }
}
