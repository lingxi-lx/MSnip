import AppKit
import CoreGraphics
import Foundation
import MSnipCore

/// 覆盖层响应悬浮工具栏、二级样式栏及页内功能动作扩展
extension OverlayView {
    func handleToolbarAction(_ action: ToolbarView.Action) {
        commitTextEditing()
        if case .save = action {} else if isSaveMenuVisible {
            isSaveMenuVisible = false
        }
        switch action {
        case .selectTool(let tool):
            eyedropperActive = false
            if tool != nil {
                deactivateInPlaceTranslate()
                selectedObjectIndex = nil
            }
            activeTool = tool
            updateToolbarLayout()
        case .toggleTextCapsule:
            toggleTextCapsuleMode()
        case .selectColor(let idx):
            eyedropperActive = false
            customPickedColor = nil
            colorIndex = idx
            if let selIdx = selectedObjectIndex {
                doc.modifyWithHistory(at: selIdx) { $0.style.color = style.color }
            }
            applyTextFieldVisualStyle()
            updateToolbarLayout()
            onStyleChanged?(colorIndex, style.lineWidth)
            needsDisplay = true
        case .toggleEyedropper:
            eyedropperActive.toggle()
            updateToolbarLayout()
        case .selectStroke(let w):
            applyAnnotationSize(w)
        case .undo:
            selectedObjectIndex = nil
            if doc.undo() { updateToolbarLayout(); needsDisplay = true }
        case .redo:
            selectedObjectIndex = nil
            if doc.redo() { updateToolbarLayout(); needsDisplay = true }
        case .clearAnnotations:
            selectedObjectIndex = nil
            doc.clearAll()
            updateToolbarLayout()
            needsDisplay = true
        case .autoRedact:
            performAutoRedactSensitiveText()
        case .cycleCornerRadius:
            toggleCornerRadiusSlider()
        case .captureWindow:
            if NSEvent.modifierFlags.contains(.option) {
                captureCurrentWindowAndFinish(pin: false)
            } else {
                snapSelectionToUnderlyingWindow()
            }
        case .ocr(let optionHeld):
            runOCR(optionHeld: optionHeld)
        case .recognizeLatex:
            exportAndFinish(mode: .recognizeLatex)
        case .toggleInPlaceTranslate:
            toggleInPlaceTranslate()
        case .translateWindow:
            exportAndFinish(mode: .translateWindow)
        case .startLongShot:
            beginLongShot()
        case .startRecording:
            setRecordingMode(true, notifySiblings: true)
        case .selectRecordingFormat(let fmt):
            toolbar.recordingFormat = fmt
            onRecordingPrefsChanged?(fmt, toolbar.recordingHUDEnabled)
            updateToolbarLayout()
            syncGPUChromeLayers()
            needsDisplay = true
        case .toggleRecordingHUD:
            toolbar.recordingHUDEnabled.toggle()
            onRecordingPrefsChanged?(toolbar.recordingFormat, toolbar.recordingHUDEnabled)
            updateToolbarLayout()
        case .confirmBeginRecording:
            confirmBeginRegionRecording()
        case .exitRecordingMode:
            setRecordingMode(false, notifySiblings: true)
        case .pin:
            exportAndFinish(mode: .pin)
        case .save:
            toggleSaveDirectoryMenu()
        case .quickSave:
            quickSaveInPlace()
        case .cancel:
            onCancel?()
        case .confirmCopy:
            exportAndFinish(mode: .copy)
        }
    }

    func quickSaveInPlace() {
        commitTextEditing()
        guard let targetRect = selection ?? hoveredAutoRect,
              targetRect.width >= 2, targetRect.height >= 2,
              let baked = currentExportableImage(for: targetRect, plainForOCR: false) else { return }
        onQuickSaveInPlace?(baked, snapshot.scaleFactor, targetRect)
    }

    func beginLongShot() {
        commitTextEditing()
        deactivateInPlaceTranslate()
        guard let raw = selection ?? hoveredAutoRect else {
            ToastHUD.show(message: L("请先框选或悬停要滚动截取的区域"))
            return
        }
        let rect = CGRect(
            x: round(raw.minX), y: round(raw.minY),
            width: round(raw.width), height: round(raw.height)
        ).intersection(bounds)
        guard rect.width >= 48, rect.height >= 64 else {
            ToastHUD.show(message: L("长截图区域至少需 48 × 64 pt"))
            return
        }
        let s = snapshot.scaleFactor
        let pxRect = CGRect(
            x: round(rect.minX * s), y: round(rect.minY * s),
            width: CGFloat(max(24, Int((rect.width * s).rounded()))),
            height: CGFloat(max(32, Int((rect.height * s).rounded())))
        )
        onStartLongShot?(snapshot.screen, rect, snapshot.cgImage.cropping(to: pxRect).map(ImageTransform.detachedCopy))
    }

    func toggleSaveDirectoryMenu() {
        if selection == nil, let snap = hoveredAutoRect { selection = snap }
        if !isSaveMenuVisible {
            saveMenu.reload(folders: saveFolderOptions)
            isSaveMenuVisible = true
        } else {
            isSaveMenuVisible = false
        }
        updateToolbarLayout()
    }

    func toggleTextCapsuleMode() {
        style.textCapsule.toggle()
        toolbar.textCapsule = style.textCapsule
        subbar.textCapsule = style.textCapsule
        applyTextFieldVisualStyle()
        if let idx = selectedObjectIndex, case .text(let origin, let content, _) = doc.objects[idx].payload {
            let newCap = !doc.objects[idx].style.textCapsule
            style.textCapsule = newCap
            toolbar.textCapsule = newCap
            subbar.textCapsule = newCap
            let sz = AnnotationRenderer.measureText(content, fontSize: doc.objects[idx].style.fontSize, capsule: newCap)
            doc.modifyWithHistory(at: idx) {
                $0.style.textCapsule = newCap
                $0.payload = .text(origin: origin, content: content, measuredSize: sz)
            }
        }
        onCapsuleChanged?(style.textCapsule)
        needsDisplay = true
    }

    func toggleRecordingMode() {
        setRecordingMode(!isRecordingMode, notifySiblings: true)
    }

    func setRecordingMode(_ enabled: Bool, notifySiblings: Bool) {
        commitTextEditing()
        if enabled {
                deactivateInPlaceTranslate()
            eyedropperActive = false
            activeTool = nil
            selectedObjectIndex = nil
            activeSideSlider = nil
            isSaveMenuVisible = false
            cornerRadiusRatio = 0
            backdropStyle = .none
        }
        toolbar.isRecordingMode = enabled
        updateToolbarLayout()
        syncGPUChromeLayers()
        needsDisplay = true
        if notifySiblings { onRecordingModeChanged?(enabled) }
    }

    func triggerQuickLaunchIfNeeded() {
        switch quickLaunchMode {
        case .standard, .quickRecord: break
        case .quickSilentOCR:
            exportAndFinish(mode: .silentOCR(reviewsLongResult: false))
        case .quickOCR:
            runOCR(optionHeld: false)
        case .quickTranslate:
            if translateAutoOpenDualPane { exportAndFinish(mode: .translateWindow) } else { activateInPlaceTranslate() }
        case .quickLongShot:  beginLongShot()
        case .quickLatex:     exportAndFinish(mode: .recognizeLatex)
        }
    }

    func confirmBeginRegionRecording() {
        commitTextEditing()
        deactivateInPlaceTranslate()
        guard let raw = selection ?? hoveredAutoRect else {
            ToastHUD.show(message: L("请先点击窗口或拖拽框选要录制的区域"))
            return
        }
        let rect = CGRect(
            x: round(raw.minX), y: round(raw.minY),
            width: round(raw.width), height: round(raw.height)
        ).intersection(bounds)
        guard rect.width >= 48, rect.height >= 48 else {
            ToastHUD.show(message: L("录屏选区至少需 48 × 48 pt"))
            return
        }
        let s = snapshot.scaleFactor
        let pxRect = CGRect(
            x: round(rect.minX * s), y: round(rect.minY * s),
            width: CGFloat(Int((rect.width * s).rounded()) & ~1),
            height: CGFloat(Int((rect.height * s).rounded()) & ~1)
        )
        onStartRecording?(snapshot.screen, rect, snapshot.cgImage.cropping(to: pxRect).map(ImageTransform.detachedCopy))
    }

    /// 离线一键隐私智能打码：扫描选区敏感字段并合并为单步 Undo 事务批量添加马赛克/毛玻璃遮罩
    func performAutoRedactSensitiveText() {
        commitTextEditing()
        if selection == nil, let snap = hoveredAutoRect { selection = snap }
        guard let sel = selection, sel.width >= 16, sel.height >= 16 else {
            ToastHUD.show(message: L("请先框选需要智能打码的区域"))
            return
        }
        guard let cropped = AnnotationRenderer.bakeExportImage(
            sampler: snapshot.sampler, selection: sel, imageScale: snapshot.scaleFactor, annotations: []
        ) else { return }
        let useBlur = (activeTool == .gaussianBlur)
        let curStyle = self.style
        ToastHUD.show(message: L("正在离线扫描隐私敏感信息…"))
        Task { @MainActor [weak self] in
            let normBoxes = await VisionTextExtractor.detectSensitiveBoxesOffMain(cgImage: cropped)
            guard let self, let activeSel = self.selection, activeSel == sel else { return }
            guard !normBoxes.isEmpty else {
                ToastHUD.show(message: L("选区内未检测到 API Key、邮箱、手机号、身份证或 IP"))
                return
            }
            self.doc.beginTransaction()
            var nextObjs = self.doc.objects
            for nb in normBoxes {
                let rawR = CGRect(
                    x: activeSel.minX + nb.minX * activeSel.width,
                    y: activeSel.minY + (1.0 - nb.maxY) * activeSel.height,
                    width: nb.width * activeSel.width,
                    height: nb.height * activeSel.height
                ).insetBy(dx: -3, dy: -2).intersection(activeSel)
                guard rawR.width >= 4, rawR.height >= 4 else { continue }
                let payload: AnnotationPayload = useBlur ? .gaussianBlur(rawR) : .mosaic(rawR)
                nextObjs.append(Annotation(payload: payload, style: curStyle))
            }
            self.doc.replaceObjectsWithoutHistory(nextObjs)
            self.doc.commitTransaction(changed: true)
            self.updateToolbarLayout()
            self.needsDisplay = true
            ToastHUD.show(message: L("✓ 已一键遮盖 %@ 处隐私敏感信息（可按 ⌘Z 撤回）", normBoxes.count))
        }
    }
}

// MARK: - 选区圆角调节滑条

/// 选区右侧悬浮面板模式（圆角比例 / 快捷水印）
enum OverlaySideSliderMode: Equatable {
    case corner
    case watermark
}

/// 选区右侧圆角比例悬浮胶囊（支持点击跳转、丝滑拖拽 0%~100%、滚轮微调与一键归零）
final class OverlayCornerSliderView: NSView {
    var ratio: CGFloat = 0 {
        didSet {
            let clamped = min(1.0, max(0.0, ratio))
            if abs(ratio - clamped) > 0.0001 {
                ratio = clamped
            }
            needsDisplay = true
        }
    }

    var onRatioChanged: ((CGFloat) -> Void)?
    private var isDraggingThumb = false { didSet { needsDisplay = true } }
    private var hoveredReset = false { didSet { needsDisplay = true } }
    private var hoveredTrack = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    static let barSize = NSSize(width: 188, height: 32)
    private let trackMinX: CGFloat = 14
    private let trackMaxX: CGFloat = 108

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.barSize))
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor(srgbRed: 0.04, green: 0.08, blue: 0.16, alpha: 1.0).cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: 3)
    }

    @available(*, unavailable)
    required convenience init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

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

    private var resetRect: CGRect {
        CGRect(x: bounds.width - 25, y: 5, width: 21, height: 22)
    }

    override var isHidden: Bool {
        didSet { if isHidden { clearHover() } }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(atLocalPoint: convert(event.locationInWindow, from: nil))
    }

    func updateHover(atLocalPoint p: CGPoint) {
        guard !isDraggingThumb else { return }
        NSCursor.pointingHand.set()
        let onReset = resetRect.contains(p)
        let onTrack = !onReset && bounds.contains(p)
        if hoveredReset != onReset { hoveredReset = onReset }
        if hoveredTrack != onTrack { hoveredTrack = onTrack }
        let tip: String = onReset ? L("归零圆角 (0%)") : L("左右拖拽或滚轮调节圆角比例（100% 为胶囊/正圆）")
        FloatingTooltipHUD.show(tip, anchorRectInView: onReset ? resetRect : bounds, of: self)
    }

    func clearHover() {
        FloatingTooltipHUD.hide(for: self)
        if hoveredReset { hoveredReset = false }
        if hoveredTrack { hoveredTrack = false }
    }

    override func mouseExited(with event: NSEvent) { clearHover() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { clearHover() }
    }

    override func mouseDown(with event: NSEvent) {
        FloatingTooltipHUD.hide(for: self)
        let p = convert(event.locationInWindow, from: nil)
        if resetRect.contains(p) {
            applyNewRatio(0)
            return
        }
        isDraggingThumb = true
        updateRatio(atX: p.x)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingThumb else { return }
        let p = convert(event.locationInWindow, from: nil)
        updateRatio(atX: p.x)
    }

    override func mouseUp(with event: NSEvent) {
        isDraggingThumb = false
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? (-event.scrollingDeltaY * 0.004) : (event.scrollingDeltaY > 0 ? 0.02 : -0.02)
        guard abs(delta) > 0.0005 else { return }
        applyNewRatio(min(1.0, max(0.0, ratio + delta)))
    }

    private func updateRatio(atX x: CGFloat) {
        let span = max(1, trackMaxX - trackMinX)
        var raw = (x - trackMinX) / span
        if raw < 0.02 { raw = 0.0 }
        else if raw > 0.98 { raw = 1.0 }
        applyNewRatio(min(1.0, max(0.0, raw)))
    }

    private func applyNewRatio(_ next: CGFloat) {
        ratio = next
        onRatioChanged?(next)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        MSnipUITheme.drawPorcelainBar(ctx: ctx, bounds: bounds, radius: 9.0)

        let cy = bounds.height * 0.5
        let trackH: CGFloat = 5.0
        let trackW = trackMaxX - trackMinX
        let trackRect = CGRect(x: trackMinX, y: round(cy - trackH * 0.5), width: trackW, height: trackH)

        // 1) 进度槽底轨
        ctx.saveGState()
        let bgTrack = CGPath(roundedRect: trackRect, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
        ctx.setFillColor(MSnipUITheme.sidebarBg.cgColor)
        ctx.addPath(bgTrack)
        ctx.fillPath()
        ctx.setStrokeColor(MSnipUITheme.borderHairline.cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(bgTrack)
        ctx.strokePath()

        // 2) 已填充蓝色圆角比例进度条
        let fillW = max(0, min(trackW, trackW * ratio))
        if fillW > 1.0 {
            let fillRect = CGRect(x: trackMinX, y: trackRect.minY, width: fillW, height: trackH)
            ctx.setFillColor(MSnipUITheme.accent.cgColor)
            ctx.addPath(CGPath(roundedRect: fillRect, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
            ctx.fillPath()
        }

        // 3) 白色立体圆形滑块手柄
        let thumbR: CGFloat = (isDraggingThumb || hoveredTrack) ? 6.8 : 5.8
        let thumbX = trackMinX + fillW
        let thumbRect = CGRect(x: thumbX - thumbR, y: cy - thumbR, width: thumbR * 2, height: thumbR * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3.0, color: NSColor.black.withAlphaComponent(0.20).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: thumbRect)
        ctx.restoreGState()

        ctx.setStrokeColor(MSnipUITheme.accent.cgColor)
        ctx.setLineWidth(1.8)
        ctx.strokeEllipse(in: thumbRect.insetBy(dx: 0.5, dy: 0.5))

        // 4) 百分比数字读数（右对齐并与 100% 滑块最右端保持充裕净空，绝不遮挡数字）
        let pct = Int((ratio * 100).rounded())
        let pctFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)
        let labelX = round(trackMaxX + 14)
        GeekTheme.drawText(
            "\(pct)%",
            in: CGRect(x: labelX, y: 0, width: max(32, resetRect.minX - labelX - 4), height: bounds.height),
            font: pctFont,
            color: pct > 0 ? MSnipUITheme.accent : MSnipUITheme.inkSecondary,
            align: .right
        )

        // 5) 右端一键归零微按钮
        if hoveredReset {
            ToolbarView.drawButtonBg(ctx: ctx, rect: resetRect, active: false, hovered: true)
        }
        ToolbarView.drawSymbol(
            "arrow.counterclockwise",
            in: resetRect,
            alpha: ratio > 0.005 ? 0.90 : 0.35,
            tint: MSnipUITheme.inkSecondary
        )
        ctx.restoreGState()
    }
}

extension OverlayView {
    func setupFloatingControls(initialColorIndex: Int, initialLineWidth: CGFloat, pinHint: String) {
        toolbar.colorIndex = initialColorIndex
        toolbar.lineWidth = initialLineWidth
        toolbar.pinHint = pinHint
        toolbar.isHidden = true
        toolbar.onAction = { [weak self] action in self?.handleToolbarAction(action) }
        toolbar.onDraggedOrigin = { [weak self] origin in
            self?.manualToolbarOrigin = origin
            self?.repositionSubbar()
        }

        subbar.colorIndex = initialColorIndex
        subbar.lineWidth = initialLineWidth
        subbar.isHidden = true
        subbar.onAction = { [weak self] action in self?.handleToolbarAction(action) }

        sidePills.isHidden = true
        sidePills.onAction = { [weak self] act in
            guard let self else { return }
            switch act {
            case .cycleCorner(let opt):     self.toggleCornerRadiusSlider(resetOnly: opt)
            case .toggleWatermark(let opt): self.toggleWatermarkPanel(resetOnly: opt)
            case .snapWindow(let opt):
                if opt { self.captureCurrentWindowAndFinish(pin: false) }
                else { self.snapSelectionToUnderlyingWindow() }
            }
        }
        sidePills.onScrollAdjust = { [weak self] slotIdx, delta, optHeld in
            guard let self else { return }
            if slotIdx == 0 {
                if self.selection == nil, let snap = self.hoveredAutoRect { self.selection = snap }
                self.activeSideSlider = .corner
                self.cornerRadiusRatio = min(1.0, max(0.0, self.cornerRadiusRatio + delta))
                self.updateToolbarLayout()
            } else if slotIdx == 1 {
                if self.selection == nil, let snap = self.hoveredAutoRect { self.selection = snap }
                if self.activeWatermarkStyle == .none { self.activeWatermarkStyle = self.watermarkConfig.preferredStyle }
                if optHeld {
                    self.watermarkConfig.opacity = CaptureWatermarkConfig.clampedOpacity(self.watermarkConfig.opacity + delta)
                } else {
                    let rawStep = Int((delta * 60).rounded())
                    let step = rawStep != 0 ? rawStep : (delta > 0 ? 1 : -1)
                    self.watermarkConfig.sizeLevel = CaptureWatermarkConfig.clampedSizeLevel(self.watermarkConfig.sizeLevel + step)
                }
                self.onWatermarkConfigChanged?(self.watermarkConfig)
                self.updateToolbarLayout()
                self.needsDisplay = true
            }
        }

        cornerSlider.isHidden = true
        cornerSlider.onRatioChanged = { [weak self] r in
            self?.cornerRadiusRatio = r
        }

        watermarkPanel.isHidden = true
        watermarkPanel.onStyleChanged = { [weak self] st in
            guard let self else { return }
            self.activeWatermarkStyle = st
            if st != .none {
                self.watermarkConfig.preferredStyle = st
                self.onWatermarkConfigChanged?(self.watermarkConfig)
            }
            self.updateToolbarLayout()
            self.needsDisplay = true
        }
        watermarkPanel.onTextChanged = { [weak self] txt in
            guard let self else { return }
            self.watermarkConfig.text = txt
            if self.activeWatermarkStyle == .none && !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.activeWatermarkStyle = self.watermarkConfig.preferredStyle
                self.watermarkPanel.activeStyle = self.activeWatermarkStyle
            }
            self.onWatermarkConfigChanged?(self.watermarkConfig)
            self.sidePills.hasWatermark = (self.activeWatermarkStyle != .none || self.activeSideSlider == .watermark)
            self.needsDisplay = true
        }
        watermarkPanel.onSizeScaleChanged = { [weak self] sz in
            guard let self else { return }
            self.watermarkConfig.sizeScale = sz
            if self.activeWatermarkStyle == .none {
                self.activeWatermarkStyle = self.watermarkConfig.preferredStyle
                self.watermarkPanel.activeStyle = self.activeWatermarkStyle
            }
            self.onWatermarkConfigChanged?(self.watermarkConfig)
            self.sidePills.hasWatermark = (self.activeWatermarkStyle != .none || self.activeSideSlider == .watermark)
            self.needsDisplay = true
        }
        watermarkPanel.onOpacityChanged = { [weak self] op in
            guard let self else { return }
            self.watermarkConfig.opacity = op
            if self.activeWatermarkStyle == .none {
                self.activeWatermarkStyle = self.watermarkConfig.preferredStyle
                self.watermarkPanel.activeStyle = self.activeWatermarkStyle
            }
            self.onWatermarkConfigChanged?(self.watermarkConfig)
            self.sidePills.hasWatermark = (self.activeWatermarkStyle != .none || self.activeSideSlider == .watermark)
            self.needsDisplay = true
        }
        watermarkPanel.onIncludeDateChanged = { [weak self] on in
            guard let self else { return }
            self.watermarkConfig.includeDate = on
            if on && self.activeWatermarkStyle == .none {
                self.activeWatermarkStyle = self.watermarkConfig.preferredStyle
                self.watermarkPanel.activeStyle = self.activeWatermarkStyle
            }
            self.onWatermarkConfigChanged?(self.watermarkConfig)
            self.sidePills.hasWatermark = (self.activeWatermarkStyle != .none || self.activeSideSlider == .watermark)
            self.needsDisplay = true
        }
        watermarkPanel.onRequestClose = { [weak self] in
            guard let self else { return }
            if self.activeSideSlider == .watermark { self.activeSideSlider = nil }
            self.updateToolbarLayout()
        }

        saveMenu.isHidden = true
        saveMenu.onChoice = { [weak self] choice in
            guard let self else { return }
            self.isSaveMenuVisible = false
            self.updateToolbarLayout()
            switch choice {
            case .folder(let dir): self.exportAndFinish(mode: .saveToFolder(dir))
            case .saveAsPanel:     self.exportAndFinish(mode: .save)
            }
        }

        caliperView.ownerOverlay = self
        caliperView.frame = bounds

        addSubview(hudPillView)
        addSubview(shortcutTipsView)
        addSubview(sidePills)
        addSubview(cornerSlider)
        addSubview(watermarkPanel)
        addSubview(toolbar)
        addSubview(subbar)
        addSubview(saveMenu)
        addSubview(caliperView)
        addSubview(magnifierView)
    }

    /// 按需扩容并绑定第 `index` 个二维码原位气泡视图（始终置于工具栏与弹窗下方，避免遮挡操作面板）
    func ensureQRBanner(at index: Int) -> OverlayQRBannerView {
        while qrBanners.count <= index {
            let idx = qrBanners.count
            let banner = OverlayQRBannerView()
            banner.isHidden = true
            banner.onCopy = { parsed in
                ClipboardAndSave.copyText(parsed.primaryCopyValue)
                ToastHUD.show(
                    message: parsed.copiedToastMessage,
                    subtitle: OverlayQRBannerView.compactDisplayTitle(for: parsed),
                    compact: true
                )
            }
            banner.onOpen = { [weak self] parsed, url in
                self?.onFinishOpenBarcodeURL?(parsed, url)
            }
            banner.onDismiss = { [weak self] in
                guard let self else { return }
                self.dismissedBarcodeIndices.insert(idx)
                if self.hoveredBarcodeIndex == idx { self.hoveredBarcodeIndex = nil }
                self.updateToolbarLayout()
                self.needsDisplay = true
            }
            banner.onHoverChanged = { [weak self] hovering in
                guard let self else { return }
                let next = hovering ? idx : (self.hoveredBarcodeIndex == idx ? nil : self.hoveredBarcodeIndex)
                if self.hoveredBarcodeIndex != next {
                    self.hoveredBarcodeIndex = next
                    self.needsDisplay = true
                }
            }
            addSubview(banner, positioned: .below, relativeTo: toolbar)
            qrBanners.append(banner)
        }
        return qrBanners[index]
    }

    func toggleWatermarkPanel(resetOnly: Bool = false) {
        if selection == nil, let snap = hoveredAutoRect { selection = snap }
        if resetOnly {
            activeWatermarkStyle = .none
            if activeSideSlider == .watermark { activeSideSlider = nil }
            updateToolbarLayout()
            needsDisplay = true
            return
        }
        if activeWatermarkStyle == .none {
            activeWatermarkStyle = watermarkConfig.preferredStyle
            activeSideSlider = .watermark
        } else if activeSideSlider != .watermark {
            activeSideSlider = .watermark
        } else {
            activeSideSlider = nil
        }
        updateToolbarLayout()
        needsDisplay = true
    }

    func toggleCornerRadiusSlider(resetOnly: Bool = false) {
        if selection == nil, let snap = hoveredAutoRect { selection = snap }
        if resetOnly { cornerRadiusRatio = 0; if activeSideSlider == .corner { activeSideSlider = nil }; updateToolbarLayout(); return }
        if activeSideSlider != .corner { activeSideSlider = .corner; if cornerRadiusRatio < 0.01 { cornerRadiusRatio = 0.16 } }
        else { activeSideSlider = nil }
        updateToolbarLayout()
    }
}
