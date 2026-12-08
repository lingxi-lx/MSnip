import CoreGraphics
import Foundation

/// 离线 Vision 子进程（`--vision-worker`）极简二进制管道协议：
/// - 零临时文件、零 Codable 泛型膨胀，主进程通过 stdin/stdout 管道发送原始 8-bit sRGB RGBA 像素，
///   子进程执行 `VNRecognizeTextRequest` / `VNDetectBarcodesRequest` 后返回结果，闲置自动退出以 100% 归还系统内存。
public enum VisionWorkerOp: UInt8, Sendable {
    case ocr = 1
    case barcodes = 2
    case sensitiveBoxes = 3
    case formula = 4
}

public struct VisionWorkerRequestHeader: Equatable, Sendable {
    public static let magic: UInt32 = 0x4D53_5657 // 'MSVW'
    public static let byteSize = 20
    public static let maxPayloadBytes = 64 * 1024 * 1024

    public let op: VisionWorkerOp
    public let exactCodeMode: Bool
    public let detectBarcodes: Bool
    public let width: Int
    public let height: Int
    public let payloadLength: Int

    public init(op: VisionWorkerOp, exactCodeMode: Bool = false, detectBarcodes: Bool = false, width: Int, height: Int, payloadLength: Int) {
        self.op = op
        self.exactCodeMode = exactCodeMode
        self.detectBarcodes = detectBarcodes
        self.width = width
        self.height = height
        self.payloadLength = payloadLength
    }

    public func encode() -> Data {
        var out = Data(capacity: Self.byteSize)
        VisionWorkerCodec.appendU32(Self.magic, to: &out)
        out.append(op.rawValue)
        let flags: UInt8 = (exactCodeMode ? 1 : 0) | (detectBarcodes ? 2 : 0)
        out.append(flags)
        out.append(0)
        out.append(0)
        VisionWorkerCodec.appendU32(UInt32(max(0, width)), to: &out)
        VisionWorkerCodec.appendU32(UInt32(max(0, height)), to: &out)
        VisionWorkerCodec.appendU32(UInt32(max(0, payloadLength)), to: &out)
        return out
    }

    public static func decode(_ data: Data) -> VisionWorkerRequestHeader? {
        guard data.count == Self.byteSize else { return nil }
        var off = 0
        guard VisionWorkerCodec.readU32(data, &off) == Self.magic,
              let opByte = VisionWorkerCodec.readU8(data, &off),
              let op = VisionWorkerOp(rawValue: opByte),
              let flags = VisionWorkerCodec.readU8(data, &off) else { return nil }
        off += 2
        guard let w = VisionWorkerCodec.readU32(data, &off),
              let h = VisionWorkerCodec.readU32(data, &off),
              let len = VisionWorkerCodec.readU32(data, &off) else { return nil }
        let wi = Int(w), hi = Int(h), li = Int(len)
        guard wi > 0, hi > 0, li > 0, li <= Self.maxPayloadBytes,
              wi <= 16_384, hi <= 16_384, li == wi * hi * 4 else { return nil }
        return VisionWorkerRequestHeader(
            op: op,
            exactCodeMode: (flags & 1) != 0,
            detectBarcodes: (flags & 2) != 0,
            width: wi,
            height: hi,
            payloadLength: li
        )
    }
}

public struct VisionWorkerResponse: Equatable, Sendable {
    public static let magic: UInt32 = 0x4D53_5652 // 'MSVR'
    public static let headerByteSize = 12
    public static let maxPayloadBytes = 8 * 1024 * 1024

    public let observations: [OCRLineObservation]
    public let barcodes: [String]
    public let sensitiveBoxes: [CGRect]
    public let barcodeItems: [DetectedBarcode]

    public init(
        observations: [OCRLineObservation] = [],
        barcodes: [String] = [],
        sensitiveBoxes: [CGRect] = [],
        barcodeItems: [DetectedBarcode] = []
    ) {
        self.observations = observations
        self.barcodes = barcodes.isEmpty && !barcodeItems.isEmpty ? barcodeItems.map(\.payload) : barcodes
        self.sensitiveBoxes = sensitiveBoxes
        self.barcodeItems = barcodeItems
    }

    public func encodeFrame() -> Data {
        var body = Data()
        VisionWorkerCodec.appendU32(UInt32(observations.count), to: &body)
        for obs in observations {
            VisionWorkerCodec.appendRect(obs.box, to: &body)
            VisionWorkerCodec.appendString(obs.text, to: &body)
        }
        VisionWorkerCodec.appendU32(UInt32(barcodes.count), to: &body)
        for code in barcodes {
            VisionWorkerCodec.appendString(code, to: &body)
        }
        VisionWorkerCodec.appendU32(UInt32(sensitiveBoxes.count), to: &body)
        for box in sensitiveBoxes {
            VisionWorkerCodec.appendRect(box, to: &body)
        }
        if !barcodeItems.isEmpty {
            VisionWorkerCodec.appendU32(UInt32(barcodeItems.count), to: &body)
            for item in barcodeItems {
                VisionWorkerCodec.appendRect(item.box, to: &body)
                body.append(item.isQRCode ? 1 : 0)
                VisionWorkerCodec.appendString(item.payload, to: &body)
            }
        }

        var frame = Data(capacity: Self.headerByteSize + body.count)
        VisionWorkerCodec.appendU32(Self.magic, to: &frame)
        VisionWorkerCodec.appendU32(0, to: &frame) // status = ok
        VisionWorkerCodec.appendU32(UInt32(body.count), to: &frame)
        frame.append(body)
        return frame
    }

    public static func decodeHeader(_ data: Data) -> (ok: Bool, payloadLength: Int)? {
        guard data.count == Self.headerByteSize else { return nil }
        var off = 0
        guard VisionWorkerCodec.readU32(data, &off) == Self.magic,
              let status = VisionWorkerCodec.readU32(data, &off),
              let len = VisionWorkerCodec.readU32(data, &off),
              Int(len) <= Self.maxPayloadBytes else { return nil }
        return (status == 0, Int(len))
    }

    public static func decodeBody(_ data: Data) -> VisionWorkerResponse? {
        var off = 0
        guard let obsCount = VisionWorkerCodec.readU32(data, &off) else { return nil }
        var obs: [OCRLineObservation] = []
        obs.reserveCapacity(min(Int(obsCount), 4096))
        for _ in 0..<obsCount {
            guard let box = VisionWorkerCodec.readRect(data, &off),
                  let text = VisionWorkerCodec.readString(data, &off) else { return nil }
            obs.append(OCRLineObservation(box: box, text: text))
        }
        guard let codeCount = VisionWorkerCodec.readU32(data, &off) else { return nil }
        var codes: [String] = []
        codes.reserveCapacity(min(Int(codeCount), 256))
        for _ in 0..<codeCount {
            guard let s = VisionWorkerCodec.readString(data, &off) else { return nil }
            codes.append(s)
        }
        guard let boxCount = VisionWorkerCodec.readU32(data, &off) else { return nil }
        var boxes: [CGRect] = []
        boxes.reserveCapacity(min(Int(boxCount), 1024))
        for _ in 0..<boxCount {
            guard let r = VisionWorkerCodec.readRect(data, &off) else { return nil }
            boxes.append(r)
        }
        var items: [DetectedBarcode] = []
        if off < data.count {
            guard let itemCount = VisionWorkerCodec.readU32(data, &off) else { return nil }
            items.reserveCapacity(min(Int(itemCount), 256))
            for _ in 0..<itemCount {
                guard let rect = VisionWorkerCodec.readRect(data, &off),
                      let qrByte = VisionWorkerCodec.readU8(data, &off),
                      let payload = VisionWorkerCodec.readString(data, &off) else { return nil }
                items.append(DetectedBarcode(payload: payload, box: rect, isQRCode: qrByte != 0))
            }
        }
        return VisionWorkerResponse(observations: obs, barcodes: codes, sensitiveBoxes: boxes, barcodeItems: items)
    }
}

public enum VisionWorkerCodec {
    private static let sRGB = ColorSpaces.sRGB

    /// 将 `CGImage` 转为紧凑的 8-bit sRGB RGBA 原始像素（省去 PNG 编解码开销与临时文件）
    public static func extractRGBA(from image: CGImage) -> (width: Int, height: Int, data: Data)? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 16_384, h <= 16_384 else { return nil }
        let total = w * h * 4
        guard total <= VisionWorkerRequestHeader.maxPayloadBytes else { return nil }
        var data = Data(count: total)
        let ok: Bool = data.withUnsafeMutableBytes { buf in
            guard let ptr = buf.baseAddress,
                  let ctx = CGContext(
                      data: ptr, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (w, h, data) : nil
    }

    /// 从原始 8-bit sRGB RGBA 像素零拷贝重建 `CGImage`
    public static func makeCGImage(rgba: Data, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, rgba.count == width * height * 4,
              let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: sRGB,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    static func appendU32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
        data.append(UInt8(truncatingIfNeeded: value >> 16))
        data.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    static func appendF32(_ value: CGFloat, to data: inout Data) {
        appendU32(Float32(value).bitPattern, to: &data)
    }

    static func appendRect(_ r: CGRect, to data: inout Data) {
        appendF32(r.origin.x, to: &data); appendF32(r.origin.y, to: &data)
        appendF32(r.size.width, to: &data); appendF32(r.size.height, to: &data)
    }

    static func appendString(_ s: String, to data: inout Data) {
        var copy = s
        copy.withUTF8 { buf in
            appendU32(UInt32(buf.count), to: &data)
            if let base = buf.baseAddress, buf.count > 0 {
                data.append(base, count: buf.count)
            }
        }
    }

    static func readU8(_ data: Data, _ off: inout Int) -> UInt8? {
        guard off + 1 <= data.count else { return nil }
        let v = data[data.startIndex + off]
        off += 1
        return v
    }

    static func readU32(_ data: Data, _ off: inout Int) -> UInt32? {
        guard off + 4 <= data.count else { return nil }
        let base = data.startIndex + off
        let v = UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
        off += 4
        return v
    }

    static func readRect(_ data: Data, _ off: inout Int) -> CGRect? {
        guard let x = readU32(data, &off), let y = readU32(data, &off),
              let w = readU32(data, &off), let h = readU32(data, &off) else { return nil }
        return CGRect(
            x: CGFloat(Float32(bitPattern: x)), y: CGFloat(Float32(bitPattern: y)),
            width: CGFloat(Float32(bitPattern: w)), height: CGFloat(Float32(bitPattern: h))
        )
    }

    static func readString(_ data: Data, _ off: inout Int) -> String? {
        guard let len = readU32(data, &off) else { return nil }
        let n = Int(len)
        guard n >= 0, off + n <= data.count else { return nil }
        let slice = data[(data.startIndex + off)..<(data.startIndex + off + n)]
        off += n
        return String(data: slice, encoding: .utf8)
    }
}
