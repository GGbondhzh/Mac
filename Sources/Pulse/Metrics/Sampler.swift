import Foundation

struct MetricNeeds: OptionSet, Sendable {
    let rawValue: Int
    static let cpu = MetricNeeds(rawValue: 1 << 0)
    static let memory = MetricNeeds(rawValue: 1 << 1)
    static let network = MetricNeeds(rawValue: 1 << 2)
    static let disk = MetricNeeds(rawValue: 1 << 3)
    static let gpu = MetricNeeds(rawValue: 1 << 4)
    static let sensors = MetricNeeds(rawValue: 1 << 5)
    static let power = MetricNeeds(rawValue: 1 << 6)
    static let processes = MetricNeeds(rawValue: 1 << 7)
    static let all: MetricNeeds = [.cpu, .memory, .network, .disk, .gpu, .sensors, .power]
}

struct Snapshot: Sendable {
    var cpu: Double?
    var cores: [Double] = []
    var cpuHistory: [Double] = []

    var memory: MemoryReader.Result?

    var netIn: Double = 0
    var netOut: Double = 0
    var netInHistory: [Double] = []
    var netOutHistory: [Double] = []

    var disk: DiskReader.Result?

    var gpu: Double?
    var gpuHistory: [Double] = []

    var cpuTemp: Double?
    var gpuTemp: Double?

    var power: PowerReader.Result?

    var topCPU: [ProcessReader.AppUsage] = []
    var topMemory: [ProcessReader.AppUsage] = []
}


/// 只在专用串行队列上调用。按需采样：只读取当前需要展示的指标。
final class Sampler: @unchecked Sendable {
    private let cpuReader = CPUReader()
    private let memoryReader = MemoryReader()
    private let networkReader = NetworkReader()
    private lazy var diskReader = DiskReader()
    private lazy var gpuReader = GPUReader()
    private lazy var sensorReader = SensorReader()
    private lazy var powerReader = PowerReader()
    private lazy var processReader = ProcessReader()

    private var snapshot = Snapshot()
    private var cpuHistory = History()
    private var netInHistory = History()
    private var netOutHistory = History()
    private var gpuHistory = History()

    func sample(_ needs: MetricNeeds) -> Snapshot {
        if needs.contains(.cpu), let r = cpuReader.read() {
            snapshot.cpu = r.total
            snapshot.cores = r.cores
            cpuHistory.append(r.total)
            snapshot.cpuHistory = cpuHistory.values
        }
        if needs.contains(.memory) {
            snapshot.memory = memoryReader.read()
        }
        if needs.contains(.network), let r = networkReader.read() {
            snapshot.netIn = r.inRate
            snapshot.netOut = r.outRate
            netInHistory.append(r.inRate)
            netOutHistory.append(r.outRate)
            snapshot.netInHistory = netInHistory.values
            snapshot.netOutHistory = netOutHistory.values
        }
        if needs.contains(.disk) {
            snapshot.disk = diskReader.read()
        }
        if needs.contains(.gpu) {
            snapshot.gpu = gpuReader.read()
            if let g = snapshot.gpu {
                gpuHistory.append(g)
                snapshot.gpuHistory = gpuHistory.values
            }
        }
        if needs.contains(.sensors), let r = sensorReader.read(includeGPU: needs.contains(.gpu)) {
            snapshot.cpuTemp = r.cpu
            snapshot.gpuTemp = r.gpu
        }
        if needs.contains(.power), let r = powerReader.read() {
            snapshot.power = r
        }
        if needs.contains(.processes) {
            let r = processReader.read()
            snapshot.topCPU = r.topCPU
            snapshot.topMemory = r.topMemory
        }
        return snapshot
    }
}
