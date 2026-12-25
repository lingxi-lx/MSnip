import CoreGraphics
import Foundation
import MSnipCore

func testTextCursorEvidence() {
    let beam = CGSize(width: 23, height: 22), hot = CGPoint(x: 12, y: 11)
    func text(_ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat) -> Bool {
        SelectionGestureFilter.isTextCursor(size: CGSize(width: w, height: h), hotSpot: CGPoint(x: x, y: y), like: beam, beamHotSpot: hot)
    }
    check(text(23, 22, 12, 11) && text(46, 44, 24, 22) && text(22, 21, 11, 10),
          "I 形、放大后的 I 形和竖排文字光标都能证明正在选文字")
    for (w, h, x, y) in [(28, 40, 5, 5), (24, 24, 11, 11), (32, 32, 15, 16), (32, 32, 12, 8), (24, 24, 12, 12),
                         (24, 24, 12, 11), (24, 24, 12, 13), (30, 24, 15, 12), (24, 28, 12, 14), (16, 16, 8, 8), (0, 0, 0, 0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        check(!text(w, h, x, y), "箭头、十字、抓手和缩放光标不能当作选中文字的证据：\(w)×\(h)")
    }
}

func testAutomaticCopyPolicy() {
    /// 9 秒按下、10 秒松手的一次操作，`drag` 为空表示没有拖动。
    func after(drag: TimeInterval? = 9.9, clicks: Int = 1, _ more: (inout AutomaticCopyPolicy) -> Void = { _ in }) -> AutomaticCopyPolicy {
        var policy = AutomaticCopyPolicy()
        policy.mouseDown(clickCount: clicks)
        if let drag { policy.mouseDragged(at: drag) }
        policy.mouseUp(at: 10)
        more(&policy)
        return policy
    }
    for delay in [0, 0.008, 0.249, 0.25, 0.4, 0.8, 0.99] {
        check(after().isAutomaticCopy(at: 10 + delay), "拖拽松手 \(delay) 秒后，划词工具发来的 ⌘C 应丢弃")
    }
    check(!after().isAutomaticCopy(at: 11) && !after().isAutomaticCopy(at: 60), "松手 1 秒后恢复接受其他应用发来的复制")
    check(!AutomaticCopyPolicy().isAutomaticCopy(at: 5), "没有操作过鼠标时不拦截")
    check(!after(drag: nil).isAutomaticCopy(at: 10.3), "普通单击不会触发划词")
    check(after(drag: nil, clicks: 2).isAutomaticCopy(at: 10.3), "快速点两下也会触发划词")
    check(after { $0.mouseDown(clickCount: 1); $0.mouseUp(at: 10.25) }.isAutomaticCopy(at: 10.35), "拖完马上点工具栏，迟到的 ⌘C 仍应丢弃")
    check(!after { $0.mouseDown(clickCount: 1); $0.mouseUp(at: 10.9) }.isAutomaticCopy(at: 11.1), "之后的单击不能延长上一次拖拽的保护时间")
    check(after { $0.mouseDown(clickCount: 1); $0.mouseDragged(at: 12) }.isAutomaticCopy(at: 12.01), "拖拽途中也应丢弃")

    func command(_ time: TimeInterval, keyboard: Bool = false) -> (inout AutomaticCopyPolicy) -> Void {
        { $0.modifiersChanged(command: true, isKeyboardCommandKey: keyboard, at: time) }
    }
    check(!after(command(10.4)).isAutomaticCopy(at: 10.5), "远程控制或改键工具里有人按住 ⌘ 再按 C，应立即生效")
    check(!after { command(10.4)(&$0); command(10.49)(&$0) }.isAutomaticCopy(at: 10.5), "按住 ⌘ 时再按其他修饰键，仍从 ⌘ 按下时算起")
    check(after(command(10.495)).isAutomaticCopy(at: 10.5), "工具连同 ⌘ 一起合成时仍应丢弃")
    check(after(command(9.2)).isAutomaticCopy(at: 10.5), "松手前遗留的 ⌘ 状态不能证明是用户在复制")
    check(after { command(10.4)(&$0); $0.modifiersChanged(command: false, isKeyboardCommandKey: false, at: 10.45) }
        .isAutomaticCopy(at: 10.5), "⌘ 已松开后应恢复拦截")
    check(!after(command(9.2, keyboard: true)).isAutomaticCopy(at: 10.01), "键盘上的 ⌘ 正按着时，改键工具转发的 C 应立即生效")
    check(after { command(9.2, keyboard: true)(&$0); $0.releaseKeyboardCommand() }.isAutomaticCopy(at: 10.01), "键盘上的 ⌘ 松开后应恢复拦截")
}
