import Foundation

/// 豆包、PopClip 等划词工具在拖选或双击松手后，会向键盘焦点合成一次 `⌘C` 取词。MSnip 的图片窗口没有文字可取，
/// 执行它会结束截图或覆盖剪贴板（#64、#95）。这里只用窗口实际收到的事件判断，两类系统状态都不可靠：
/// - `keyState` / `flagsState`：合成按键发到 `cghidEventTap` 时，只要带 ⌘ 标记就会记成物理 ⌘ 按下，抬起后也不恢复；
/// - `secondsSinceLastEventType`：不是实时的，实测会落后一两秒，按下、拖动和松手返回同一个旧时间。
public struct AutomaticCopyPolicy {
    /// 划词工具通常先读辅助功能选区，失败后才发 `⌘C`，常见 0.1–0.6 秒，留出余量。
    static let watchSeconds: TimeInterval = 1.0
    /// 工具合成的 ⌘ 与 C 几乎同时到达，人按住 ⌘ 再按 C 至少隔几十毫秒。
    static let chordSeconds: TimeInterval = 0.04

    // 时间都是开机后的秒数，-1 表示没有发生过。初值用常量，编译器才能省掉全局变量的一次性初始化。
    /// 最近一次拖拽或双击的结束时间。拖完马上又单击时不清除，前一次拖拽引来的 `⌘C` 可能还在路上。
    private var selectedAt: TimeInterval = -1
    private var isSelecting = false
    /// 窗口实际收到 ⌘ 按下事件的时间，只带 ⌘ 标记的合成 `⌘C` 不会产生这个事件。
    private var commandPressedAt: TimeInterval = -1
    /// 键盘上的 ⌘ 正按着。此时改键工具转发的 C 就是用户在复制，不论 ⌘ 在松手前还是松手后按下（#91）。
    private var keyboardCommandHeld = false

    public init() {}

    public mutating func mouseDown(clickCount: Int) { isSelecting = clickCount >= 2 }

    public mutating func mouseDragged(at time: TimeInterval) {
        isSelecting = true
        selectedAt = time
    }

    public mutating func mouseUp(at time: TimeInterval) {
        if isSelecting { selectedAt = time }
    }

    /// 来自键盘或鼠标的操作不带 ⌘，说明 ⌘ 已松开，即使松开时焦点在别的应用。
    public mutating func releaseKeyboardCommand() { keyboardCommandHeld = false }

    /// 合成按键会让系统误记 ⌘，随后按 Shift 等键也可能带上 ⌘ 标记，所以键盘状态只认 ⌘ 键本身。
    public mutating func modifiersChanged(command: Bool, isKeyboardCommandKey: Bool, at time: TimeInterval) {
        guard command else { commandPressedAt = -1; return }
        if commandPressedAt < 0 { commandPressedAt = time }
        if isKeyboardCommandKey { keyboardCommandHeld = true }
    }

    /// 只用于来自其他进程的 `⌘C`。键盘和虚拟键盘驱动（如 Karabiner）的事件没有来源进程，永远放行。
    public func isAutomaticCopy(at time: TimeInterval) -> Bool {
        guard !keyboardCommandHeld, time - selectedAt < Self.watchSeconds else { return false }
        return commandPressedAt < selectedAt || time - commandPressedAt < Self.chordSeconds
    }
}
