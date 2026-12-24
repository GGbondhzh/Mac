import Foundation
import IOKit.pwr_mgt
import Observation

/// 持有期间阻止空闲睡眠。系统超时会独立关闭断言，进程退出时也会自动清理。
final class IdleSleepAssertion {
    private let id: IOPMAssertionID

    init(type: String, timeout: TimeInterval) throws {
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription(
            type as CFString, "Pulse Keep Awake" as CFString, nil, nil, nil,
            timeout, kIOPMAssertionTimeoutActionTurnOff as CFString, &id
        )
        guard result == kIOReturnSuccess else {
            throw NSError(domain: NSMachErrorDomain, code: Int(result))
        }
        self.id = id
    }

    deinit { IOPMAssertionRelease(id) }
}

@MainActor
@Observable
final class KeepAwakeController {
    enum Mode {
        case displayAndSystem, systemOnly

        var assertionTypes: [String] {
            switch self {
            case .displayAndSystem:
                return [kIOPMAssertPreventUserIdleSystemSleep, kIOPMAssertPreventUserIdleDisplaySleep]
            case .systemOnly:
                return [kIOPMAssertPreventUserIdleSystemSleep]
            }
        }
    }

    enum Duration: Int, CaseIterable {
        case fifteenMinutes = 15, halfHour = 30, oneHour = 60, twoHours = 120
        case fourHours = 240, eightHours = 480, untilStopped = 0

        var label: String {
            if self == .untilStopped { return "直到关闭" }
            return rawValue < 60 ? "\(rawValue) 分钟" : "\(rawValue / 60) 小时"
        }

        var seconds: TimeInterval? {
            self == .untilStopped ? nil : TimeInterval(rawValue * 60)
        }
    }

    private(set) var mode: Mode = .displayAndSystem
    private(set) var duration: Duration = .oneHour
    private(set) var endDate: Date?
    private(set) var lastError: String?
    var isActive: Bool { !assertions.isEmpty }

    private var assertions: [AnyObject] = []
    @ObservationIgnored var onActivityChanged: (() -> Void)?
    @ObservationIgnored private var expiration: Task<Void, Never>?
    @ObservationIgnored private let acquire: (String, TimeInterval) throws -> AnyObject
    @ObservationIgnored private let wait: (TimeInterval) async throws -> Void

    init(acquire: @escaping (String, TimeInterval) throws -> AnyObject = {
             try IdleSleepAssertion(type: $0, timeout: $1)
         },
         wait: @escaping (TimeInterval) async throws -> Void = {
             try await Task.sleep(for: .seconds($0))
         }) {
        self.acquire = acquire
        self.wait = wait
    }

    deinit { expiration?.cancel() }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isActive else { return }
        if enabled {
            start(mode: mode, duration: duration, until: duration.seconds.map { Date().addingTimeInterval($0) })
        } else {
            expiration?.cancel()
            expiration = nil
            assertions.removeAll()
            endDate = nil
            lastError = nil
            onActivityChanged?()
        }
    }

    func setMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        if isActive {
            start(mode: newMode, duration: duration, until: endDate)
        } else {
            mode = newMode
            lastError = nil
        }
    }

    func setDuration(_ newDuration: Duration) {
        guard newDuration != duration else { return }
        if isActive {
            start(mode: mode, duration: newDuration, until: newDuration.seconds.map { Date().addingTimeInterval($0) })
        } else {
            duration = newDuration
            lastError = nil
        }
    }

    private func start(mode: Mode, duration: Duration, until end: Date?) {
        // IOKit 中 0 代表不限时，过期的定时会话不能退化为永久唤醒。
        let remaining = end?.timeIntervalSinceNow ?? 0
        guard end == nil || remaining > 0 else {
            setEnabled(false)
            return
        }
        let wasActive = isActive
        do {
            // 先申请全部新断言，失败时临时对象自动释放，旧会话仍然有效。
            assertions = try mode.assertionTypes.map { try acquire($0, ceil(remaining)) }
        } catch {
            lastError = "无法保持唤醒（系统错误 \((error as NSError).code)）"
            return
        }
        expiration?.cancel()
        expiration = nil
        self.mode = mode
        self.duration = duration
        endDate = end
        lastError = nil
        if end != nil {
            expiration = Task { [weak self, wait] in
                do { try await wait(remaining) } catch { return }
                guard !Task.isCancelled else { return }
                self?.setEnabled(false)
            }
        }
        if !wasActive { onActivityChanged?() }
    }
}
