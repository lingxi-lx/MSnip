import AppKit
import MSnipCore

extension Notification.Name {
    /// 用户的离线识别正在等系统第一次编译模型（`object` 为 `Bool`：等了 3 秒以上为 true，等待结束为 false），在主线程发出
    static let msnipVisionPreparationWait = Notification.Name("MSnipVisionPreparationWait")
}

/// 离线识字模型是否已在本机当前系统版本上编译好。
/// 系统第一次用到模型时要编译 20 秒左右，结果缓存在 `~/Library/Caches/<应用>/com.apple.e5rt.e5bundlecache/<系统版本号>`；
/// 新装应用、升级系统或缓存被清理工具清掉后才需要重新编译，更新 MSnip 本身不会。
enum VisionModelPreparation {
    private static let defaultsKey = "visionModelPreparation"

    /// 当前系统版本号（如 `26B123`），系统编译缓存按它分目录
    static let currentBuild: String = {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 1 else { return "unknown" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buf, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: buf)
    }()

    /// 系统编译缓存目录是否还在且不为空（Intel 版没有神经网络引擎编译，不看目录）
    static var cacheDirPresent: Bool {
        #if arch(arm64)
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let bundleID = Bundle.main.bundleIdentifier else { return false }
        let dir = caches.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("com.apple.e5rt.e5bundlecache", isDirectory: true)
            .appendingPathComponent(currentBuild, isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return !items.isEmpty
        #else
        return false
        #endif
    }

    private static var record: VisionModelPreparationRecord? {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(VisionModelPreparationRecord.init(serialized:))
    }

    /// 是否还要等系统编译这组模型；发现系统版本变了或缓存被清掉时立即把记录作废并存回
    static func needs(_ group: VisionModelGroup) -> Bool {
        let stored = record
        let current = VisionModelPreparationRecord.validated(stored, currentBuild: currentBuild, cacheDirPresent: cacheDirPresent)
        if stored != nil && current != stored { UserDefaults.standard.set(current.serialized, forKey: defaultsKey) }
        return !current.groups.contains(group)
    }

    static func markPrepared(_ group: VisionModelGroup) {
        let next = VisionModelPreparationRecord.marking(group, record: record, currentBuild: currentBuild, cacheDirPresent: cacheDirPresent)
        UserDefaults.standard.set(next.serialized, forKey: defaultsKey)
    }

    /// 预热用的小图：系统在加载模型时编译，图里有一行字，确保文字识别与公式两条路径都会走到
    static func makeWarmupImage() -> CGImage? {
        let w = 240, h = 48
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("x + 1 = 2" as NSString).draw(at: NSPoint(x: 8, y: 12), withAttributes: [
            .font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.current = previous
        return ctx.makeImage()
    }
}
