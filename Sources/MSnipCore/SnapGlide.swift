import CoreGraphics
import Foundation

/// 二阶临界阻尼弹簧（零过冲、速度 C¹ 连续、与刷新率无关）：
/// 中途切换目标、高速扫屏或跨窗口移动时绝不瞬移、绝不重置速度产生折角，始终以 120Hz 连续流畅贴合目标框。
public struct SnapSpring: Equatable, Sendable {
    public var rect: CGRect
    public var vMinX: CGFloat = 0
    public var vMinY: CGFloat = 0
    public var vMaxX: CGFloat = 0
    public var vMaxY: CGFloat = 0

    public init(rect: CGRect = .zero) {
        self.rect = rect
    }

    public mutating func reset(to target: CGRect) {
        rect = target
        vMinX = 0; vMinY = 0; vMaxX = 0; vMaxY = 0
    }

    /// 推进一个物理步长 `dt`（秒）。返回 `true` 表示仍在滑行中，`false` 表示已精确落位到 `target`。
    @discardableResult
    public mutating func step(toward target: CGRect, dt rawDt: TimeInterval, omega: CGFloat = 52.0) -> Bool {
        let dt = CGFloat(min(max(rawDt, 0.001), 0.033))
        let expTerm = exp(-omega * dt)
        func advance(_ x: CGFloat, _ v: inout CGFloat, _ goal: CGFloat) -> CGFloat {
            let d = x - goal
            let a = v + omega * d
            let nextX = goal + (d + a * dt) * expTerm
            v = (v - a * omega * dt) * expTerm
            return nextX
        }
        let nMinX = advance(rect.minX, &vMinX, target.minX)
        let nMinY = advance(rect.minY, &vMinY, target.minY)
        let nMaxX = advance(rect.maxX, &vMaxX, target.maxX)
        let nMaxY = advance(rect.maxY, &vMaxY, target.maxY)

        let maxPosErr = max(
            abs(nMinX - target.minX), abs(nMinY - target.minY),
            abs(nMaxX - target.maxX), abs(nMaxY - target.maxY)
        )
        let maxVel = max(abs(vMinX), abs(vMinY), abs(vMaxX), abs(vMaxY))
        if maxPosErr < 0.45 && maxVel < 10.0 {
            reset(to: target)
            return false
        }
        rect = CGRect(
            x: min(nMinX, nMaxX),
            y: min(nMinY, nMaxY),
            width: max(0, abs(nMaxX - nMinX)),
            height: max(0, abs(nMaxY - nMinY))
        )
        return true
    }
}

/// 自动吸附高亮框的切换过渡（纯函数，可单测）。
/// 只影响画面上的框：点击、尺寸标注与截取始终用真实目标框，过渡结束时一定精确落在目标边界上。
public enum SnapGlide {
    public enum Kind: Sendable {
        /// 鼠标移到同一窗口里的另一个目标
        case hover
        /// 滚轮或 `[` `]` 切换层级（控件 ↔ 区域 ↔ 窗口 ↔ 全屏），放大缩小本身就是要表达的变化
        case tierChange
    }

    /// 过渡时长；返回 nil 表示直接到位。
    /// - 悬停快速移动（`pointerSpeed > 480 pt/s`）直接 0ms 到位，彻底消除高速扫屏时高亮框拖尾感；
    /// - 慢速精细微移时采用利落的 42–68 ms 过渡，既顺滑又不拖泥带水；
    /// - 滚轮切层（`.tierChange`）保留 70–110 ms 缩放过渡，清晰表达层级放大/缩小。
    public static func duration(
        from: CGRect,
        to: CGRect,
        kind: Kind,
        reduceMotion: Bool,
        pointerSpeed: CGFloat = 0
    ) -> TimeInterval? {
        guard !reduceMotion, !from.isEmpty, !to.isEmpty else { return nil }
        let travel = max(abs(to.minX - from.minX), abs(to.minY - from.minY),
                         abs(to.maxX - from.maxX), abs(to.maxY - from.maxY))
        guard travel >= 1.5 else { return nil }
        if kind == .hover {
            if pointerSpeed > 480 { return nil }
            let ratio = (to.width * to.height) / max(1, from.width * from.height)
            guard travel <= 720, ratio <= 64, ratio >= 1.0 / 64 else { return nil }
            return min(0.068, 0.042 + Double(travel) * 0.00006)
        }
        return min(0.11, 0.07 + Double(travel) * 0.00009)
    }

    /// 过渡中第 `progress`（0…1）处的框：四条边各自按四次缓出从起点移向目标，前段干脆迅速、末段平稳落位
    public static func frame(from: CGRect, to: CGRect, progress: Double) -> CGRect {
        guard progress < 1 else { return to }
        let p = max(0, progress)
        let inv = 1 - p
        let e = CGFloat(1 - inv * inv * inv * inv)
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * e }
        let minX = lerp(from.minX, to.minX), minY = lerp(from.minY, to.minY)
        let maxX = lerp(from.maxX, to.maxX), maxY = lerp(from.maxY, to.maxY)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
