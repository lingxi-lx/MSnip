import CoreGraphics

extension VisualDetector {
    /// 独立长边面板/侧栏/抽屉/居中弹窗探测器：
    /// 普通中心射线在文字与密集按钮里易提前用完局部候选，从光标所在行沿长竖边跟到两端并在端点附近找横向封口，
    /// 同步覆盖窄高侧栏、浏览器右侧宽抽屉（高宽比 ~1.0）及居中对话框弹窗（高宽比 ≥ 0.45），按面积从小到大返回嵌套层级。
    public static func enclosingPanels(
        at point: CGPoint,
        within bounds: CGRect,
        sampler: PixelSampler,
        scale: CGFloat,
        semanticFrames: [CGRect] = []
    ) -> [CGRect] {
        guard scale > 0, bounds.contains(point), bounds.height >= 140, bounds.width >= 96 else { return [] }
        let probe = PanelFrameProbe(bounds: bounds, sampler: sampler, scale: scale)
        var detected = probe.frames(at: point)
        // 内嵌网页/弹出面板的页眉和宿主同色时，采用系统给的上下界；窗口内部仍须有可见侧边。
        let panes = semanticFrames.filter {
            $0.contains(point) && bounds.contains($0) && isDrawerOrPanelShape($0, within: bounds)
                && $0.width <= bounds.width * 0.85
        }.compactSorted { $0.width * $0.height < $1.width * $1.height }
        for pane in panes where probe.hasVisibleSides(pane) {
            if let idx = detected.firstIndex(where: { abs($0.minX - pane.minX) <= 3 && abs($0.maxX - pane.maxX) <= 3 }) {
                // 同一列的网页有时只报告正文区；保留更完整的可见外框。
                if pane.insetBy(dx: -2, dy: -2).contains(detected[idx]) {
                    detected[idx] = pane
                }
            } else {
                detected.append(pane)
            }
        }
        return normalizeHierarchy(detected, minSize: 96)
    }

    public static func enclosingPanel(
        at point: CGPoint,
        within bounds: CGRect,
        sampler: PixelSampler,
        scale: CGFloat,
        semanticFrames: [CGRect] = []
    ) -> CGRect? {
        enclosingPanels(at: point, within: bounds, sampler: sampler, scale: scale, semanticFrames: semanticFrames).first
    }

    /// 独立窄高窗口外形判定（如贴边助手窗、窄工具栏窗；避免把普通宽屏主窗口误标成 panel）
    public static func isPanelShape(_ rect: CGRect) -> Bool {
        rect.width >= 96 && rect.height >= 160 && rect.height >= rect.width * 1.32
    }

    /// 宿主窗口内部的侧栏、宽抽屉或居中弹窗外形判定（严格小于宿主窗口，避免吞并整窗正文）
    static func isDrawerOrPanelShape(_ rect: CGRect, within bounds: CGRect) -> Bool {
        guard rect.width >= 96, rect.height >= 120, rect.height >= rect.width * 0.45 else { return false }
        let boundsArea = bounds.width * bounds.height
        return boundsArea > 0 && (rect.width * rect.height) < boundsArea * 0.90
    }
}

private struct PanelFrameProbe {
    let sampler: PixelSampler
    let scale: CGFloat
    let bounds: CGRect
    // 像素边界为半开区间，最右/最下可以等于位图宽高，贴边面板不会少选一像素。
    let x0: Int, x1: Int, y0: Int, y1: Int
    let step: Int, corner: Int
    static let minContrast = 5 // 长边和两端都通过连续性校验后，才接受浅底色之间的弱边界。

    init(bounds: CGRect, sampler: PixelSampler, scale: CGFloat) {
        self.sampler = sampler
        self.scale = scale
        self.bounds = bounds
        x0 = max(0, Int((bounds.minX * scale).rounded()))
        x1 = min(sampler.width, Int((bounds.maxX * scale).rounded()))
        y0 = max(0, Int((bounds.minY * scale).rounded()))
        y1 = min(sampler.height, Int((bounds.maxY * scale).rounded()))
        step = max(1, Int((8 * scale).rounded()))
        corner = max(1, Int((22 * scale).rounded())) + step
    }

    private struct Side {
        let x: Int
        /// 采到连续竖边的首末行。窗口外框由系统提供，不参与估计横向封口的位置。
        let span: ClosedRange<Int>?
    }

    func hasVisibleSides(_ rect: CGRect) -> Bool {
        let left = Int((rect.minX * scale).rounded()), right = Int((rect.maxX * scale).rounded())
        let top = Int(((rect.minY + rect.height / 3) * scale).rounded())
        let bottom = Int(((rect.maxY - rect.height / 3) * scale).rounded())
        let tolerance = Int((3 * scale).rounded())
        let innerSides = [left, right].filter { $0 > x0 + tolerance && $0 < x1 - tolerance }
        return !innerSides.isEmpty && innerSides.allSatisfy { verified(x: $0, top: top, bottom: bottom) }
    }

    func frames(at point: CGPoint) -> [CGRect] {
        let px = Int(floor(point.x * scale)), py = Int(floor(point.y * scale))
        guard px >= x0, px < x1, py >= y0, py < y1 else { return [] }
        let lefts = sides(from: px, at: py, direction: -1)
        let rights = sides(from: px + 1, at: py, direction: 1)
        var found: [CGRect] = []
        for left in lefts {
            for right in rights {
                let width = CGFloat(right.x - left.x) / scale
                guard width >= 96, let span = left.span ?? right.span else { continue }
                if let a = left.span, let b = right.span,
                   max(abs(a.lowerBound - b.lowerBound), abs(a.upperBound - b.upperBound)) > corner { continue }
                guard CGFloat(span.count + 2 * corner) / scale >= max(120, width * 0.45),
                      let top = cap(near: span.lowerBound, direction: -1, left: left, right: right),
                      let bottom = cap(near: span.upperBound, direction: 1, left: left, right: right) else { continue }
                let rect = CGRect(x: CGFloat(left.x) / scale, y: CGFloat(top) / scale,
                                  width: width, height: CGFloat(bottom - top) / scale)
                guard VisualDetector.isDrawerOrPanelShape(rect, within: bounds), rect.contains(point),
                      left.span == nil || verified(x: left.x, top: top, bottom: bottom),
                      right.span == nil || verified(x: right.x, top: top, bottom: bottom) else { continue }
                found.append(rect)
            }
        }
        return found
    }

    private func sides(from start: Int, at y: Int, direction: Int) -> [Side] {
        let limit = direction < 0 ? x0 : x1
        // 允许覆盖至宿主窗口 90% 宽的侧滑抽屉与居中弹窗；只收长竖边，文字笔画与小按钮不占名额。
        let distance = min(abs(limit - start), Int(CGFloat(x1 - x0) * 0.90))
        var result: [Side] = []
        for offset in 0..<distance {
            let x = start + offset * direction
            guard x > x0, x < x1, straightVerticalEdge(x, y) else { continue }
            if let previous = result.last, abs(x - previous.x) <= 2 { continue }
            var top = y, bottom = y
            // 允许跨过单步局部遮挡（如贴边小悬浮徽章），完整边仍须通过后续连续性校验。
            while top - step >= y0 {
                if straightVerticalEdge(x, top - step) { top -= step }
                else if top - 2 * step >= y0 && straightVerticalEdge(x, top - 2 * step) { top -= 2 * step }
                else { break }
            }
            while bottom + step < y1 {
                if straightVerticalEdge(x, bottom + step) { bottom += step }
                else if bottom + 2 * step < y1 && straightVerticalEdge(x, bottom + 2 * step) { bottom += 2 * step }
                else { break }
            }
            guard CGFloat(bottom - top + 2 * corner) >= 120 * scale else { continue }
            result.append(Side(x: x, span: top...bottom))
            if result.count == 8 { break }
        }
        result.append(Side(x: limit, span: nil))
        return result
    }

    @inline(__always)
    private func contrast(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> Int {
        let a = sampler.sampleRGB(px: x, py: y), b = sampler.sampleRGB(px: x - dx, py: y - dy)
        return abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)
    }

    private func verticalEdge(_ x: Int, _ y: Int) -> Bool {
        contrast(x, y, 1, 0) >= Self.minContrast
    }

    /// 照片里相邻像素往往都有色差。至少一侧沿竖向局部平滑，才让该列占用长边候选名额。
    private func straightVerticalEdge(_ x: Int, _ y: Int) -> Bool {
        guard verticalEdge(x, y) else { return false }
        if y > y0, contrast(x, y, 0, 1) <= 24 || contrast(x - 1, y, 0, 1) <= 24 { return true }
        return y + 1 < y1 && (contrast(x, y + 1, 0, 1) <= 24 || contrast(x - 1, y + 1, 0, 1) <= 24)
    }

    private func verified(x: Int, top: Int, bottom: Int) -> Bool {
        VisualDetector.checkVerticalEdgeAdaptive(x: x, ty: top, by: bottom,
            sharp: max(1, Int(scale.rounded())), wide: max(2, Int((1.5 * scale).rounded())), scale: scale,
            sampler: sampler, topIsLimit: top == y0, bottomIsLimit: bottom == y1, minStrength: Self.minContrast)
    }

    private func cap(near end: Int, direction: Int, left: Side, right: Side) -> Int? {
        let limit = direction < 0 ? y0 : y1
        let first = min(y1 - 1, max(y0 + 1, end + direction * corner))
        let last = min(y1 - 1, max(y0 + 1, end - direction * step))
        let spanW = right.x - left.x
        let m1 = left.x + spanW / 4, m2 = (left.x + right.x) / 2, m3 = right.x - spanW / 4
        let sharp = max(1, Int(scale.rounded())), wide = max(2, Int((1.5 * scale).rounded()))
        // 在端点附近取对比度最强的一条闭合横边（避免提前停在弹窗柔和投影外缘或轻微抗锯齿带，同时保留弱对比纯色面板能力）
        var bestY: Int?
        var bestScore = -1
        for y in stride(from: first, through: last, by: -direction) {
            let s1 = contrast(m1, y, 0, 1), s2 = contrast(m2, y, 0, 1), s3 = contrast(m3, y, 0, 1)
            guard max(s1, max(s2, s3)) >= Self.minContrast else { continue }
            let score = s1 + s2 + s3
            guard score > bestScore,
                  VisualDetector.checkHorizontalEdgeAdaptive(y: y, lx: left.x, rx: right.x, sharp: sharp, wide: wide,
                      scale: scale, sampler: sampler, leftIsLimit: left.span == nil, rightIsLimit: right.span == nil,
                      minStrength: Self.minContrast) else { continue }
            bestScore = score
            bestY = y
        }
        if let hit = bestY { return hit }
        // 最后一列/行之外没有像素。只在竖边（含圆角内缩）确实延伸到窗口边界时借用该边。
        guard abs(end - limit) <= corner else { return nil }
        let lastRow = direction < 0 ? y0 : y1 - 1
        let inset = min(corner - step, (right.x - left.x) / 4)
        let leftReaches = left.span == nil || (0...inset).contains { verticalEdge(left.x + $0, lastRow) }
        let rightReaches = right.span == nil || (0...inset).contains { verticalEdge(right.x - $0, lastRow) }
        return leftReaches && rightReaches ? limit : nil
    }
}
