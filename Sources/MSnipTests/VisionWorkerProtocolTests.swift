import Carbon
import CoreGraphics
import Foundation
import MSnipCore

func testVisionWorkerAndIdleGuards() {
    // 1. VisionWorkerRequestHeader 编解码与防越界校验
    let hdr = VisionWorkerRequestHeader(
        op: .ocr, exactCodeMode: true, detectBarcodes: true,
        width: 120, height: 80, payloadLength: 120 * 80 * 4
    )
    let encodedHdr = hdr.encode()
    check(encodedHdr.count == VisionWorkerRequestHeader.byteSize, "请求头固定 20 字节")
    check(VisionWorkerRequestHeader.decode(encodedHdr) == hdr, "请求头往返编解码一致")

    var badMagic = encodedHdr
    badMagic[0] ^= 0xFF
    check(VisionWorkerRequestHeader.decode(badMagic) == nil, "非法魔数应被拒绝")

    let mismatch = VisionWorkerRequestHeader(op: .barcodes, width: 10, height: 10, payloadLength: 100).encode()
    check(VisionWorkerRequestHeader.decode(mismatch) == nil, "像素长度不匹配应被拒绝")

    let zeroDim = VisionWorkerRequestHeader(op: .sensitiveBoxes, width: 0, height: 10, payloadLength: 0).encode()
    check(VisionWorkerRequestHeader.decode(zeroDim) == nil, "零宽高图像应被拒绝")

    // 2. VisionWorkerResponse 往返编解码（含中文文本、条码与隐私框）
    let resp = VisionWorkerResponse(
        observations: [
            OCRLineObservation(box: CGRect(x: 0.125, y: 0.25, width: 0.5, height: 0.125), text: "你好 MSnip 🚀"),
            OCRLineObservation(box: CGRect(x: 0.0, y: 0.75, width: 1.0, height: 0.25), text: "key = 12345")
        ],
        barcodes: ["https://example.com/qr", "CODE-128"],
        sensitiveBoxes: [CGRect(x: 0.25, y: 0.5, width: 0.25, height: 0.125)],
        barcodeItems: [
            DetectedBarcode(payload: "https://example.com/qr", box: CGRect(x: 0.125, y: 0.25, width: 0.25, height: 0.25), isQRCode: true),
            DetectedBarcode(payload: "CODE-128", box: CGRect(x: 0.5, y: 0.5, width: 0.375, height: 0.125), isQRCode: false)
        ]
    )
    let frame = resp.encodeFrame()
    let parsedHdr = VisionWorkerResponse.decodeHeader(frame.prefix(VisionWorkerResponse.headerByteSize))
    check(parsedHdr?.ok == true, "响应头应为 ok")
    check(parsedHdr?.payloadLength == frame.count - VisionWorkerResponse.headerByteSize, "响应体长度一致")
    let decodedResp = VisionWorkerResponse.decodeBody(Data(frame.dropFirst(VisionWorkerResponse.headerByteSize)))
    check(decodedResp == resp, "响应体往返编解码完全一致")

    let emptyFrame = VisionWorkerResponse().encodeFrame()
    let emptyHdr = VisionWorkerResponse.decodeHeader(emptyFrame.prefix(VisionWorkerResponse.headerByteSize))
    check(emptyHdr?.ok == true, "空响应头应为 ok")
    check(VisionWorkerResponse.decodeBody(Data(emptyFrame.dropFirst(VisionWorkerResponse.headerByteSize))) == VisionWorkerResponse(), "空响应体往返一致")
    check(VisionWorkerResponse.decodeBody(Data([1, 2])) == nil, "截断响应体应被拒绝")

    // 3. VisionWorkerCodec RGBA 像素无损往返
    let w = 8, h = 6
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.2, 0.6, 0.8, 1.0])!)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let srcImg = ctx.makeImage()!
    let extracted = VisionWorkerCodec.extractRGBA(from: srcImg)
    check(extracted != nil && extracted?.width == w && extracted?.height == h && extracted?.data.count == w * h * 4, "extractRGBA 输出合法尺寸与字节数")
    let rebuilt = VisionWorkerCodec.makeCGImage(rgba: extracted!.data, width: w, height: h)
    check(rebuilt != nil && rebuilt?.width == w && rebuilt?.height == h, "makeCGImage 重建尺寸一致")
    let reExtracted = VisionWorkerCodec.extractRGBA(from: rebuilt!)
    check(reExtracted?.data == extracted?.data, "RGBA 往返像素零失真")

    // 4. ShelfTriggerGeometry 顶边 2pt 感应条几何与 hitsTopCenterTrigger 对齐
    for scr in [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: -1920, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 3440, height: 1440)] {
        let strip = ShelfTriggerGeometry.topCenterSensorRect(for: scr)
        check(strip.maxY == scr.maxY && strip.height == 2.0, "感应条紧贴屏幕物理顶边 2pt")
        check(abs(strip.midX - scr.midX) <= 1.0, "感应条水平居中")
        check(ShelfTriggerGeometry.hitsTopCenterTrigger(point: CGPoint(x: strip.midX, y: scr.maxY), screenFrame: scr, isDragging: false), "中心命中顶边热区")
        check(ShelfTriggerGeometry.hitsTopCenterTrigger(point: CGPoint(x: strip.minX + 1, y: scr.maxY - 1), screenFrame: scr, isDragging: false), "左端内侧命中顶边热区")
        check(!ShelfTriggerGeometry.hitsTopCenterTrigger(point: CGPoint(x: strip.minX - 10, y: scr.maxY), screenFrame: scr, isDragging: false), "热区外侧不误触发")
    }

    // 5. EditorPasteMonitor 剪贴板改写快捷键精确过滤（屏蔽普通打字与 ⌘S/⌘P/⌘F/⌘Z/⌘V）
    check(EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_C, modifiers: .maskCommand), "⌘C 应触发剪贴板归属复核")
    check(EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_X, modifiers: .maskCommand), "⌘X 应触发剪贴板归属复核")
    check(EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_C, modifiers: [.maskCommand, .maskShift]), "⌘⇧C 应触发剪贴板归属复核")
    check(!EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_V, modifiers: .maskCommand), "⌘V 单独处理不走泛键复核")
    check(!EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_S, modifiers: .maskCommand), "⌘S 不应唤醒剪贴板复核")
    check(!EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_F, modifiers: .maskCommand), "⌘F 不应唤醒剪贴板复核")
    check(!EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_Z, modifiers: .maskCommand), "⌘Z 不应唤醒剪贴板复核")
    check(!EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_C, modifiers: []), "普通按键 c 不应唤醒")
    check(!EditorPasteMonitor.isClipboardMutationShortcut(keyCode: kVK_ANSI_C, modifiers: [.maskCommand, .maskControl]), "⌘⌃C 不应唤醒")
}
