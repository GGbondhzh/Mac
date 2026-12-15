import Foundation

enum Fmt {
    static func percent(_ v: Double?) -> String {
        guard let v else { return "–" }
        return "\(Int((v * 100).rounded()))%"
    }

    /// 内存/容量：1024 进制，如 "12.3 GB"
    static func bytes(_ b: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(b)
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        return i >= 3 ? String(format: "%.1f %@", v, units[i]) : String(format: "%.0f %@", v, units[i])
    }

    /// 速率：1000 进制（与系统一致）。compact 用于菜单栏，如 "1.2M"
    static func rate(_ bps: Double, compact: Bool = false) -> String {
        let units = compact ? ["B", "K", "M", "G"] : ["B/s", "KB/s", "MB/s", "GB/s"]
        var v = max(bps, 0)
        var i = 0
        while v >= 1000, i < units.count - 1 { v /= 1000; i += 1 }
        let sep = compact ? "" : " "
        if i == 0 { return "\(Int(v))\(sep)\(units[i])" }
        return v < 10 ? String(format: "%.1f%@%@", v, sep, units[i]) : String(format: "%.0f%@%@", v, sep, units[i])
    }

    static func temperature(_ t: Double?) -> String {
        guard let t else { return "–" }
        return "\(Int(t.rounded()))°"
    }

    static func watts(_ w: Double?) -> String {
        guard let w else { return "–" }
        return w < 10 ? String(format: "%.2f W", w) : String(format: "%.1f W", w)
    }
}
