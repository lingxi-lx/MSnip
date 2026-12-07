import CoreGraphics
import Foundation

/// 高精度闭合矩形视觉探测器（零辅助功能权限依赖）：
/// 1. 采用像素级精确步距（1pt 锐边 + 2pt 柔边 + 全跨度峰值精修），确保检测边界 0px 偏移；
/// 2. 强制执行「四边闭合周长连续性校验（自适应兼容大圆角 10–22pt）」，根除单点十字射线误拼出的幽灵框；
/// 3. 按紧凑边距（5pt）与 IoU（0.86）去重归一化，保留按钮/卡片/分栏完整层级而不吞并内层控件。
public enum VisualDetector {
    /// 在给定窗口边界 `limitRect`（逻辑点，左上角原点）内探测包含 `point` 的真实闭合 UI 矩形（从小到大排序）
    public static func detectVisualRects(
        at point: CGPoint,
        within limitRect: CGRect,
        sampler: PixelSampler,
        scale: CGFloat
    ) -> [CGRect] {
        guard limitRect.contains(point), scale > 0 else { return [] }

        let px = Int((point.x * scale).rounded())
        let py = Int((point.y * scale).rounded())
        let minX = max(0, Int((limitRect.minX * scale).rounded()))
        let maxX = min(sampler.width - 1, Int((limitRect.maxX * scale).rounded()))
        let minY = max(0, Int((limitRect.minY * scale).rounded()))
        let maxY = min(sampler.height - 1, Int((limitRect.maxY * scale).rounded()))
        let minW = Int((24.0 * scale).rounded())
        let minH = Int((18.0 * scale).rounded())
        guard maxX - minX >= minW, maxY - minY >= minH,
              px > minX, px < maxX, py > minY, py < maxY else { return [] }

        let sharp = max(1, Int(scale.rounded()))
        let wide = max(2, Int((1.5 * scale).rounded()))
        let gap = max(6, Int((7.0 * scale).rounded()))

        var lefts = scanVerticalCandidates(fromX: px, toX: minX, dir: -1, atY: py, minY: minY, maxY: maxY, gap: gap, sharp: sharp, wide: wide, scale: scale, sampler: sampler)
        var rights = scanVerticalCandidates(fromX: px, toX: maxX, dir: 1, atY: py, minY: minY, maxY: maxY, gap: gap, sharp: sharp, wide: wide, scale: scale, sampler: sampler)
        var tops = scanHorizontalCandidates(fromY: py, toY: minY, dir: -1, atX: px, minX: minX, maxX: maxX, gap: gap, sharp: sharp, wide: wide, scale: scale, sampler: sampler)
        var bottoms = scanHorizontalCandidates(fromY: py, toY: maxY, dir: 1, atX: px, minX: minX, maxX: maxX, gap: gap, sharp: sharp, wide: wide, scale: scale, sampler: sampler)

        if lefts.last != minX { lefts.append(minX) }
        if rights.last != maxX { rights.append(maxX) }
        if tops.last != minY { tops.append(minY) }
        if bottoms.last != maxY { bottoms.append(maxY) }

        var verified: [CGRect] = []
        for lx in lefts {
            let leftIsLimit = (lx <= minX + 2)
            for rx in rights where rx - lx >= minW {
                let rightIsLimit = (rx >= maxX - 2)
                let w = rx - lx
                // 横跨整窗的纯水平分割线要求更高对比度且禁止圆角内缩，杜绝文本行或内缩卡片边误拼成全宽横条
                let hMinStrength = (leftIsLimit && rightIsLimit) ? 24 : 18
                let validTops = tops.filter { ty in
                    (ty <= minY + 2) || checkHorizontalEdgeAdaptive(
                        y: ty, lx: lx, rx: rx, sharp: sharp, wide: wide, scale: scale, sampler: sampler,
                        leftIsLimit: leftIsLimit, rightIsLimit: rightIsLimit, minStrength: hMinStrength
                    )
                }
                if validTops.isEmpty { continue }

                let validBottoms = bottoms.filter { by in
                    (by >= maxY - 2) || checkHorizontalEdgeAdaptive(
                        y: by, lx: lx, rx: rx, sharp: sharp, wide: wide, scale: scale, sampler: sampler,
                        leftIsLimit: leftIsLimit, rightIsLimit: rightIsLimit, minStrength: hMinStrength
                    )
                }
                if validBottoms.isEmpty { continue }

                for ty in validTops {
                    let topIsLimit = (ty <= minY + 2)
                    for by in validBottoms where by - ty >= minH {
                        let bottomIsLimit = (by >= maxY - 2)
                        let h = by - ty
                        let thinWideBar = (w > h * 18) && (CGFloat(h) / scale < 28)
                        let thinTallStrip = (h > w * 14) && (CGFloat(w) / scale < 44)
                        if w > h * 24 || h > w * 16 || thinWideBar || thinTallStrip { continue }
                        if leftIsLimit && rightIsLimit && topIsLimit && bottomIsLimit { continue }

                        let vMinStrength = (topIsLimit && bottomIsLimit) ? 24 : 18
                        guard leftIsLimit || checkVerticalEdgeAdaptive(
                                  x: lx, ty: ty, by: by, sharp: sharp, wide: wide, scale: scale, sampler: sampler,
                                  topIsLimit: topIsLimit, bottomIsLimit: bottomIsLimit, minStrength: vMinStrength
                              ),
                              rightIsLimit || checkVerticalEdgeAdaptive(
                                  x: rx, ty: ty, by: by, sharp: sharp, wide: wide, scale: scale, sampler: sampler,
                                  topIsLimit: topIsLimit, bottomIsLimit: bottomIsLimit, minStrength: vMinStrength
                              ) else {
                            continue
                        }
                        let rect = CGRect(
                            x: CGFloat(lx) / scale,
                            y: CGFloat(ty) / scale,
                            width: CGFloat(w) / scale,
                            height: CGFloat(h) / scale
                        ).intersection(limitRect)
                        if rect.contains(point) { verified.append(rect) }
                    }
                }
            }
        }
        return normalizeHierarchy(verified)
    }

    /// 校验指定矩形在冻结像素中是否具备真实可见边界：
    /// 1. 贴靠窗口外框的边不计免费放行分，位于窗口内部的每一条分割边（1~3 条内边时）都必须真实可见，根除隐形 AXScrollArea/AXGroup 漏网；
    /// 2. 完全位于窗口内部的独立卡片/面板（4 条内边）至少需要 3 条连续且极性一致的可见边，并兼容 AX 坐标 1pt 向内取整偏差。
    public static func hasVisualBoundary(
        _ rect: CGRect,
        within limitRect: CGRect,
        sampler: PixelSampler,
        scale: CGFloat
    ) -> Bool {
        guard scale > 0, rect.width >= 20, rect.height >= 18 else { return false }
        let lx = max(0, Int((rect.minX * scale).rounded()))
        let rx = min(sampler.width - 1, Int((rect.maxX * scale).rounded()))
        let ty = max(0, Int((rect.minY * scale).rounded()))
        let by = min(sampler.height - 1, Int((rect.maxY * scale).rounded()))
        guard rx - lx >= 14, by - ty >= 12 else { return false }

        let sharp = max(1, Int(scale.rounded()))
        let wide = max(2, Int((1.5 * scale).rounded()))
        let tol: CGFloat = 3.5

        let touchesTop = abs(rect.minY - limitRect.minY) <= tol
        let touchesBottom = abs(rect.maxY - limitRect.maxY) <= tol
        let touchesLeft = abs(rect.minX - limitRect.minX) <= tol
        let touchesRight = abs(rect.maxX - limitRect.maxX) <= tol

        var interiorCount = 0
        var visibleInterior = 0

        if !touchesTop {
            interiorCount += 1
            let ok = checkHorizontalEdgeAdaptive(y: ty, lx: lx, rx: rx, sharp: sharp, wide: wide, scale: scale, sampler: sampler, leftIsLimit: touchesLeft, rightIsLimit: touchesRight)
                || (by - ty > sharp * 4 && checkHorizontalEdgeAdaptive(y: ty + sharp, lx: lx, rx: rx, sharp: sharp, wide: wide, scale: scale, sampler: sampler, leftIsLimit: touchesLeft, rightIsLimit: touchesRight))
            if ok { visibleInterior += 1 }
        }
        if !touchesBottom {
            interiorCount += 1
            let ok = checkHorizontalEdgeAdaptive(y: by, lx: lx, rx: rx, sharp: sharp, wide: wide, scale: scale, sampler: sampler, leftIsLimit: touchesLeft, rightIsLimit: touchesRight)
                || (by - ty > sharp * 4 && checkHorizontalEdgeAdaptive(y: by - sharp, lx: lx, rx: rx, sharp: sharp, wide: wide, scale: scale, sampler: sampler, leftIsLimit: touchesLeft, rightIsLimit: touchesRight))
            if ok { visibleInterior += 1 }
        }
        if !touchesLeft {
            interiorCount += 1
            let ok = checkVerticalEdgeAdaptive(x: lx, ty: ty, by: by, sharp: sharp, wide: wide, scale: scale, sampler: sampler, topIsLimit: touchesTop, bottomIsLimit: touchesBottom)
                || (rx - lx > sharp * 4 && checkVerticalEdgeAdaptive(x: lx + sharp, ty: ty, by: by, sharp: sharp, wide: wide, scale: scale, sampler: sampler, topIsLimit: touchesTop, bottomIsLimit: touchesBottom))
            if ok { visibleInterior += 1 }
        }
        if !touchesRight {
            interiorCount += 1
            let ok = checkVerticalEdgeAdaptive(x: rx, ty: ty, by: by, sharp: sharp, wide: wide, scale: scale, sampler: sampler, topIsLimit: touchesTop, bottomIsLimit: touchesBottom)
                || (rx - lx > sharp * 4 && checkVerticalEdgeAdaptive(x: rx - sharp, ty: ty, by: by, sharp: sharp, wide: wide, scale: scale, sampler: sampler, topIsLimit: touchesTop, bottomIsLimit: touchesBottom))
            if ok { visibleInterior += 1 }
        }

        guard interiorCount > 0 else { return false }
        if interiorCount <= 3 {
            return visibleInterior == interiorCount
        }
        return visibleInterior >= 3
    }

    /// 将多源候选矩形从小到大排序，通过紧凑边距（5pt）与 IoU（0.86）去重合并重复包裹层
    public static func normalizeHierarchy(_ rects: [CGRect], minSize: CGFloat = 16) -> [CGRect] {
        let valid = rects.filter {
            $0.width >= minSize && $0.height >= minSize && $0.width.isFinite && $0.height.isFinite
        }
        let sorted = valid.compactSorted { ($0.width * $0.height) < ($1.width * $1.height) }

        var result: [CGRect] = []
        for r in sorted {
            let rounded = CGRect(
                x: r.origin.x.rounded(),
                y: r.origin.y.rounded(),
                width: r.width.rounded(),
                height: r.height.rounded()
            )
            let isRedundant = result.contains { existing in
                let closeEdges = abs(existing.minX - rounded.minX) <= 5 &&
                    abs(existing.minY - rounded.minY) <= 5 &&
                    abs(existing.maxX - rounded.maxX) <= 5 &&
                    abs(existing.maxY - rounded.maxY) <= 5
                if closeEdges { return true }
                return iou(existing, rounded) > 0.86
            }
            if !isRedundant { result.append(rounded) }
        }
        return result
    }

    static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull && inter.width > 0 && inter.height > 0 else { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        return unionArea > 0 ? (interArea / unionArea) : 0
    }
}

// MARK: - 四边闭合视觉边缘探测算法

/// `VisualDetector` 像素精确边缘射线扫描、全跨度峰值精修与自适应大圆角闭合校验（水平/垂直轴对称复用）
extension VisualDetector {
    static func scanVerticalCandidates(
        fromX: Int, toX: Int, dir: Int, atY: Int, minY: Int, maxY: Int,
        gap: Int, sharp: Int, wide: Int, scale: CGFloat, sampler: PixelSampler
    ) -> [Int] {
        scanCandidates(isHorizontal: false, fromMain: fromX, toMain: toX, dir: dir, atCross: atY, minCross: minY, maxCross: maxY, gap: gap, sharp: sharp, wide: wide, scale: scale, sampler: sampler)
    }

    static func scanHorizontalCandidates(
        fromY: Int, toY: Int, dir: Int, atX: Int, minX: Int, maxX: Int,
        gap: Int, sharp: Int, wide: Int, scale: CGFloat, sampler: PixelSampler
    ) -> [Int] {
        scanCandidates(isHorizontal: true, fromMain: fromY, toMain: toY, dir: dir, atCross: atX, minCross: minX, maxCross: maxX, gap: gap, sharp: sharp, wide: wide, scale: scale, sampler: sampler)
    }

    @inline(never)
    private static func scanCandidates(
        isHorizontal: Bool, fromMain: Int, toMain: Int, dir: Int, atCross: Int, minCross: Int, maxCross: Int,
        gap: Int, sharp: Int, wide: Int, scale: CGFloat, sampler: PixelSampler
    ) -> [Int] {
        var found: [Int] = []
        var m = fromMain + dir * max(2, sharp)
        var lastM = fromMain
        let rawLong = isHorizontal ? [-18, -9, 9, 18] : [-16, -8, 8, 16]
        let rawShort = isHorizontal ? [-8, -4, 4, 8] : [-7, -3, 3, 7]
        let longOffsets = rawLong.map { Int((CGFloat($0) * scale).rounded()) }
        let shortOffsets = rawShort.map { Int((CGFloat($0) * scale).rounded()) }

        while (dir > 0 ? m < toMain - sharp : m > toMain + sharp) && found.count < 20 {
            if abs(m - lastM) >= gap && edgeStrength(sampler, isHorizontal: isHorizontal, main: m, cross: atCross, sharp: sharp, wide: wide) >= 20 {
                // 前 12 个名额收近处小控件与短边；超过 12 个后仅收长边（≥ 36pt），杜绝中文文字笔画打满名额漏掉外层卡片/弹窗墙。
                let isLong = passesLocalProbes(isHorizontal: isHorizontal, main: m, atCross: atCross, offsets: longOffsets, minCross: minCross, maxCross: maxCross, sharp: sharp, wide: wide, sampler: sampler)
                let isShort = !isLong && found.count < 12
                    && passesLocalProbes(isHorizontal: isHorizontal, main: m, atCross: atCross, offsets: shortOffsets, minCross: minCross, maxCross: maxCross, sharp: sharp, wide: wide, sampler: sampler)
                if isLong || isShort {
                    // 在完整 wide 跨度内精修真实最陡边界像素，杜绝柔边提前触发造成的 4pt 内缩偏移
                    let exactM = refinePeak(isHorizontal: isHorizontal, around: m, atCross: atCross, minCross: minCross, maxCross: maxCross, radius: wide + 1, sampler: sampler)
                    if found.last.map({ abs($0 - exactM) >= gap / 2 }) ?? true {
                        found.append(exactM)
                        lastM = exactM
                        m = exactM + dir * gap
                        continue
                    }
                }
            }
            m += dir
        }
        return found
    }

    private static func passesLocalProbes(
        isHorizontal: Bool, main: Int, atCross: Int, offsets: [Int], minCross: Int, maxCross: Int, sharp: Int, wide: Int, sampler: PixelSampler
    ) -> Bool {
        var hits = 0, tested = 0
        for d in offsets {
            let c = atCross + d
            guard c > minCross && c < maxCross else { continue }
            tested += 1
            if edgeStrength(sampler, isHorizontal: isHorizontal, main: main, cross: c, sharp: sharp, wide: wide) >= 18 { hits += 1 }
        }
        return tested >= 2 && hits * 4 >= tested * 3
    }

    // MARK: - 4-Side Closed Perimeter Verification (Adaptive Rounded Corners + Coherence)

    static func checkHorizontalEdgeAdaptive(
        y: Int, lx: Int, rx: Int, sharp: Int, wide: Int, scale: CGFloat, sampler: PixelSampler,
        leftIsLimit: Bool = false, rightIsLimit: Bool = false, minStrength: Int = 18
    ) -> Bool {
        checkEdgeAdaptive(isHorizontal: true, main: y, start: lx, end: rx, sharp: sharp, wide: wide, scale: scale, sampler: sampler, startIsLimit: leftIsLimit, endIsLimit: rightIsLimit, minStrength: minStrength)
    }

    static func checkVerticalEdgeAdaptive(
        x: Int, ty: Int, by: Int, sharp: Int, wide: Int, scale: CGFloat, sampler: PixelSampler,
        topIsLimit: Bool = false, bottomIsLimit: Bool = false, minStrength: Int = 18
    ) -> Bool {
        checkEdgeAdaptive(isHorizontal: false, main: x, start: ty, end: by, sharp: sharp, wide: wide, scale: scale, sampler: sampler, startIsLimit: topIsLimit, endIsLimit: bottomIsLimit, minStrength: minStrength)
    }

    @inline(never)
    private static func checkEdgeAdaptive(
        isHorizontal: Bool, main: Int, start: Int, end: Int, sharp: Int, wide: Int, scale: CGFloat, sampler: PixelSampler,
        startIsLimit: Bool, endIsLimit: Bool, minStrength: Int
    ) -> Bool {
        let span = end - start
        let c1 = min(Int((5.0 * scale).rounded()), span / 8)
        if checkEdgeSpan(isHorizontal: isHorizontal, main: main, start: start + c1, end: end - c1, sharp: sharp, wide: wide, scale: scale, sampler: sampler, minStrength: minStrength) {
            return true
        }
        let c2 = min(Int((22.0 * scale).rounded()), span / 4)
        guard span >= Int((28.0 * scale).rounded()), c2 > c1 else { return false }
        // 独立判定两角是否允许圆角内缩：贴靠窗口外框或垂直边笔直穿过当前线的角绝不做圆角内缩，杜绝卡片边与窗口外框误拼出歪斜幽灵盒
        let probeOut = max(4, Int((8.0 * scale).rounded()))
        let out1 = main - probeOut, out2 = main + probeOut
        let mainLimit = isHorizontal ? sampler.height : sampler.width
        let inBounds = out1 > 1 && out2 < mainLimit - 2
        let startBlocked = startIsLimit || (inBounds
            && bestEdgeHit(isHorizontal: !isHorizontal, main: start, cross: out1, sharp: sharp, wide: wide, sampler: sampler, minStrength: minStrength) != nil
            && bestEdgeHit(isHorizontal: !isHorizontal, main: start, cross: out2, sharp: sharp, wide: wide, sampler: sampler, minStrength: minStrength) != nil)
        let endBlocked = endIsLimit || (inBounds
            && bestEdgeHit(isHorizontal: !isHorizontal, main: end, cross: out1, sharp: sharp, wide: wide, sampler: sampler, minStrength: minStrength) != nil
            && bestEdgeHit(isHorizontal: !isHorizontal, main: end, cross: out2, sharp: sharp, wide: wide, sampler: sampler, minStrength: minStrength) != nil)
        if startBlocked && endBlocked { return false }
        let cStart = start + (startBlocked ? c1 : c2)
        let cEnd = end - (endBlocked ? c1 : c2)
        guard cEnd - cStart >= Int(((isHorizontal ? 14.0 : 10.0) * scale).rounded()) else { return false }
        return checkEdgeSpan(isHorizontal: isHorizontal, main: main, start: cStart, end: cEnd, sharp: sharp, wide: wide, scale: scale, sampler: sampler, minStrength: minStrength)
    }

    private static func bestEdgeHit(
        isHorizontal: Bool, main: Int, cross: Int, sharp: Int, wide: Int, sampler: PixelSampler, minStrength: Int
    ) -> Int? {
        let s0 = edgeStrength(sampler, isHorizontal: isHorizontal, main: main, cross: cross, sharp: sharp, wide: wide)
        let sm = edgeStrength(sampler, isHorizontal: isHorizontal, main: main - 1, cross: cross, sharp: sharp, wide: wide)
        let sp = edgeStrength(sampler, isHorizontal: isHorizontal, main: main + 1, cross: cross, sharp: sharp, wide: wide)
        var bestM = main, bestS = s0
        if sm > bestS { bestS = sm; bestM = main - 1 }
        if sp > bestS { bestS = sp; bestM = main + 1 }
        return bestS >= minStrength ? bestM : nil
    }

    @inline(never)
    private static func checkEdgeSpan(
        isHorizontal: Bool, main: Int, start: Int, end: Int, sharp: Int, wide: Int, scale: CGFloat, sampler: PixelSampler, minStrength: Int
    ) -> Bool {
        let span = end - start
        guard span > 0,
              bestEdgeHit(isHorizontal: isHorizontal, main: main, cross: start, sharp: sharp, wide: wide, sampler: sampler, minStrength: minStrength) != nil,
              bestEdgeHit(isHorizontal: isHorizontal, main: main, cross: end, sharp: sharp, wide: wide, sampler: sampler, minStrength: minStrength) != nil else { return false }

        let stepPx = max(4, Int((6.0 * scale).rounded()))
        let samples = max(14, min(28, span / stepPx + 1))
        let maxMisses = max(1, samples / 14)

        var misses = 0, consecMisses = 0, hits = 0
        var posStep = 0, negStep = 0, posStroke = 0, negStroke = 0
        var negSideSmooth = 0, posSideSmooth = 0
        var prevNeg: (Int, Int, Int)?, prevPos: (Int, Int, Int)?

        for i in 0..<samples {
            let c = start + (span * i) / (samples - 1)
            guard let mm = bestEdgeHit(isHorizontal: isHorizontal, main: main, cross: c, sharp: sharp, wide: wide, sampler: sampler, minStrength: minStrength) else {
                misses += 1
                consecMisses += 1
                if consecMisses >= 2 || misses > maxMisses { return false }
                continue
            }
            consecMisses = 0
            hits += 1

            let neg = sampleAxis(sampler, isHorizontal: isHorizontal, main: mm - wide, cross: c)
            let mid = sampleAxis(sampler, isHorizontal: isHorizontal, main: mm, cross: c)
            let pos = sampleAxis(sampler, isHorizontal: isHorizontal, main: mm + wide, cross: c)
            let a = sampleAxis(sampler, isHorizontal: isHorizontal, main: mm - sharp, cross: c)
            let b = sampleAxis(sampler, isHorizontal: isHorizontal, main: mm + sharp, cross: c)

            let stepDelta = (pos.0 + pos.1 + pos.2) - (neg.0 + neg.1 + neg.2)
            if stepDelta >= 12 { posStep += 1 }
            else if stepDelta <= -12 { negStep += 1 }

            let strokeDelta = 2 * (mid.0 + mid.1 + mid.2) - (a.0 + a.1 + a.2) - (b.0 + b.1 + b.2)
            if strokeDelta >= 20 { posStroke += 1 }
            else if strokeDelta <= -20 { negStroke += 1 }

            if let pn = prevNeg, rgbDiff(neg, pn) <= 32 { negSideSmooth += 1 }
            if let pp = prevPos, rgbDiff(pos, pp) <= 32 { posSideSmooth += 1 }
            prevNeg = neg; prevPos = pos
        }

        guard hits >= 4 else { return false }
        let pairs = max(1, hits - 1)
        let consistentStep = max(posStep, negStep) * 100 >= hits * 70
        let consistentStroke = max(posStroke, negStroke) * 100 >= hits * 70
        let smoothSide = max(negSideSmooth, posSideSmooth) * 100 >= pairs * 72
        return consistentStep || consistentStroke || smoothSide
    }

    private static func refinePeak(
        isHorizontal: Bool, around center: Int, atCross cross: Int, minCross: Int, maxCross: Int, radius: Int, sampler: PixelSampler
    ) -> Int {
        let cs = [max(minCross + 1, cross - 3), cross, min(maxCross - 1, cross + 3)]
        var bestM = center, bestScore = -1
        for m in (center - radius)...(center + radius) {
            var score = 0
            for c in cs {
                let prev = sampleAxis(sampler, isHorizontal: isHorizontal, main: m - 1, cross: c)
                let cur = sampleAxis(sampler, isHorizontal: isHorizontal, main: m, cross: c)
                let next = sampleAxis(sampler, isHorizontal: isHorizontal, main: m + 1, cross: c)
                score += rgbDiff(prev, next) * 2 + rgbDiff(prev, cur)
            }
            if score > bestScore { bestScore = score; bestM = m }
        }
        return bestM
    }

    private static func edgeStrength(
        _ sampler: PixelSampler, isHorizontal: Bool, main: Int, cross: Int, sharp: Int, wide: Int
    ) -> Int {
        let a = sampleAxis(sampler, isHorizontal: isHorizontal, main: main - sharp, cross: cross)
        let m = sampleAxis(sampler, isHorizontal: isHorizontal, main: main, cross: cross)
        let b = sampleAxis(sampler, isHorizontal: isHorizontal, main: main + sharp, cross: cross)
        let sharpDiff = max(rgbDiff(a, b), max(rgbDiff(a, m), rgbDiff(m, b)))
        let wideDiff = rgbDiff(
            sampleAxis(sampler, isHorizontal: isHorizontal, main: main - wide, cross: cross),
            sampleAxis(sampler, isHorizontal: isHorizontal, main: main + wide, cross: cross)
        )
        return max(sharpDiff, wideDiff)
    }

    @inline(__always)
    private static func sampleAxis(_ sampler: PixelSampler, isHorizontal: Bool, main: Int, cross: Int) -> (Int, Int, Int) {
        isHorizontal ? sampler.sampleRGB(px: cross, py: main) : sampler.sampleRGB(px: main, py: cross)
    }

    @inline(__always)
    private static func rgbDiff(_ c0: (Int, Int, Int), _ c1: (Int, Int, Int)) -> Int {
        abs(c0.0 - c1.0) + abs(c0.1 - c1.1) + abs(c0.2 - c1.2)
    }
}
