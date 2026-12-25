import Carbon.HIToolbox
import CoreGraphics

enum SideButtonPress {
    case tracking(SideDrag)
    case consumed
}

/// 按下时记录起点和映射。使用净位移，避免在小范围内抖动时误触发。
struct SideDrag {
    let start: CGPoint
    let click: CGKeyCode
    let reverseSpaces: Bool
    private var movement = CGVector.zero
    private static let threshold: CGFloat = 40

    init(start: CGPoint, click: CGKeyCode, reverseSpaces: Bool) {
        self.start = start
        self.click = click
        self.reverseSpaces = reverseSpaces
    }

    mutating func update(_ event: CGEvent) -> CGKeyCode? {
        if event.type == .otherMouseDragged {
            movement.dx += CGFloat(event.getIntegerValueField(.mouseEventDeltaX))
            movement.dy += CGFloat(event.getIntegerValueField(.mouseEventDeltaY))
        }

        // 个别驱动只在抬起时给出新坐标。指针碰到屏幕边缘时仍可用相对位移判断。
        let position = event.location
        let offset = CGVector(dx: position.x - start.x, dy: position.y - start.y)
        let delta = max(abs(offset.dx), abs(offset.dy)) >= Self.threshold ? offset : movement
        guard max(abs(delta.dx), abs(delta.dy)) >= Self.threshold else { return nil }
        if abs(delta.dy) >= abs(delta.dx) {
            return CGKeyCode(delta.dy < 0 ? kVK_UpArrow : kVK_DownArrow)
        }
        // 跟随触控板手势：内容向左滑动时显示右侧空间。
        let next = (delta.dx < 0) != reverseSpaces
        return CGKeyCode(next ? kVK_RightArrow : kVK_LeftArrow)
    }
}
