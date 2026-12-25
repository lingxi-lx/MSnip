import Foundation

/// 豆包、PopClip 等划词工具在拖选或双击松手后，会向键盘焦点合成一次 `⌘C` 取词。MSnip 的图片窗口没有文字可取，
/// 执行它会结束截图或覆盖剪贴板（#64、#95）。这里只用窗口实际收到的事件判断，两类系统状态都不可靠：
/// - `keyState` / `flagsState`：合成按键发到 `cghidEventTap` 时，只要带 ⌘ 标记就会记成物理 ⌘ 按下，抬起后也不恢复；
/// - `secondsSinceLastEventType`：不是实时的，实测会落后一两秒，按下、拖动和松手返回同一个旧时间。
public enum AutomaticCopyPolicy {
    /// 最近的鼠标操作，时间为系统启动后的秒数。
    public struct Mouse {
        public var pressedAt: TimeInterval
        public var draggedAt: TimeInterval
        public var releasedAt: TimeInterval
        public var clickCount: Int
        /// 收到 `⌘C` 时正按着侧键等其他鼠标键。改键工具常把它们映射成 `⌘C`
        public var otherButtonDown: Bool

        public init(pressedAt: TimeInterval = -.infinity, draggedAt: TimeInterval = -.infinity,
                    releasedAt: TimeInterval = -.infinity, clickCount: Int = 1, otherButtonDown: Bool = false) {
            self.pressedAt = pressedAt
            self.draggedAt = draggedAt
            self.releasedAt = releasedAt
            self.clickCount = clickCount
            self.otherButtonDown = otherButtonDown
        }

        /// 最近一次会触发划词的操作何时结束。拖完马上又单击时，前一次拖拽引来的 `⌘C` 可能还在路上，仍按那次拖拽算。
        var selectionEndedAt: TimeInterval {
            draggedAt >= pressedAt || clickCount >= 2 ? max(draggedAt, releasedAt) : draggedAt
        }
    }

    /// 划词工具通常先读辅助功能选区，失败后才发 `⌘C`，常见 0.1–0.6 秒，留出余量。
    static let watchSeconds: TimeInterval = 1.0
    /// 工具合成的 ⌘ 与 C 几乎同时到达，人按住 ⌘ 再按 C 至少隔几十毫秒。
    static let chordSeconds: TimeInterval = 0.04

    /// `commandPressedAt` 是窗口实际收到 ⌘ 按下事件的时间，只带 ⌘ 标记的合成 `⌘C` 不会产生这个事件。
    public static func isAutomatic(at time: TimeInterval, sourcePID: Int64, ownPID: Int64,
                                   commandPressedAt: TimeInterval?, mouse: Mouse) -> Bool {
        // 键盘和虚拟键盘驱动（如 Karabiner）的事件没有来源进程，永远放行。
        guard sourcePID > 0, sourcePID != ownPID else { return false }
        let ended = mouse.selectionEndedAt
        guard time - ended < watchSeconds, !mouse.otherButtonDown else { return false }
        if let pressed = commandPressedAt, pressed >= ended, time - pressed >= chordSeconds { return false }
        return true
    }
}
