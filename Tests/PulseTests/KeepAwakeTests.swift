import Foundation
import Testing
@testable import Pulse

private final class FakeAssertions {
    private final class Token {
        let release: () -> Void
        init(_ release: @escaping () -> Void) { self.release = release }
        deinit { release() }
    }

    var types: [String] = []
    var timeouts: [TimeInterval] = []
    var released = 0
    var failDisplay = false

    func acquire(_ type: String, _ timeout: TimeInterval) throws -> AnyObject {
        if failDisplay && type == "PreventUserIdleDisplaySleep" {
            throw NSError(domain: "Test", code: 42)
        }
        types.append(type)
        timeouts.append(timeout)
        return Token { self.released += 1 }
    }
}

@MainActor
struct KeepAwakeTests {
    @Test func switchModePreservesDeadlineAndStopReleasesEverything() throws {
        let fake = FakeAssertions()
        let controller = KeepAwakeController(acquire: fake.acquire, wait: { _ in throw CancellationError() })
        var changes = 0
        controller.onActivityChanged = { changes += 1 }
        #expect(!controller.isActive)
        #expect(fake.types.isEmpty)
        controller.setEnabled(true)
        let deadline = try #require(controller.endDate)
        #expect(fake.types == ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep"])
        #expect(fake.timeouts == [3600, 3600])
        controller.setMode(.systemOnly)
        #expect(controller.endDate == deadline)
        #expect(fake.types.last == "PreventUserIdleSystemSleep")
        #expect(fake.released == 2)
        controller.setEnabled(false)
        controller.setEnabled(false)
        #expect(!controller.isActive)
        #expect(controller.endDate == nil)
        #expect(fake.released == 3)
        #expect(changes == 2)
    }

    @Test func partialFailureReleasesNewTokensAndKeepsOldSession() {
        let fake = FakeAssertions()
        fake.failDisplay = true
        let controller = KeepAwakeController(acquire: fake.acquire, wait: { _ in throw CancellationError() })
        controller.setEnabled(true)
        #expect(!controller.isActive && controller.lastError != nil)
        #expect(fake.released == 1)
        controller.setMode(.systemOnly)
        controller.setEnabled(true)
        let deadline = controller.endDate
        controller.setMode(.displayAndSystem)
        #expect(controller.isActive && controller.mode == .systemOnly)
        #expect(controller.endDate == deadline && controller.lastError != nil)
        #expect(fake.released == 2)
        controller.setEnabled(false)
        #expect(fake.released == 3)
    }

    @Test(.timeLimit(.minutes(1))) func unlimitedSessionCancelsPreviousTimer() async {
        let fake = FakeAssertions()
        let (events, signal) = AsyncStream<Bool>.makeStream()
        let controller = KeepAwakeController(acquire: fake.acquire, wait: { _ in
            signal.yield(Task.isCancelled)
        })
        controller.setEnabled(true)
        controller.setDuration(.untilStopped)
        var iterator = events.makeAsyncIterator()
        let cancelled = await iterator.next()
        #expect(cancelled == true)
        #expect(controller.isActive && controller.endDate == nil)
        #expect(fake.timeouts.suffix(2) == [0, 0])
        controller.setEnabled(false)
        #expect(fake.released == 4)
    }

    @Test(.timeLimit(.minutes(1))) func expirationReleasesBothAssertions() async {
        let fake = FakeAssertions()
        let controller = KeepAwakeController(acquire: fake.acquire, wait: { seconds in
            #expect(seconds > 0 && seconds <= 900)
        })
        controller.setDuration(.fifteenMinutes)
        controller.setEnabled(true)
        let (events, signal) = AsyncStream<Void>.makeStream()
        controller.onActivityChanged = { signal.yield(()) }
        var iterator = events.makeAsyncIterator()
        _ = await iterator.next()
        #expect(!controller.isActive && controller.endDate == nil)
        #expect(fake.released == 2)
    }
}
