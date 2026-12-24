import Testing
@testable import Pulse

struct ScrollAnimationTests {
    @Test func respondsImmediatelyAndDeliversExactDistance() {
        for pixels in [1, -1, 9, -30, 60, -4096] {
            var animation = ScrollAnimation()
            animation.add(pixels: pixels, at: 10)
            var total = animation.step(at: 10)
            #expect(total.signum() == pixels.signum())
            if abs(pixels) > 1 { #expect(abs(total) < abs(pixels)) }
            for frame in 1...24 {
                let delta = animation.step(at: 10 + Double(frame) / 120)
                #expect(delta * pixels >= 0)
                total += delta
            }
            #expect(total == pixels)
            #expect(!animation.isActive)
        }
    }

    @Test func frameRateDoesNotChangeOverlappingScrolls() {
        var slow = ScrollAnimation()
        var fast = ScrollAnimation()
        var slowTotal = 0
        var fastTotal = 0
        for frame in 0...36 {
            let time = Double(frame) / 120
            if frame == 0 || frame == 6 || frame == 12 {
                slow.add(pixels: 47, at: time)
                fast.add(pixels: 47, at: time)
            }
            fastTotal += fast.step(at: time)
            if frame.isMultiple(of: 2) {
                slowTotal += slow.step(at: time)
                #expect(slowTotal == fastTotal)
            }
        }
        #expect(fastTotal == 3 * 47)
        #expect(!slow.isActive && !fast.isActive)
    }

    @Test func sustainedInputKeepsUpAndLateFrameFinishes() {
        var animation = ScrollAnimation()
        var total = 0
        for tick in 0..<200 {
            let time = Double(tick) / 100
            animation.add(pixels: 40, at: time)
            total += animation.step(at: time)
        }
        #expect(total > 180 * 40)
        #expect(animation.isActive)
        total += animation.step(at: 3)
        #expect(total == 200 * 40)
        #expect(!animation.isActive)
    }

    @Test func reversalAndResetCancelThePreviousTail() {
        var animation = ScrollAnimation()
        animation.add(pixels: 200, at: 1)
        _ = animation.step(at: 1)
        animation.add(pixels: -40, at: 1.02)
        let first = animation.step(at: 1.02)
        #expect(first < 0)
        let rest = animation.step(at: 1.3)
        #expect(first + rest == -40)

        animation.add(pixels: 60, at: 2)
        animation.reset()
        #expect(!animation.isActive)
        let afterReset = animation.step(at: 2.1)
        #expect(afterReset == 0)
    }
}
