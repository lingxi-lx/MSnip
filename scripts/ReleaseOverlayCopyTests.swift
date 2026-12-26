import AppKit
import Carbon
import MSnipCore

/// 离屏走真实的选区和按键路由。只使用生成的底图，不发全局按键，不写系统剪贴板。
@MainActor
enum ReleaseOverlayCopyTests {
    private static func check(_ result: Bool, _ message: String) {
        if !result { fputs("❌ 截图回归失败：\(message)\n", stderr); exit(1) }
    }

    private static func checkCaptureState() {
        let owner = AppController(config: AppConfig())
        check(owner.beginScreenRead() && owner.hasActiveCapture && !owner.beginScreenRead(), "抓屏尚未完成时允许重复进入")
        owner.endScreenRead()
        owner.activeSession = OverlaySession()
        check(!owner.beginScreenRead(), "框选期间允许重复抓屏")
        owner.activeSession = nil
        owner.activeLongShot = LongShotSession()
        check(!owner.beginScreenRead(), "长截图期间允许重复抓屏")
        owner.activeLongShot = nil
        owner.activeRecording = RegionRecordingSession()
        check(owner.hasActiveCapture && !owner.isTakingScreenshot, "录屏与文本翻译应能共存")
        owner.activeRecording = nil
        check(!owner.hasActiveCapture && owner.beginScreenRead(), "会话结束后无法重新抓屏")
        owner.endScreenRead()
        print("  ✓ 抓屏、框选、长图与录屏的互斥检查")
    }

    /// 底图色域不匹配时，提交图层会临时转换整屏像素。用两个标准色域覆盖不同的显示器默认值。
    private static func checkFrozenImage(on screen: NSScreen) {
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            for scale: CGFloat in [1, 2] {
                let space = CGColorSpace(name: name)!
                let width = Int(screen.frame.width * scale)
                let ctx = CGContext(data: nil, width: width, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let image = ctx.makeImage()!
                let view = OverlayView(
                    snapshot: ScreenSnapshot(screen: screen, displayID: 0, cgImage: image),
                    regionDetector: RegionDetector(windows: [], chrome: .empty, primaryScreenHeight: screen.frame.height),
                    initialColorIndex: 0, initialLineWidth: 2, colorCopyFormat: .hex,
                    showShortcutTips: false, lastHistorySelection: nil, pinHint: ""
                )
                let window = OverlayWindow(screen: screen, contentView: view)
                let layer = window.contentView?.layer
                check(window.colorSpace?.cgColorSpace.map { CFEqual($0, space) } == true, "冻结窗口未沿用底图色域")
                check(layer?.contents as AnyObject? === image && layer?.contentsScale == scale, "冻结底图被替换或缩放比例错误")
            }
        }
        print("  ✓ 冻结窗口沿用 sRGB 和 Display P3 底图与原始缩放比例")
    }

    private static func checkHistoryDrag(_ image: CGImage) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let queue = DispatchQueue(label: "msnip.tests.history-drag")
        let ring = CaptureHistoryRing(directoryURL: directory, maxCount: 2, ioQueue: queue)
        let board = NSPasteboard.withUniqueName()
        let gate = DispatchSemaphore(value: 0)
        defer {
            board.releaseGlobally()
            ring.flushPendingWrites()
            try? FileManager.default.removeItem(at: directory)
        }
        queue.async { _ = gate.wait(timeout: .now() + 2) }
        let entry = ring.record(cgImage: image, scaleFactor: 2)!
        let source = HistoryPreviewController.historySource(entry, in: ring)
        check(source.loadImage() === image && source.thumbnail?() != nil, "排队中的截图不能立即预览")
        guard let writer = source.dragWriter?() else { ReleaseTranslationTests.fail("拖放项未生成") }
        board.clearContents()
        check(board.writeObjects([writer]) && board.types?.contains(.fileURL) == true && ring.fileURL(for: entry) == nil,
              "开始拖动时等待了历史写盘")
        gate.signal()
        let raw = board.data(forType: .fileURL)
        let delivered = raw.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
        check(delivered != nil && delivered == ring.fileURL(for: entry), "拖放接收方没有取得实际文件")
        print("  ✓ 最近截图和暂存架预览、拖出待写入文件")
    }

    private static func checkSelectionPlacement() {
        let configured: [SelectionActionKind] = [.translate, .openLink, .openPath, .copy, .search, .pin, .polish, .explain, .speak, .shelf]
        let text = "普通汉字"
        let eight = SelectionActionResolver.resolvedActions(for: text, configured: configured)
        let link = SelectionActionResolver.resolvedActions(for: "https://example.com", configured: [.openLink, .translate, .copy])
        check(eight.count == 8 && link.count == 3 && link[0].isContextInjected, "普通汉字和链接的动作分组")
        let pair: [SelectionResolvedAction] = [.standard(.translate), .standard(.copy)]
        let rows: [[SelectionResolvedAction]] = [eight, Array(eight.dropLast()), pair, link,
                                                Array(pair.reversed()), [.standard(.copy)], [.standard(.translate)]]
        let screen = CGRect(x: -1000, y: -200, width: 1000, height: 800)
        let multi = CGRect(x: -580, y: 200, width: 230, height: 110)
        let positions: [(CGPoint, CGRect?, SelectionBubblePlacementMode, Bool)] = [
            (CGPoint(x: -400, y: 302), multi, .above, true), (CGPoint(x: -400, y: 302), multi, .below, false),
            (CGPoint(x: -400, y: 208), multi, .above, false), (CGPoint(x: -999, y: 557), nil, .above, false),
            (CGPoint(x: -1, y: -155), nil, .below, true)
        ]
        for actions in rows {
            var ordered = actions
            if let i = ordered.firstIndex(of: .standard(.copy)) { ordered.insert(.copyMenu, at: i + 1) }
            let collapsible = ordered.count > 1
            for scale in [CGFloat(1), 2] {
                let direct = SelectionActionBarView(actions: actions, selection: text, scale: scale)
                let dot = SelectionActionBarView(actions: actions, selection: text, scale: scale, isCompactTrigger: collapsible)
                check(direct.actions == ordered && dot.actions == [actions[0]] && dot.bounds.size == CGSize(width: 26, height: 26),
                      "直接显示须保留配置顺序，收起时仅显示首项")
                if collapsible {
                    var requests = 0
                    dot.onRequestExpand = { requests += 1 }
                    dot.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: CGPoint(x: 13, y: 13),
                        modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!)
                    check(requests == 1, "移入小图标未触发展开")
                }
                for (point, selection, mode, above) in positions {
                    func frame(_ size: CGSize) -> CGRect {
                        SelectionBubblePlacement.frame(near: point, screenVisibleFrame: screen, bubbleSize: size, selection: selection, mode: mode)
                    }
                    let full = frame(direct.bounds.size), saved = frame(dot.fullSize)
                    let compact = SelectionBubblePlacement.compactFrame(in: saved)
                    let bar = SelectionActionBarView(actions: actions, selection: text, scale: scale,
                        expandedWidth: collapsible ? saved.width : nil,
                        expandingLeft: SelectionBubblePlacement.expandsLeft(saved, near: point, screen: screen))
                    let expanded = bar.expandedFrame(in: saved), primary = bar.primaryIndex
                    check(full == saved && bar.bounds.size == full.size && expanded.contains(compact) && compact.size == dot.bounds.size
                          && (actions == pair ? expanded.midY == full.midY : expanded == full)
                          && compact.midX == full.midX && compact.midY == full.midY, "折叠、展开与直接显示位置不一致")
                    check(screen.insetBy(dx: 8, dy: 8).contains(full.union(expanded)) && (above ? full.minY > point.y : full.maxY < point.y)
                          && !(selection?.intersects(full) ?? false), "多行选区避让或副屏贴边翻转失败")
                    let center = CGPoint(x: compact.midX - expanded.minX, y: bar.bounds.midY)
                    check(bar.actions[primary] == actions[0] && bar.slotRects[primary].contains(center), "原地点击未命中首项")
                    if actions == eight || actions == pair {
                        check(abs(bar.iconRects[primary].midX - center.x) <= 0.5, "翻译图标偏离小图标中心")
                    }
                    checkSelectionSlots(bar, expected: ordered)
                }
            }
        }
        for x: CGFloat in [-400, -700] {
            let textBox = CGRect(x: x, y: screen.minY, width: 100, height: screen.height)
            let point = CGPoint(x: x + (x > screen.midX ? 90 : 10), y: screen.midY)
            let size = SelectionActionBarView(actions: pair).bounds.size
            let full = SelectionBubblePlacement.frame(near: point, screenVisibleFrame: screen, bubbleSize: size, selection: textBox)
            let bar = SelectionActionBarView(actions: pair, expandedWidth: size.width,
                expandingLeft: SelectionBubblePlacement.expandsLeft(full, near: point, screen: screen))
            check(!bar.expandedFrame(in: full).intersects(textBox), "整屏高选区侧移后，复制下拉应向外展开")
        }
        print("  ✓ 划词工具条折叠、悬停展开和直接显示的定位与点击")
    }

    private static func checkSelectionSlots(_ bar: SelectionActionBarView, expected: [SelectionResolvedAction]) {
        var fired: [SelectionResolvedAction] = []
        bar.onTrigger = { action, _ in fired.append(action) }
        for (i, slot) in bar.slotRects.enumerated() {
            let action = bar.actions[i]
            let widthOK = action == .copyMenu
                ? slot.width == 18 && i > 0 && bar.actions[i - 1] == .standard(.copy) && bar.slotRects[i - 1].maxX == slot.minX
                : (action == .standard(.copy) ? slot.width == 22 : slot.width >= 22)
            check(widthOK && bar.bounds.contains(slot) && slot.height == bar.bounds.height
                  && (i == 0 || bar.slotRects[i - 1].maxX <= slot.minX), "展开后的按钮热区被挤压、重叠或越界")
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: bar.convert(CGPoint(x: slot.midX, y: slot.midY), to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            bar.mouseDown(with: mouse(.leftMouseDown))
            bar.mouseUp(with: mouse(.leftMouseUp))
        }
        check(fired == bar.actions && fired.count == expected.count && expected.allSatisfy(fired.contains), "展开后按钮点击错位或丢失")
    }

    private static func checkSelectionActions() {
        checkSelectionPlacement()
        let board = NSPasteboard.withUniqueName()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("shelf.json")
        defer {
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        let single = SelectionActionBarView(actions: [.standard(.copy)], selection: "one line\n").copyChoices
        let tipAnchor = CGRect(x: 400, y: 400, width: 40, height: 28)
        let tipVF = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let tipUp = FloatingTooltipHUD.placement(size: CGSize(width: 120, height: 48), anchor: tipAnchor, visibleFrame: tipVF, style: .callout, preferBelow: false)
        let tipDown = FloatingTooltipHUD.placement(size: CGSize(width: 120, height: 48), anchor: tipAnchor, visibleFrame: tipVF, style: .callout, preferBelow: true)
        check(tipUp.frame.minY > tipAnchor.maxY - 10 && tipDown.frame.maxY < tipAnchor.minY + 10,
              "工具条在下方时悬停提示应优先朝下弹出，避免挡住选中文字")
        let raw = "第一段。\r\n\r\n第二段 👩‍💻"
        let multi = SelectionActionBarView(actions: [.standard(.copy)], selection: raw).copyChoices
        check(single.map(\.id) == ["append"] && multi.map(\.id) == ["append", "merge"], "单行、多行复制选项")
        check(SelectionCopyMode.plain.write(raw, to: board) && board.string(forType: .string) == raw,
              "普通复制修改了原文换行")
        check(SelectionCopyMode(rawValue: multi[1].id)?.write(raw, to: board) == true
              && board.string(forType: .string) == "第一段。第二段 👩‍💻", "复制为一行仍保留换行或修改了表情")
        check(SelectionCopyMode(rawValue: multi[0].id)?.write(raw, to: board) == true
              && board.string(forType: .string) == "第一段。第二段 👩‍💻\n" + raw, "菜单追加没有保留原文")
        check(ClipboardAndSave.copyText("first", to: board), "测试剪贴板写入")
        let count = board.changeCount
        let store = ShelfStore(storeURL: file)
        check(!store.addText("unsaved") && store.customItems.isEmpty, "写入失败后不应保留未保存的卡片")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        check(store.addText("one") && store.addText("two") && store.addText("one"), "文字暂存失败")
        check(ShelfStore(storeURL: file).customItems.compactMap(\.textContent) == ["one", "two"], "文字暂存去重与重启后的顺序")
        check(board.changeCount == count && board.string(forType: .string) == "first", "暂存期间剪贴板变更")
        check(SelectionTextGrabber.appendSelection("second", to: board)
              && board.string(forType: .string) == "first\nsecond", "追加复制未保留前段文字")
        for mark in [NSPasteboard.PasteboardType.fileURL, .png, .tiff, .init("org.nspasteboard.ConcealedType")] {
            board.clearContents()
            board.setString("placeholder", forType: .string)
            board.setData(Data(), forType: mark)
            let before = board.changeCount
            check(!SelectionTextGrabber.appendSelection("new", to: board) && board.changeCount == before,
                  "追加覆盖了图片、文件或受保护内容")
        }
        print("  ✓ 划词复制菜单、追加保护与文字暂存的去重和持久化")
    }

    static func checkHotKeyDelivery() async {
        let delivery = HotKeyDelivery()
        var events: [GlobalHotKeyAction] = []
        delivery.onTrigger = {
            check(Thread.isMainThread, "快捷键动作不在主线程")
            events.append($0)
        }
        delivery.enqueue(.capture)
        check(events.isEmpty, "系统回调内同步执行了截图动作")
        await Task.detached {
            delivery.enqueue(.pin)
            delivery.enqueue(.repeatCapture)
        }.value
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        check(events == [.capture, .pin, .repeatCapture], "快捷键动作乱序、丢失或重复")
        delivery.enqueue(.record)
        delivery.onTrigger = nil
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        check(events.count == 3, "解除回调后仍触发了排队中的动作")
        print("  ✓ 快捷键按序交付与解除回调")
    }

    static func run() async {
        await checkHotKeyDelivery()
        guard let screen = NSScreen.main else { fatalError("缺少测试屏幕") }
        let height = screen.frame.height
        let image = CGContext(data: nil, width: Int(screen.frame.width), height: Int(height),
                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let view = OverlayView(
            snapshot: ScreenSnapshot(screen: screen, displayID: 0, cgImage: image),
            regionDetector: RegionDetector(windows: [], chrome: .empty, primaryScreenHeight: height),
            initialColorIndex: 0, initialLineWidth: 2, colorCopyFormat: .hex,
            showShortcutTips: false, lastHistorySelection: nil, pinHint: ""
        )
        checkCaptureState()
        checkFrozenImage(on: screen)
        checkHistoryDrag(image)
        checkSelectionActions()
        await checkManualShelf(view.snapshot)
        checkAutoSnapModes(view.snapshot)
        checkRecordingSetup(view.snapshot)
        checkWindowShortcutRouting(sample: image)
        view.setAutoSnapEnabled(false)
        var copied: [CGRect] = []
        var copiedWithPath = false
        view.onFinishCopy = { _, _, rect in copied.append(rect) }
        view.onFinishCopyWithPath = { _, _, _ in copiedWithPath = true }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ time: TimeInterval) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil),
                               modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func keyDown(_ code: Int, flags: CGEventFlags, at time: TimeInterval, source: Int64, privateSource: Bool = false) -> NSEvent {
            let src = privateSource ? CGEventSource(stateID: .privateState) : nil
            let key = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: true)!
            key.flags = flags
            key.timestamp = UInt64(time * 1_000_000_000)
            key.setIntegerValueField(.eventSourceUnixProcessID, value: source)
            return NSEvent(cgEvent: key)!
        }
        func flagsChanged(_ code: Int, flags: CGEventFlags, at time: TimeInterval, source: Int64) -> NSEvent {
            let ev = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: flags.contains(.maskCommand))!
            ev.type = .flagsChanged
            ev.flags = flags
            ev.timestamp = UInt64(time * 1_000_000_000)
            ev.setIntegerValueField(.eventSourceUnixProcessID, value: source)
            return NSEvent(cgEvent: ev)!
        }
        func copy(at time: TimeInterval, source: Int64, privateSource: Bool = false) -> NSEvent {
            keyDown(kVK_ANSI_C, flags: .maskCommand, at: time, source: source, privateSource: privateSource)
        }
        /// 与运行时一致：鼠标事件先经过应用级拦截记录，再交给截图画布。
        func press(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ time: TimeInterval) {
            let event = mouse(type, x, y, time)
            check(!ExternalCopyGuard.shouldDiscard(event, responder: view), "鼠标事件不得被拦截")
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        func drag(_ x: CGFloat, _ y: CGFloat, to newX: CGFloat, _ newY: CGFloat, ending time: TimeInterval) {
            press(.leftMouseDown, x, y, time - 0.2)
            press(.leftMouseDragged, newX, newY, time - 0.1)
            press(.leftMouseUp, newX, newY, time)
        }
        /// 按键同样先经过拦截，返回是否放行。
        @discardableResult
        func send(_ event: NSEvent, responder: NSResponder? = nil, equivalent: Bool = false) -> Bool {
            guard !ExternalCopyGuard.shouldDiscard(event, responder: responder ?? view) else { return false }
            if event.type == .flagsChanged { view.flagsChanged(with: event) }
            else if equivalent { _ = view.performKeyEquivalent(with: event) }
            else { view.keyDown(with: event) }
            return true
        }
        drag(100, 100, to: 380, 300, ending: 10)
        let rect = CGRect(x: 100, y: 100, width: 280, height: 200)
        check(view.selection == rect && copied.isEmpty, "拖拽结束应保留选区")
        let external = Int64(getpid()) + 1
        check(!send(copy(at: 10.008, source: external), equivalent: true) && copied.isEmpty && view.selection == rect,
              "松手 8ms 后的外部复制应整个丢弃，不结束截图")
        for delay in [0.25, 0.4, 0.8] {
            check(!send(copy(at: 10 + delay, source: external)) && copied.isEmpty, "豆包等工具迟到 \(delay) 秒的复制同样不应结束截图")
        }
        drag(220, 180, to: 240, 190, ending: 11)
        check(!send(copy(at: 11.035, source: external)) && copied.isEmpty && view.selection == rect.offsetBy(dx: 20, dy: 10),
              "移动选区后收到外部复制仍能继续调整")
        drag(400, 310, to: 430, 330, ending: 12)
        let resized = CGRect(x: 120, y: 110, width: 310, height: 220)
        check(!send(copy(at: 12.9, source: external)) && copied.isEmpty && view.selection == resized, "缩放选区后应以最近一次松手为准")
        check(send(copy(at: 13.05, source: external)) && copied == [resized], "松手 1 秒后恢复接受其他应用发来的复制")
        copied.removeAll()

        drag(200, 190, to: 210, 200, ending: 14)
        let moved = resized.offsetBy(dx: 10, dy: 10)
        check(send(copy(at: 14.001, source: 0)) && copied == [moved], "键盘按下的复制松手后立即生效")
        copied.removeAll()
        drag(210, 200, to: 200, 190, ending: ProcessInfo.processInfo.systemUptime)
        check(!send(copy(at: 0, source: external)) && copied.isEmpty && view.selection == resized, "未设置时间戳的合成事件也应按收到的时间判断")
        drag(200, 190, to: 200, 190, ending: 15)
        check(!send(copy(at: 15.01, source: external)) && copied.isEmpty, "拖动后回到原位也应拦截划词复制")
        check(send(copy(at: 15.02, source: Int64(getpid()))) && copied == [resized], "本进程发出的复制不应被拦截")
        copied.removeAll()
        check(send(keyDown(kVK_ANSI_C, flags: [.maskCommand, .maskShift], at: 15.03, source: external))
              && copiedWithPath && copied.isEmpty, "⌘⇧C 应继续复制并附带路径")
        check(send(keyDown(kVK_Return, flags: [], at: 15.04, source: external)) && copied == [resized], "回车仍可完成截图")
        view.handleToolbarAction(.confirmCopy)
        check(copied == [resized, resized], "工具栏复制仍可完成截图")
        check(send(keyDown(kVK_ANSI_C, flags: [], at: 15.045, source: external)) && copied.count == 3 && copied.last == resized,
              "不带 ⌘ 的单键复制不受影响")
        copied.removeAll()
        for i in 0..<2 {
            let time = 15.05 + Double(i) * 0.08
            press(.leftMouseDown, 210, 200, time)
            press(.leftMouseUp, 210, 200, time + 0.02)
            check(copied.count == i, "单击不复制，双击仍能完成截图")
        }
        copied.removeAll()
        view.beginTextEditing(at: CGPoint(x: 230, y: 210))
        view.keyDown(with: copy(at: 16, source: external))
        check(copied.isEmpty && view.isEditingText, "编辑文字时复制不应结束截图")
        view.cancelTextEditing()

        // 工具连同 ⌘ 一起合成时仍拦截；远程控制或改键工具转发的真实按键，⌘ 会比 C 早几十毫秒，应立即生效
        drag(210, 200, to: 220, 210, ending: 17)
        check(!send(copy(at: 17.04, source: external, privateSource: true), equivalent: true) && copied.isEmpty,
              "私有事件源的外部合成 ⌘C 应被拦截")
        send(flagsChanged(kVK_Command, flags: .maskCommand, at: 17.05, source: external))
        check(!send(copy(at: 17.06, source: external), equivalent: true) && copied.isEmpty, "外部工具合成 ⌘ 后紧跟 ⌘C 应被拦截")
        send(flagsChanged(kVK_Command, flags: [], at: 17.07, source: external))
        send(flagsChanged(kVK_Command, flags: .maskCommand, at: 17.1, source: external))
        check(send(copy(at: 17.18, source: external), equivalent: true) && copied.count == 1, "有人按住 ⌘ 再按 C 时应立即复制")
        send(flagsChanged(kVK_Command, flags: [], at: 17.2, source: external))
        copied.removeAll()

        // 松手前就按住键盘上的 ⌘，再由改键工具发出 C，应立即放行；松开后恢复拦截（#91）
        send(flagsChanged(kVK_RightCommand, flags: .maskCommand, at: 17.25, source: 0))
        view.selection = rect
        press(.leftMouseUp, 220, 210, 17.3)
        check(send(copy(at: 17.31, source: external), equivalent: true) && copied.count == 1, "按住物理 ⌘ 时，改键工具转发的 C 应立即复制")
        send(flagsChanged(kVK_Shift, flags: [], at: 17.32, source: external))
        check(send(copy(at: 17.33, source: external), equivalent: true) && copied.count == 2, "其他程序合成的按键不能清掉真实按住的 ⌘")
        send(flagsChanged(kVK_RightCommand, flags: [], at: 17.34, source: 0))
        send(flagsChanged(kVK_Shift, flags: [.maskCommand, .maskShift], at: 17.35, source: 0))
        check(!send(copy(at: 17.36, source: external), equivalent: true) && copied.count == 2, "松开 ⌘ 后恢复拦截，其他键带上的 ⌘ 标记不算")
        send(flagsChanged(kVK_Command, flags: .maskCommand, at: 17.37, source: 0))
        drag(220, 210, to: 222, 212, ending: 17.45)
        // NSEvent 造的鼠标事件带有本进程编号，真实鼠标没有来源进程
        let realMouse = mouse(.leftMouseUp, 222, 212, 17.455).cgEvent!
        realMouse.timestamp = 17_455_000_000
        realMouse.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        check(!ExternalCopyGuard.shouldDiscard(NSEvent(cgEvent: realMouse)!, responder: view), "鼠标事件不得被拦截")
        check(!send(copy(at: 17.46, source: external), equivalent: true) && copied.count == 2, "在别的应用里松开 ⌘ 后，不带 ⌘ 的鼠标操作应纠正状态")
        send(flagsChanged(kVK_Command, flags: [], at: 17.47, source: 0))
        copied.removeAll()

        // 焦点能自己复制文字时放行，图片画布一律保护
        drag(220, 210, to: 210, 200, ending: 17.5)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
        check(!ExternalCopyGuard.shouldDiscard(copy(at: 17.6, source: external), responder: textView), "其他工具仍可在 MSnip 的文字窗口里取词")
        for responder in [LiveTextImageView(scaling: .scaleProportionallyUpOrDown), NSView(), nil] as [NSResponder?] {
            check(ExternalCopyGuard.shouldDiscard(copy(at: 17.6, source: external), responder: responder), "贴图、预览和编辑窗口没有选中文字时应拦截")
        }

        // 标注绘制、移动、缩放与擦除拖拽后均应屏蔽外部 ⌘C，且不得误复制选中标注
        view.selection = CGRect(x: 100, y: 100, width: 320, height: 220)
        view.activeTool = .rect
        drag(140, 140, to: 240, 200, ending: 18)
        check(view.doc.objects.count == 1 && view.selectedObjectIndex == 0, "矩形标注应已创建并选中")
        view.copiedAnnotation = nil
        check(!send(copy(at: 18.04, source: external), equivalent: true) && copied.isEmpty && view.copiedAnnotation == nil,
              "绘制标注松手后的外部 ⌘C 不应退出截图或复制标注")

        view.activeTool = nil
        drag(140, 170, to: 165, 185, ending: 19)
        check(view.selectedObjectIndex == 0, "拖拽已有标注应保持选中态")
        check(!send(copy(at: 19.04, source: external), equivalent: true) && copied.isEmpty && view.copiedAnnotation == nil,
              "移动标注松手后的外部 ⌘C 不应误复制标注图形")
        check(send(copy(at: 19.05, source: 0), equivalent: true) && copied.isEmpty && view.copiedAnnotation != nil,
              "选中标注时手动按 ⌘C 应正常复制标注图形")
        view.copiedAnnotation = nil

        if let handlePt = view.doc.objects[0].editableHandles().first?.point {
            drag(handlePt.x, handlePt.y, to: handlePt.x + 15, handlePt.y + 10, ending: 20)
            check(!send(copy(at: 20.04, source: external), equivalent: true) && copied.isEmpty && view.copiedAnnotation == nil,
                  "缩放标注松手后的外部 ⌘C 不应误复制标注或退出截图")
        }

        view.activeTool = .eraser
        drag(150, 150, to: 260, 220, ending: 21)
        check(!send(copy(at: 21.04, source: external), equivalent: true) && copied.isEmpty,
              "橡皮擦拖拽松手后的外部 ⌘C 应被拦截")
        view.activeTool = nil

        // 拖拽中途按 Esc 取消后再松开左键，仍应拦截随后的外部 ⌘C
        press(.leftMouseDown, 150, 150, 22.0)
        press(.leftMouseDragged, 210, 190, 22.05)
        view.keyDown(with: keyDown(kVK_Escape, flags: [], at: 22.08, source: 0))
        press(.leftMouseUp, 210, 190, 22.1)
        check(!send(copy(at: 22.14, source: external), equivalent: true) && copied.isEmpty,
              "拖拽中途 Esc 取消后再松手，外部 ⌘C 仍应被拦截")

        view.barcodeScanTask?.cancel()
        view.clearSessionCallbacks()
        print("  ✓ 区域截图拖拽后的外部复制保护")
    }

    /// 用等长样本比较同一次运行的卡片，避免字数、字体版本或屏幕倍率影响判断。
    private static func checkShelfTextPreview(_ shelf: ShelfPanelController) {
        let formatter = DateFormatter()
        func preview(_ text: String, title: String = "Note") -> Data {
            let item = ShelfCardItem.custom(ShelfCustomItem(kind: .text, title: title, textContent: text))
            let card = shelf.buildCardView(for: item, timeFormatter: formatter)
            check(card.dragWriterProvider?(item) as? String == text, "预览截断影响了拖出的原文")
            guard let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds) else {
                ReleaseTranslationTests.fail("无法创建暂存文字卡片位图")
            }
            card.cacheDisplay(in: card.bounds, to: rep)
            guard let data = rep.cgImage?.dataProvider?.data else { ReleaseTranslationTests.fail("暂存文字卡片绘制失败") }
            return data as Data
        }
        let start = String(repeating: "文", count: 23)
        check(preview(start + "甲") != preview(start + "乙"), "一整段文字在首行就被截断")
        check(preview("#6") == preview("#6", title: "Other"), "短文本卡片底部重复显示标题")
        let four = "1\n2\n3\n4\n"
        check(preview(four + "A") != preview(four + "B"), "文字卡片看不到第五行")
        let five = four + "5"
        check(preview(five + "\nA") == preview(five + "\nB"), "文字卡片超出五行")
        _ = preview(String(repeating: "中文👨‍💻", count: 200))
        print("  ✓ 暂存文字自动换行、五行预览与拖出完整原文")
    }

    private static func checkManualShelf(_ snapshot: ScreenSnapshot) async {
        let detector = RegionDetector(windows: [], chrome: .empty, primaryScreenHeight: snapshot.screen.frame.height, snapMode: .off)
        let view = OverlayView(snapshot: snapshot, regionDetector: detector, initialColorIndex: 0, initialLineWidth: 2,
                               colorCopyFormat: .hex, showShortcutTips: false, lastHistorySelection: nil, pinHint: "")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let ring = CaptureHistoryRing(directoryURL: dir, maxCount: 2)
        let shelf = ShelfPanelController(historyRing: ring)
        checkShelfTextPreview(shelf)
        let duration = ToastHUD.configuredDurationSeconds
        ToastHUD.configuredDurationSeconds = 0
        defer {
            ToastHUD.configuredDurationSeconds = duration
            view.clearSessionCallbacks()
            view.stopOverlayVSync()
            detector.cancelBackgroundWork()
            ring.flushPendingWrites()
            try? FileManager.default.removeItem(at: dir)
        }
        let bar = view.toolbar
        func button() -> ToolbarView.HitItem? {
            bar.refreshState()
            return bar.items.first { if case .shelve = $0.action { return true }; return false }
        }
        check(button() == nil, "自动收录不应占用工具栏")
        bar.showsShelfButton = true
        bar.isRecordingMode = true
        check(button() == nil, "录屏准备栏不应出现暂存")
        bar.isRecordingMode = false
        bar.isPinEditorMode = true
        check(button() == nil, "内嵌编辑器不应出现暂存")
        bar.isPinEditorMode = false
        let area = CGRect(x: 60, y: 70, width: 260, height: 170)
        view.selection = area
        let mark = Annotation(payload: .rect(area.insetBy(dx: 15, dy: 15)), style: view.style)
        view.doc.append(mark)
        var other = false
        view.onFinishCopy = { _, _, _ in other = true }
        view.onFinishCopyWithPath = { _, _, _ in other = true }
        view.onQuickSaveInPlace = { _, _, _ in other = true }
        view.onFinishSave = { _, _, _ in other = true }
        guard let item = button() else { ReleaseTranslationTests.fail("手动模式缺少暂存按钮") }
        let position = bar.convert(CGPoint(x: item.rect.midX, y: item.rect.midY), to: nil)
        func click() {
            bar.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: position, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        let blocked = dir.appendingPathComponent("shelf.json")
        try? FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        var attempts = 0
        let failure: CaptureHistoryRing.ShelfResult = await withCheckedContinuation { reply in
            view.onShelve = { img, scale, _ in
                attempts += 1
                ring.record(cgImage: img, scaleFactor: scale, forShelf: { reply.resume(returning: $0) })
            }
            click()
            check(attempts == 1, "暂存按钮未分发操作")
        }
        check(failure.entryID == nil && view.selection == area && view.doc.objects == [mark] && view.doc.canUndo && ring.entries.isEmpty,
              "暂存失败不能清除选区、标注和撤销记录")
        try? FileManager.default.removeItem(at: blocked)
        let success: Bool = await withCheckedContinuation { reply in
            view.onShelve = { img, scale, _ in
                attempts += 1
                shelf.shelve(img, scale: scale) { reply.resume(returning: $0 != nil) }
            }
            click()
            check(attempts == 2, "失败后无法再次暂存")
        }
        guard let entry = ring.entries.first, let file = ring.fileURL(for: entry) else { ReleaseTranslationTests.fail("暂存重试未写入") }
        check(success && !other && !shelf.isVisible && ring.isKeptOnShelf(entry.id), "暂存不得走复制、保存或自动弹出")
        shelf.handleRemove(.history(entry))
        ring.flushPendingWrites()
        check(ring.entries == [entry] && ring.shelfEntries(includingRecent: true).isEmpty, "移除暂存不删除最近截图")
        let preview = HistoryPreviewController()
        preview.shelf = shelf
        preview.sources = [HistoryPreviewController.historySource(entry, in: ring)]
        preview.currentImage = ring.loadCGImage(for: entry)
        let menu = preview.buildMoreMenu()
        guard let add = menu.item(withTitle: L("加入暂存架")), let action = add.action else { ReleaseTranslationTests.fail("预览更多菜单缺少暂存") }
        NSApp.sendAction(action, to: add.target, from: add)
        ring.flushPendingWrites()
        check(preview.buildMoreMenu().item(withTitle: L("已加入暂存架"))?.isEnabled == false, "已加入的截图不应重复暂存")
        shelf.addFiles([file])
        ring.clearAll()
        ring.flushPendingWrites()
        check(ring.shelfEntries(includingRecent: false) == [entry] && ring.fileURL(for: entry) == file, "预览拖回暂存架应复用原图")
        guard let original = preview.currentImage, let rotated = ImageTransform.rotateClockwise90(original)
        else { ReleaseTranslationTests.fail("预览旋转样图失败") }
        preview.transformedImages[0] = rotated
        preview.currentImage = rotated
        NSApp.sendAction(action, to: add.target, from: add)
        ring.flushPendingWrites()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        let kept = ring.shelfEntries(includingRecent: false)
        check(kept.count == 2 && kept.first?.pixelWidth == original.height && kept.last == entry &&
              preview.buildMoreMenu().item(withTitle: L("已加入暂存架"))?.isEnabled == false,
              "暂存编辑后的预览应保留当前版本和原图，完成后显示已加入")
        print("  ✓ 暂存按钮、失败重试、预览补存、拖回去重与历史独立清理")
    }

    private static func checkRecordingSetup(_ snapshot: ScreenSnapshot) {
        let detector = RegionDetector(windows: [], chrome: .empty, primaryScreenHeight: snapshot.screen.frame.height, snapMode: .off)
        let view = OverlayView(snapshot: snapshot, regionDetector: detector, initialColorIndex: 0, initialLineWidth: 2,
                               colorCopyFormat: .hex, showShortcutTips: false, lastHistorySelection: nil, pinHint: "")
        let duration = ToastHUD.configuredDurationSeconds
        ToastHUD.configuredDurationSeconds = 0
        defer {
            ToastHUD.configuredDurationSeconds = duration
            view.clearSessionCallbacks()
            view.stopOverlayVSync()
            detector.cancelBackgroundWork()
        }
        let area = CGRect(x: 60, y: 70, width: 320, height: 180)
        view.selection = area
        view.handleToolbarAction(.startRecording)
        let bar = view.toolbar
        guard let mic = bar.items.first(where: { if case .toggleRecordingMicrophone = $0.action { return true }; return false })
        else { ReleaseTranslationTests.fail("录屏准备栏没有麦克风开关") }
        var requested = 0, committed: CGRect?
        var saved: [ToolbarView.RecordingSetup] = []
        view.onRecordingMicrophoneRequest = { requested += 1 }
        view.onRecordingPrefsChanged = { saved.append($0) }
        view.onStartRecording = { _, rect, _ in committed = rect }
        bar.onAction?(mic.action)
        check(requested == 1 && bar.recordingSetup.format == .gif && saved.isEmpty && committed == nil,
              "授权前不能切换格式、写入偏好或开录")
        view.enableRecordingMicrophone()
        check(bar.recordingSetup.micActive && saved.last?.format == .mp4 && view.selection == area,
              "开启麦克风后应原位切换至 MP4")
        let width = bar.frame.width
        for format in [RecordingFormat.gif, .mp4] {
            view.handleToolbarAction(.selectRecordingFormat(format))
            check(bar.recordingSetup.micActive == (format == .mp4) && bar.recordingSetup.microphone && bar.frame.width == width,
                  "切换录屏格式应保留 MP4 旁白偏好与工具栏宽度")
        }
        view.handleToolbarAction(.toggleRecordingMicrophone)
        view.handleToolbarAction(.toggleRecordingHUD)
        check(requested == 1 && saved.last == .init(format: .mp4, microphone: false, interactionHUD: false),
              "关闭麦克风不应请求授权，录屏偏好应分别保存")
        view.handleToolbarAction(.confirmBeginRecording)
        check(committed == area, "准备栏更改录屏选项后应按原选区开始倒计时")
        print("  ✓ 录屏准备栏、GIF / MP4 切换、麦克风授权前后与原选区保留")
    }

    private static func checkAutoSnapModes(_ snapshot: ScreenSnapshot) {
        let oldDuration = ToastHUD.configuredDurationSeconds
        ToastHUD.configuredDurationSeconds = 0
        defer { ToastHUD.configuredDurationSeconds = oldDuration }
        let screen = snapshot.screen.frame
        let front = CGRect(x: 48, y: 48, width: 260, height: 160)
        let back = CGRect(x: 150, y: 90, width: 270, height: 250)
        let item = CGRect(x: 170, y: 112, width: 60, height: 32)
        let point = CGPoint(x: item.midX, y: item.midY)
        let blank = CGPoint(x: 12, y: 12)
        let other = CGPoint(x: 360, y: 236)
        func global(_ r: CGRect) -> CGRect { r.offsetBy(dx: screen.minX, dy: 0) }
        let windows = [front, back].enumerated().map { index, frame in
            WindowSnapshotItem(windowID: CGWindowID(index + 1), ownerPID: getpid(), ownerName: "Test", globalBounds: global(frame), layer: 0)
        }
        // 系统栏项目在完整模式下优先命中。用它模拟同一点上的控件，结果不依赖真实桌面或辅助功能权限。
        let chrome = SystemChromeSnapshot(dockBarRect: nil, dockItemRects: [], menuBarRects: [global(front)], menuBarItemRects: [global(item)])
        let toggle = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0,
                                      context: nil, characters: "u", charactersIgnoringModifiers: "u", isARepeat: false, keyCode: 32)!
        for mode in [AutoSnapMode.off, .windowOnly, .windowAndControls] {
            let detector = RegionDetector(windows: windows, chrome: chrome, primaryScreenHeight: screen.maxY, snapMode: mode)
            let view = OverlayView(snapshot: snapshot, regionDetector: detector, initialColorIndex: 0, initialLineWidth: 2,
                                   colorCopyFormat: .hex, showShortcutTips: false, lastHistorySelection: nil, pinHint: "")
            defer {
                view.stopOverlayVSync()
                detector.cancelBackgroundWork()
                view.barcodeScanTask?.cancel()
                view.clearSessionCallbacks()
            }
            func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 2,
                                   windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            func click(_ p: CGPoint) {
                view.mouseDown(with: mouse(.leftMouseDown, p))
                view.mouseUp(with: mouse(.leftMouseUp, p))
            }
            func checkTips(_ expected: AutoSnapMode) {
                view.syncShortcutTipsView()
                let rows = view.shortcutTipsView.rows
                let key = expected == .windowAndControls ? L("滚轮 / 方向键") : L("方向键")
                check(rows.contains { $0.key == key }, "提示卡只在可切层时显示滚轮")
                let action = expected == .off ? L("开启自动识别") : L("关闭自动识别")
                check(rows.contains { $0.key == view.keyUpper(.toggleAutoSnap) && $0.desc == action }, "提示卡须跟随按键与开关状态")
            }
            view.showShortcutTips = true
            checkTips(mode)
            view.canvasKeyMap[.toggleAutoSnap] = "k"
            checkTips(mode)
            view.canvasKeyMap = CanvasAction.defaultMap
            checkTips(mode)
            let expected: CGRect? = mode == .off ? nil : (mode == .windowOnly ? front : item)
            view.updateAutoSnap(at: point, immediate: true)
            check(view.hoveredAutoRect == expected, "同一落点应按设置分别命中空、前窗、控件")
            click(point)
            check(view.selection == expected, "单击应与实际高亮一致")
            view.clearSelectionFromSibling()
            view.mouseDown(with: mouse(.leftMouseDown, point))
            view.mouseDragged(with: mouse(.leftMouseDragged, other))
            view.mouseUp(with: mouse(.leftMouseUp, other))
            check(view.selection == Geometry.normalizedRect(from: point, to: other), "任意模式应能跨窗口手动框选")
            view.clearSelectionFromSibling()
            view.keyDown(with: toggle)
            checkTips(mode == .off ? .windowAndControls : .off)
            view.updateAutoSnap(at: point, immediate: true)
            check(view.hoveredAutoRect == (mode == .off ? item : nil), "U 应临时切换识别")
            view.keyDown(with: toggle)
            checkTips(mode)
            check(view.autoSnapMode == mode && detector.initialSnapMode == mode, "两次 U 应恢复原档位")
            view.updateAutoSnap(at: point, immediate: true)
            view.stepAutoSnapTier(by: 1)
            check(view.hoveredAutoRect == (mode == .off ? nil : front), "只有完整模式能从控件切到外层窗口")
            if mode == .windowOnly {
                click(other)
                check(view.selection == back, "悬停仍在前窗时，点击后窗必须以实际落点为准")
                view.clearSelectionFromSibling()
                view.setRecordingMode(true, notifySiblings: false)
                view.updateAutoSnap(at: point, immediate: true)
                check(view.hoveredAutoRect == front && view.autoSnap.stack.count == 1, "录屏选区也只能识别窗口")
                view.updateAutoSnap(at: blank, immediate: true)
                click(blank)
                check(view.selection == nil && view.hoveredAutoRect == nil && view.autoSnap.displayedRect == nil,
                      "离开窗口后应清除高亮，单击空白不能选中整屏")
                view.mouseDown(with: mouse(.leftMouseDown, point))
                view.keyDown(with: toggle)
                view.mouseUp(with: mouse(.leftMouseUp, point))
                check(view.selection == nil, "按下后关闭识别，松手不能提交旧窗口")
            }
        }
        print("  ✓ 截图自动识别三档、跨窗点击、临时切换与录屏框选")
        // 核对 Objective-C 运行时类表未被死代码裁剪：对自定义 NSWindow 子类挂 KVO 会触发 libobjc 类实现校验
        let panel = GeekSettingsWindowPanel(contentRect: NSRect(x: 0, y: 0, width: 120, height: 80), styleMask: [.titled], backing: .buffered, defer: true)
        let obs = panel.observe(\.isVisible) { _, _ in }
        obs.invalidate()
        print("  ✓ ObjC 类注册表与 NSWindow KVO 完整")
    }

    private static func checkWindowShortcutRouting(sample: CGImage) {
        func makeKey(_ win: NSWindow, code: UInt16, mods: NSEvent.ModifierFlags, ch: String = "") -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                             windowNumber: win.windowNumber, context: nil, characters: ch,
                             charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!
        }

        // 1. OCRFloatingWindow：⌥↩ 在窗口/输入框聚焦及小键盘/CapsLock 下均生效，组字中不误触；⌘+小键盘回车生效
        let ocrWin = OCRFloatingWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
                                       styleMask: [.titled, .closable], backing: .buffered, defer: false)
        ocrWin.isReleasedWhenClosed = false
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        ocrWin.contentView?.addSubview(tv)
        var pasteCount = 0, copyCount = 0
        ocrWin.onPasteBack = { pasteCount += 1 }
        ocrWin.onQuickCopy = { copyCount += 1 }
        ocrWin.makeFirstResponder(ocrWin)
        ocrWin.sendEvent(makeKey(ocrWin, code: 36, mods: .option, ch: "\r"))
        check(pasteCount == 1, "翻译窗聚焦时 ⌥↩ 应触发回填")
        ocrWin.makeFirstResponder(tv)
        ocrWin.sendEvent(makeKey(ocrWin, code: 36, mods: .option, ch: "\r"))
        check(pasteCount == 2 && tv.string.isEmpty, "原文框聚焦时 ⌥↩ 应触发回填且不插入换行")
        ocrWin.sendEvent(makeKey(ocrWin, code: 76, mods: [.option, .numericPad, .capsLock], ch: "\u{03}"))
        check(pasteCount == 3, "小键盘 ⌥↩ 与 CapsLock 开启时应触发回填")
        tv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        ocrWin.sendEvent(makeKey(ocrWin, code: 36, mods: .option, ch: "\r"))
        check(pasteCount == 3, "输入法组字中按 ⌥↩ 不应抢先触发回填")
        tv.unmarkText()
        check(ocrWin.performKeyEquivalent(with: makeKey(ocrWin, code: 76, mods: [.command, .numericPad, .capsLock], ch: "\u{03}")) && copyCount == 1,
              "⌘ + 小键盘回车应触发快速复制")

        // 2. TrimPanel：方向键（含 numericPad/function）、⇧方向键、⌦ 与小键盘回车
        let trim = TrimPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        trim.isReleasedWhenClosed = false
        var steps: [(Int, Bool)] = [], deletes = 0, returns = 0
        trim.onStepFrame = { d, big in steps.append((d, big)) }
        trim.onDeletePressed = { deletes += 1 }
        trim.onReturnPressed = { returns += 1 }
        trim.keyDown(with: makeKey(trim, code: 123, mods: [.numericPad, .function], ch: "\u{f702}"))
        trim.keyDown(with: makeKey(trim, code: 124, mods: [.shift, .numericPad, .function], ch: "\u{f703}"))
        trim.keyDown(with: makeKey(trim, code: 117, mods: [.function], ch: "\u{f728}"))
        trim.keyDown(with: makeKey(trim, code: 76, mods: [.numericPad, .capsLock], ch: "\u{03}"))
        check(steps.count == 2 && steps[0] == (-1, false) && steps[1] == (1, true), "剪辑窗 ←/⇧→ 应忽略 numericPad/function 标志")
        check(deletes == 1 && returns == 1, "剪辑窗 ⌦ 与小键盘回车应正常触发")
        check(trim.performKeyEquivalent(with: makeKey(trim, code: 76, mods: [.command, .numericPad], ch: "\u{03}")) && returns == 2,
              "剪辑窗 ⌘+小键盘回车应正常触发")

        // 3. CollageStudioWindow & ImageInlineEditorView：Esc 退焦/关窗，及内嵌编辑失焦后的 ↩/Esc
        let collage = CollageStudioWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
                                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        collage.isReleasedWhenClosed = false
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 120, height: 24))
        let editor = ImageInlineEditorView(frame: NSRect(x: 0, y: 0, width: 480, height: 280))
        collage.contentView?.addSubview(field)
        collage.contentView?.addSubview(editor)
        collage.inlineEditor = editor
        var willCloseCount = 0
        let closeToken = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: collage, queue: nil) { _ in
            willCloseCount += 1
        }
        defer { NotificationCenter.default.removeObserver(closeToken) }
        collage.makeFirstResponder(field)
        check(collage.firstResponder is NSTextView, "输入框聚焦后应处于字段编辑器")
        collage.sendEvent(makeKey(collage, code: 53, mods: [], ch: "\u{1b}"))
        check(!(collage.firstResponder is NSTextView) && willCloseCount == 0, "拼图输入框按 Esc 应先退焦而不关窗")
        collage.sendEvent(makeKey(collage, code: 53, mods: [], ch: "\u{1b}"))
        check(willCloseCount == 1, "拼图窗按 Esc 应关闭窗口")

        var committed = 0, backed = 0
        editor.onCommit = { _ in committed += 1 }
        editor.onBack = { backed += 1 }
        editor.enter(title: "Test", cgImage: sample, scaleFactor: 2, mode: .sourceItem(index: 0, hasBackup: false), alreadyModifiedGeometry: true)
        collage.makeFirstResponder(nil)
        collage.sendEvent(makeKey(collage, code: 36, mods: [], ch: "\r"))
        check(committed == 1 && !editor.isActive, "内嵌编辑失焦后按 ↩ 仍应提交修改")
        editor.enter(title: "Test", cgImage: sample, scaleFactor: 2, mode: .sourceItem(index: 0, hasBackup: false))
        collage.makeFirstResponder(nil)
        collage.sendEvent(makeKey(collage, code: 53, mods: [], ch: "\u{1b}"))
        check(backed == 1 && !editor.isActive, "内嵌编辑失焦后按 Esc 仍应退出编辑")
        print("  ✓ 翻译窗 ⌥↩、剪辑方向键/⌦、拼图 Esc 与内嵌编辑 ↩/Esc 路由")
    }
}
