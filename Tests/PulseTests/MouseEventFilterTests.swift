import Carbon.HIToolbox
import CoreGraphics
import Testing
@testable import Pulse

struct MouseEventFilterTests {
    // 仅在内存中构造、收集事件，不安装监听器，也不向系统发送事件。
    private final class Harness {
        var options = MouseOptions(enabled: true)
        var filter = MouseEventFilter()
        var output: [CGEvent] = []

        func handle(_ event: CGEvent) -> Bool {
            filter.handle(event, options: options, at: 0) { output.append($0) }
        }
    }

    private func wheel(_ unit: CGScrollEventUnit = .line, flags: CGEventFlags = []) throws -> CGEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2,
                                         wheel1: 1, wheel2: 0, wheel3: 0))
        event.location = CGPoint(x: 120, y: 80)
        event.flags = flags
        return event
    }

    private func button(_ number: Int64, _ type: CGEventType, flags: CGEventFlags = []) throws -> CGEvent {
        let event = try #require(CGEvent(mouseEventSource: nil, mouseType: type,
                                         mouseCursorPosition: .zero, mouseButton: .center))
        event.setIntegerValueField(.mouseEventButtonNumber, value: number)
        event.flags = flags
        return event
    }

    @Test func onlyEnabledFeaturesRequestEvents() throws {
        let h = Harness()
        let scroll: CGEventMask = 1 << CGEventType.scrollWheel.rawValue
        let side: CGEventMask = [CGEventType.otherMouseDown, .otherMouseDragged, .otherMouseUp]
            .reduce(0) { $0 | (1 << $1.rawValue) }
        h.options = MouseOptions()
        #expect(h.options.eventMask == 0)
        #expect(try !h.handle(wheel()))
        #expect(try !h.handle(button(3, .otherMouseDown)))
        #expect(h.output.isEmpty)
        h.options.enabled = true
        #expect(h.options.eventMask == (scroll | side))
        h.options.smooth = false
        #expect(h.options.eventMask == side)
        h.options.sideButtons = false
        #expect(h.options.eventMask == 0)
        h.options.reverse = true
        #expect(h.options.eventMask == scroll)
    }

    @Test func otherScrollSourcesPassThroughAndCancelAnimation() throws {
        var events = try [wheel(.pixel), wheel(flags: .maskControl), wheel(flags: .maskCommand),
                          wheel(flags: .maskAlternate), wheel(flags: .maskShift), wheel(flags: .maskSecondaryFn)]
        for field in [CGEventField.scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase,
                      .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2] {
            let event = try wheel()
            event.setDoubleValueField(field, value: 1)
            events.append(event)
        }
        for event in events {
            let h = Harness()
            h.options.reverse = true
            #expect(try h.handle(wheel()))
            #expect(!h.handle(event))
            #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 1)
            #expect(!h.filter.isScrolling)
            #expect(h.output.count == 1)
        }
    }

    @Test func reversalPreservesAllNativeUnits() throws {
        let h = Harness()
        h.options.smooth = false
        h.options.reverse = true
        let event = try wheel()
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 1.25)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 13)
        #expect(!h.handle(event))
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -1)
        #expect(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == -1.25)
        #expect(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -13)
        #expect(h.output.isEmpty)
    }

    @Test func smoothScrollEmitsImmediatelyAndIgnoresItsOwnFrames() throws {
        for speed in [MouseOptions.Speed.slow, .normal, .fast] {
            let h = Harness()
            h.options.speed = speed
            h.options.reverse = true
            let input = try wheel(flags: .maskAlphaShift)
            #expect(h.handle(input))
            let first = try #require(h.output.first)
            #expect(first.location == input.location && first.flags == input.flags)
            #expect(first.getIntegerValueField(.scrollWheelEventIsContinuous) == 1)
            #expect(!h.handle(first))
            #expect(h.output.count == 1 && h.filter.isScrolling)
            let finalFrame = h.filter.frame(at: 1)
            let last = try #require(finalFrame)
            let start = first.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
            let tail = last.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
            #expect(start < 0 && tail < 0)
            #expect(start + tail == -Int64(speed.rawValue))
            #expect(!h.filter.isScrolling)
        }
    }

    @Test func movingToAnotherPaneDropsThePreviousScrollTail() throws {
        let h = Harness()
        #expect(try h.handle(wheel()))
        let second = try wheel()
        second.location.x += 320
        #expect(h.handle(second))
        let tail = h.filter.frame(at: 1)
        let last = try #require(tail)
        #expect(last.location == second.location)
        let first = try #require(h.output.last)
        #expect(first.location == second.location)
        let pixels = first.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
            + last.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        #expect(pixels == Int64(h.options.speed.rawValue))
    }

    @Test func fastScrollUsesPixelDistanceWithLineFallbacks() throws {
        for (points, fixed, expected) in [(92, 7.5, 92), (0, 7.5, 75), (0, 0, 60)] {
            let h = Harness()
            let input = try wheel()
            // 设置行数会重算其他两个字段，需要最后单独指定其值。
            input.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 6)
            input.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: fixed)
            input.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(points))
            #expect(h.handle(input))
            if let last = h.filter.frame(at: 1) { h.output.append(last) }
            let pixels = h.output.reduce(0) { $0 + $1.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) }
            #expect(pixels == Int64(expected))
        }
    }

    @Test func onlyMappedSideButtonSequencesAreConsumed() throws {
        for (swap, back, forward) in [(false, 3, 4), (true, 4, 3)] {
            for (id, expectedKey) in [(back, kVK_ANSI_LeftBracket), (forward, kVK_ANSI_RightBracket)] {
                let h = Harness()
                h.options.swapButtons = swap
                let number = Int64(id)
                #expect(try h.handle(button(number, .otherMouseDown)))
                #expect(try h.handle(button(number, .otherMouseDown)))
                h.filter.cancelScroll()
                #expect(try h.handle(button(number, .otherMouseDragged)))
                #expect(try h.handle(button(number, .otherMouseUp, flags: .maskShift)))
                #expect(try !h.handle(button(number, .otherMouseUp)))
                #expect(h.output.map(\.type) == [.keyDown, .keyUp])
                for key in h.output {
                    #expect(key.flags == .maskCommand)
                    #expect(key.getIntegerValueField(.keyboardEventKeycode) == Int64(expectedKey))
                }
            }
        }
        let h = Harness()
        #expect(try !h.handle(button(2, .otherMouseDown)))
        #expect(try !h.handle(button(3, .otherMouseDown, flags: .maskCommand)))
        #expect(try !h.handle(button(3, .otherMouseDragged)))
        #expect(try !h.handle(button(3, .otherMouseUp)))
        h.options.sideButtons = false
        #expect(try !h.handle(button(4, .otherMouseDown)))
        #expect(h.output.isEmpty)
    }
}
