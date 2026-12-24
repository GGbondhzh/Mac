import AppKit
import Testing
@testable import Pulse

private extension DisplayAutomation {
    mutating func check(at time: TimeInterval, external: Bool = false, builtin: Bool = false,
                        externalAsleep: Bool = false, autoDisable: Bool = true) -> Action {
        evaluate(hasExternal: external, builtinActive: builtin, externalAsleep: externalAsleep,
                 autoDisable: autoDisable, now: time)
    }
}

struct DisplayAutomationTests {
    @Test func longScreenSleepIsNotAnUnplug() {
        var policy = DisplayAutomation()
        #expect(policy.check(at: 0, external: true) == .unchanged)
        // 活动列表可能先于休眠通知变空。
        #expect(policy.check(at: 1, externalAsleep: true) == .wait)
        policy.powerChanged(NSWorkspace.screensDidSleepNotification, builtinDisabled: true, now: 2)
        #expect(policy.check(at: 3600) == .wait)
        policy.powerChanged(NSWorkspace.screensDidWakeNotification, builtinDisabled: true, now: 7200)
        #expect(policy.check(at: 7200) == .wait)
        #expect(policy.check(at: 7201, builtin: true) == .wait)
        #expect(policy.check(at: 7202.5, external: true, builtin: true) == .disable)
        #expect(policy.check(at: 7205, external: true) == .unchanged)
    }

    @Test(arguments: [true, false])
    func unplugDuringSleepWaitsForBothWakeEvents(systemWakesFirst: Bool) {
        var policy = DisplayAutomation()
        policy.powerChanged(NSWorkspace.screensDidSleepNotification, builtinDisabled: true, now: 0)
        policy.powerChanged(NSWorkspace.willSleepNotification, builtinDisabled: true, now: 1)
        let system = NSWorkspace.didWakeNotification
        let screens = NSWorkspace.screensDidWakeNotification
        policy.powerChanged(systemWakesFirst ? system : screens, builtinDisabled: true, now: 10)
        #expect(policy.check(at: 12.5) == .wait)
        policy.powerChanged(systemWakesFirst ? screens : system, builtinDisabled: true, now: 30)
        #expect(policy.check(at: 30) == .wait)
        #expect(policy.check(at: 32.5) == .restore)
    }

    @Test func manualChoiceSurvivesWakeWithAutomationOff() {
        var policy = DisplayAutomation()
        #expect(policy.check(at: 0, external: true, builtin: true, autoDisable: false) == .unchanged)
        policy.powerChanged(NSWorkspace.willSleepNotification, builtinDisabled: true, now: 1)
        policy.powerChanged(NSWorkspace.didWakeNotification, builtinDisabled: true, now: 10)
        #expect(policy.check(at: 11, external: true, builtin: true, autoDisable: false) == .disable)
        policy.userEnabledBuiltin()
        #expect(policy.check(at: 12, external: true, builtin: true, autoDisable: false) == .unchanged)
    }

    @Test(arguments: [true, false])
    func slowExternalKeepsPreviousChoice(builtinWasOff: Bool) {
        var policy = DisplayAutomation()
        _ = policy.check(at: 0, external: true, builtin: !builtinWasOff, autoDisable: false)
        policy.powerChanged(NSWorkspace.screensDidSleepNotification, builtinDisabled: builtinWasOff, now: 1)
        policy.powerChanged(NSWorkspace.screensDidWakeNotification, builtinDisabled: builtinWasOff, now: 10)
        #expect(policy.check(at: 12.5) == .restore)
        let action = policy.check(at: 15, external: true, builtin: true, autoDisable: !builtinWasOff)
        #expect(action == (builtinWasOff ? .disable : .unchanged))
    }

    @Test func unplugWithoutScreenWakeStillRestoresBuiltin() {
        var policy = DisplayAutomation()
        policy.powerChanged(NSWorkspace.screensDidSleepNotification, builtinDisabled: true, now: 0)
        policy.powerChanged(NSWorkspace.willSleepNotification, builtinDisabled: true, now: 1)
        policy.powerChanged(NSWorkspace.didWakeNotification, builtinDisabled: true, now: 10)
        #expect(policy.check(at: 15, externalAsleep: true) == .wait)
        #expect(policy.check(at: 16) == .restore)
    }

    @Test func onlyRealReconnectOverridesManualEnable() {
        var policy = DisplayAutomation()
        #expect(policy.check(at: 0, builtin: true) == .unchanged)
        #expect(policy.check(at: 1, external: true, builtin: true) == .disable)
        policy.userEnabledBuiltin()
        policy.powerChanged(NSWorkspace.screensDidSleepNotification, builtinDisabled: false, now: 2)
        policy.powerChanged(NSWorkspace.screensDidWakeNotification, builtinDisabled: false, now: 10)
        #expect(policy.check(at: 11) == .wait)
        #expect(policy.check(at: 12, external: true, builtin: true) == .unchanged)
        // 只剩虚拟屏时，传入的真实外屏和内屏都为 false。
        #expect(policy.check(at: 20) == .restore)
        #expect(policy.check(at: 21, external: true, builtin: true) == .disable)
    }
}
