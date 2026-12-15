import Darwin
import Foundation

/// 单调时钟（秒）
@inline(__always)
func monotonicSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
}

/// 从已加载的镜像里取 C 符号（私有框架用 dlopen/dlsym，避免链接期依赖）
func loadSymbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as type: T.Type) -> T? {
    guard let handle, let p = dlsym(handle, name) else { return nil }
    return unsafeBitCast(p, to: type)
}

enum Frameworks {
    static let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    static let ioReport = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW)
    static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    static let coreGraphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
}

/// 固定长度的历史序列（用于迷你曲线）
struct History {
    let capacity: Int
    private(set) var values: [Double] = []

    init(capacity: Int = 60) {
        self.capacity = capacity
        values.reserveCapacity(capacity + 1)
    }

    mutating func append(_ v: Double) {
        values.append(v)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }
}
