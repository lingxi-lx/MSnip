import AppKit
import CoreGraphics
import Foundation
import MSnipCore
import QuartzCore

/// 极客单色分段切换控件（支持图文图标混排、等宽/按需分配、半点光学居中与弹簧滑块动效）
final class GeekSegmentControl: NSView {
    var items: [String] {
        didSet {
            syncSubviews(animated: false)
            needsDisplay = true
            labelsView.needsDisplay = true
        }
    }
    var symbols: [String]? {
        didSet {
            syncSubviews(animated: false)
            labelsView.needsDisplay = true
        }
    }
    var selectedIndex: Int = 0 {
        didSet {
            guard oldValue != selectedIndex else { return }
            let animate = window?.isVisible == true
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                && bounds.width > 1 && bounds.height > 1
            syncPillFrame(animated: animate)
            labelsView.needsDisplay = true
        }
    }
    var monoFont: Bool = false { didSet { labelsView.needsDisplay = true } }
    /// 强制各段按文字宽度分配；为 false 时等宽，但等宽放不下（如较长译文）会自动改为按文字宽度分配
    var proportional: Bool = false {
        didSet {
            syncSubviews(animated: false)
            labelsView.needsDisplay = true
        }
    }
    var onSelect: ((Int) -> Void)?
    /// 旁白读到的各段（见 GeekControlAccessibility），段数变化时重建
    var accessibilityItems: [GeekSegmentAXItem] = []
    fileprivate var hoveredIdx: Int? { didSet { if oldValue != hoveredIdx { labelsView.needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private let pillView = GeekSegmentPillView()
    private let labelsView = GeekSegmentLabelsView()
    private var lastLaidOutSize: NSSize = .zero

    init(items: [String], symbols: [String]? = nil, selectedIndex: Int = 0, mono: Bool = false) {
        self.items = items
        self.symbols = symbols
        self.selectedIndex = selectedIndex
        self.monoFont = mono
        super.init(frame: .zero)
        wantsLayer = true
        pillView.wantsLayer = true
        pillView.layer?.contentsCenter = CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30)
        labelsView.owner = self
        addSubview(pillView)
        addSubview(labelsView)
    }
    @available(*, unavailable) required convenience init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func setFrameSize(_ newSize: NSSize) {
        let sizeChanged = abs(newSize.width - lastLaidOutSize.width) > 0.5
            || abs(newSize.height - lastLaidOutSize.height) > 0.5
        super.setFrameSize(newSize)
        if sizeChanged {
            lastLaidOutSize = newSize
            syncSubviews(animated: false)
        }
    }

    override func layout() {
        super.layout()
        let sizeChanged = abs(bounds.width - lastLaidOutSize.width) > 0.5
            || abs(bounds.height - lastLaidOutSize.height) > 0.5
        if sizeChanged {
            lastLaidOutSize = bounds.size
            syncSubviews(animated: false)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard !items.isEmpty else { return }
        hoveredIdx = segmentIndex(atX: convert(event.locationInWindow, from: nil).x)
    }
    override func mouseExited(with event: NSEvent) { hoveredIdx = nil }

    override func mouseDown(with event: NSEvent) {
        guard !items.isEmpty else { return }
        let idx = segmentIndex(atX: convert(event.locationInWindow, from: nil).x)
        selectedIndex = idx
        onSelect?(idx)
    }

    fileprivate static let pad: CGFloat = 2.5

    /// 单段完整显示文字（按选中态粗体）与图标所需的宽度
    private func contentWidths() -> [CGFloat] {
        let font: NSFont = monoFont
            ? .monospacedSystemFont(ofSize: 12.0, weight: .semibold)
            : .systemFont(ofSize: 12.5, weight: .semibold)
        return items.enumerated().map { i, label in
            let iconW: CGFloat = (symbols?.indices.contains(i) == true) ? 14 + 5 : 0
            return GeekTheme.measureTextWidth(label, font: font) + 2 + iconW + 12
        }
    }

    /// 各段按文字宽度分配时完整显示所需的最小总宽度（比等宽时窄）
    var proportionalFittingWidth: CGFloat { ceil(contentWidths().reduce(0, +) + Self.pad * 2) }

    /// 各段等宽时完整显示最长一段所需的总宽度
    var fittingWidth: CGFloat {
        ceil((contentWidths().max() ?? 0) * CGFloat(items.count) + Self.pad * 2)
    }

    func segmentRects() -> [CGRect] {
        let inner = bounds.width - Self.pad * 2
        let h = bounds.height - Self.pad * 2
        var widths = Array(repeating: inner / CGFloat(max(1, items.count)), count: items.count)
        if proportional || fittingWidth > bounds.width + 0.5 {
            let content = contentWidths()
            let extra = max(0, inner - content.reduce(0, +)) / CGFloat(max(1, items.count))
            widths = content.map { $0 + extra }
        }
        var x = Self.pad
        return widths.map { w in
            defer { x += w }
            return CGRect(x: x, y: Self.pad, width: w, height: h)
        }
    }

    private func segmentIndex(atX x: CGFloat) -> Int {
        let rects = segmentRects()
        return rects.firstIndex { x < $0.maxX } ?? max(0, rects.count - 1)
    }

    private func syncSubviews(animated: Bool) {
        labelsView.frame = bounds
        syncPillFrame(animated: animated)
    }

    private func syncPillFrame(animated: Bool) {
        let rects = segmentRects()
        guard rects.indices.contains(selectedIndex), bounds.width > 1, bounds.height > 1 else {
            pillView.isHidden = true
            return
        }
        let targetFrame = rects[selectedIndex].insetBy(dx: -GeekSegmentPillView.shadowPad, dy: -GeekSegmentPillView.shadowPad)
        let wasHidden = pillView.isHidden
        pillView.isHidden = false

        guard animated, !wasHidden, let pillLayer = pillView.layer else {
            pillView.layer?.removeAnimation(forKey: "msnipPillPos")
            pillView.layer?.removeAnimation(forKey: "msnipPillWidth")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pillView.frame = targetFrame
            CATransaction.commit()
            pillView.needsDisplay = true
            return
        }

        // 从当前视觉位置起滑：快速连续点击不同标签时自然折返衔接，不跳变
        let pres = pillLayer.presentation()
        let fromPos = pres?.position ?? pillLayer.position
        let fromWidth = pres?.bounds.width ?? pillLayer.bounds.width

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillView.frame = targetFrame
        CATransaction.commit()
        pillView.needsDisplay = true

        let toPos = pillLayer.position
        let toWidth = pillLayer.bounds.width

        let posSpring = CASpringAnimation(keyPath: "position")
        posSpring.fromValue = NSValue(point: fromPos)
        posSpring.toValue = NSValue(point: toPos)
        posSpring.mass = 1.0
        posSpring.stiffness = 520.0
        posSpring.damping = 38.0
        posSpring.duration = posSpring.settlingDuration
        pillLayer.add(posSpring, forKey: "msnipPillPos")

        if abs(fromWidth - toWidth) > 0.5 {
            let widthSpring = CASpringAnimation(keyPath: "bounds.size.width")
            widthSpring.fromValue = fromWidth
            widthSpring.toValue = toWidth
            widthSpring.mass = 1.0
            widthSpring.stiffness = 520.0
            widthSpring.damping = 38.0
            widthSpring.duration = widthSpring.settlingDuration
            pillLayer.add(widthSpring, forKey: "msnipPillWidth")
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, !items.isEmpty else { return }
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let bg = CGPath(roundedRect: r, cornerWidth: 8.0, cornerHeight: 8.0, transform: nil)
        ctx.saveGState()
        ctx.setFillColor(GeekTheme.segTrackBg.cgColor)
        ctx.addPath(bg); ctx.fillPath()
        ctx.setStrokeColor(GeekTheme.border.cgColor)
        ctx.setLineWidth(1.0); ctx.addPath(bg); ctx.strokePath()
        ctx.restoreGState()
    }
}

/// 选中态烤瓷胶囊滑块视图（外扩阴影留白避免图层裁边）
private final class GeekSegmentPillView: NSView {
    static let shadowPad: CGFloat = 3.0
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let sr = bounds.insetBy(dx: Self.shadowPad, dy: Self.shadowPad)
        guard sr.width > 2, sr.height > 2 else { return }
        let p = CGPath(roundedRect: sr, cornerWidth: 6.0, cornerHeight: 6.0, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 2.2, color: GeekTheme.softShadow.cgColor)
        ctx.setFillColor(GeekTheme.segActiveBg.cgColor)
        ctx.addPath(p); ctx.fillPath()
        ctx.restoreGState()

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ctx.saveGState()
        ctx.clip(to: CGRect(x: sr.minX, y: sr.minY, width: sr.width, height: 4.0))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(isDark ? 0.14 : 0.72).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(CGPath(roundedRect: sr.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 5.25, cornerHeight: 5.25, transform: nil))
        ctx.strokePath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setStrokeColor(GeekTheme.border.cgColor)
        ctx.setLineWidth(0.75); ctx.addPath(p); ctx.strokePath()
        ctx.restoreGState()
    }
}

/// 位于滑动胶囊之上的悬停底色、图标与文案绘制层
private final class GeekSegmentLabelsView: NSView {
    weak var owner: GeekSegmentControl?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, !owner.items.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rects = owner.segmentRects()
        #if DEBUG
        // 各段按文字宽度分配后仍超出控件：文字没被截断，但右侧几段会画到控件外，截断审计要把它报出来
        if let last = rects.last, last.maxX > bounds.width - GeekSegmentControl.pad + 0.5 {
            TruncationAudit.record(owner.items.joined(separator: " | "), needed: last.maxX + GeekSegmentControl.pad, available: bounds.width)
        }
        #endif
        ctx.saveGState()
        for (i, label) in owner.items.enumerated() {
            let sr = rects[i]
            let active = (i == owner.selectedIndex)
            if !active && owner.hoveredIdx == i {
                let p = CGPath(roundedRect: sr, cornerWidth: 6.0, cornerHeight: 6.0, transform: nil)
                ctx.setFillColor(GeekTheme.hoverSoft.cgColor)
                ctx.addPath(p); ctx.fillPath()
            }
            let font: NSFont = owner.monoFont
                ? .monospacedSystemFont(ofSize: 12.0, weight: active ? .semibold : .regular)
                : .systemFont(ofSize: 12.5, weight: active ? .semibold : .regular)
            let fg = active ? GeekTheme.inkPrimary : GeekTheme.inkSecondary
            if let syms = owner.symbols, syms.indices.contains(i),
               let entry = GeekTheme.symbolEntry(syms[i], pointSize: 11.5, weight: active ? .semibold : .regular) {
                let textW = GeekTheme.measureTextWidth(label, font: font)
                let gap: CGFloat = 5.0
                let innerMax = max(16, sr.width - 8)
                let clampedTextW = min(textW + 2, max(10, innerMax - entry.pointSize.width - gap))
                let totalW = entry.pointSize.width + gap + clampedTextW
                let sx = GeekTheme.snap(sr.midX - totalW * 0.5)
                let symTint = active ? GeekTheme.accent : GeekTheme.inkMuted
                GeekTheme.drawSymbol(syms[i], pointSize: 11.5, weight: active ? .semibold : .regular, in: CGRect(x: sx, y: sr.minY, width: entry.pointSize.width, height: sr.height), alpha: 0.96, tint: symTint)
                GeekTheme.drawText(label, in: CGRect(x: sx + entry.pointSize.width + gap, y: sr.minY, width: clampedTextW, height: sr.height), font: font, color: fg)
            } else {
                GeekTheme.drawText(label, in: sr.insetBy(dx: 4, dy: 0), font: font, color: fg, align: .center)
            }
        }
        ctx.restoreGState()
    }
}
