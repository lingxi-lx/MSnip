import CoreGraphics
import MSnipCore

/// 模拟窄高助手面板。两组密集控件夹着一块留白，普通中心射线在看到上下外框前就已取满候选。
func testPanelSnapping() {
    let window = CGRect(x: 24, y: 16, width: 900, height: 720)
    let floating = CGRect(x: 550, y: 48, width: 280, height: 640)
    let docked = CGRect(x: window.maxX - 280, y: window.maxY - 640, width: 280, height: 640)
    let blankOffset = CGPoint(x: 140, y: 335)
    let white = CGColor(gray: 1, alpha: 1)
    let body = CGColor(srgbRed: 248/255, green: 250/255, blue: 252/255, alpha: 1)
    let line = CGColor(gray: 0.69, alpha: 1)

    func fixture(_ panel: CGRect, scale: CGFloat, background: CGColor) -> PixelSampler {
        let width = Int(960 * scale), height = Int(760 * scale)
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setFillColor(background)
        ctx.fill(CGRect(x: 0, y: 0, width: 960, height: 760))
        ctx.translateBy(x: panel.minX, y: panel.minY)
        let frame = CGRect(origin: .zero, size: panel.size)
        ctx.addPath(CGPath(roundedRect: frame, cornerWidth: 8, cornerHeight: 8, transform: nil))
        ctx.clip()
        ctx.setFillColor(white); ctx.fill(frame)
        ctx.setFillColor(body); ctx.fill(CGRect(x: 0, y: 210, width: frame.width, height: 350))
        ctx.setFillColor(line)
        for y in [44, 92, 210, 560] { ctx.fill(CGRect(x: 0, y: CGFloat(y), width: frame.width, height: 1)) }
        for row in 0..<18 {
            for start in [12, 370] {
                ctx.fill(CGRect(x: 38, y: CGFloat(start + row * 10), width: 205, height: 1))
            }
        }
        ctx.fill(CGRect(x: 12, y: 220, width: 90, height: 30))
        return PixelSampler(cgImage: ctx.makeImage()!)
    }

    for (panel, scale, gray) in [(floating, CGFloat(1), CGFloat(0.28)), (floating, 2, 0.97), (docked, 2, 0.72)] {
        let sampler = fixture(panel, scale: scale, background: CGColor(gray: gray, alpha: 1))
        let blank = CGPoint(x: panel.minX + blankOffset.x, y: panel.minY + blankOffset.y)
        let frame = VisualDetector.enclosingPanel(at: blank, within: window, sampler: sampler, scale: scale)
        check(frame == panel, "留白处应沿完整外框吸到窄高面板（含贴边与 Retina），实际 \(String(describing: frame))")
        let viewport = CGRect(x: panel.minX, y: panel.minY + 92, width: panel.width, height: 468)
        check(VisualDetector.enclosingPanel(at: blank, within: window, sampler: sampler, scale: scale,
                                            semanticFrames: [viewport]) == panel, "辅助功能只报告网页正文时，也要保留完整可见的外框")
        let sections = VisualDetector.detectVisualRects(at: blank, within: frame ?? window, sampler: sampler, scale: scale)
        let stack = AutoSnapHierarchy(sections + [window], panel: frame)
        check(stack.preferredRect == panel, "留白处默认选中完整面板")
        check(stack.preferredIndex > 0 && stack.rects.last == window, "通栏正文和宿主窗口仍可手动切层")
        let buttonPoint = CGPoint(x: panel.minX + 52, y: panel.minY + 235)
        let buttonFrame = VisualDetector.enclosingPanel(at: buttonPoint, within: window, sampler: sampler, scale: scale)
        let controls = VisualDetector.detectVisualRects(at: buttonPoint, within: buttonFrame ?? window, sampler: sampler, scale: scale)
        let atButton = AutoSnapHierarchy(controls + [window], panel: buttonFrame)
        check(buttonFrame == panel && atButton.preferredRect.map { abs($0.width - 90) <= 2 && abs($0.height - 30) <= 2 } == true,
              "按钮优先，外层面板仍可选中")
        let outside = CGPoint(x: panel.minX - 20, y: blank.y)
        check(VisualDetector.enclosingPanel(at: outside, within: window, sampler: sampler, scale: scale) != panel, "面板不能吸走框外的光标")
    }

    // 页眉和宿主都是纯白，像素只给出中间的一段竖边。仅采信侧边对得上的窄幅网页/弹出面板几何。
    let whitePage = fixture(docked, scale: 2, background: white)
    let header = CGPoint(x: docked.minX + 50, y: docked.minY + 20)
    let invisible = docked.insetBy(dx: 24, dy: 0)
    check(VisualDetector.enclosingPanel(at: header, within: window, sampler: whitePage, scale: 2,
                                        semanticFrames: [invisible, docked]) == docked, "同色页眉应采用有可见侧边的系统面板边界")
    check(VisualDetector.enclosingPanel(at: header, within: window, sampler: whitePage, scale: 2,
                                        semanticFrames: [invisible]) != invisible, "透明的布局框不能仅凭位置抢走吸附")

    // 两根竖线一直画到窗口底部附近，但没有封口；窗口边界不能替它们补出一个面板。
    let rails = CGContext(data: nil, width: 400, height: 500, bitsPerComponent: 8, bytesPerRow: 1600,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let railBounds = CGRect(x: 0, y: 0, width: 400, height: 500)
    rails.setFillColor(white); rails.fill(railBounds)
    rails.setFillColor(line)
    for x in [60, 240] { rails.fill(CGRect(x: x, y: 12, width: 1, height: 470)) }
    check(VisualDetector.enclosingPanel(at: CGPoint(x: 150, y: 265), within: railBounds,
                                        sampler: PixelSampler(cgImage: rails.makeImage()!), scale: 1) == nil,
          "未闭合的竖线不能借用附近的窗口边界凑出面板")

    let nearDuplicate = CGRect(x: floating.minX, y: floating.minY + 38, width: floating.width, height: floating.height - 38)
    let input = CGRect(x: floating.minX, y: floating.maxY - 36, width: floating.width, height: 36)
    let hierarchy = AutoSnapHierarchy([window, floating, nearDuplicate, input], panel: floating, leaves: [input])
    check(hierarchy.rects == [input, nearDuplicate, floating, window] && hierarchy.preferredRect == input,
          "高重叠的正文不能吞掉外框，真正的通栏输入框仍应优先")
    let contactPanel = CGRect(x: 180, y: 6, width: 448, height: 667)
    let contactList = CGRect(x: 180, y: 176, width: 448, height: 497)
    let contactRow = CGRect(x: 180, y: 238, width: 448, height: 62)
    let contactHierarchy = AutoSnapHierarchy([window, contactPanel, contactList, contactRow], panel: contactPanel, leaves: [contactRow])
    check(contactHierarchy.preferredRect == contactRow, "与分栏等宽的联系人列表行应优先于整栏面板被选中")
    let atBlank = AutoSnapHierarchy([nearDuplicate, window], panel: floating)
    check(atBlank.rects[atBlank.index(forManualTier: nil)] == floating && atBlank.rects[atBlank.index(forManualTier: 0)] == nearDuplicate,
          "手动选最内层与自动选完整面板要区分")

    let click = CGPoint(x: floating.midX, y: floating.midY)
    check(AutoSnapPolicy.clickTarget(preview: window, at: click, confirmedAt: nil, manualAnchor: nil) == nil,
          "快速点下时仅有粗略窗口预览，必须补查点击位置")
    check(AutoSnapPolicy.clickTarget(preview: floating, at: click, confirmedAt: click, manualAnchor: nil) == floating,
          "停稳后单击直接采用已确认的面板")
    check(AutoSnapPolicy.clickTarget(preview: window, at: click, confirmedAt: nil, manualAnchor: click) == window,
          "手动切到宿主窗口再点下，应尊重手选层级")

    // 浏览器右侧宽抽屉（高宽比 ~1.13，贴右底边 + 内部嵌套卡片与密集正文）与居中横版弹窗（高宽比 ~0.61）
    let browser = CGRect(x: 0, y: 0, width: 1200, height: 700)
    let drawer = CGRect(x: 680, y: 80, width: 520, height: 620) // h/w = 1.19，贴右底边
    let innerCard = CGRect(x: 704, y: 310, width: 472, height: 240)
    let dCtx = CGContext(data: nil, width: 1200, height: 700, bitsPerComponent: 8, bytesPerRow: 4800,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    dCtx.translateBy(x: 0, y: 700); dCtx.scaleBy(x: 1, y: -1)
    dCtx.setFillColor(CGColor(gray: 0.62, alpha: 1)); dCtx.fill(browser)
    dCtx.setFillColor(CGColor(gray: 0.22, alpha: 1)); dCtx.fill(CGRect(x: 0, y: 0, width: 1200, height: 80))
    dCtx.setFillColor(white); dCtx.fill(drawer)
    dCtx.setFillColor(line)
    for y in [190, 640] { dCtx.fill(CGRect(x: drawer.minX, y: CGFloat(y), width: drawer.width, height: 1)) }
    dCtx.setFillColor(CGColor(srgbRed: 1.0, green: 0.96, blue: 0.96, alpha: 1)); dCtx.fill(innerCard)
    dCtx.setStrokeColor(CGColor(srgbRed: 0.94, green: 0.72, blue: 0.72, alpha: 1)); dCtx.setLineWidth(1)
    dCtx.stroke(innerCard.insetBy(dx: 0.5, dy: 0.5))
    dCtx.setFillColor(CGColor(gray: 0.2, alpha: 1))
    for i in 0..<18 { dCtx.fill(CGRect(x: 720 + i * 22, y: 120, width: 10, height: 14)) }
    let dSampler = PixelSampler(cgImage: dCtx.makeImage()!)

    let drawerGap = CGPoint(x: 940, y: 245)
    let drawerPanels = VisualDetector.enclosingPanels(at: drawerGap, within: browser, sampler: dSampler, scale: 1)
    check(drawerPanels.contains { abs($0.minX - drawer.minX) <= 2 && abs($0.minY - drawer.minY) <= 2 && abs($0.width - drawer.width) <= 2 && abs($0.height - drawer.height) <= 2 },
          "右侧宽抽屉（高宽比 < 1.32）在留白处应被完整识别，实际 \(drawerPanels)")
    let inCardPt = CGPoint(x: 940, y: 430)
    let nestedPanels = VisualDetector.enclosingPanels(at: inCardPt, within: browser, sampler: dSampler, scale: 1)
    check(nestedPanels.count >= 2 && nestedPanels.last.map { abs($0.minX - drawer.minX) <= 2 && abs($0.minY - drawer.minY) <= 2 } == true,
          "光标在抽屉内大卡片中时，外层整块抽屉也应保留在层级栈中，实际 \(nestedPanels)")

    // 居中横向弹窗（700 × 420，高宽比 0.60）
    let modal = CGRect(x: 250, y: 140, width: 700, height: 420)
    let mCtx = CGContext(data: nil, width: 1200, height: 700, bitsPerComponent: 8, bytesPerRow: 4800,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    mCtx.translateBy(x: 0, y: 700); mCtx.scaleBy(x: 1, y: -1)
    mCtx.setFillColor(CGColor(gray: 0.52, alpha: 1)); mCtx.fill(browser)
    mCtx.setFillColor(white); mCtx.fill(modal)
    let mPanels = VisualDetector.enclosingPanels(at: CGPoint(x: 600, y: 350), within: browser, sampler: PixelSampler(cgImage: mCtx.makeImage()!), scale: 1)
    check(mPanels.first.map { abs($0.minX - modal.minX) <= 2 && abs($0.minY - modal.minY) <= 2 && abs($0.width - modal.width) <= 2 && abs($0.height - modal.height) <= 2 } == true,
          "居中横向弹窗（高宽比 0.60）应被完整识别，实际 \(mPanels)")
}
