import Carbon.HIToolbox
import Foundation

extension Notification.Name {
    static let pulseEmergencyBuiltinOn = Notification.Name("PulseEmergencyBuiltinOn")
}

/// 全局快捷键 ⌃⌥⌘B：强制打开内建屏（黑屏时的手动逃生口）。
/// 用 Carbon RegisterEventHotKey，不需要辅助功能权限。
enum EmergencyHotKey {
    nonisolated(unsafe) private static var ref: EventHotKeyRef?

    static func register() {
        guard ref == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .pulseEmergencyBuiltinOn, object: nil)
            }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x50554C53), id: 1) // 'PULS'
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_B),
                                         UInt32(cmdKey | optionKey | controlKey),
                                         id, GetApplicationEventTarget(), 0, &ref)
        DisplayLog.write("emergency hotkey ⌃⌥⌘B register status=\(status)")
    }
}
