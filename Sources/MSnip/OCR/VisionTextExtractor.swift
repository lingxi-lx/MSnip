import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MSnipCore
import Vision
import VisionKit

/// 离线识别结构化输出（含多语种文本、二维码/条码载荷、表格结构、双模式排版文本及可复用的系统实况分析句柄）
final class OCRRecognitionOutput: @unchecked Sendable {
    let qrPayloads: [String]
    let preservedText: String
    let mergedText: String
    let tableResult: OCRTableResult?
    let liveAnalysisObject: AnyObject?

    init(qrPayloads: [String], preservedText: String, mergedText: String, tableResult: OCRTableResult?, liveAnalysisObject: AnyObject?) {
        self.qrPayloads = qrPayloads; self.preservedText = preservedText; self.mergedText = mergedText
        self.tableResult = tableResult; self.liveAnalysisObject = liveAnalysisObject
    }

    var isEmpty: Bool {
        preservedText.isEmpty && qrPayloads.isEmpty
    }

    func formattedText(for mode: OCRLayoutMode) -> String {
        switch mode {
        case .preserveLines:   return preservedText
        case .mergeParagraphs: return mergedText
        }
    }

    var initialClipboardText: String {
        if !preservedText.isEmpty { return preservedText }
        return qrPayloads.joined(separator: "\n")
    }
}

@MainActor
enum SharedLiveAnalyzer {
    private static var cached: ImageAnalyzer?
    private static var inFlightCount: Int = 0
    private static var releaseWork: DispatchWorkItem?

    /// 按需懒加载并在闲置 25s 后自动释放 VisionKit / Neural Engine 神经缓冲（省去 ~80–120 MB 常驻脏内存）
    static var instance: ImageAnalyzer {
        let inst = cached ?? { let a = ImageAnalyzer(); cached = a; return a }()
        scheduleIdleRelease()
        return inst
    }

    static func analyze(_ image: CGImage, configuration: ImageAnalyzer.Configuration) async throws -> ImageAnalysis {
        inFlightCount += 1
        releaseWork?.cancel()
        defer {
            inFlightCount = max(0, inFlightCount - 1)
            if inFlightCount == 0 { scheduleIdleRelease() }
        }
        return try await instance.analyze(image, orientation: .up, configuration: configuration)
    }

    private static func scheduleIdleRelease() {
        releaseWork?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                if inFlightCount == 0 { cached = nil }
            }
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 25.0, execute: work)
    }
}

/// 高精度离线文字与二维码双管线并行提取引擎：
/// 1. 文本主干：对 @1x / 小图执行自适应 1.5×~2.5× 超分放大、同色安全留白与 SIMD 温和锐化，再调用
///    `VNRecognizeTextRequest`（锁定 `Revision3` + `.accurate` + 自动语种检测），配合空间重排与双栏/缩进还原；
/// 2. 实况图层：并发运行 `VisionKit.ImageAnalyzer` 驱动左侧原图划词交互，同时作为特殊艺术字兜底。
enum VisionTextExtractor {
    private static let ocrLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

    @MainActor
    static func recognizeAsync(
        from cgImage: CGImage,
        exactCodeMode: Bool = false,
        completion: @escaping @MainActor (OCRRecognitionOutput) -> Void
    ) {
        Task { @MainActor in
            async let visionResult = performAccurateVisionOCR(cgImage: cgImage, exactCodeMode: exactCodeMode)
            async let liveResult: AnyObject? = analyzeLiveTextOverlay(cgImage: cgImage)

            let (observations, qrList) = await visionResult
            let liveObj = await liveResult

            var preserved = OCRTextFormatter.format(observations, mode: .preserveLines)
            var merged = OCRTextFormatter.format(observations, mode: .mergeParagraphs)
            let table = OCRTableFormatter.extractTable(from: observations, imageSize: CGSize(width: cgImage.width, height: cgImage.height))

            // 若精确 Vision 未检出（如极度艺术字/竖排海报），回退使用 VisionKit transcript 兜底
            if preserved.isEmpty, let analysis = liveObj as? ImageAnalysis {
                let fallback = OCRTextFormatter.sanitizeLine(analysis.transcript)
                if !fallback.isEmpty {
                    preserved = fallback
                    merged = OCRTextFormatter.mergeTranscriptLines(fallback)
                }
            }

            completion(OCRRecognitionOutput(
                qrPayloads: qrList,
                preservedText: preserved,
                mergedText: merged,
                tableResult: table,
                liveAnalysisObject: liveObj
            ))
        }
    }

    /// 轻量后台二维码/条形码快速扫描（返回归一化位置框与类型，优先走独立 Vision 子进程，主进程零神经网络内存驻留）
    static func detectBarcodeItemsOffMain(cgImage: CGImage) async -> [DetectedBarcode] {
        let resp = await VisionWorkerClient.shared.request(op: .barcodes, image: cgImage)
        if !resp.barcodeItems.isEmpty { return resp.barcodeItems }
        return resp.barcodes.map { DetectedBarcode(payload: $0) }
    }

    /// 轻量后台二维码/条形码快速扫描（仅载荷字符串，兼容既有调用方）
    static func detectBarcodesOffMain(cgImage: CGImage) async -> [String] {
        (await detectBarcodeItemsOffMain(cgImage: cgImage)).map(\.payload)
    }

    /// 离线扫描选区中的隐私敏感子串（API Key / 邮箱 / 手机号 / 身份证 / IP / 银行卡），返回精确局部归一化边界框（左下角 `0..1`）。
    /// 识字偶尔会整行漏掉（如已经很清晰的 2x 截图再放大锐化后）或把 @ 认成 0：增强图与原图各识别一遍，结果取并集；
    /// 同一个邮箱只要有一处认对，图里其他被认错的写法也一并遮住
    static func detectSensitiveBoxesOffMain(cgImage: CGImage) async -> [CGRect] {
        (await VisionWorkerClient.shared.request(op: .sensitiveBoxes, image: cgImage)).sensitiveBoxes
    }

    /// 提取段落级聚合块（归一化左下角坐标系 `0..1`），供页内段落原位翻译渲染
    static func recognizeParagraphsOffMain(cgImage: CGImage) async -> [OCRParagraphBlock] {
        let (observations, _) = await performAccurateVisionOCR(cgImage: cgImage, exactCodeMode: false, detectBarcodes: false)
        return OCRParagraphGrouper.group(observations)
    }

    private static let supportedBarcodes: [VNBarcodeSymbology] = [
        .qr, .ean13, .ean8, .code128, .code39, .upce, .aztec, .pdf417, .dataMatrix
    ]

    /// 提取带精确归一化边界框 (`0..1` 左下角原点) 的视觉合并行，供页内原位覆盖翻译渲染
    static func recognizeVisualLinesOffMain(cgImage: CGImage) async -> [OCRLineObservation] {
        let (observations, _) = await performAccurateVisionOCR(cgImage: cgImage, exactCodeMode: false, detectBarcodes: false)
        let grouped = OCRTextFormatter.groupIntoVisualRows(observations)
        return grouped.map { segs in
            var txt = ""
            for (i, seg) in segs.enumerated() {
                txt += (i == 0) ? seg.text : (OCRTextFormatter.smartInlineJoiner(left: txt, right: seg.text) + seg.text)
            }
            let minX = segs.map(\.box.minX).min() ?? 0
            let maxX = segs.map(\.box.maxX).max() ?? 1
            let minY = segs.map(\.box.minY).min() ?? 0
            let maxY = segs.map(\.box.maxY).max() ?? 0
            return OCRLineObservation(
                box: CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY)),
                text: txt
            )
        }
    }

    /// 仅跑纯 Vision 文字 + 二维码管线（不启动 80–120 MB 的 VisionKit Live Text 引擎，供静默识字 / 公式离线回退 / 测试连接使用）
    static func recognizeTextOnlyOffMain(cgImage: CGImage, exactCodeMode: Bool = false) async -> OCRRecognitionOutput {
        let (observations, qrList) = await performAccurateVisionOCR(cgImage: cgImage, exactCodeMode: exactCodeMode)
        let preserved = OCRTextFormatter.format(observations, mode: .preserveLines)
        let merged = OCRTextFormatter.format(observations, mode: .mergeParagraphs)
        let table = OCRTableFormatter.extractTable(from: observations, imageSize: CGSize(width: cgImage.width, height: cgImage.height))
        return OCRRecognitionOutput(qrPayloads: qrList, preservedText: preserved, mergedText: merged, tableResult: table, liveAnalysisObject: nil)
    }

    // MARK: - Live Text & Vision Pipelines

    @MainActor
    static func analyzeLiveTextOverlay(cgImage: CGImage) async -> AnyObject? {
        guard ImageAnalyzer.isSupported else { return nil }
        var cfg = ImageAnalyzer.Configuration([.text, .machineReadableCode])
        cfg.locales = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]
        return (try? await SharedLiveAnalyzer.analyze(cgImage, configuration: cfg)) as AnyObject?
    }

    private static func performAccurateVisionOCR(
        cgImage: CGImage,
        exactCodeMode: Bool,
        detectBarcodes: Bool = true
    ) async -> ([OCRLineObservation], [String]) {
        let resp = await VisionWorkerClient.shared.request(
            op: .ocr,
            image: cgImage,
            exactCodeMode: exactCodeMode,
            detectBarcodes: detectBarcodes
        )
        return (resp.observations, resp.barcodes)
    }

    /// 进程内实际 Vision 统一执行入口（由 `--vision-worker` 子进程直接调用，亦作为子进程不可用时的透明回退）
    static func runInProcess(
        op: VisionWorkerOp,
        cgImage: CGImage,
        exactCodeMode: Bool = false,
        detectBarcodes: Bool = false
    ) -> VisionWorkerResponse {
        switch op {
        case .ocr:
            let (obs, codes) = runAccurateVisionOCRInProcess(cgImage: cgImage, exactCodeMode: exactCodeMode, detectBarcodes: detectBarcodes)
            let repaired = recoveringTableCells(in: cgImage, observations: obs)
            return VisionWorkerResponse(observations: repaired, barcodes: codes)
        case .formula:
            if let line = recognizeInlineFormula(in: cgImage) {
                return VisionWorkerResponse(observations: [line])
            }
            let (obs, _) = runAccurateVisionOCRInProcess(cgImage: cgImage, exactCodeMode: false, detectBarcodes: false)
            return VisionWorkerResponse(observations: obs)
        case .barcodes:
            return VisionWorkerResponse(barcodeItems: runDetectBarcodesInProcess(cgImage: cgImage))
        case .sensitiveBoxes:
            return VisionWorkerResponse(sensitiveBoxes: runDetectSensitiveBoxesInProcess(cgImage: cgImage))
        }
    }

    private static func runDetectBarcodesInProcess(cgImage: CGImage) -> [DetectedBarcode] {
        let req = VNDetectBarcodesRequest()
        req.symbologies = supportedBarcodes
        try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([req])
        let rawItems: [DetectedBarcode] = (req.results ?? []).compactMap { item in
            guard let s = item.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !s.isEmpty else { return nil }
            return DetectedBarcode(
                payload: s,
                box: item.boundingBox,
                isQRCode: item.symbology == .qr
            )
        }
        return DetectedBarcode.deduplicated(rawItems)
    }

    private static func runDetectSensitiveBoxesInProcess(cgImage: CGImage) -> [CGRect] {
        let prepared = OCRImagePreprocessor.prepare(cgImage)
        var lines: [(item: VNRecognizedTextObservation, text: VNRecognizedText, enhanced: Bool)] = []
        for enhanced in [true, false] {
            let textReq = makeAccurateTextRequest(exactCodeMode: true)
            try? VNImageRequestHandler(cgImage: enhanced ? prepared.cgImage : cgImage, options: [:]).perform([textReq])
            for item in textReq.results ?? [] {
                if let best = item.topCandidates(1).first { lines.append((item, best, enhanced)) }
            }
        }
        let hits = lines.map { SensitiveTextDetector.detect(in: $0.text.string) }
        let cores = SensitiveTextDetector.secretCores(of: hits.flatMap { $0 })

        var boxes: [CGRect] = []
        for (i, line) in lines.enumerated() {
            var ranges = SensitiveTextDetector.echoes(of: cores, in: line.text.string, excluding: hits[i])
            for hit in hits[i] { ranges.append(hit.range) }
            for range in ranges {
                let raw = (try? line.text.boundingBox(for: range))?.boundingBox ?? line.item.boundingBox
                let normBox = line.enhanced ? prepared.mapBoxBack(raw) : raw
                if normBox.width > 0.002 && normBox.height > 0.002 {
                    boxes.append(normBox)
                }
            }
        }
        return SensitiveTextDetector.mergeBoxes(boxes)
    }

    private static func runAccurateVisionOCRInProcess(
        cgImage: CGImage,
        exactCodeMode: Bool,
        detectBarcodes: Bool = true
    ) -> ([OCRLineObservation], [String]) {
        // 超长图分段识别（见 OCRStripPlanner）：整张交给 Vision 会一个字都认不出
        let vertical = cgImage.height >= cgImage.width
        let longLength = vertical ? cgImage.height : cgImage.width
        let strips = OCRStripPlanner.strips(longLength: longLength, crossLength: vertical ? cgImage.width : cgImage.height)
        guard strips.count > 1 else { return recognizeSingleImage(cgImage, exactCodeMode: exactCodeMode, detectBarcodes: detectBarcodes) }
        var observations: [OCRLineObservation] = []
        var codes: [String] = []
        for strip in strips {
            let r = strip.range
            let crop = vertical
                ? CGRect(x: 0, y: r.lowerBound, width: cgImage.width, height: r.count)
                : CGRect(x: r.lowerBound, y: 0, width: r.count, height: cgImage.height)
            guard let piece = cgImage.cropping(to: crop) else { continue }
            let (obs, found) = recognizeSingleImage(piece, exactCodeMode: exactCodeMode, detectBarcodes: detectBarcodes)
            for o in obs {
                let box = OCRStripPlanner.mapBox(o.box, strip: r, longLength: longLength, vertical: vertical)
                guard strip.owned.contains(OCRStripPlanner.centerPosition(of: box, longLength: longLength, vertical: vertical)) else { continue }
                observations.append(OCRLineObservation(box: box, text: o.text))
            }
            for c in found where !codes.contains(c) { codes.append(c) }
        }
        return (observations, codes)
    }

    static func recognizeSingleImage(
        _ cgImage: CGImage,
        exactCodeMode: Bool,
        detectBarcodes: Bool
    ) -> ([OCRLineObservation], [String]) {
        let prepared = OCRImagePreprocessor.prepare(cgImage)
        let textReq = makeAccurateTextRequest(exactCodeMode: exactCodeMode)
        var requests: [VNRequest] = [textReq]
        var barcodeReq: VNDetectBarcodesRequest?
        if detectBarcodes {
            let bReq = VNDetectBarcodesRequest()
            bReq.symbologies = supportedBarcodes
            barcodeReq = bReq
            requests.append(bReq)
        }

        try? VNImageRequestHandler(cgImage: prepared.cgImage, options: [:]).perform(requests)

        var observations: [OCRLineObservation] = []
        for item in textReq.results ?? [] {
            guard let best = item.topCandidates(1).first else { continue }
            let text = OCRTextFormatter.sanitizeLine(best.string)
            guard !text.isEmpty else { continue }
            // 过滤极低置信度单字符随机噪点（防止图片纹理/图标被误识为孤立杂符）
            if text.count == 1 && best.confidence < 0.28 { continue }
            observations.append(OCRLineObservation(box: prepared.mapBoxBack(item.boundingBox), text: text))
        }

        var qrPayloads: [String] = []
        for item in barcodeReq?.results ?? [] {
            if let s = item.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !s.isEmpty, !qrPayloads.contains(s) {
                qrPayloads.append(s)
            }
        }
        return (observations, qrPayloads)
    }

    static func makeAccurateTextRequest(exactCodeMode: Bool) -> VNRecognizeTextRequest {
        let req = VNRecognizeTextRequest()
        req.revision = VNRecognizeTextRequestRevision3
        req.automaticallyDetectsLanguage = true
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = !exactCodeMode
        req.recognitionLanguages = ocrLanguages
        req.minimumTextHeight = 0.0
        return req
    }
}
