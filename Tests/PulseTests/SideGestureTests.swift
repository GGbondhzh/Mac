import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import Pulse

struct SideGestureTests {
    private final class Input {
        var options = MouseOptions(enabled: true)
        private var filter = MouseEventFilter()
        private let button: Int64
        private(set) var keys: [CGEvent] = []

        init(_ button: Int64 = 3) { self.button = button }

        // 只收集按键序列，不投递事件。位置和相对位移分开指定，可模拟光标到达屏幕边缘。
        func send(_ type: CGEventType, x: Int = 0, y: Int = 0, dx: Int64 = 0, dy: Int64 = 0) throws {
            let event = try #require(CGEvent(mouseEventSource: nil, mouseType: type,
                                             mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .center))
            event.flags = []
            event.setIntegerValueField(.mouseEventButtonNumber, value: button)
            event.setIntegerValueField(.mouseEventDeltaX, value: dx)
            event.setIntegerValueField(.mouseEventDeltaY, value: dy)
            let consumed = filter.handle(event, options: options, at: 0) {
                if $0.type != .flagsChanged { keys.append($0) }
            }
            #expect(consumed)
        }

        func expectShortcut(_ code: Int, _ modifier: CGEventFlags) {
            #expect(keys.map(\.type) == [.keyDown, .keyUp])
            for event in keys {
                #expect(event.getIntegerValueField(.keyboardEventKeycode) == Int64(code))
                #expect(event.flags.intersection([.maskControl, .maskCommand, .maskShift, .maskAlternate]) == modifier)
            }
        }
    }

    @Test func oldPreferencesKeepTheirValuesAndNewSettingsRoundTrip() throws {
        let old: [String: Any] = ["enabled": true, "smooth": false, "speed": 72,
                                  "reverse": true, "sideButtons": true, "swapButtons": true]
        let data = try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0)
        let decoder = PropertyListDecoder()
        var options = try decoder.decode(MouseOptions.self, from: data)
        #expect(options.enabled && !options.smooth && options.speed == .fast)
        #expect(options.reverse && options.sideButtons && options.swapButtons)
        #expect(options.gestureButtons == .both && !options.reverseSpaces)
        options.gestureButtons = .button5
        options.reverseSpaces = true
        let encoded = try PropertyListEncoder().encode(options)
        #expect(try decoder.decode(MouseOptions.self, from: encoded) == options)
    }

    @Test func smallMovementsOnlyNavigateOnRelease() throws {
        for (button, key) in [(3, kVK_ANSI_LeftBracket), (4, kVK_ANSI_RightBracket)] {
            let input = Input(Int64(button))
            try input.send(.otherMouseDown)
            try input.send(.otherMouseDragged, x: 39, dx: 39)
            #expect(input.keys.isEmpty)
            try input.send(.otherMouseUp, x: 39)
            input.expectShortcut(key, .maskCommand)
        }
    }

    @Test func crossingThresholdFiresOnceEvenAfterDraggingBack() throws {
        for (dx, dy, key) in [(0, -40, kVK_UpArrow), (0, 40, kVK_DownArrow),
                              (-40, 0, kVK_RightArrow), (40, 0, kVK_LeftArrow)] {
            let input = Input()
            try input.send(.otherMouseDown)
            try input.send(.otherMouseDragged, x: dx, y: dy, dx: Int64(dx), dy: Int64(dy))
            input.expectShortcut(key, .maskControl)
            try input.send(.otherMouseDragged, x: -dx, y: -dy)
            try input.send(.otherMouseUp)
            input.expectShortcut(key, .maskControl)
        }
    }

    @Test func deltasAccumulateEvenWhenPointerCannotMove() throws {
        let input = Input(4)
        try input.send(.otherMouseDown)
        try input.send(.otherMouseDragged, dx: -22)
        #expect(input.keys.isEmpty)
        try input.send(.otherMouseDragged, dx: -18)
        input.expectShortcut(kVK_RightArrow, .maskControl)
        try input.send(.otherMouseUp)
        input.expectShortcut(kVK_RightArrow, .maskControl)
    }

    @Test func releaseLocationRecoversMissingDragsAndOnlyReversesSpaces() throws {
        for (dx, dy, key) in [(-60, 0, kVK_LeftArrow), (60, 0, kVK_RightArrow), (0, -60, kVK_UpArrow)] {
            let input = Input()
            input.options.reverseSpaces = true
            try input.send(.otherMouseDown, x: 180, y: 100)
            try input.send(.otherMouseUp, x: 180 + dx, y: 100 + dy)
            input.expectShortcut(key, .maskControl)
        }
    }

    @Test func onlySelectedButtonsWaitForGestures() throws {
        for number: Int64 in [3, 4] {
            let modes = [MouseOptions().gestureButtons, .button4, .button5, .off]
            for mode in modes {
                let input = Input(number)
                input.options.gestureButtons = mode
                let selected = mode == .both || mode == (number == 3 ? .button4 : .button5)
                let key = number == 3 ? kVK_ANSI_LeftBracket : kVK_ANSI_RightBracket
                try input.send(.otherMouseDown)
                if selected { #expect(input.keys.isEmpty) }
                else { input.expectShortcut(key, .maskCommand) }
                try input.send(.otherMouseDragged, dx: 70)
                try input.send(.otherMouseUp)
                if selected { input.expectShortcut(kVK_LeftArrow, .maskControl) }
                else { input.expectShortcut(key, .maskCommand) }
            }
        }
    }
}
