import CoreGraphics
import Foundation
import MSnipCore

func testTextCursorEvidence() {
    let beam = CGSize(width: 23, height: 22), hot = CGPoint(x: 12, y: 11)
    func text(_ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat) -> Bool {
        SelectionGestureFilter.isTextCursor(size: CGSize(width: w, height: h), hotSpot: CGPoint(x: x, y: y), like: beam, beamHotSpot: hot)
    }
    check(text(23, 22, 12, 11) && text(46, 44, 24, 22), "I 形光标及放大后的 I 形光标都能证明正在选文字")
    for (w, h, x, y) in [(28, 40, 5, 5), (24, 24, 11, 11), (32, 32, 15, 16), (32, 32, 12, 8), (24, 24, 12, 12),
                         (24, 24, 12, 11), (24, 24, 12, 13), (30, 24, 15, 12), (24, 28, 12, 14), (16, 16, 8, 8), (0, 0, 0, 0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        check(!text(w, h, x, y), "箭头、十字、抓手和缩放光标不能当作选中文字的证据：\(w)×\(h)")
    }
}

func testAutomaticCopyPolicy() {
    typealias Mouse = AutomaticCopyPolicy.Mouse
    func automatic(_ time: TimeInterval, _ mouse: Mouse, source: Int64 = 9, command: TimeInterval? = nil) -> Bool {
        AutomaticCopyPolicy.isAutomatic(at: time, sourcePID: source, ownPID: 7, commandPressedAt: command, mouse: mouse)
    }
    let drag = Mouse(pressedAt: 9, draggedAt: 9.9, releasedAt: 10)
    for delay in [0, 0.008, 0.249, 0.25, 0.4, 0.8, 0.99] {
        check(automatic(10 + delay, drag), "拖拽松手 \(delay) 秒后，划词工具发来的 ⌘C 应丢弃")
        check(!automatic(10 + delay, drag, source: 0), "键盘按下的 ⌘C 任何时候都要立即生效")
        check(!automatic(10 + delay, drag, source: 7), "本应用自己发出的按键不受影响")
    }
    check(!automatic(11, drag) && !automatic(60, drag), "松手 1 秒后恢复接受其他应用发来的复制")
    check(!automatic(5, Mouse()), "没有操作过鼠标时不拦截")
    check(!automatic(10.3, Mouse(pressedAt: 9.9, draggedAt: 2, releasedAt: 10)), "普通单击不会触发划词")
    check(automatic(10.3, Mouse(pressedAt: 9.9, draggedAt: 2, releasedAt: 10, clickCount: 2)), "快速点两下也会触发划词")
    check(automatic(10.35, Mouse(pressedAt: 10.2, draggedAt: 9.9, releasedAt: 10.25)), "拖完马上点工具栏，迟到的 ⌘C 仍应丢弃")
    check(automatic(10.35, Mouse(pressedAt: 10.2, draggedAt: 10.3, releasedAt: 10)), "已经开始下一次拖拽时也应丢弃")
    var side = drag
    side.otherButtonDown = true
    check(!automatic(10.21, side), "正按着映射成复制的鼠标侧键时应立即生效")
    check(!automatic(10.5, drag, command: 10.4), "远程控制或改键工具里有人按住 ⌘ 再按 C，应立即生效")
    check(automatic(10.5, drag, command: 10.495), "工具连同 ⌘ 一起合成时仍应丢弃")
    check(automatic(10.5, drag, command: 9.2), "松手前遗留的 ⌘ 状态不能证明是用户在复制")
}
