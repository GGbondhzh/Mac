import Carbon.HIToolbox
import CoreGraphics
import Foundation

struct MouseOptions: Codable, Equatable {
    enum Speed: Int, Codable {
        case slow = 32, normal = 48, fast = 72
    }

    var enabled = false
    var smooth = true
    var speed: Speed = .normal
    var reverse = false
    var sideButtons = true
    var swapButtons = false

    var eventMask: CGEventMask {
        guard enabled else { return 0 }
        var mask: CGEventMask = 0
        if smooth || reverse { mask |= 1 << CGEventType.scrollWheel.rawValue }
        if sideButtons {
            for type in [CGEventType.otherMouseDown, .otherMouseDragged, .otherMouseUp] {
                mask |= 1 << type.rawValue
            }
        }
        return mask
    }
}

/// 只转换事件，不直接发送到系统。返回 true 时由调用方拦下原始事件。
struct MouseEventFilter {
    private static let marker: Int64 = 0x50554C53454D // PULSEM
    private static let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
    private var heldButtons = Set<Int64>()
    private var animation = ScrollAnimation()
    private var location = CGPoint.zero
    private var flags: CGEventFlags = []
    var isScrolling: Bool { animation.isActive }

    mutating func cancelScroll() { animation.reset() }

    mutating func handle(_ event: CGEvent, options: MouseOptions, at time: TimeInterval,
                         emit: (CGEvent) -> Void) -> Bool {
        guard options.enabled, event.getIntegerValueField(.eventSourceUserData) != Self.marker else {
            return false
        }
        switch event.type {
        case .scrollWheel:
            return scroll(event, options: options, at: time, emit: emit)
        case .otherMouseDown, .otherMouseDragged, .otherMouseUp:
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            if event.type == .otherMouseUp { return heldButtons.remove(button) != nil }
            if heldButtons.contains(button) { return true }
            guard event.type == .otherMouseDown else { return false }
            guard options.sideButtons, button == 3 || button == 4,
                  event.getIntegerValueField(.mouseEventSubtype) == 0,
                  event.flags.isDisjoint(with: Self.modifiers) else { return false }

            let back = (button == 3) != options.swapButtons
            let key = CGKeyCode(back ? kVK_ANSI_LeftBracket : kVK_ANSI_RightBracket)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
            animation.reset()
            heldButtons.insert(button)
            down.flags = .maskCommand
            up.flags = .maskCommand
            emit(down)
            emit(up)
            return true
        default:
            return false
        }
    }

    private mutating func scroll(_ event: CGEvent, options: MouseOptions, at time: TimeInterval,
                                 emit: (CGEvent) -> Void) -> Bool {
        // 跳过触控板、连续滚动设备、横滚和带修饰键的操作（如缩放）。
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 0,
              event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 0,
              event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) == 0,
              event.flags.isDisjoint(with: Self.modifiers) else {
            animation.reset()
            return false
        }

        let lines = event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
        let points = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        guard options.smooth else {
            if options.reverse {
                // 写行数会让 Quartz 重算另两个字段，必须先读完原值再依次写回。
                event.setDoubleValueField(.scrollWheelEventDeltaAxis1, value: -lines)
                event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: -points)
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixed)
            }
            return false
        }
        var distance = points != 0 ? points : 10 * (fixed != 0 ? fixed : lines)
        guard distance != 0 else { return false }
        if options.reverse { distance = -distance }

        // 慢滚一格也有足够位移，快速滚动仍沿用系统给出的较大距离。
        let factor = max(1, abs(distance) / Double(MouseOptions.Speed.normal.rawValue))
        let pixels = Int(min(4096, factor * Double(options.speed.rawValue)).rounded())
        // 快速移到别的窗口或窗格后，不把上一次滚动剩余的距离带过去。
        let point = event.location
        if abs(point.x - location.x) > 48 || abs(point.y - location.y) > 48 {
            animation.reset()
        }
        location = point
        flags = event.flags
        animation.add(pixels: distance < 0 ? -pixels : pixels, at: time)
        guard let first = frame(at: time) else { return false }
        emit(first)
        return true
    }

    mutating func frame(at time: TimeInterval) -> CGEvent? {
        let pixels = animation.step(at: time)
        guard pixels != 0 else { return nil }
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(clamping: pixels), wheel2: 0, wheel3: 0) else {
            animation.reset()
            return nil
        }
        event.location = location
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        return event
    }
}
