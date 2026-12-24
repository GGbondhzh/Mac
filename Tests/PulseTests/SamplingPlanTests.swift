import Testing
@testable import Pulse

struct SamplingPlanTests {
    private let menu: MetricNeeds = [.cpu, .memory, .sensors]

    @Test func menuKeepsConfiguredInterval() {
        for interval in [1.0, 2.0, 3.0, 5.0] {
            let plan = SamplingPlan(menu: menu, panel: nil, interval: interval, screensAsleep: false)
            #expect(plan?.needs == menu)
            #expect(plan?.interval == interval)
        }
    }

    @Test func openPanelSamplesOnlyVisibleMetrics() {
        let monitor = SamplingPlan(menu: menu, panel: .all, interval: 5, screensAsleep: false)
        let apps = SamplingPlan(menu: menu, panel: .processes, interval: 5, screensAsleep: false)
        let settings = SamplingPlan(menu: menu, panel: [], interval: 5, screensAsleep: false)
        #expect(monitor?.needs == .all)
        #expect(apps?.needs == menu.union(.processes))
        #expect(settings?.needs == menu)
        #expect(monitor?.interval == 1)
        #expect(apps?.interval == 1)
        #expect(settings?.interval == 1)
    }

    @Test func pauseWhenNothingIsVisible() {
        #expect(SamplingPlan(menu: [], panel: nil, interval: 5, screensAsleep: false) == nil)
        #expect(SamplingPlan(menu: [], panel: [], interval: 5, screensAsleep: false) == nil)
        #expect(SamplingPlan(menu: menu, panel: .all, interval: 5, screensAsleep: true) == nil)
        #expect(SamplingPlan(menu: [], panel: .processes, interval: 5, screensAsleep: false)?.needs == .processes)
    }
}
