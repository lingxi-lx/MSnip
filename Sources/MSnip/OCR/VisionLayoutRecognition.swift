import CoreGraphics
import MSnipCore
import Vision

extension VisionTextExtractor {
    /// 只扫描结构明确、主识别漏掉的格。按整张请求限制 Vision 次数与墙钟时间预算（防复杂表格把单次识字拖成多秒卡顿）。
    static func recoveringTableCells(in image: CGImage, observations: [OCRLineObservation]) -> [OCRLineObservation] {
        let size = CGSize(width: image.width, height: image.height)
        guard let layout = OCRTableLayout(observations: observations, imageSize: size), !layout.missingCellRects.isEmpty else { return observations }
        let sampler = PixelSampler(cgImage: image)
        let deadline = ProcessInfo.processInfo.systemUptime + 3.5
        var result = observations, attempts = 0
        for rect in layout.missingCellRects {
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
            guard OCRTableLayout.containsInk(in: rect, sampler: sampler), let cell = image.cropping(to: rect) else { continue }
            if attempts >= 8 { break }
            attempts += 1
            autoreleasepool {
                let prepared = OCRImagePreprocessor.prepare(cell)
                let req = makeAccurateTextRequest(exactCodeMode: true, imageHeight: prepared.cgImage.height)
                try? VNImageRequestHandler(cgImage: prepared.cgImage).perform([req])
                guard let items = req.results, items.count == 1, let item = items.first,
                      let best = item.topCandidates(1).first, best.confidence >= 0.5 else { return }
                let text = OCRTextFormatter.sanitizeLine(best.string)
                guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return }
                let b = prepared.mapBoxBack(item.boundingBox)
                let box = CGRect(x: (rect.minX + b.minX * rect.width) / size.width,
                                 y: (size.height - rect.maxY + b.minY * rect.height) / size.height,
                                 width: b.width * rect.width / size.width, height: b.height * rect.height / size.height)
                result.append(OCRLineObservation(box: box, text: text))
            }
        }
        return result
    }

    /// 公式专用，始终在与普通识字相同的 worker / 进程内回退路径执行。
    static func recognizeInlineFormula(in image: CGImage) -> OCRLineObservation? {
        guard let layout = OCRFormulaLayout(image: image), let stemImage = layout.stemImage(from: image) else { return nil }
        var digits: [String] = []
        for mark in layout.scripts {
            let value: String? = autoreleasepool {
                guard let glyph = layout.isolatedGlyph(mark.rect, from: image),
                      let accurate = isolatedText(glyph, level: .accurate), (1...4).contains(accurate.count),
                      accurate.allSatisfy({ $0.isASCII && $0.isNumber }),
                      isolatedText(glyph, level: .fast) == accurate else { return nil }
                return accurate
            }
            guard let value else { return nil }
            digits.append(value)
        }
        let (observations, _) = recognizeSingleImage(stemImage, exactCodeMode: true, detectBarcodes: false)
        var body = OCRTextFormatter.format(observations, mode: .preserveLines)
        if body.isEmpty, layout.stems.count == 1, let glyph = layout.isolatedGlyph(layout.stems[0], from: image) {
            // 单个 x 常被整行检测略过。保留多语识别给出的大写；无候选时试字符级识别。
            body = isolatedText(glyph, level: .accurate, multilingual: true) ?? isolatedText(glyph, level: .fast) ?? ""
        }
        // 普通多语识别可能把 y 的下伸笔画多读成标点。数学行再用拉丁模型核对一次槽数。
        if !fits(body, layout: layout), layout.stems.count > 1 {
            body = isolatedText(OCRImagePreprocessor.prepare(stemImage).cgImage, level: .accurate) ?? ""
        }
        guard fits(body, layout: layout) else { return nil }
        let recognized = Array(body.filter { !$0.isWhitespace })
        var chars = recognized
        for mark in layout.scripts where layout.hasLowercaseReference(at: mark.baseIndex, in: recognized) {
            let index = mark.baseIndex
            guard let glyph = layout.isolatedGlyph(layout.stems[index], from: image),
                  let local = isolatedText(glyph, level: .fast), local == chars[index].lowercased(), let letter = local.first else { continue }
            chars[index] = letter
        }
        guard let text = layout.applying(digits: digits, to: String(chars)) else { return nil }
        let bounds = (layout.stems + layout.scripts.map(\.rect)).reduce(CGRect.null) { $0.union($1) }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let box = CGRect(x: bounds.minX / w, y: 1 - bounds.maxY / h, width: bounds.width / w, height: bounds.height / h)
        return OCRLineObservation(box: box, text: text)
    }

    private static func fits(_ body: String, layout: OCRFormulaLayout) -> Bool {
        !body.contains(where: \.isNewline) && body.filter { !$0.isWhitespace }.count == layout.stems.count
    }

    private static func isolatedText(_ image: CGImage, level: VNRequestTextRecognitionLevel, multilingual: Bool = false) -> String? {
        let req = makeAccurateTextRequest(exactCodeMode: true)
        req.recognitionLevel = level
        if !multilingual { req.automaticallyDetectsLanguage = false; req.recognitionLanguages = ["en-US"] }
        try? VNImageRequestHandler(cgImage: image).perform([req])
        guard let results = req.results, results.count == 1 else { return nil }
        return results[0].topCandidates(1).first?.string
    }
}
