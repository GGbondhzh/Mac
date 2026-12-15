import Foundation
import IOKit

/// GPU 占用率：IOAccelerator 的 PerformanceStatistics["Device Utilization %"]。
final class GPUReader {
    private var service: io_service_t = 0

    deinit {
        if service != 0 { IOObjectRelease(service) }
    }

    func read() -> Double? {
        if service == 0 {
            service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
            if service == 0 { return nil }
        }
        guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSDictionary,
              let util = stats["Device Utilization %"] as? NSNumber else { return nil }
        return min(max(util.doubleValue / 100, 0), 1)
    }
}
