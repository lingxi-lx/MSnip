import AppKit
import Carbon
import MSnipCore

/// 在事件分发给窗口之前，统一丢弃别的划词工具松手后自动发来的 `⌘C`。截图、贴图、历史预览、图片编辑和拼图都把
/// `⌘C` 当作「复制图片」，新增窗口也自动受保护。焦点能自己复制文字时放行，不影响这些工具在 MSnip 的文字窗口里取词。
@MainActor
enum ExternalCopyGuard {
    private static var monitor: Any?
    private static var mouse = AutomaticCopyPolicy.Mouse()
    private static var commandPressedAt: TimeInterval?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown
        ]) { event in
            let discard = MainActor.assumeIsolated {
                shouldDiscard(event, responder: (event.window ?? NSApp.keyWindow)?.firstResponder)
            }
            return discard ? nil : event
        }
    }

    static func shouldDiscard(_ event: NSEvent, responder: NSResponder?) -> Bool {
        // 合成事件可能没有时间戳。有时间戳时按发生时间判断，主线程排队不会造成误差。
        let time = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
        switch event.type {
        case .leftMouseDown:
            mouse.pressedAt = time
            mouse.clickCount = event.clickCount
        case .leftMouseDragged:
            mouse.draggedAt = time
        case .leftMouseUp:
            mouse.releasedAt = time
        case .flagsChanged:
            commandPressedAt = event.modifierFlags.contains(.command) ? commandPressedAt ?? time : nil
        case .keyDown where event.keyCode == UInt16(kVK_ANSI_C) && event.shortcutModifiers == .command:
            guard let source = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID), source > 0,
                  !copiesText(responder) else { return false }
            // 改键工具会截走侧键事件，只有 HID 层还记得它正按着。
            mouse.otherButtonDown = (2...7).contains {
                CGMouseButton(rawValue: $0).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
            }
            guard AutomaticCopyPolicy.isAutomatic(at: time, sourcePID: source, ownPID: Int64(getpid()),
                                                  commandPressedAt: commandPressedAt, mouse: mouse) else { return false }
            MSnipLog.info(.ui, "Ignored automatic copy from another app after a mouse selection")
            return true
        default:
            break
        }
        return false
    }

    private static func copiesText(_ responder: NSResponder?) -> Bool {
        if let live = responder as? LiveTextImageView { return live.hasSelection }
        return responder?.responds(to: #selector(NSText.copy(_:))) == true
    }
}
