import CoreGraphics
import Foundation
import MSnipCore

/// 原位翻译底色块：译文放不下时向右、再向下扩进空白处，不压住其他段落和内容
func testTranslationPatchLayout() {
    let bounds = CGRect(x: 0, y: 0, width: 600, height: 300)
    let source = CGRect(x: 20, y: 20, width: 100, height: 60)
    // 假定译文总面积 9000：宽度为 w 时需要 9000 / w 高（宽 150 时正好 60 高）
    let need: (CGFloat) -> CGFloat = { 9000 / $0 }
    let allBlank: (CGRect) -> Bool = { _ in true }

    check(TranslationPatchLayout.grow(source, within: bounds, avoiding: [], step: 4, isBlank: allBlank, heightNeeded: { _ in 50 }) == source,
          "原文框里放得下时底色块不变")

    let wide = TranslationPatchLayout.grow(source, within: bounds, avoiding: [], step: 4, isBlank: allBlank, heightNeeded: need)
    check(wide.minX == 20 && wide.minY == 20 && wide.height == 60 && abs(wide.width - 150) <= 1,
          "右边空白时应只向右扩到刚好放下（约 150 宽），高度不变，而不是铺满整个选区：\(wide)")

    // 右边 x=100…200 有一张图（非底色）：向右只能扩到图前并留出间距，剩下的向下扩
    let picture = CGRect(x: 140, y: 0, width: 60, height: 100)
    let notOverPicture: (CGRect) -> Bool = { !$0.intersects(picture) }
    let down = TranslationPatchLayout.grow(source, within: bounds, avoiding: [], step: 4, isBlank: notOverPicture, heightNeeded: need)
    check(down.maxX <= picture.minX - 2 && down.maxX > source.maxX, "向右扩时不能压住旁边的图片，并留出间距：\(down)")
    check(down.height > source.height && abs(down.height - need(down.width)) <= 4, "右边不够时应向下扩到放得下：\(down)")

    // 右边紧挨着另一个段落：不能压住它
    let neighbor = CGRect(x: 124, y: 20, width: 200, height: 60)
    let blocked = TranslationPatchLayout.grow(source, within: bounds, avoiding: [neighbor], step: 4, isBlank: allBlank, heightNeeded: need)
    check(!blocked.intersects(neighbor.insetBy(dx: 1, dy: 1)), "不能压住相邻段落的底色块：\(blocked)")
    check(blocked.width == source.width && blocked.height > source.height, "右边没空间时只向下扩：\(blocked)")

    // 四周都不是空白：保持原样，交给字号缩放兜底
    let nothing = TranslationPatchLayout.grow(source, within: bounds, avoiding: [], step: 4, isBlank: { _ in false }, heightNeeded: need)
    check(nothing == source, "四周都有内容时底色块不变：\(nothing)")

    // 不超出选区
    let tight = CGRect(x: 0, y: 0, width: 130, height: 90)
    let clipped = TranslationPatchLayout.grow(source, within: tight, avoiding: [], step: 4, isBlank: allBlank, heightNeeded: need)
    check(tight.contains(clipped), "扩展后不能超出选区：\(clipped)")

    // 靠右下角导致右+下空间不足时，向左/向上借用纯底色空白处
    let cornerBounds = CGRect(x: 0, y: 0, width: 220, height: 140)
    let cornerSrc = CGRect(x: 110, y: 76, width: 100, height: 60)
    let cornerGrown = TranslationPatchLayout.grow(cornerSrc, within: cornerBounds, avoiding: [], step: 4, isBlank: allBlank, heightNeeded: need)
    check(cornerGrown.minX < cornerSrc.minX && cornerBounds.contains(cornerGrown), "右下角放不下时应向左借用纯底色空白：\(cornerGrown)")

    // 单段宽敞选区：向四周空白舒展但不覆盖旁边非底色图片
    let sidePic = CGRect(x: 0, y: 0, width: 40, height: 300)
    let expanded = TranslationPatchLayout.expandIntoBlankCanvas(
        CGRect(x: 120, y: 100, width: 140, height: 40),
        within: bounds,
        step: 4,
        isBlank: { !$0.intersects(sidePic) }
    )
    check(expanded.minX >= sidePic.maxX + 2 && expanded.maxX >= bounds.maxX - 4 && expanded.height > 180,
          "单段舒展应充分利用选区空白并避开非底色图片：\(expanded)")

    // 自适应字号：宽敞框允许大幅放大、极矮小框不再被二次折扣压死且内边距自动收紧
    let roomyRange = TranslationPatchLayout.adaptiveFontRange(boxSize: CGSize(width: 800, height: 240), baseLineHeight: 28, scale: 2.0, isSingleBlock: true)
    check(roomyRange.maxPt >= 80 && roomyRange.minPt == 12.0, "单段宽敞框应允许放大阅读且保留 6pt 下限：\(roomyRange)")
    let tinyRange = TranslationPatchLayout.adaptiveFontRange(boxSize: CGSize(width: 148, height: 27), baseLineHeight: 24, scale: 2.0, isSingleBlock: true)
    check(tinyRange.maxPt == 27, "极矮单行框上限应直接等于真实文本框高度而非再打七折：\(tinyRange)")
    let tinyInsets = TranslationPatchLayout.adaptiveTextInsets(for: CGSize(width: 154, height: 29), scale: 2.0, isSingleBlock: true)
    let roomyInsets = TranslationPatchLayout.adaptiveTextInsets(for: CGSize(width: 600, height: 200), scale: 2.0, isSingleBlock: true)
    check(tinyInsets.dy < roomyInsets.dy && tinyInsets.dx < roomyInsets.dx, "小框内边距应比大框更紧凑以把空间留给字形")
    let multiRange = TranslationPatchLayout.adaptiveFontRange(boxSize: CGSize(width: 400, height: 160), baseLineHeight: 26, scale: 2.0, isSingleBlock: false)
    check(multiRange.maxPt > 26 * 0.82 && multiRange.maxPt < roomyRange.maxPt, "多段页面允许适度放大但保持段落协调：\(multiRange)")
    // 1x 终端多段页面：14px 原始行高在空旷底栏里也不应暴涨成 24pt 巨字
    let multi1x = TranslationPatchLayout.adaptiveFontRange(boxSize: CGSize(width: 500, height: 100), baseLineHeight: 14, scale: 1.0, isSingleBlock: false)
    check(multi1x.maxPt <= 14.0 && multi1x.preferredPt <= 12.5, "1x 多段页面应严格锚定原始字号，不得暴涨：\(multi1x)")

    // 紧邻竖向互叠的原文底色块应按原始框中缝切开并留出清晰间隙
    let rawA = CGRect(x: 10, y: 100, width: 300, height: 14)
    let rawB = CGRect(x: 10, y: 116, width: 300, height: 14)
    let padA = rawA.insetBy(dx: -4, dy: -4) // y: 96..118
    let padB = rawB.insetBy(dx: -4, dy: -4) // y: 112..134（重叠 6px）
    let resolved = TranslationPatchLayout.resolveVerticalOverlaps([padA, padB], rawBoxes: [rawA, rawB], gap: 1.0)
    check(resolved.count == 2 && resolved[0].maxY <= resolved[1].minY - 0.9,
          "紧邻行底色块切分后不应再上下互叠：\(resolved)")

    let solved = TranslationPatchLayout.bestFittingFontSize(minPt: 12, maxPt: 52, fits: { $0 <= 33.4 })
    check(abs(solved - 33.4) < 0.25, "二分字号应精确逼近最大可容纳字号：\(solved)")
    let tightSp = TranslationPatchLayout.adaptiveLineSpacing(pointSize: 14, baseLineHeight: 32, scale: 2.0)
    let airySp = TranslationPatchLayout.adaptiveLineSpacing(pointSize: 32, baseLineHeight: 32, scale: 2.0)
    check(tightSp / 14 < airySp / 32, "字号被迫缩小时行距比例应同步收紧把空间留给字形")
}
