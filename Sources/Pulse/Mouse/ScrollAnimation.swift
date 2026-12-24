import Foundation

/// 普通滚轮的垂直位移。调用方在输入时立即取第一帧，之后只在 isActive 时继续取帧。
struct ScrollAnimation {
    private static let duration: TimeInterval = 0.19
    private var start: TimeInterval = 0
    private var tail: Double = 0
    private var pending = 0

    var isActive: Bool { pending != 0 }

    mutating func add(pixels: Int, at time: TimeInterval) {
        guard pixels != 0 else { return }
        if pixels.signum() != pending.signum() { reset() }

        // 首帧立即滚动约一成。叠加时保留旧曲线的小数余量，避免高频输入时累积舍入误差。
        let first = pixels.signum() * max(1, abs(pixels) / 10)
        tail = remaining(at: time) + Double(pixels - first)
        start = time
        pending += pixels
    }

    mutating func step(at time: TimeInterval) -> Int {
        let next = Int(remaining(at: time).rounded())
        let delta = pending - next
        pending = next
        return delta
    }

    mutating func reset() { self = ScrollAnimation() }

    private func remaining(at time: TimeInterval) -> Double {
        // 按实际经过时间二次缓出，不依赖回调频率。
        let fraction = min(1, max(0, 1 - (time - start) / Self.duration))
        return tail * fraction * fraction
    }
}
