import CoreGraphics
import CoreText
import Foundation

/// 录屏实时标注工具（与截图圈记保持一致的视觉心智，专为录屏演示优化）
public enum RecordingAnnotationTool: Int, CaseIterable, Sendable {
    case pen = 0
    case highlighter = 1
    case arrow = 2
    case rect = 3
    case ellipse = 4
    case step = 5
    case text = 6
    case spotlight = 7

    public var sfSymbolName: String {
        switch self {
        case .pen:         return "scribble"
        case .highlighter: return "highlighter"
        case .arrow:       return "arrow.up.right"
        case .rect:        return "rectangle"
        case .ellipse:     return "circle"
        case .step:        return "1.circle"
        case .text:        return "character"
        case .spotlight:   return "light.max"
        }
    }

    public var shortcutKey: String {
        "\(rawValue + 1)"
    }
}

/// 录屏实时标注对象（归一化 `0...1` 选区坐标，跨分辨率与预览/编码画面 100% 等比一致）
public struct RecordingLiveAnnotation: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case pen([CGPoint])
        case highlighter([CGPoint])
        case arrow(from: CGPoint, to: CGPoint)
        case rect(CGRect)
        case ellipse(CGRect)
        case step(center: CGPoint, tail: CGPoint?, number: Int)
        case text(origin: CGPoint, content: String)
        case spotlight(CGRect)
    }

    public let id: UUID
    public var kind: Kind
    public var color: RGBAColor
    public var lineWidth: CGFloat
    public var isAutoFade: Bool
    public var updatedAt: TimeInterval
    public var isDraft: Bool

    public init(
        id: UUID = UUID(),
        kind: Kind,
        color: RGBAColor = RGBAColor.presets[0],
        lineWidth: CGFloat = 3.5,
        isAutoFade: Bool = false,
        updatedAt: TimeInterval,
        isDraft: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.color = color
        self.lineWidth = lineWidth
        self.isAutoFade = isAutoFade
        self.updatedAt = updatedAt
        self.isDraft = isDraft
    }

    public func isVisible(at timestamp: TimeInterval, fadeDuration: TimeInterval) -> Bool {
        if !isAutoFade || isDraft { return true }
        return timestamp >= updatedAt && (timestamp - updatedAt) <= fadeDuration
    }

    public func opacity(at timestamp: TimeInterval, fadeDuration: TimeInterval) -> CGFloat {
        guard isAutoFade, !isDraft else { return 1.0 }
        let age = max(0, timestamp - updatedAt)
        if age > fadeDuration { return 0 }
        let fadeTail = min(0.85, fadeDuration * 0.35)
        let fadeStart = fadeDuration - fadeTail
        return age > fadeStart ? CGFloat(max(0, (fadeDuration - age) / fadeTail)) : 1.0
    }

    /// 清理已过期的渐隐标注，并同步剔除撤销栈中的过期快照与相邻空操作重复步
    public static func pruneExpiredHistory(
        annotations: inout [RecordingLiveAnnotation],
        undoStack: inout [[RecordingLiveAnnotation]],
        at timestamp: TimeInterval,
        fadeDuration: TimeInterval
    ) -> (annotationsChanged: Bool, undoChanged: Bool) {
        let prevCount = annotations.count
        let prevUndoDepth = undoStack.count
        annotations.removeAll { !$0.isVisible(at: timestamp, fadeDuration: fadeDuration) }
        if !undoStack.isEmpty {
            for i in undoStack.indices {
                undoStack[i].removeAll { !$0.isVisible(at: timestamp, fadeDuration: fadeDuration) }
            }
            var compacted: [[RecordingLiveAnnotation]] = []
            compacted.reserveCapacity(undoStack.count)
            for snap in undoStack {
                if let last = compacted.last, sameIDs(last, snap) { continue }
                compacted.append(snap)
            }
            while let last = compacted.last, sameIDs(last, annotations) {
                compacted.removeLast()
            }
            undoStack = compacted
        }
        return (annotations.count != prevCount, undoStack.count != prevUndoDepth)
    }

    private static func sameIDs(_ a: [RecordingLiveAnnotation], _ b: [RecordingLiveAnnotation]) -> Bool {
        guard a.count == b.count else { return false }
        for i in a.indices where a[i].id != b[i].id { return false }
        return true
    }
}

/// 纯 CoreGraphics + CoreText 录屏标注渲染器（零 AppKit 上下文依赖，安全运行于主线程预览与后台视频编码线程）
public enum RecordingAnnotationRenderer {
    /// 在已翻转为「左上角原点」的 `CGContext` 中按归一化坐标绘制全部录屏实时标注
    public static func draw(
        _ annotations: [RecordingLiveAnnotation],
        at timestamp: TimeInterval,
        fadeDuration: TimeInterval,
        in ctx: CGContext,
        size: CGSize,
        scale: CGFloat
    ) {
        guard !annotations.isEmpty, size.width > 1, size.height > 1 else { return }
        let w = size.width, h = size.height
        let s = max(0.5, scale)

        // 1) 聚光灯压暗遮罩优先铺底（多块聚光灯同时照亮各自焦点区域，其余标注叠在上方保持清晰）
        var spotlightCutouts: [(rect: CGRect, alpha: CGFloat)] = []
        for item in annotations {
            guard case .spotlight(let nr) = item.kind else { continue }
            let alpha = item.opacity(at: timestamp, fadeDuration: fadeDuration)
            guard alpha > 0.02 else { continue }
            let pr = denormalize(nr, width: w, height: h)
            if pr.width >= 4, pr.height >= 4 {
                spotlightCutouts.append((pr, alpha))
            }
        }
        if !spotlightCutouts.isEmpty {
            let maxAlpha = spotlightCutouts.map(\.alpha).max() ?? 1.0
            let outer = CGRect(x: -2, y: -2, width: w + 4, height: h + 4)
            ctx.saveGState()
            for item in spotlightCutouts {
                let cr = min(8.0 * s, min(item.rect.width, item.rect.height) * 0.2)
                ctx.addRect(outer)
                ctx.addPath(CGPath(roundedRect: item.rect, cornerWidth: cr, cornerHeight: cr, transform: nil))
                ctx.clip(using: .evenOdd)
            }
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.48 * maxAlpha))
            ctx.fill(outer)
            ctx.restoreGState()
        }

        // 2) 逐项绘制所有可见标注
        for item in annotations {
            let alpha = item.opacity(at: timestamp, fadeDuration: fadeDuration)
            guard alpha > 0.02 else { continue }
            drawItem(item, alpha: alpha, width: w, height: h, scale: s, in: ctx)
        }
    }

    private static func drawItem(
        _ item: RecordingLiveAnnotation,
        alpha: CGFloat,
        width w: CGFloat,
        height h: CGFloat,
        scale s: CGFloat,
        in ctx: CGContext
    ) {
        let lw = max(1.5, item.lineWidth * s)
        let strokeColor = rgba(item.color, alpha: alpha)
        let haloColor = contrastHalo(for: item.color, alpha: alpha)

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch item.kind {
        case .pen(let pts):
            guard pts.count >= 2 else { return }
            let path = smoothPath(points: pts, width: w, height: h)
            if item.isAutoFade {
                // 激光渐隐模式：柔光外晕 + 主色描边 + 亮白核心，类似 Keynote / ScreenBrush 激光笔
                ctx.setStrokeColor(rgba(item.color, alpha: 0.28 * alpha))
                ctx.setLineWidth(lw * 2.5); ctx.addPath(path); ctx.strokePath()
                ctx.setStrokeColor(strokeColor)
                ctx.setLineWidth(lw * 1.15); ctx.addPath(path); ctx.strokePath()
                ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.78 * alpha))
                ctx.setLineWidth(max(1.2, lw * 0.42)); ctx.addPath(path); ctx.strokePath()
            } else {
                ctx.setStrokeColor(haloColor)
                ctx.setLineWidth(lw + 2.4 * s); ctx.addPath(path); ctx.strokePath()
                ctx.setStrokeColor(strokeColor)
                ctx.setLineWidth(lw); ctx.addPath(path); ctx.strokePath()
            }

        case .highlighter(let pts):
            guard pts.count >= 2 else { return }
            let path = smoothPath(points: pts, width: w, height: h)
            ctx.setStrokeColor(rgba(item.color, alpha: 0.36 * alpha))
            ctx.setLineWidth(max(12.0 * s, lw * 4.0))
            ctx.addPath(path)
            ctx.strokePath()

        case .arrow(let nFrom, let nTo):
            let from = CGPoint(x: nFrom.x * w, y: nFrom.y * h)
            let to = CGPoint(x: nTo.x * w, y: nTo.y * h)
            guard let geom = Geometry.arrowGeometry(from: from, to: to, lineWidth: lw) else { return }
            // 外圈对比描边
            ctx.setStrokeColor(haloColor)
            ctx.setLineWidth(lw + 2.4 * s)
            ctx.move(to: from); ctx.addLine(to: geom.shaftEnd); ctx.strokePath()
            ctx.beginPath()
            ctx.move(to: geom.headPoints[0]); ctx.addLine(to: geom.headPoints[1]); ctx.addLine(to: geom.headPoints[2])
            ctx.closePath()
            ctx.setLineWidth(2.4 * s); ctx.strokePath()
            // 实心主体
            ctx.setLineCap(.butt)
            ctx.setStrokeColor(strokeColor)
            ctx.setLineWidth(lw)
            ctx.move(to: from); ctx.addLine(to: geom.shaftEnd); ctx.strokePath()
            ctx.setFillColor(strokeColor)
            ctx.beginPath()
            ctx.move(to: geom.headPoints[0]); ctx.addLine(to: geom.headPoints[1]); ctx.addLine(to: geom.headPoints[2])
            ctx.closePath(); ctx.fillPath()

        case .rect(let nr):
            let r = denormalize(nr, width: w, height: h)
            guard r.width >= 2, r.height >= 2 else { return }
            let cr = min(4.0 * s, min(r.width, r.height) * 0.2)
            let p = CGPath(roundedRect: r, cornerWidth: cr, cornerHeight: cr, transform: nil)
            ctx.setStrokeColor(haloColor); ctx.setLineWidth(lw + 2.2 * s); ctx.addPath(p); ctx.strokePath()
            ctx.setStrokeColor(strokeColor); ctx.setLineWidth(lw); ctx.addPath(p); ctx.strokePath()

        case .ellipse(let nr):
            let r = denormalize(nr, width: w, height: h)
            guard r.width >= 2, r.height >= 2 else { return }
            ctx.setStrokeColor(haloColor); ctx.setLineWidth(lw + 2.2 * s); ctx.strokeEllipse(in: r)
            ctx.setStrokeColor(strokeColor); ctx.setLineWidth(lw); ctx.strokeEllipse(in: r)

        case .spotlight(let nr):
            let r = denormalize(nr, width: w, height: h)
            guard r.width >= 4, r.height >= 4 else { return }
            let cr = min(8.0 * s, min(r.width, r.height) * 0.2)
            let p = CGPath(roundedRect: r, cornerWidth: cr, cornerHeight: cr, transform: nil)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.88 * alpha))
            ctx.setLineWidth(1.6 * s)
            ctx.addPath(p); ctx.strokePath()

        case .step(let nCenter, let nTail, let number):
            let center = CGPoint(x: nCenter.x * w, y: nCenter.y * h)
            let tail = nTail.map { CGPoint(x: $0.x * w, y: $0.y * h) }
            drawStepBadge(center: center, tail: tail, number: number, color: item.color, lineWidth: item.lineWidth, alpha: alpha, scale: s, in: ctx)

        case .text(let nOrigin, let content):
            let trimmed = content.trimmed
            guard !trimmed.isEmpty else { return }
            let origin = CGPoint(x: nOrigin.x * w, y: nOrigin.y * h)
            drawTextCapsule(trimmed, at: origin, color: item.color, lineWidth: item.lineWidth, alpha: alpha, scale: s, boundsWidth: w, boundsHeight: h, in: ctx)
        }
    }

    private static func drawStepBadge(
        center: CGPoint,
        tail: CGPoint?,
        number: Int,
        color: RGBAColor,
        lineWidth: CGFloat,
        alpha: CGFloat,
        scale s: CGFloat,
        in ctx: CGContext
    ) {
        let radius = max(12.0, 9.5 + lineWidth * 1.3) * s
        let fill = rgba(color, alpha: alpha)
        let border = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.94 * alpha)

        // 可选指向尾针（拖拽步骤序号可拉出箭头指向具体控件）
        if let tail, hypot(tail.x - center.x, tail.y - center.y) > radius + 6 * s {
            let dx = tail.x - center.x, dy = tail.y - center.y
            let len = max(1, hypot(dx, dy))
            let nx = -dy / len, ny = dx / len
            let halfBase = radius * 0.42
            let p1 = CGPoint(x: center.x + nx * halfBase, y: center.y + ny * halfBase)
            let p2 = CGPoint(x: center.x - nx * halfBase, y: center.y - ny * halfBase)
            ctx.saveGState()
            ctx.beginPath(); ctx.move(to: p1); ctx.addLine(to: tail); ctx.addLine(to: p2); ctx.closePath()
            ctx.setFillColor(fill); ctx.fillPath()
            ctx.beginPath(); ctx.move(to: p1); ctx.addLine(to: tail); ctx.addLine(to: p2); ctx.closePath()
            ctx.setStrokeColor(border); ctx.setLineWidth(1.5 * s); ctx.strokePath()
            ctx.restoreGState()
        }

        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.5 * s), blur: 4 * s, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28 * alpha))
        ctx.setFillColor(fill); ctx.fillEllipse(in: circle)
        ctx.restoreGState()

        ctx.setStrokeColor(border); ctx.setLineWidth(1.8 * s)
        ctx.strokeEllipse(in: circle.insetBy(dx: 0.9 * s, dy: 0.9 * s))

        let fontPt = round(radius * (number >= 10 ? 0.98 : 1.15))
        let ctFont = CTFontCreateUIFontForLanguage(.system, fontPt, nil)
            .flatMap { CTFontCreateCopyWithSymbolicTraits($0, fontPt, nil, .boldTrait, .boldTrait) }
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontPt, nil)
        let fg = isLightColor(color)
            ? CGColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: alpha)
            : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
        drawCenteredCTLine("\(number)", font: ctFont, color: fg, in: circle, ctx: ctx)
    }

    private static func drawTextCapsule(
        _ text: String,
        at origin: CGPoint,
        color: RGBAColor,
        lineWidth: CGFloat,
        alpha: CGFloat,
        scale s: CGFloat,
        boundsWidth w: CGFloat,
        boundsHeight h: CGFloat,
        in ctx: CGContext
    ) {
        let fontPt = round(max(13.0, 12.0 + lineWidth * 1.4) * s)
        let ctFont = CTFontCreateUIFontForLanguage(.system, fontPt, nil)
            .flatMap { CTFontCreateCopyWithSymbolicTraits($0, fontPt, nil, .boldTrait, .boldTrait) }
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontPt, nil)
        let fg = isLightColor(color)
            ? CGColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: alpha)
            : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
        let attrs: [CFString: Any] = [kCTFontAttributeName: ctFont, kCTForegroundColorAttributeName: fg]
        guard let cfStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(cfStr)
        var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
        let textW = CGFloat(CTLineGetTypographicBounds(line, &asc, &desc, &lead))
        let padX = max(9.0, round(fontPt * 0.50))
        let padY = max(5.0, round(fontPt * 0.28))
        let pillW = ceil(textW + padX * 2)
        let pillH = ceil(asc + desc + padY * 2)
        let px = min(max(4 * s, origin.x), max(4 * s, w - pillW - 4 * s))
        let py = min(max(4 * s, origin.y), max(4 * s, h - pillH - 4 * s))
        let pillRect = CGRect(x: px, y: py, width: pillW, height: pillH)
        let radius = min(10.0 * s, pillH * 0.44)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2.0 * s), blur: 5.0 * s, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30 * alpha))
        ctx.setFillColor(rgba(color, alpha: 0.94 * alpha))
        ctx.addPath(pillPath); ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        let border = isLightColor(color)
            ? CGColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 0.22 * alpha)
            : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.34 * alpha)
        ctx.setStrokeColor(border); ctx.setLineWidth(1.1 * s)
        ctx.addPath(pillPath); ctx.strokePath()
        ctx.restoreGState()

        drawCenteredCTLine(text, font: ctFont, color: fg, in: pillRect, ctx: ctx)
    }

    private static func drawCenteredCTLine(_ text: String, font: CTFont, color: CGColor, in rect: CGRect, ctx: CGContext) {
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color]
        guard let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attrStr)
        let textW = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let capH = CTFontGetCapHeight(font)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: rect.minY + rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = CGPoint(x: rect.midX - textW * 0.5, y: rect.midY - capH * 0.5)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func smoothPath(points: [CGPoint], width w: CGFloat, height h: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let mapped = points.map { CGPoint(x: $0.x * w, y: $0.y * h) }
        guard let first = mapped.first else { return path }
        path.move(to: first)
        if mapped.count == 2 {
            path.addLine(to: mapped[1])
            return path
        }
        for i in 1..<(mapped.count - 1) {
            let mid = CGPoint(x: (mapped[i].x + mapped[i + 1].x) * 0.5, y: (mapped[i].y + mapped[i + 1].y) * 0.5)
            path.addQuadCurve(to: mid, control: mapped[i])
        }
        if let last = mapped.last { path.addLine(to: last) }
        return path
    }

    private static func denormalize(_ nr: CGRect, width w: CGFloat, height h: CGFloat) -> CGRect {
        CGRect(x: nr.minX * w, y: nr.minY * h, width: nr.width * w, height: nr.height * h).standardized
    }

    private static func rgba(_ c: RGBAColor, alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r) / 255.0, green: CGFloat(c.g) / 255.0, blue: CGFloat(c.b) / 255.0, alpha: (CGFloat(c.a) / 255.0) * alpha)
    }

    private static func isLightColor(_ c: RGBAColor) -> Bool {
        (0.299 * Double(c.r) + 0.587 * Double(c.g) + 0.114 * Double(c.b)) > 195.0
    }

    private static func contrastHalo(for c: RGBAColor, alpha: CGFloat) -> CGColor {
        isLightColor(c)
            ? CGColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: 0.52 * alpha)
            : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.68 * alpha)
    }
}
