import Foundation
import IOKit

/// 读写速率来自 IOBlockStorageDriver 的 Statistics；容量每 60 秒读取一次。
final class DiskReader {
    private var prevRead: UInt64 = 0
    private var prevWrite: UInt64 = 0
    private var prevTime: Double = 0
    private var lastSpaceCheck: Double = 0
    private var cachedFree: UInt64 = 0
    private var cachedTotal: UInt64 = 0

    struct Result: Sendable {
        var readRate: Double
        var writeRate: Double
        var free: UInt64
        var total: UInt64
    }

    func read() -> Result {
        var bytesRead: UInt64 = 0
        var bytesWritten: UInt64 = 0
        var iterator: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS {
            while true {
                let service = IOIteratorNext(iterator)
                if service == 0 { break }
                if let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? NSDictionary {
                    bytesRead &+= (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                    bytesWritten &+= (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
                }
                IOObjectRelease(service)
            }
            IOObjectRelease(iterator)
        }

        let now = monotonicSeconds()
        var readRate = 0.0, writeRate = 0.0
        let dt = now - prevTime
        if prevTime > 0, dt > 0, bytesRead >= prevRead, bytesWritten >= prevWrite {
            readRate = Double(bytesRead - prevRead) / dt
            writeRate = Double(bytesWritten - prevWrite) / dt
        }
        prevRead = bytesRead
        prevWrite = bytesWritten
        prevTime = now

        if now - lastSpaceCheck > 60 || cachedTotal == 0 {
            lastSpaceCheck = now
            let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
            if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) {
                cachedTotal = UInt64(values.volumeTotalCapacity ?? 0)
                cachedFree = UInt64(values.volumeAvailableCapacityForImportantUsage ?? 0)
            }
        }
        return Result(readRate: readRate, writeRate: writeRate, free: cachedFree, total: cachedTotal)
    }
}
