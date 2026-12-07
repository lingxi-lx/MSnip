import CoreGraphics
import Foundation
import MSnipCore

/// 吸附高亮框过渡：何时播、播多久、每一帧的框，以及结束时必须精确落在真实边界上
func testSnapGlide() {
    let a = CGRect(x: 100, y: 100, width: 90, height: 30)      // 按钮 A
    let b = CGRect(x: 200, y: 100, width: 90, height: 30)      // 相邻按钮 B
    let panel = CGRect(x: 80, y: 80, width: 420, height: 300)  // 所在面板
    let window = CGRect(x: 0, y: 0, width: 1400, height: 900)  // 整个窗口

    // 1) 何时播：慢速移过相邻控件、按钮到面板播利落过渡；高速扫屏、减弱动态效果、几乎不动、移动过远、面积差距过大直接到位
    let hoverAB = SnapGlide.duration(from: a, to: b, kind: .hover, reduceMotion: false)
    check(hoverAB.map { $0 >= 0.04 && $0 <= 0.07 } == true, "慢速相邻按钮之间应有 40–70 ms 的利落过渡，实际 \(String(describing: hoverAB))")
    check(SnapGlide.duration(from: a, to: b, kind: .hover, reduceMotion: false, pointerSpeed: 800) == nil, "高速移动指针时应 0ms 直接到位不拖尾")
    check(SnapGlide.duration(from: a, to: panel, kind: .hover, reduceMotion: false) != nil, "从按钮到所在面板应有过渡")
    check(SnapGlide.duration(from: a, to: b, kind: .hover, reduceMotion: true) == nil, "打开「减弱动态效果」后不播过渡")
    check(SnapGlide.duration(from: a, to: a.offsetBy(dx: 1, dy: 0), kind: .hover, reduceMotion: false) == nil, "只差 1 点时直接到位")
    check(SnapGlide.duration(from: a, to: a.offsetBy(dx: 900, dy: 0), kind: .hover, reduceMotion: false) == nil, "悬停时移动超过半屏直接到位")
    check(SnapGlide.duration(from: a, to: window, kind: .hover, reduceMotion: false) == nil, "悬停时从按钮直接到整个窗口不播过渡")
    check(SnapGlide.duration(from: a, to: window, kind: .tierChange, reduceMotion: false, pointerSpeed: 900) != nil, "滚轮切层放大到窗口时即使有速度也保留过渡")
    check(SnapGlide.duration(from: .zero, to: a, kind: .hover, reduceMotion: false) == nil, "没有起点框时直接到位")

    // 2) 时长随距离略增，但有上限
    let near = SnapGlide.duration(from: a, to: b, kind: .hover, reduceMotion: false) ?? 0
    let far = SnapGlide.duration(from: a, to: a.offsetBy(dx: 600, dy: 0), kind: .hover, reduceMotion: false) ?? 0
    check(near < far && far <= 0.07, "移动越远过渡略长，且不超过 70 ms（近 \(near)，远 \(far)）")

    // 3) 每一帧：起点、终点精确；中途单调前进且前段快（缓出）
    check(SnapGlide.frame(from: a, to: b, progress: 0) == a, "进度 0 时就是起点框")
    check(SnapGlide.frame(from: a, to: b, progress: 1) == b && SnapGlide.frame(from: a, to: b, progress: 1.3) == b,
          "进度到 1（含超出）时精确落在目标框上")
    let xs = stride(from: 0.0, through: 1.0, by: 0.1).map { SnapGlide.frame(from: a, to: b, progress: $0).minX }
    check(zip(xs, xs.dropFirst()).allSatisfy { $0.0 <= $0.1 }, "过渡中左边单调移向目标，不来回晃")
    check(SnapGlide.frame(from: a, to: b, progress: 0.5).minX - a.minX > (b.minX - a.minX) * 0.8, "缓出：一半时间已走完八成以上的距离")
    let mid = SnapGlide.frame(from: a, to: panel, progress: 0.4)
    check(mid.contains(a) && panel.contains(mid), "从按钮放大到面板时，中间每一帧都介于两者之间")

    // 4) 二阶临界阻尼弹簧：零过冲、帧率无关、跨大面积与中途换目标速度连续，最终精确落位
    var spring120 = SnapSpring(rect: a)
    var spring60 = SnapSpring(rect: a)
    for _ in 0..<2 { spring120.step(toward: b, dt: 1.0 / 120.0, omega: 44.0) }
    spring60.step(toward: b, dt: 1.0 / 60.0, omega: 44.0)
    check(abs(spring120.rect.minX - spring60.rect.minX) < 0.01 && abs(spring120.vMinX - spring60.vMinX) < 0.05,
          "二阶临界阻尼弹簧应与刷新率无关（120Hz 两步 == 60Hz 一步）")
    var prevMinX = a.minX
    var settled = false
    var s = SnapSpring(rect: a)
    for _ in 0..<60 {
        let moving = s.step(toward: window, dt: 1.0 / 120.0, omega: 44.0)
        check(s.rect.minX <= prevMinX + 0.001 && s.rect.minX >= window.minX - 0.001, "临界阻尼弹簧不应过冲目标边界")
        prevMinX = s.rect.minX
        if !moving { settled = true; break }
    }
    check(settled && s.rect == window, "从小按钮跨到大窗口应在有限帧内精确落位到目标")
    var midRetarget = SnapSpring(rect: a)
    for _ in 0..<4 { midRetarget.step(toward: b, dt: 1.0 / 120.0, omega: 44.0) }
    let velBefore = midRetarget.vMinX
    check(velBefore > 0, "滑向 B 期间应具有正向速度")
    midRetarget.step(toward: panel, dt: 1.0 / 120.0, omega: 44.0)
    check(midRetarget.rect.width > 0 && midRetarget.rect.height > 0, "中途改目标应平滑转向且宽高始终有效")

    // 5) 尺寸/切层提示胶囊外侧四向避让：贴顶小矩形、刘海屏、窄高侧栏与工具栏碰撞绝不盖住小矩形内部
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let pill = CGSize(width: 176, height: 21)

    let midBox = CGRect(x: 300, y: 200, width: 90, height: 30)
    let midOrigin = Geometry.hudPillOrigin(pillSize: pill, anchor: midBox, containerBounds: screen)
    let midPill = CGRect(origin: midOrigin, size: pill)
    check(midPill.maxY <= midBox.minY && !midPill.intersects(midBox), "普通居中选框胶囊应稳稳落在选框正上方且不重叠")

    let topTiny = CGRect(x: 120, y: 4, width: 48, height: 24)
    let topTinyOrigin = Geometry.hudPillOrigin(pillSize: pill, anchor: topTiny, containerBounds: screen)
    let topTinyPill = CGRect(origin: topTinyOrigin, size: pill)
    check(topTinyPill.minY >= topTiny.maxY && !topTinyPill.intersects(topTiny), "贴顶小矩形应自动落到选框正下方，绝不塞进小矩形遮挡内容")

    let underNotch = CGRect(x: 680, y: 40, width: 110, height: 32)
    let notchOrigin = Geometry.hudPillOrigin(pillSize: pill, anchor: underNotch, containerBounds: screen, topMargin: 41)
    let notchPill = CGRect(origin: notchOrigin, size: pill)
    check(notchPill.minY >= underNotch.maxY && !notchPill.intersects(underNotch), "刘海屏顶部下方小矩形应避开刘海落到正下方且不遮挡选框")

    let leftSidebar = CGRect(x: 0, y: 0, width: 180, height: 982)
    let leftSidePill = CGRect(origin: Geometry.hudPillOrigin(pillSize: pill, anchor: leftSidebar, containerBounds: screen), size: pill)
    check(leftSidePill.minX >= leftSidebar.maxX && !leftSidePill.intersects(leftSidebar), "上下贴边的左侧窄面板应自动放到选框右侧")

    let rightSidebar = CGRect(x: 1332, y: 0, width: 180, height: 982)
    let rightSidePill = CGRect(origin: Geometry.hudPillOrigin(pillSize: pill, anchor: rightSidebar, containerBounds: screen), size: pill)
    check(rightSidePill.maxX <= rightSidebar.minX && !rightSidePill.intersects(rightSidebar), "上下贴边的右侧窄面板应自动放到选框左侧")

    let bottomSmall = CGRect(x: 300, y: 920, width: 80, height: 36)
    let toolbarAbove = CGRect(x: 160, y: 872, width: 340, height: 38)
    let smallPill = CGSize(width: 76, height: 21)
    let dodgePill = CGRect(origin: Geometry.hudPillOrigin(pillSize: smallPill, anchor: bottomSmall, containerBounds: screen, avoidRects: [toolbarAbove]), size: smallPill)
    check(!dodgePill.intersects(bottomSmall) && !dodgePill.intersects(toolbarAbove), "工具栏位于选框上方时胶囊应自动避让工具栏且不遮挡选框")

    let fullScreenPill = CGRect(origin: Geometry.hudPillOrigin(pillSize: pill, anchor: screen, containerBounds: screen, topMargin: 41), size: pill)
    check(fullScreenPill.minX >= 8 && fullScreenPill.minY >= 41 && screen.contains(fullScreenPill), "仅全屏大选区四边放不下时退回内部左上角安全区")
}
