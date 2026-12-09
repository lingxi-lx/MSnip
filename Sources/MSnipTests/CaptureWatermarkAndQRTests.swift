import CoreGraphics
import Foundation
import MSnipCore

/// 截图快捷水印配置、自适应明暗采样、所见即所得烘焙与结构化二维码解析单测
func testCaptureWatermarkAndQR() {
    // 1) 快捷水印配置：样式兜底、透明度钳位、文案与日期拼接、Codable 往返
    let fallbackStyle = CaptureWatermarkConfig(preferredStyle: .none, text: "  @xy  ", opacity: 0.02, sizeScale: 0.1, includeDate: false)
    check(fallbackStyle.preferredStyle == .corner, "水印记忆样式不应存为 .none，默认回落角标")
    check(abs(fallbackStyle.opacity - CaptureWatermarkConfig.minOpacity) < 0.001, "过低透明度应钳位至 minOpacity")
    check(abs(fallbackStyle.sizeScale - CaptureWatermarkConfig.minSizeScale) < 0.001, "过小缩放比例应钳位至 minSizeScale")
    check(fallbackStyle.resolvedText() == "@xy", "文案应去除首尾空白")

    let fixedDate = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 7))!
    let withDate = CaptureWatermarkConfig(preferredStyle: .tiled, text: "", opacity: 1.8, sizeScale: 9.0, includeDate: true)
    check(abs(withDate.opacity - 1.0) < 0.001, "过高透明度应钳位至 1.0")
    check(abs(withDate.sizeScale - CaptureWatermarkConfig.maxSizeScale) < 0.001, "过大缩放比例应钳位至 maxSizeScale")
    check(withDate.resolvedText(now: fixedDate) == "MSnip · 2026.12.07", "空文案开启附加日期应拼出 MSnip · yyyy.MM.dd")
    let customDate = CaptureWatermarkConfig(preferredStyle: .corner, text: "内部文档", opacity: 0.65, sizeScale: 1.4, includeDate: true)
    check(customDate.resolvedText(now: fixedDate) == "内部文档 · 2026.12.07", "自定义文案附加日期格式应正确")

    // 1–100 档位与倍率映射：逐档严格递增、全量往返无误差、40 档对应 1.0×，1→100 总比值 ≥ 15×
    check(CaptureWatermarkConfig.sizeLevel(forScale: CaptureWatermarkConfig.defaultSizeScale) == CaptureWatermarkConfig.defaultSizeLevel,
          "默认倍率 1.0 应映射到默认档位 \(CaptureWatermarkConfig.defaultSizeLevel)")
    check(CaptureWatermarkConfig.maxSizeScale / CaptureWatermarkConfig.minSizeScale >= 15.0,
          "水印 1–100 档位应提供充裕的字号缩放比值（≥ 15×）")
    var prevScale: CGFloat = 0
    for lvl in CaptureWatermarkConfig.minSizeLevel...CaptureWatermarkConfig.maxSizeLevel {
        let sc = CaptureWatermarkConfig.sizeScale(forLevel: lvl)
        check(sc > prevScale, "水印档位 \(lvl) 倍率应严格递增")
        check(CaptureWatermarkConfig.sizeLevel(forScale: sc) == lvl, "水印档位 \(lvl) 应支持无损往返")
        prevScale = sc
    }
    var levelConfig = CaptureWatermarkConfig()
    levelConfig.sizeLevel = 100
    check(abs(levelConfig.sizeScale - CaptureWatermarkConfig.maxSizeScale) < 0.0001 && levelConfig.sizeLevel == 100,
          "sizeLevel=100 应精确对应 maxSizeScale")
    levelConfig.sizeLevel = 1
    check(abs(levelConfig.sizeScale - CaptureWatermarkConfig.minSizeScale) < 0.0001 && levelConfig.sizeLevel == 1,
          "sizeLevel=1 应精确对应 minSizeScale")

    if let enc = try? JSONEncoder().encode(customDate),
       let dec = try? JSONDecoder().decode(CaptureWatermarkConfig.self, from: enc) {
        check(dec == customDate, "CaptureWatermarkConfig 应支持 Codable 往返")
    } else {
        check(false, "CaptureWatermarkConfig Codable 编解码失败")
    }
    // 兼容旧配置（无 sizeScale 字段）自动回落 1.0
    let legacyJSON = Data(#"{"preferredStyle":2,"text":"Legacy","opacity":0.8,"includeDate":false}"#.utf8)
    if let legacyDec = try? JSONDecoder().decode(CaptureWatermarkConfig.self, from: legacyJSON) {
        check(legacyDec.preferredStyle == .tiled && legacyDec.text == "Legacy" && abs(legacyDec.sizeScale - 1.0) < 0.001,
              "缺少 sizeScale 的旧配置应平滑回落默认 1.0")
    } else {
        check(false, "旧配置 JSON 解码失败")
    }

    // 2) 明暗采样估算与导出烘焙（有水印会改写像素，关闭水印则保持纯净底图）
    func makeSolidImage(r: CGFloat, g: CGFloat, b: CGFloat, w: Int = 240, h: Int = 160) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    let darkImg = makeSolidImage(r: 0.08, g: 0.10, b: 0.14)
    let lightImg = makeSolidImage(r: 0.96, g: 0.97, b: 0.98)
    let darkSampler = PixelSampler(cgImage: darkImg)
    let lightSampler = PixelSampler(cgImage: lightImg)
    let sel = CGRect(x: 0, y: 0, width: 120, height: 80)

    check(CaptureWatermarkConfig.estimateIsDark(sampler: darkSampler, selection: sel, scale: 2.0), "深色底图应判定为 dark")
    check(!CaptureWatermarkConfig.estimateIsDark(sampler: lightSampler, selection: sel, scale: 2.0), "浅色底图应判定为 light")
    check(CaptureWatermarkConfig.estimateIsDark(image: darkImg) && !CaptureWatermarkConfig.estimateIsDark(image: lightImg),
          "CGImage 直接明暗估算应与 PixelSampler 一致")

    let plainBaked = AnnotationRenderer.bakeExportImage(
        sampler: lightSampler, selection: sel, imageScale: 2.0, annotations: [],
        watermarkText: "MSnip", watermarkStyle: .none
    )
    let cornerBaked = AnnotationRenderer.bakeExportImage(
        sampler: lightSampler, selection: sel, imageScale: 2.0, annotations: [],
        watermarkText: "MSnip", watermarkStyle: .corner, watermarkOpacity: 0.85
    )
    let tiledBaked = AnnotationRenderer.bakeExportImage(
        sampler: lightSampler, selection: sel, imageScale: 2.0, annotations: [],
        watermarkText: "MSnip", watermarkStyle: .tiled, watermarkOpacity: 0.85,
        watermarkSizeScale: CaptureWatermarkConfig.sizeScale(forLevel: 1)
    )
    let tiledLargeBaked = AnnotationRenderer.bakeExportImage(
        sampler: lightSampler, selection: sel, imageScale: 2.0, annotations: [],
        watermarkText: "MSnip", watermarkStyle: .tiled, watermarkOpacity: 0.85,
        watermarkSizeScale: CaptureWatermarkConfig.sizeScale(forLevel: 100)
    )
    check(plainBaked != nil && cornerBaked != nil && tiledBaked != nil && tiledLargeBaked != nil, "水印烘焙应成功生成 CGImage")
    let plainBytes = VisionWorkerCodec.extractRGBA(from: plainBaked!)!.data
    let cornerBytes = VisionWorkerCodec.extractRGBA(from: cornerBaked!)!.data
    let tiledBytes = VisionWorkerCodec.extractRGBA(from: tiledBaked!)!.data
    let tiledLargeBytes = VisionWorkerCodec.extractRGBA(from: tiledLargeBaked!)!.data
    check(cornerBytes != plainBytes, "角标水印导出后应真实写入像素")
    check(tiledBytes != plainBytes && tiledBytes != cornerBytes, "平铺水印导出后应与无水印及角标版本不同")
    check(tiledLargeBytes != tiledBytes, "1 档与 100 档水印渲染尺寸应产生明显视觉差异")

    // 2.5) 水印尺寸自适应：小图清晰、宽窄长图不塌缩、大图克制、扁图 100 档不溢高、平铺中心必有墨迹
    let smallRect = CGRect(x: 0, y: 0, width: 220, height: 140)
    let wideCodeRect = CGRect(x: 0, y: 0, width: 1000, height: 240)
    let tallBarRect = CGRect(x: 0, y: 0, width: 160, height: 700)
    let full1080Rect = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let thinStripRect = CGRect(x: 0, y: 0, width: 400, height: 44)
    let fSmallC = CollageOverlaysRenderer.adaptiveWatermarkFontSize(style: .corner, canvasRect: smallRect)
    let fWideC = CollageOverlaysRenderer.adaptiveWatermarkFontSize(style: .corner, canvasRect: wideCodeRect)
    let fTallC = CollageOverlaysRenderer.adaptiveWatermarkFontSize(style: .corner, canvasRect: tallBarRect)
    let fFullC = CollageOverlaysRenderer.adaptiveWatermarkFontSize(style: .corner, canvasRect: full1080Rect)
    let fThinMaxC = CollageOverlaysRenderer.adaptiveWatermarkFontSize(
        style: .corner, canvasRect: thinStripRect, sizeScale: CaptureWatermarkConfig.maxSizeScale
    )
    check(fSmallC >= 7.5 && fWideC >= 12.0 && fTallC >= 10.0, "小图与宽/竖长条默认角标字号不应塌缩成极小字: \(fSmallC)/\(fWideC)/\(fTallC)")
    check(fSmallC < fWideC && fWideC < fFullC && fFullC <= 24.0, "角标字号应随截图面积亚线性平滑增长且全屏不过大: \(fSmallC) < \(fWideC) < \(fFullC)")
    check(fThinMaxC <= 22.0, "极扁长条图即便拉满 100 档，角标字号也不得溢出画布高度: \(fThinMaxC)")
    // 验证平铺水印在 120x80 小图正中心附近必有文字像素（杜绝小图落入空隙）
    let centerHit: Bool = {
        let w = tiledBaked!.width, h = tiledBaked!.height
        var diff = 0
        for y in (h / 3)..<(2 * h / 3) {
            for x in (w / 4)..<(3 * w / 4) {
                let off = (y * w + x) * 4
                if tiledBytes[off] != plainBytes[off] || tiledBytes[off + 1] != plainBytes[off + 1] {
                    diff += 1
                }
            }
        }
        return diff > 20
    }()
    check(centerHit, "居中对称平铺水印在小图中央区域应稳定出现完整水印文字")

    // 2.6) 大圆角 / 全胶囊 / 正圆叠加角标水印：必须完全避让圆角裁切线（裁剪前后像素逐字节一致、零截断）
    func renderCornerWatermarkBytes(w: Int, h: Int, cornerR: CGFloat, text: String, sizeScale: CGFloat, clipped: Bool) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        if clipped, cornerR > 0.5 {
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil))
            ctx.clip()
        }
        CollageOverlaysRenderer.drawWatermark(
            text: text, style: .corner, canvasRect: rect, isDarkBg: true,
            opacity: 0.9, sizeScale: sizeScale, cornerRadius: cornerR, ctx: ctx
        )
        return buf
    }
    let roundedCases: [(String, Int, Int, CGFloat, String, CGFloat)] = [
        ("669x286 全胶囊超大角标", 669, 286, 143, "MSnip", 2.5),
        ("260x260 正圆大号角标", 260, 260, 130, "MSnip", 1.6),
        ("500x240 60%圆角长文案", 500, 240, 72, "Confidential · 2026-12-09", 1.4),
        ("120x360 窄竖胶囊", 120, 360, 60, "MSnip", 1.0)
    ]
    for (label, cw, ch, cr, txt, sc) in roundedCases {
        let unclipped = renderCornerWatermarkBytes(w: cw, h: ch, cornerR: cr, text: txt, sizeScale: sc, clipped: false)
        let clipped = renderCornerWatermarkBytes(w: cw, h: ch, cornerR: cr, text: txt, sizeScale: sc, clipped: true)
        var nonZero = 0
        var diffPx = 0
        for i in stride(from: 0, to: unclipped.count, by: 4) {
            if unclipped[i + 3] > 0 { nonZero += 1 }
            if unclipped[i] != clipped[i] || unclipped[i + 1] != clipped[i + 1]
                || unclipped[i + 2] != clipped[i + 2] || unclipped[i + 3] != clipped[i + 3] {
                diffPx += 1
            }
        }
        check(nonZero > 100 && diffPx == 0, "\(label) 叠加角标应完整落在圆角安全区内（零像素被圆角截断）: nonZero=\(nonZero), clippedPx=\(diffPx)")
    }

    // 3) 二维码归一化坐标映射到覆盖层翻转坐标系（左上角原点）
    let det = DetectedBarcode(payload: "https://example.com", box: CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.4), isQRCode: true)
    let mapped = det.overlayRect(in: CGRect(x: 100, y: 50, width: 200, height: 100))
    check(abs(mapped.minX - 140) < 0.01 && abs(mapped.minY - 100) < 0.01 && abs(mapped.width - 60) < 0.01 && abs(mapped.height - 40) < 0.01,
          "Vision 左下角归一化坐标应精准映射到选区翻转坐标: got \(mapped)")
    check(DetectedBarcode(payload: "x", box: .zero).overlayRect(in: sel) == .zero, "空框不应映射出有效矩形")

    // 4) 二维码载荷语义解析：URL / Wi-Fi（含转义）/ 邮箱 / 电话 / 危险协议拦截 / 纯文本
    let urlParsed = ParsedBarcodePayload.parse("https://github.com/xy-tuoren/MSnip/releases/latest")
    if case .url(let u, let hostDisplay, _) = urlParsed {
        check(u.host == "github.com" && hostDisplay.hasPrefix("github.com/"), "HTTPS 链接应解析出域名与精简路径")
        check(urlParsed.openableURL == u && urlParsed.primaryCopyValue == u.absoluteString, "链接主复制值与打开 URL 应一致")
    } else {
        check(false, "HTTPS 链接应解析为 .url")
    }

    let unsafeJS = ParsedBarcodePayload.parse("javascript:alert(1)")
    if case .text = unsafeJS {
        check(unsafeJS.openableURL == nil, "不安全协议不得作为可打开链接")
    } else {
        check(false, "javascript: 协议应按纯文本处理")
    }

    let wifiParsed = ParsedBarcodePayload.parse(#"WIFI:T:WPA;S:My\;Home;P:p\\ass\:123;H:true;;"#)
    if case .wifi(let ssid, let pass, let sec, let hidden, _) = wifiParsed {
        check(ssid == "My;Home" && pass == #"p\ass:123"# && sec == "WPA" && hidden,
              "Wi-Fi 二维码应正确反转义 SSID/密码与加密方式: ssid=\(ssid), pass=\(pass ?? "nil")")
        check(wifiParsed.primaryCopyValue == #"p\ass:123"# && wifiParsed.openableURL == nil,
              "有密码的 Wi-Fi 主复制值应直接为密码")
    } else {
        check(false, "Wi-Fi 二维码应解析为 .wifi")
    }

    let openWifi = ParsedBarcodePayload.parse("WIFI:T:nopass;S:GuestNet;;")
    if case .wifi(let ssid, let pass, let sec, let hidden, _) = openWifi {
        check(ssid == "GuestNet" && pass == nil && sec == nil && !hidden, "无密码 Wi-Fi 字段解析应正确")
    } else {
        check(false, "无密码 Wi-Fi 应解析为 .wifi")
    }

    let mailParsed = ParsedBarcodePayload.parse("mailto:hi@example.com?subject=Hello")
    if case .email(let addr, _) = mailParsed {
        check(addr == "hi@example.com" && mailParsed.openableURL != nil && mailParsed.primaryCopyValue == "hi@example.com",
              "mailto 二维码应解析邮箱地址")
    } else {
        check(false, "mailto 应解析为 .email")
    }

    let telParsed = ParsedBarcodePayload.parse("tel:+8613800138000")
    if case .phone(let num, _) = telParsed {
        check(num == "+8613800138000" && telParsed.openableURL != nil, "tel 二维码应解析号码")
    } else {
        check(false, "tel 应解析为 .phone")
    }

    let plainParsed = ParsedBarcodePayload.parse("6901234567890")
    if case .text(let s) = plainParsed {
        check(s == "6901234567890" && plainParsed.openableURL == nil, "普通条形码数字应按纯文本处理")
    } else {
        check(false, "纯数字条码应解析为 .text")
    }

    // 5) 多张相同内容二维码空间去重与排序：并排 3 张相同码应全部保留，高度重叠的同位置重复检出应合并
    let samePayloadThree = DetectedBarcode.deduplicated([
        DetectedBarcode(payload: "https://github.com/op7418/humanizer-zh", box: CGRect(x: 0.70, y: 0.20, width: 0.22, height: 0.55)),
        DetectedBarcode(payload: "https://github.com/op7418/humanizer-zh", box: CGRect(x: 0.05, y: 0.20, width: 0.22, height: 0.55)),
        DetectedBarcode(payload: "https://github.com/op7418/humanizer-zh", box: CGRect(x: 0.38, y: 0.20, width: 0.22, height: 0.55)),
        DetectedBarcode(payload: "https://github.com/op7418/humanizer-zh", box: CGRect(x: 0.39, y: 0.21, width: 0.21, height: 0.54))
    ])
    check(samePayloadThree.count == 3, "并排 3 张内容相同的二维码应全部保留、仅合并重叠误报: got \(samePayloadThree.count)")
    check(samePayloadThree[0].box.minX < samePayloadThree[1].box.minX && samePayloadThree[1].box.minX < samePayloadThree[2].box.minX,
          "同一行多张二维码应按从左到右排序")

    // 6) 多码原位气泡居中排布：3 张并排二维码的气泡应分别位于每张二维码正上方水平居中，且彼此零重叠
    let qr1 = CGRect(x: 100, y: 200, width: 200, height: 200)
    let qr2 = CGRect(x: 400, y: 200, width: 200, height: 200)
    let qr3 = CGRect(x: 700, y: 200, width: 200, height: 200)
    let pillSz = CGSize(width: 148, height: 24)
    let origins = OverlayQRBannerLayout.place(
        qrRects: [qr1, qr2, qr3],
        pillSizes: [pillSz, pillSz, pillSz],
        selection: CGRect(x: 80, y: 174, width: 840, height: 246),
        canvasWidth: 1440,
        safeTop: 32,
        safeBottom: 860,
        hudPillFrame: CGRect(x: 80, y: 140, width: 76, height: 22),
        obstacles: [CGRect(x: 400, y: 430, width: 520, height: 42)]
    )
    check(origins.count == 3, "应返回与 3 张二维码一一对应的气泡坐标")
    check(abs((origins[0].x + pillSz.width * 0.5) - qr1.midX) <= 1.0 && abs(origins[0].y - (qr1.minY - pillSz.height - 6)) <= 1.0,
          "第 1 张气泡应水平居中于二维码正上方: got \(origins[0])")
    check(abs((origins[1].x + pillSz.width * 0.5) - qr2.midX) <= 1.0 && abs(origins[1].y - (qr2.minY - pillSz.height - 6)) <= 1.0,
          "第 2 张气泡应水平居中于二维码正上方: got \(origins[1])")
    check(abs((origins[2].x + pillSz.width * 0.5) - qr3.midX) <= 1.0 && abs(origins[2].y - (qr3.minY - pillSz.height - 6)) <= 1.0,
          "第 3 张气泡应水平居中于二维码正上方: got \(origins[2])")

    // 若左上角尺寸胶囊与第 1 张码正上方擦边，应沿同一水平线微右移避让而不盖住尺寸胶囊
    let tightHUD = CGRect(x: 80, y: 150, width: 76, height: 22)
    let nudgedOrigins = OverlayQRBannerLayout.place(
        qrRects: [qr1, qr2, qr3],
        pillSizes: [pillSz, pillSz, pillSz],
        selection: CGRect(x: 80, y: 180, width: 840, height: 240),
        canvasWidth: 1440,
        safeTop: 32,
        safeBottom: 860,
        hudPillFrame: tightHUD,
        obstacles: []
    )
    check(nudgedOrigins[0].x >= tightHUD.maxX + 4 && abs(nudgedOrigins[0].y - nudgedOrigins[1].y) <= 1.0,
          "擦到尺寸胶囊时应沿同一水平基线右移避让: got \(nudgedOrigins)")

    // 紧贴屏幕顶部时应自动退到二维码正下方居中，不裁出 safeTop
    let topQR = CGRect(x: 300, y: 36, width: 180, height: 180)
    let topOrigins = OverlayQRBannerLayout.place(
        qrRects: [topQR],
        pillSizes: [pillSz],
        selection: topQR,
        canvasWidth: 1440,
        safeTop: 32,
        safeBottom: 860,
        hudPillFrame: nil,
        obstacles: []
    )
    check(topOrigins.count == 1 && abs(topOrigins[0].y - (topQR.maxY + 6)) <= 1.0 && abs((topOrigins[0].x + pillSz.width * 0.5) - topQR.midX) <= 1.0,
          "顶部空间不足时气泡应自动回退到二维码正下方居中: got \(topOrigins)")
}
