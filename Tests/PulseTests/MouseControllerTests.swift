import Foundation
import Testing
@testable import Pulse

@MainActor
struct MouseControllerTests {
    @Test func settingsPersistWithoutPromptingAtLaunch() throws {
        let suite = "PulseTests.mouse." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var checks: [Bool] = []
        let denied: (Bool) -> Bool = { checks.append($0); return false }
        let mouse = MouseController(defaults: defaults, trusted: denied)
        mouse.refresh()
        mouse.options.reverse = true
        mouse.options.swapButtons = true
        mouse.options.speed = .fast
        #expect(mouse.status == .off && checks.isEmpty)

        mouse.options.enabled = true
        #expect(mouse.status == .needsPermission)
        #expect(checks == [true])
        mouse.stop()
        let restored = MouseController(defaults: defaults, trusted: denied)
        restored.refresh()
        #expect(restored.options == mouse.options)
        #expect(restored.status == .needsPermission)
        #expect(checks == [true, false])
        restored.options.enabled = false
        #expect(restored.status == .off)
        #expect(checks.count == 2)
    }

    @Test func idleUntilFirstFeatureIsEnabled() throws {
        let suite = "PulseTests.mouse." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var checks: [Bool] = []
        let mouse = MouseController(defaults: defaults) { checks.append($0); return false }
        mouse.options = MouseOptions(enabled: true, smooth: false, sideButtons: false)
        #expect(mouse.status == .idle && checks.isEmpty)
        mouse.options.reverse = true
        #expect(mouse.status == .needsPermission)
        #expect(checks == [true])
        mouse.options.reverse = false
        #expect(mouse.status == .idle)
        #expect(checks == [true])
    }
}
