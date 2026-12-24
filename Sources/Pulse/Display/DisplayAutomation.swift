import AppKit

/// 只根据稳定的显示器状态判断插拔。睡眠期间的空列表不代表外屏已断开。
struct DisplayAutomation {
    enum Action {
        case wait, unchanged, restore, disable
    }

    static let finalCheckDelay: TimeInterval = 5
    static let checkDelays = [0, 0.3, 1, 2.5, finalCheckDelay]

    private var systemAsleep = false
    private var screensAsleep = false
    private var lastWake: TimeInterval?
    private var hadExternal = false
    // nil 表示睡前没有外屏，唤醒时插入的外屏仍按自动关闭设置处理。
    private var resumeBuiltinOff: Bool?

    var isAsleep: Bool { systemAsleep || screensAsleep }
    // 系统先醒时允许复查，但在屏幕唤醒或等待超时前不改配置。
    var canCheckDisplays: Bool { !isAsleep || lastWake != nil }

    mutating func powerChanged(_ name: Notification.Name, builtinDisabled: Bool, now: TimeInterval) {
        switch name {
        case NSWorkspace.willSleepNotification:
            systemAsleep = true
            lastWake = nil
        case NSWorkspace.screensDidSleepNotification:
            screensAsleep = true
            lastWake = nil
        case NSWorkspace.didWakeNotification:
            systemAsleep = false
            beginWake(builtinDisabled: builtinDisabled, now: now)
        case NSWorkspace.screensDidWakeNotification:
            screensAsleep = false
            if !systemAsleep { beginWake(builtinDisabled: builtinDisabled, now: now) }
        default: break
        }
    }

    private mutating func beginWake(builtinDisabled: Bool, now: TimeInterval) {
        lastWake = now
        resumeBuiltinOff = hadExternal || builtinDisabled ? builtinDisabled : nil
    }

    /// 手动打开（包括紧急快捷键）优先于唤醒后的复查。
    mutating func userEnabledBuiltin() {
        resumeBuiltinOff = false
    }

    mutating func evaluate(hasExternal: Bool, builtinActive: Bool, externalAsleep: Bool,
                           autoDisable: Bool, now: TimeInterval) -> Action {
        guard canCheckDisplays else { return .wait }
        let sinceWake = lastWake.map { now - $0 } ?? .infinity
        if screensAsleep {
            // 睡眠中拔线可能收不到屏幕唤醒通知，最后一次复查时允许恢复内屏。
            guard sinceWake >= Self.finalCheckDelay, !externalAsleep else { return .wait }
            screensAsleep = false
        }
        if !hasExternal {
            // 短暂掉线时先等外屏，超时后优先保证有屏可用。
            if externalAsleep || sinceWake < 2 { return .wait }
            hadExternal = false
            return builtinActive ? .unchanged : .restore
        }

        let connected = !hadExternal
        hadExternal = true
        guard builtinActive else { return .unchanged }
        // 即使中途为安全起见恢复了内屏，仍保留睡前的选择，覆盖唤醒后的分次复查。
        if sinceWake <= Self.finalCheckDelay + 1, let resumeBuiltinOff {
            return resumeBuiltinOff ? .disable : .unchanged
        }
        return connected && autoDisable ? .disable : .unchanged
    }
}
