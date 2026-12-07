import CoreGraphics
import Foundation
import MSnipCore

func testAnnotationEditingUpgrades() {
    let style = AnnotationStyle()

    // 1) 选中态内部拖动与 Document.hitMoveIndex 层级优先级
    let rectAnn = Annotation(payload: .rect(CGRect(x: 20, y: 30, width: 100, height: 60)), style: style)
    check(!rectAnn.hitMoveTarget(at: CGPoint(x: 70, y: 60), isSelected: false), "未选中空心矩形内部空白不应命中移动")
    check(rectAnn.hitMoveTarget(at: CGPoint(x: 70, y: 60), isSelected: true), "已选中空心矩形内部任意位置应可直接拖动")

    let topMosaic = Annotation(payload: .mosaic(CGRect(x: 0, y: 0, width: 200, height: 200)), style: style)
    var doc = AnnotationDocument()
    doc.append(rectAnn)
    doc.append(topMosaic)
    check(
        doc.hitMoveIndex(at: CGPoint(x: 20, y: 60), selectedIndex: nil, activeTool: .rect, commandHeld: false) == 0,
        "矩形工具下顶层未选中马赛克不应挡住下方红框的直拖命中"
    )
    check(
        doc.hitMoveIndex(at: CGPoint(x: 70, y: 60), selectedIndex: 0, activeTool: .rect, commandHeld: false) == 0,
        "已选中矩形内部应优先于上层重叠未选中对象命中移动"
    )

    let penAnn = Annotation(payload: .pen(points: [CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 60)]), style: style)
    check(penAnn.canDirectlyGrab(activeTool: .rect, isSelected: false, commandHeld: false), "非画笔涂鸦工具下点击未选中笔迹应可直接拖动")
    check(!penAnn.canDirectlyGrab(activeTool: .pen, isSelected: false, commandHeld: false), "画笔工具连续涂鸦时不应抢占未选中笔迹")

    // 2) 小框与步骤序号中心移动保护区
    let smallRect = Annotation(payload: .rect(CGRect(x: 10, y: 10, width: 16, height: 16)), style: style)
    check(smallRect.hitEditableHandle(at: CGPoint(x: 18, y: 18), radius: 10.0) == nil, "小矩形中心区域应留给移动，不被 4 个角柄压死")
    check(smallRect.hitEditableHandle(at: CGPoint(x: 9, y: 9), radius: 10.0) == .topLeft, "小矩形外侧角点应仍可轻松命中缩放柄")

    var minStepStyle = AnnotationStyle()
    minStepStyle.lineWidth = 1.0 // stepBadgeRadius = 12.0
    let smallStep = Annotation(payload: .step(center: CGPoint(x: 50, y: 50), tail: nil, number: 1), style: minStepStyle)
    check(smallStep.editableHandles().count == 1 && smallStep.editableHandles()[0].handle == .stepRadius, "无尾针步骤序号应暴露单个圆周缩放柄")
    check(smallStep.selectionOutlineRect == nil, "步骤序号选中态应画圆环而非外接矩形框")
    check(smallStep.hitEditableHandle(at: CGPoint(x: 50, y: 50), radius: 10.0) == nil, "步骤序号圆心应专留给移动")
    check(smallStep.hitEditableHandle(at: CGPoint(x: 53, y: 53), radius: 10.0) == nil, "步骤序号内圈 60% 内应仍用于移动")
    let stepHandlePt = smallStep.editableHandles()[0].point
    check(smallStep.hitEditableHandle(at: stepHandlePt, radius: 10.0) == .stepRadius, "步骤序号圆周缩放柄应精准命中")

    // 3) 选中框四条边直接拖拽缩放（无需瞄准中点圆点）
    check(rectAnn.hitEditableHandle(at: CGPoint(x: 45, y: 30), radius: 10.0) == .top, "矩形顶边任意非角点位置应命中 .top")
    check(rectAnn.hitEditableHandle(at: CGPoint(x: 45, y: 90), radius: 10.0) == .bottom, "矩形底边任意非角点位置应命中 .bottom")
    check(rectAnn.hitEditableHandle(at: CGPoint(x: 20, y: 48), radius: 10.0) == .left, "矩形左边任意非角点位置应命中 .left")
    check(rectAnn.hitEditableHandle(at: CGPoint(x: 120, y: 48), radius: 10.0) == .right, "矩形右边任意非角点位置应命中 .right")

    // 4) 单边控制柄拖过对边自然翻转
    if case .rect(let flippedTop) = Annotation.resizedPayload(from: rectAnn.payload, handle: .top, to: CGPoint(x: 70, y: 130), shift: false) {
        check(abs(flippedTop.minY - 90) < 0.01 && abs(flippedTop.maxY - 130) < 0.01 && abs(flippedTop.width - 100) < 0.01, "顶边拖过底边应自然翻转而非卡死")
    } else {
        check(false, "顶边翻转后应仍为矩形")
    }
    if case .rect(let flippedBottom) = Annotation.resizedPayload(from: rectAnn.payload, handle: .bottom, to: CGPoint(x: 70, y: 10), shift: false) {
        check(abs(flippedBottom.minY - 10) < 0.01 && abs(flippedBottom.maxY - 30) < 0.01, "底边拖过顶边应自然翻转")
    } else {
        check(false, "底边翻转后应仍为矩形")
    }
    if case .rect(let flippedLeft) = Annotation.resizedPayload(from: rectAnn.payload, handle: .left, to: CGPoint(x: 160, y: 60), shift: false) {
        check(abs(flippedLeft.minX - 120) < 0.01 && abs(flippedLeft.maxX - 160) < 0.01 && abs(flippedLeft.height - 60) < 0.01, "左边拖过右边应自然翻转")
    } else {
        check(false, "左边翻转后应仍为矩形")
    }
    if case .rect(let flippedRight) = Annotation.resizedPayload(from: rectAnn.payload, handle: .right, to: CGPoint(x: 0, y: 60), shift: false) {
        check(abs(flippedRight.minX - 0) < 0.01 && abs(flippedRight.maxX - 20) < 0.01, "右边拖过左边应自然翻转")
    } else {
        check(false, "右边翻转后应仍为矩形")
    }

    // 5) 步骤序号半径缩放与带尾针柄分离
    let tailedStep = Annotation(payload: .step(center: CGPoint(x: 50, y: 50), tail: CGPoint(x: 90, y: 50), number: 2), style: style)
    let tailedHandles = tailedStep.editableHandles()
    check(tailedHandles.count == 2, "带尾针步骤序号应同时暴露尾针柄与半径缩放柄")
    if let tailH = tailedHandles.first(where: { $0.handle == .stepTail }),
       let radH = tailedHandles.first(where: { $0.handle == .stepRadius }) {
        check(hypot(tailH.point.x - radH.point.x, tailH.point.y - radH.point.y) > 40, "半径柄应落在尾针反侧，不与尾针重叠")
    } else {
        check(false, "带尾针步骤序号应包含 .stepTail 与 .stepRadius")
    }
    let grownStep = Annotation.resizedAnnotation(from: smallStep, handle: .stepRadius, to: CGPoint(x: 78, y: 50))
    check(grownStep.style.lineWidth > smallStep.style.lineWidth && grownStep.style.stepBadgeRadius > 24.0, "向外拖步骤半径柄应同步放大徽章与线宽")
    let shrunkStep = Annotation.resizedAnnotation(from: grownStep, handle: .stepRadius, to: CGPoint(x: 54, y: 50))
    check(shrunkStep.style.lineWidth == 1.0 && shrunkStep.style.stepBadgeRadius == 12.0, "向内拖步骤半径柄应平滑缩回最小尺寸")

    // 6) 文字标注平滑缩放（纯竖拉响应均衡 + 对角 2x 精确翻倍 + 上下限保护）
    var txtStyle = AnnotationStyle()
    txtStyle.fontSize = 20
    let wideText = Annotation(payload: .text(origin: CGPoint(x: 50, y: 60), content: "Long Sample Text", measuredSize: CGSize(width: 160, height: 28)), style: txtStyle)
    let vertPulled = Annotation.resizedAnnotation(
        from: wideText,
        handle: .bottomRight,
        to: CGPoint(x: 210, y: 116),
        measureText: { _, font, _ in CGSize(width: font * 8.0, height: font * 1.4) }
    )
    check(abs(vertPulled.style.fontSize - 30.0) < 0.5, "宽文字纯竖向拉高 2 倍时应按均值平滑增至约 30pt，实际: \(vertPulled.style.fontSize)")
    let diag2x = Annotation.resizedAnnotation(
        from: wideText,
        handle: .bottomRight,
        to: CGPoint(x: 370, y: 116),
        measureText: { _, font, _ in CGSize(width: font * 8.0, height: font * 1.4) }
    )
    check(abs(diag2x.style.fontSize - 40.0) < 0.5, "宽文字对角拉大 2 倍应精确翻倍至 40pt，实际: \(diag2x.style.fontSize)")
    let tinyText = Annotation.resizedAnnotation(from: wideText, handle: .bottomRight, to: CGPoint(x: 52, y: 61))
    check(tinyText.style.fontSize >= 10.0, "文字缩放不应低于最小 10pt")

    // 7) 笔迹 Shift 等比缩放（保留原宽高比而非压成正方形）与跨锚点翻转
    if case .pen(let scaledPts) = Annotation.resizedPayload(from: penAnn.payload, handle: .bottomRight, to: CGPoint(x: 210, y: 70), shift: true) {
        let box = Annotation(payload: .pen(points: scaledPts), style: style).handleBox!
        check(abs(box.width - 200) < 0.5 && abs(box.height - 100) < 0.5, "按住 Shift 缩放 2:1 笔迹应锁定 2:1 原宽高比而非压成正方形，实际: \(box)")
    } else {
        check(false, "笔迹 Shift 缩放后应仍为笔迹载荷")
    }
    if case .pen(let flippedPts) = Annotation.resizedPayload(from: penAnn.payload, handle: .bottomRight, to: CGPoint(x: -40, y: -20), shift: false) {
        check(flippedPts[0].x > flippedPts[1].x && flippedPts[0].y > flippedPts[1].y, "笔迹拖过对角锚点后应完成镜像翻转")
    } else {
        check(false, "笔迹翻转后应仍为笔迹载荷")
    }

    // 8) 平移越界保护（不把标注整件拖出选区丢失）
    let sel = CGRect(x: 0, y: 0, width: 200, height: 200)
    let boxAnn = Annotation(payload: .rect(CGRect(x: 20, y: 20, width: 60, height: 40)), style: style)
    let farRight = boxAnn.clampedTranslationDelta(dx: 500, dy: 500, within: sel)
    var movedFar = boxAnn
    movedFar.translate(dx: farRight.x, dy: farRight.y)
    check(movedFar.bounds.minX <= sel.maxX - 20 && movedFar.bounds.minY <= sel.maxY - 20, "向右下猛拖应保留可抓回部分在选区内: \(movedFar.bounds)")
    let farLeft = boxAnn.clampedTranslationDelta(dx: -500, dy: -500, within: sel)
    var movedLeft = boxAnn
    movedLeft.translate(dx: farLeft.x, dy: farLeft.y)
    check(movedLeft.bounds.maxX >= sel.minX + 20 && movedLeft.bounds.maxY >= sel.minY + 20, "向左上猛拖应保留可抓回部分在选区内: \(movedLeft.bounds)")

    // 9) 实时缩放读数格式
    check(rectAnn.resizeReadoutText(for: .bottomRight) == "100 × 60", "矩形缩放读数应为宽 × 高")
    check(wideText.resizeReadoutText(for: .bottomRight) == "20 pt", "文字缩放读数应为字号 pt")
    let horizArrow = Annotation(payload: .arrow(from: CGPoint(x: 10, y: 50), to: CGPoint(x: 110, y: 50)), style: style)
    check(horizArrow.resizeReadoutText(for: .endPoint) == "100 px · 0°", "水平向右箭头读数应为 100 px · 0°")
    let upArrow = Annotation(payload: .arrow(from: CGPoint(x: 50, y: 150), to: CGPoint(x: 50, y: 50)), style: style)
    check(upArrow.resizeReadoutText(for: .endPoint) == "100 px · 90°", "竖直向上箭头读数应为 100 px · 90°")
    check(smallStep.resizeReadoutText(for: .stepRadius) == "24 px", "步骤徽章半径读数应为直径 px")
    check(tailedStep.resizeReadoutText(for: .stepTail) == "40 px", "步骤尾针拖拽读数应为尾针长度 px")

    // 10) 拖拽中断事务回滚（Esc / 右键中途取消移动或擦除时无脏状态且不污染撤销栈）
    var txDoc = AnnotationDocument()
    txDoc.append(boxAnn)
    let beforeBounds = txDoc.objects[0].bounds
    txDoc.beginTransaction()
    txDoc.updateWithoutHistory(at: 0) { $0.translate(dx: 40, dy: 30) }
    check(txDoc.objects[0].bounds != beforeBounds, "事务内拖拽中位置应已更新")
    txDoc.rollbackTransaction()
    check(txDoc.objects[0].bounds == beforeBounds && txDoc.undo() && txDoc.isEmpty, "事务回滚后应恢复拖拽前位置且不新增撤销记录")
}
