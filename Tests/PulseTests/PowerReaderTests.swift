import Testing
@testable import Pulse

struct PowerReaderTests {
    @Test func selectOnlyDisplayedEnergyChannels() {
        var result = PowerReader.Result(cpu: 0, gpu: 0, ane: 0)
        for name in ["CPU Energy", "GPU Energy", "ANE", "ANE0 Energy", "DRAM Energy", "CPU cycles"] {
            if let field = PowerReader.Result.field(for: name) { result[keyPath: field] += 1 }
        }
        #expect(result.cpu == 1)
        #expect(result.gpu == 1)
        #expect(result.ane == 2)
    }
}
