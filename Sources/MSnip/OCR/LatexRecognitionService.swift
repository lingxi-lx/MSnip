import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MSnipCore
import UniformTypeIdentifiers

/// LaTeX 数学公式识别结果
struct LatexRecognitionOutcome: Sendable {
    let rawLatex: String
    let providerName: String
    let elapsedMs: Int
    let usedOfflineFallback: Bool
    let notice: String?
}

/// 纯原生多引擎 LaTeX 数学公式识别服务：
/// 支持多模态视觉大模型（OpenAI / Claude / Gemini / 通义 Qwen-VL / 智谱 GLM-4V / Ollama）、SimpleTex、Mathpix 及 Apple Vision 离线兜底。
enum LatexRecognitionService {
    enum LatexError: LocalizedError {
        case imageEncodeFailed
        case missingCredentials(String)
        case invalidEndpoint(String)
        case httpError(Int, String)
        case emptyResult

        var errorDescription: String? {
            switch self {
            case .imageEncodeFailed:         return L("公式截图编码失败")
            case .missingCredentials(let m): return m
            case .invalidEndpoint(let ep):   return L("无效的公式识别接口地址：%@", ep)
            case .httpError(let c, let m):   return L("识别请求失败 (HTTP %@)：%@", c, m)
            case .emptyResult:               return L("未识别到有效的数学公式")
            }
        }
    }

    private static let visionSystemPrompt = """
    You are an expert mathematical formula OCR engine (like Mathpix/SimpleTex). Convert the mathematical formula(s) in the image into accurate, clean LaTeX code.
    Rules:
    - Output ONLY the pure LaTeX code itself. Do NOT wrap in markdown code fences (```), do NOT add explanations or comments, and do NOT include outer $$ or \\[ \\] delimiters unless the image contains multiple separate equations (in which case use \\begin{aligned} ... \\end{aligned}).
    - Preserve fractions (\\frac), integrals, sums, limits, matrices, subscripts/superscripts, and Greek letters with exact mathematical fidelity.
    """

    @MainActor
    static func availableVisionLLMProfiles() -> [TranslationProviderProfile] {
        VisionLLMOCRService.availableVisionLLMProfiles()
    }

    static func recognize(
        image: CGImage,
        config: LatexRecognitionConfig,
        activeProfileID: UUID? = nil,
        visionProfiles: [TranslationProviderProfile]
    ) async throws -> LatexRecognitionOutcome {
        do {
            return try await performRecognize(image: image, config: config, activeProfileID: activeProfileID, visionProfiles: visionProfiles)
        } catch {
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                MSnipLog.warning(.latex, "LaTeX engine=\(config.engineKind.rawValue) failed", error: error)
            }
            throw error
        }
    }

    private static func performRecognize(
        image: CGImage,
        config: LatexRecognitionConfig,
        activeProfileID: UUID?,
        visionProfiles: [TranslationProviderProfile]
    ) async throws -> LatexRecognitionOutcome {
        let t0 = CFAbsoluteTimeGetCurrent()

        switch config.engineKind {
        case .simpleTex, .mathpix:
            guard let prepared = try prepareCloudLatexRequest(image: image, config: config) else {
                let notice = config.engineKind == .simpleTex
                    ? L("尚未填写 SimpleTex Token，已自动使用本地离线基础识别（点击「设置」填入免费 Token）")
                    : L("尚未填写 Mathpix App ID / Key，已自动使用本地离线基础识别")
                return await offlineFallback(image: image, t0: t0, notice: notice)
            }
            let (data, resp) = try await CloudRequestHelper.session.data(for: prepared.request)
            let raw = config.engineKind == .simpleTex
                ? try parseSimpleTexResponse(data: data, resp: resp)
                : try parseMathpixResponse(data: data, resp: resp)
            return try makeOutcome(raw: raw, provider: prepared.provider, t0: t0)

        case .autoVisionLLM:
            guard let profile = OCRRecognitionConfig.resolveVisionProfile(
                preferredID: config.visionProfileID,
                activeID: activeProfileID,
                profiles: visionProfiles
            ) else {
                return await offlineFallback(image: image, t0: t0, notice: L("尚未配置视觉大模型或 SimpleTex，当前为离线基础识别（前往「设置 → 识字与翻译」配置）"))
            }
            guard let imgPayload = VisionLLMOCRService.encodeForUpload(image: image, maxLongSide: 1600, maxBytes: 2_800_000) else { throw LatexError.imageEncodeFailed }
            let raw = try await VisionLLMOCRService.callMultimodalVisionLLM(
                imageData: imgPayload.data,
                mimeType: imgPayload.mimeType,
                systemPrompt: visionSystemPrompt,
                userPrompt: "Transcribe the formula in this image into pure LaTeX:",
                profile: profile,
                modelOverride: config.visionModelOverride,
                maxTokens: 2048
            )
            let modelTag = config.visionModelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = modelTag.isEmpty ? profile.displayName : "\(profile.displayName) · \(modelTag)"
            return try makeOutcome(raw: raw, provider: label, t0: t0)

        case .offlineBasic:
            return await offlineFallback(image: image, t0: t0, notice: L("离线基础模式仅支持行内符号，复杂分式/矩阵建议切至 SimpleTex 或视觉大模型"))
        }
    }

    private static func prepareCloudLatexRequest(
        image: CGImage,
        config: LatexRecognitionConfig
    ) throws -> (request: URLRequest, provider: String)? {
        if config.engineKind == .simpleTex {
            let token = config.simpleTexToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return nil }
            guard let imgPayload = VisionLLMOCRService.encodeForUpload(image: image, maxLongSide: 1600, maxBytes: 2_800_000) else { throw LatexError.imageEncodeFailed }
            return (try buildSimpleTexRequest(payload: imgPayload, token: token), "SimpleTex")
        }
        let appID = config.mathpixAppID.trimmingCharacters(in: .whitespacesAndNewlines)
        let appKey = config.mathpixAppKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appID.isEmpty, !appKey.isEmpty else { return nil }
        guard let imgPayload = VisionLLMOCRService.encodeForUpload(image: image, maxLongSide: 1600, maxBytes: 2_800_000) else { throw LatexError.imageEncodeFailed }
        return (try buildMathpixRequest(payload: imgPayload, appID: appID, appKey: appKey), "Mathpix")
    }

    private static func makeOutcome(raw: String, provider: String, t0: CFAbsoluteTime) throws -> LatexRecognitionOutcome {
        let clean = LatexPostProcessor.stripFencesAndDelimiters(raw)
        guard !clean.isEmpty else { throw LatexError.emptyResult }
        let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000).rounded()))
        return LatexRecognitionOutcome(rawLatex: clean, providerName: provider, elapsedMs: ms, usedOfflineFallback: false, notice: nil)
    }

    private static func offlineFallback(image: CGImage, t0: CFAbsoluteTime, notice: String) async -> LatexRecognitionOutcome {
        let result = await VisionWorkerClient.shared.request(op: .formula, image: image)
        let latex = LatexPostProcessor.heuristicUnicodeToLatex(OCRTextFormatter.format(result.observations, mode: .preserveLines))
        let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000).rounded()))
        return LatexRecognitionOutcome(rawLatex: latex, providerName: L("Apple Vision 离线基础"), elapsedMs: ms, usedOfflineFallback: true, notice: notice)
    }

    // MARK: - SimpleTex & Mathpix Dedicated Formula APIs（同步构包/解析，避免重复异步协程状态机）

    private static func buildSimpleTexRequest(payload: EncodedUploadImage, token: String) throws -> URLRequest {
        guard let url = URL(string: "https://server.simpletex.cn/api/latex_ocr") else {
            throw LatexError.invalidEndpoint("SimpleTex")
        }
        let boundary = "MSnip-\(UUID().uuidString)"
        var body = Data()
        let head = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"formula.\(payload.fileExtension)\"\r\nContent-Type: \(payload.mimeType)\r\n\r\n"
        if let d = head.data(using: .utf8) { body.append(d) }
        body.append(payload.data)
        if let d = "\r\n--\(boundary)--\r\n".data(using: .utf8) { body.append(d) }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "token")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return req
    }

    private static func parseSimpleTexResponse(data: Data, resp: URLResponse) throws -> String {
        try validateHTTP(resp, data: data)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LatexError.emptyResult }
        if let res = obj["res"] as? [String: Any], let latex = res["latex"] as? String, !latex.isEmpty { return latex }
        let errMsg = (obj["err_info"] as? [String: Any])?["err_msg"] as? String ?? (obj["msg"] as? String ?? L("SimpleTex 识别返回为空"))
        throw LatexError.httpError(200, errMsg)
    }

    private static func buildMathpixRequest(payload: EncodedUploadImage, appID: String, appKey: String) throws -> URLRequest {
        guard let url = URL(string: "https://api.mathpix.com/v3/text") else {
            throw LatexError.invalidEndpoint("Mathpix")
        }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(appID, forHTTPHeaderField: "app_id")
        req.setValue(appKey, forHTTPHeaderField: "app_key")
        let body: [String: Any] = [
            "src": "data:\(payload.mimeType);base64,\(payload.data.base64EncodedString())",
            "formats": ["latex_styled", "text"]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private static func parseMathpixResponse(data: Data, resp: URLResponse) throws -> String {
        try validateHTTP(resp, data: data)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LatexError.emptyResult }
        if let styled = obj["latex_styled"] as? String, !styled.isEmpty { return styled }
        if let txt = obj["text"] as? String, !txt.isEmpty { return txt }
        throw LatexError.httpError(200, obj["error"] as? String ?? L("Mathpix 未返回公式"))
    }

    private static func validateHTTP(_ resp: URLResponse, data: Data) throws {
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let txt = LLMProtocolHelpers.utf8Snippet(data, maxBytes: 300)
            throw LatexError.httpError(http.statusCode, txt)
        }
    }
}
