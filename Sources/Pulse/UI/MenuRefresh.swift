import Foundation

/// 只合并相邻两次采样间的小幅变化，不改变采样和历史曲线。
struct MenuRefresh {
    struct Reading {
        let cpu: Double?          // 0...1
        let memory: Double?       // 0...1
        let temperature: Double?  // °C

        func isClose(to previous: Reading) -> Bool {
            func close(_ a: Double?, _ b: Double?, by threshold: Double) -> Bool {
                guard let a, let b else { return a == b }
                return abs(a - b) < threshold
            }
            return close(cpu, previous.cpu, by: 0.08)
                && close(memory, previous.memory, by: 0.03)
                && close(temperature, previous.temperature, by: 3)
        }
    }

    private var displayed: Reading?
    private var deferred = false

    mutating func shouldDisplay(_ reading: Reading, coalesce: Bool) -> Bool {
        if coalesce, !deferred, let displayed, reading.isClose(to: displayed) {
            deferred = true
            return false
        }
        deferred = false
        displayed = reading
        return true
    }
}
