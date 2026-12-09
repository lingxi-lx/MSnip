import AppKit
import CoreGraphics
import Foundation
import MSnipCore

/// 选区右侧紧凑三联一体化竖向胶囊（停留在当前页面实时调节圆角比例、快捷水印与整窗对齐）
final class OverlaySidePillsView: NSView {
    enum PillAction {
        case cycleCorner(optionHeld: Bool)
        case toggleWatermark(optionHeld: Bool)
        case snapWindow(optionHeld: Bool)
    }

    var onAction: ((PillAction) -> Void)?
    var onScrollAdjust: ((Int, CGFloat, Bool) -> Void)?
    var hasCorner: Bool = false { didSet { needsDisplay = true } }
    var hasWatermark: Bool = false { didSet { needsDisplay = true } }
    private var hoveredIdx: Int?

    override var isFlipped: Bool { true }
    static let barWidth: CGFloat = 28
    static let slotSize: CGFloat = 24
    static let slotGap: CGFloat = 2
    static let padY: CGFloat = 3
    static let viewSize = NSSize(width: barWidth, height: padY * 2 + slotSize * 3 + slotGap * 2)

    static func slotCenterY(_ idx: Int) -> CGFloat {
        padY + CGFloat(idx) * (slotSize + slotGap) + slotSize * 0.5
    }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.viewSize))
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor(srgbRed: 0.04, green: 0.08, blue: 0.16, alpha: 1.0).cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 7
        layer?.shadowOffset = CGSize(width: 0, height: 2)
    }

    @available(*, unavailable)
    required convenience init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    private func rectForSlot(_ idx: Int) -> CGRect {
        let insetX = (Self.barWidth - Self.slotSize) * 0.5
        return CGRect(x: insetX, y: Self.padY + CGFloat(idx) * (Self.slotSize + Self.slotGap), width: Self.slotSize, height: Self.slotSize)
    }

    override var isHidden: Bool {
        didSet { if isHidden { clearHover() } }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(atLocalPoint: convert(event.locationInWindow, from: nil))
    }

    func updateHover(atLocalPoint p: CGPoint) {
        let hit = (0..<3).first(where: { rectForSlot($0).contains(p) })
        if hit != nil { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        if hit != hoveredIdx {
            hoveredIdx = hit
            needsDisplay = true
        }
        let tip: String?
        switch hit {
        case 0: tip = L("调节圆角比例（B · 滚轮微调 · ⌥+点击归零）")
        case 1: tip = L("快捷水印（J · 滚轮调大小 · ⌥+滚轮调透明 · ⌥+点击关闭）")
        case 2: tip = L("对齐底层应用窗口（⌥+点击导出独立透明阴影窗口）")
        default: tip = nil
        }
        if let h = hit, let tip {
            FloatingTooltipHUD.show(tip, anchorRectInView: rectForSlot(h), of: self)
        } else {
            FloatingTooltipHUD.hide(for: self)
        }
    }

    func clearHover() {
        FloatingTooltipHUD.hide(for: self)
        if hoveredIdx != nil { hoveredIdx = nil; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) { clearHover() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { clearHover() }
    }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let idx = (0..<2).first(where: { rectForSlot($0).contains(p) }) else { return }
        let delta = event.hasPreciseScrollingDeltas ? (-event.scrollingDeltaY * 0.004) : (event.scrollingDeltaY > 0 ? 0.05 : -0.05)
        guard abs(delta) > 0.0005 else { return }
        onScrollAdjust?(idx, delta, event.modifierFlags.contains(.option))
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let idx = (0..<3).first(where: { rectForSlot($0).contains(p) }) else { return }
        let opt = event.modifierFlags.contains(.option)
        switch idx {
        case 0: onAction?(.cycleCorner(optionHeld: opt))
        case 1: onAction?(.toggleWatermark(optionHeld: opt))
        case 2: onAction?(.snapWindow(optionHeld: opt))
        default: break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        MSnipUITheme.drawPorcelainBar(ctx: ctx, bounds: bounds, radius: Self.barWidth * 0.5)
        let specs: [(String, Bool)] = [
            ("rectangle.roundedtop", hasCorner),
            ("signature", hasWatermark),
            ("macwindow", false)
        ]
        for (i, (sym, active)) in specs.enumerated() {
            let r = rectForSlot(i).insetBy(dx: 1, dy: 1)
            let hov = (hoveredIdx == i)
            if active || hov {
                ctx.saveGState()
                ctx.setFillColor((active ? MSnipUITheme.accent : MSnipUITheme.subtleFill).cgColor)
                ctx.fillEllipse(in: r)
                ctx.restoreGState()
            }
            let iconSz: CGFloat = (sym == "signature") ? 10.4 : 12.0
            ToolbarView.drawToolbarIcon(sym, in: r, baseSize: iconSz, alpha: 0.96, tint: active ? .white : MSnipUITheme.inkPrimary)
        }
    }
}

/// 选区锁定后的静默/主动扫码、画布二维码原位高亮、水印实时绘制与对齐底层窗口
@MainActor
extension OverlayView {
    /// 选区锁定后后台探测二维码/条码：命中即在每张二维码正上方浮出独立微气泡并高亮码框（未命中零干扰）
    func scheduleSilentBarcodeScan(for rect: CGRect) {
        barcodeScanTask?.cancel()
        barcodeScanTask = nil
        guard !isRecordingMode, quickLaunchMode == .standard,
              rect.width >= 24, rect.height >= 24 else { return }
        let s = max(1.0, snapshot.scaleFactor)
        let pxRect = CGRect(
            x: max(0, round(rect.minX * s)),
            y: max(0, round(rect.minY * s)),
            width: max(1, round(rect.width * s)),
            height: max(1, round(rect.height * s))
        )
        guard let rawCrop = snapshot.cgImage.cropping(to: pxRect) else { return }
        let scanImage = Self.imageWithinWorkerBudget(rawCrop)
        barcodeScanTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled, self.selection == rect, !self.isDraggingSelectionBox else { return }
            let items = await VisionTextExtractor.detectBarcodeItemsOffMain(cgImage: scanImage)
            guard !Task.isCancelled, self.selection == rect, !items.isEmpty else { return }
            self.detectedBarcodes = Array(items.prefix(8))
            self.dismissedBarcodeIndices.removeAll()
            self.hoveredBarcodeIndex = nil
            self.syncQRBannerItems()
            self.updateToolbarLayout()
            self.needsDisplay = true
        }
    }

    private static func imageWithinWorkerBudget(_ image: CGImage) -> CGImage {
        let maxBytes = VisionWorkerRequestHeader.maxPayloadBytes - 1024 * 1024
        let pixels = image.width * image.height
        guard pixels * 4 > maxBytes, pixels > 0 else { return image }
        let ratio = sqrt(Double(maxBytes) / Double(pixels * 4))
        let nw = max(64, Int(Double(image.width) * ratio))
        let nh = max(64, Int(Double(image.height) * ratio))
        guard let ctx = CGContext(
            data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
            space: ColorSpaces.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? image
    }

    /// 兼容旧调用方（例如贴图或外部触发单条 Toast）
    static func presentBarcodeToast(_ payload: String) {
        BarcodeResultPresenter.presentSingle(ParsedBarcodePayload.parse(payload))
    }

    /// 估算当前选区底图明暗（同一选区缓存复用，零重复采样）
    func selectionIsDarkForWatermark(sel: CGRect) -> Bool {
        if let cached = cachedSelectionIsDark, cached.rect == sel { return cached.isDark }
        let dark = CaptureWatermarkConfig.estimateIsDark(sampler: snapshot.sampler, selection: sel, scale: snapshot.scaleFactor)
        cachedSelectionIsDark = (sel, dark)
        return dark
    }

    /// 在覆盖层选区内绘制与导出 100% 像素对齐的实时快捷水印（必须在圆角裁剪区域内、标注绘制之后调用）
    func drawLiveWatermarkIfNeeded(in ctx: CGContext, sel: CGRect) {
        guard activeWatermarkStyle != .none, !isRecordingMode else { return }
        let isDark = selectionIsDarkForWatermark(sel: sel)
        ctx.saveGState()
        ctx.translateBy(x: sel.minX, y: sel.maxY)
        ctx.scaleBy(x: 1.0, y: -1.0)
        CollageOverlaysRenderer.drawWatermark(
            text: watermarkConfig.resolvedText(),
            style: activeWatermarkStyle,
            canvasRect: CGRect(origin: .zero, size: sel.size),
            isDarkBg: isDark,
            opacity: watermarkConfig.opacity,
            sizeScale: watermarkConfig.sizeScale,
            ctx: ctx
        )
        ctx.restoreGState()
    }

    /// 隐藏全部二维码原位气泡（可选清空绑定数据）
    func hideAllQRBanners(clearItems: Bool = false) {
        for b in qrBanners {
            b.isHidden = true
            if clearItems { b.item = nil }
        }
    }

    /// 将当前选区命中的多张二维码同步到气泡视图池（同域名不同路径时自动补末段路径以区分）
    func syncQRBannerItems() {
        var hostPayloads: [String: Set<String>] = [:]
        for item in detectedBarcodes {
            if case .url(let u, _, let raw) = ParsedBarcodePayload.parse(item.payload),
               let h = u.host?.lowercased(), !h.isEmpty {
                hostPayloads[h, default: []].insert(raw)
            }
        }
        for (i, item) in detectedBarcodes.enumerated() {
            let banner = ensureQRBanner(at: i)
            var disambiguate = false
            if case .url(let u, _, _) = ParsedBarcodePayload.parse(item.payload),
               let h = u.host?.lowercased(), (hostPayloads[h]?.count ?? 0) > 1 {
                disambiguate = true
            }
            banner.disambiguateHost = disambiguate
            banner.item = item
        }
        if qrBanners.count > detectedBarcodes.count {
            for i in detectedBarcodes.count..<qrBanners.count {
                qrBanners[i].isHidden = true
                qrBanners[i].item = nil
            }
        }
    }

    /// 在选区画布内为每张未关闭的二维码/条码绘制原位高亮框（悬停对应气泡时加亮实线边框）
    func drawDetectedBarcodeHighlights(in ctx: CGContext, sel: CGRect) {
        guard !isRecordingMode, !isDraggingSelectionBox, inPlaceTranslateView == nil,
              !detectedBarcodes.isEmpty else { return }

        for (i, item) in detectedBarcodes.enumerated() {
            guard !dismissedBarcodeIndices.contains(i) else { continue }
            let r = item.overlayRect(in: sel)
            guard r.width >= 6, r.height >= 6 else { continue }
            let isHovered = (hoveredBarcodeIndex == i)
            let frameRect = r.insetBy(dx: -2, dy: -2)
            let path = CGPath(roundedRect: frameRect, cornerWidth: 5.0, cornerHeight: 5.0, transform: nil)

            ctx.saveGState()
            ctx.setFillColor(MSnipUITheme.accent.withAlphaComponent(isHovered ? 0.12 : 0.05).cgColor)
            ctx.addPath(path); ctx.fillPath()
            ctx.setStrokeColor(MSnipUITheme.accent.withAlphaComponent(isHovered ? 0.96 : 0.65).cgColor)
            ctx.setLineWidth(isHovered ? 2.0 : 1.25)
            if !isHovered { ctx.setLineDash(phase: 0, lengths: [4, 3]) }
            ctx.addPath(path); ctx.strokePath()
            ctx.restoreGState()
        }
    }

    /// 布局选区右侧快捷水印面板与每个二维码正上方居中的独立微胶囊
    func repositionWatermarkAndQRPanels(sel: CGRect, safeTop: CGFloat, safeBottom: CGFloat) {
        if activeSideSlider == .watermark {
            let wasWatermarkHidden = watermarkPanel.isHidden
            watermarkPanel.activeStyle = activeWatermarkStyle
            watermarkPanel.textValue = watermarkConfig.text
            watermarkPanel.opacityValue = watermarkConfig.opacity
            watermarkPanel.sizeScaleValue = watermarkConfig.sizeScale
            watermarkPanel.includeDate = watermarkConfig.includeDate
            watermarkPanel.isHidden = false
            let wSz = OverlayWatermarkPanelView.panelSize
            let preferRightX = sidePills.frame.maxX + 8
            let altLeftX = sidePills.frame.minX - wSz.width - 8
            let wx = (preferRightX + wSz.width + 6 <= bounds.width)
                ? preferRightX
                : max(6, min(altLeftX, bounds.width - wSz.width - 6))
            let slotCenterY = sidePills.frame.minY + OverlaySidePillsView.slotCenterY(1)
            let wy = min(max(safeTop, slotCenterY - wSz.height * 0.5), safeBottom - wSz.height)
            watermarkPanel.setFrameOrigin(NSPoint(x: round(wx), y: round(wy)))
            if wasWatermarkHidden { MSnipUITheme.animateFloatingReveal(watermarkPanel, dy: 2.0) }
        } else {
            watermarkPanel.isHidden = true
        }

        guard !detectedBarcodes.isEmpty, !isRecordingMode, inPlaceTranslateView == nil else {
            hideAllQRBanners()
            return
        }

        var visibleIndices: [Int] = []
        var qrRects: [CGRect] = []
        var pillSizes: [CGSize] = []
        for (i, item) in detectedBarcodes.enumerated() {
            guard !dismissedBarcodeIndices.contains(i), i < qrBanners.count else {
                if i < qrBanners.count { qrBanners[i].isHidden = true }
                continue
            }
            visibleIndices.append(i)
            qrRects.append(item.overlayRect(in: sel))
            pillSizes.append(qrBanners[i].frame.size)
        }
        if qrBanners.count > detectedBarcodes.count {
            for i in detectedBarcodes.count..<qrBanners.count { qrBanners[i].isHidden = true }
        }
        guard !visibleIndices.isEmpty else { return }

        var obstacles: [CGRect] = []
        if !toolbar.isHidden { obstacles.append(toolbar.frame) }
        if !subbar.isHidden { obstacles.append(subbar.frame) }
        if !sidePills.isHidden { obstacles.append(sidePills.frame) }
        if !cornerSlider.isHidden { obstacles.append(cornerSlider.frame) }
        if !watermarkPanel.isHidden { obstacles.append(watermarkPanel.frame) }
        let hudFrame = hudPillView.isHidden ? nil : hudPillView.frame

        let origins = OverlayQRBannerLayout.place(
            qrRects: qrRects,
            pillSizes: pillSizes,
            selection: sel,
            canvasWidth: bounds.width,
            safeTop: safeTop,
            safeBottom: safeBottom,
            hudPillFrame: hudFrame,
            obstacles: obstacles
        )
        for (slot, idx) in visibleIndices.enumerated() {
            let banner = qrBanners[idx]
            let wasBannerHidden = banner.isHidden
            banner.isHidden = false
            banner.setFrameOrigin(origins[slot])
            if wasBannerHidden { MSnipUITheme.animateFloatingReveal(banner, dy: 3.0) }
        }
    }

    /// 将当前选区直接贴合到底层独立窗口边界，停留在截图页继续标注
    func snapSelectionToUnderlyingWindow() {
        let probe = selection.map { CGPoint(x: $0.midX, y: $0.midY) }
            ?? lastMousePoint
            ?? CGPoint(x: bounds.midX, y: bounds.midY)
        guard let hit = regionDetector.topWindow(at: probe, in: snapshot) else {
            ToastHUD.show(message: L("当前位置下方未检测到独立应用窗口"))
            return
        }
        deactivateInPlaceTranslate()
        selection = hit.localRect
        ToastHUD.show(message: L("已对齐窗口：%@（⌥+点击可直出透明阴影图）", hit.ownerName.isEmpty ? L("当前窗口") : hit.ownerName), logFailure: false)
    }
}

// MARK: - 贴图与快捷扫码共用结果交互器

/// 贴图右键扫码与独立扫码结果的统一语义展示（单码即拷即提，多码弹出原生菜单供点选）
@MainActor
enum BarcodeResultPresenter {
    private static var activeMenuProxy: BarcodeMenuActionProxy?

    static func presentSingle(_ parsed: ParsedBarcodePayload) {
        ClipboardAndSave.copyText(parsed.primaryCopyValue)
        if let url = parsed.openableURL, let openLabel = parsed.openActionLabel {
            ToastHUD.show(
                message: parsed.copiedToastMessage,
                subtitle: OverlayQRBannerView.compactDisplayTitle(for: parsed),
                actionTitle: "\(openLabel) ↗",
                compact: true,
                logFailure: false
            ) {
                NSWorkspace.shared.open(url)
            }
        } else {
            ToastHUD.show(message: parsed.copiedToastMessage, subtitle: parsed.detailText, compact: true, logFailure: false)
        }
    }

    static func presentStandalone(items: [DetectedBarcode], emptyMessage: String) {
        guard !items.isEmpty else {
            ToastHUD.show(message: emptyMessage)
            return
        }
        if items.count == 1 {
            presentSingle(ParsedBarcodePayload.parse(items[0].payload))
            return
        }
        let parsedList = items.map { ParsedBarcodePayload.parse($0.payload) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let proxy = BarcodeMenuActionProxy()
        activeMenuProxy = proxy

        let header = NSMenuItem(title: L("检测到 %@ 个二维码 / 条形码", parsedList.count), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        for (i, parsed) in parsedList.enumerated() {
            let prefix = "\(i + 1). "
            if let url = parsed.openableURL, let openLabel = parsed.openActionLabel {
                let openItem = NSMenuItem(
                    title: "\(prefix)\(openLabel)：\(parsed.shortTitle)",
                    action: #selector(BarcodeMenuActionProxy.invoke(_:)),
                    keyEquivalent: ""
                )
                openItem.target = proxy
                openItem.image = MSnipUITheme.menuSymbol(parsed.symbolName)
                openItem.tag = proxy.register {
                    ClipboardAndSave.copyText(parsed.primaryCopyValue)
                    NSWorkspace.shared.open(url)
                }
                menu.addItem(openItem)

                let copyItem = NSMenuItem(
                    title: "    \(parsed.primaryCopyLabel)",
                    action: #selector(BarcodeMenuActionProxy.invoke(_:)),
                    keyEquivalent: ""
                )
                copyItem.target = proxy
                copyItem.tag = proxy.register {
                    ClipboardAndSave.copyText(parsed.primaryCopyValue)
                    ToastHUD.show(message: parsed.copiedToastMessage, subtitle: OverlayQRBannerView.compactDisplayTitle(for: parsed), compact: true, logFailure: false)
                }
                menu.addItem(copyItem)
            } else {
                let item = NSMenuItem(
                    title: "\(prefix)\(parsed.primaryCopyLabel)：\(parsed.shortTitle)",
                    action: #selector(BarcodeMenuActionProxy.invoke(_:)),
                    keyEquivalent: ""
                )
                item.target = proxy
                item.image = MSnipUITheme.menuSymbol(parsed.symbolName)
                item.tag = proxy.register {
                    ClipboardAndSave.copyText(parsed.primaryCopyValue)
                    ToastHUD.show(message: parsed.copiedToastMessage, subtitle: parsed.detailText, compact: true, logFailure: false)
                }
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let allItem = NSMenuItem(
            title: L("复制全部码值"),
            action: #selector(BarcodeMenuActionProxy.invoke(_:)),
            keyEquivalent: ""
        )
        allItem.target = proxy
        allItem.image = MSnipUITheme.menuSymbol("doc.on.doc")
        allItem.tag = proxy.register {
            ClipboardAndSave.copyText(parsedList.map(\.rawPayload).joined(separator: "\n"))
            ToastHUD.show(message: L("✓ 已复制全部 %@ 项二维码内容", parsedList.count), compact: true)
        }
        menu.addItem(allItem)

        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        activeMenuProxy = nil
    }
}

@MainActor
private final class BarcodeMenuActionProxy: NSObject {
    private var handlers: [() -> Void] = []

    func register(_ block: @escaping () -> Void) -> Int {
        let idx = handlers.count
        handlers.append(block)
        return idx
    }

    @objc func invoke(_ sender: NSMenuItem) {
        guard handlers.indices.contains(sender.tag) else { return }
        handlers[sender.tag]()
    }
}
