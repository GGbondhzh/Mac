import Testing
@testable import Pulse

struct MenuRefreshTests {
    private let initial = MenuRefresh.Reading(cpu: 0.25, memory: 0.6, temperature: 38)
    private let small = MenuRefresh.Reading(cpu: 0.27, memory: 0.61, temperature: 39)

    @Test func defersOnlyOneSample() {
        var refresh = MenuRefresh()
        let decisions = [
            refresh.shouldDisplay(initial, coalesce: true),
            refresh.shouldDisplay(small, coalesce: true),
            refresh.shouldDisplay(small, coalesce: true),
            refresh.shouldDisplay(initial, coalesce: false)
        ]
        #expect(decisions == [true, false, true, true])
    }

    @Test func significantChangeOrMissingReadingBypassesCoalescing() {
        for reading in [MenuRefresh.Reading(cpu: 0.35, memory: 0.6, temperature: 38),
                        .init(cpu: 0.25, memory: 0.64, temperature: 38),
                        .init(cpu: 0.25, memory: 0.6, temperature: 41),
                        .init(cpu: 0.25, memory: 0.6, temperature: nil)] {
            var refresh = MenuRefresh()
            _ = refresh.shouldDisplay(initial, coalesce: true)
            let immediate = refresh.shouldDisplay(reading, coalesce: true)
            #expect(immediate)
        }
    }
}
