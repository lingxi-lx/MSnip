import Foundation

/// 应用版本号（`1.2.0`、`v1.2`）：逐段按数字比较，缺的段视为 0（`1.2` 与 `1.2.0` 相等）。
/// 只接受纯数字段，`1.2.0-beta` 这类预发布写法解析失败，因此不会触发更新提醒。
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public let components: [Int]

    public init?(_ text: String) {
        var s = Substring(text.trimmedSpaces)
        if s.first == "v" || s.first == "V" { s = s.dropFirst() }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var comps: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
            comps.append(n)
        }
        components = comps
    }

    public var description: String { components.map(String.init).joined(separator: ".") }

    private func padded(to count: Int) -> [Int] { components + Array(repeating: 0, count: max(0, count - components.count)) }

    public static func == (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.components.count, b.components.count)
        return a.padded(to: n) == b.padded(to: n)
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.components.count, b.components.count)
        return a.padded(to: n).lexicographicallyPrecedes(b.padded(to: n))
    }
}

/// 对应当前芯片架构的正式安装包资产（带 GitHub 官方 SHA-256 校验摘要）
public final class ReleaseAsset: Equatable, Sendable {
    public let name: String
    public let downloadURL: URL
    public let sha256: String
    public let size: Int64

    public init(name: String, downloadURL: URL, sha256: String, size: Int64) {
        self.name = name; self.downloadURL = downloadURL; self.sha256 = sha256; self.size = size
    }

    public static func == (lhs: ReleaseAsset, rhs: ReleaseAsset) -> Bool {
        lhs.name == rhs.name && lhs.downloadURL == rhs.downloadURL && lhs.sha256 == rhs.sha256 && lhs.size == rhs.size
    }
}

/// GitHub 上的一个正式发布版本
public final class ReleaseInfo: Equatable, Sendable {
    public let version: AppVersion
    public let pageURL: URL
    public let asset: ReleaseAsset?
    /// 清洗提炼后的简明更新内容摘要（去除 Markdown 语法与末尾下载模板段，供悬停气泡展示）
    public let releaseNotes: String?

    public init(version: AppVersion, pageURL: URL, asset: ReleaseAsset? = nil, releaseNotes: String? = nil) {
        self.version = version; self.pageURL = pageURL; self.asset = asset; self.releaseNotes = releaseNotes
    }

    public static func == (lhs: ReleaseInfo, rhs: ReleaseInfo) -> Bool {
        lhs.version == rhs.version && lhs.pageURL == rhs.pageURL && lhs.asset == rhs.asset && lhs.releaseNotes == rhs.releaseNotes
    }
}

/// 代码签名身份类别（1 字节枚举，区分官方 Developer ID、本机固定证书与临时 ad-hoc）
public enum CodeSignatureKind: UInt8, Equatable, Sendable {
    case adHoc
    case developerID
    case localCertificate
    case unknown
}

/// 解析自 `codesign -dvvv` 与 `codesign -dr -` 的完整代码签名摘要
public struct CodeSignatureInfo: Sendable {
    public let kind: CodeSignatureKind
    public let leafAuthority: String?
    public let teamIdentifier: String?
    public let cdHash: String?
    /// `codesign -dr -` 中 `certificate root = H"<40位SHA-1>"` 的大写根证书指纹（用于精确判别同名自签证书）
    public let designatedRootSHA1: String?

    public init(
        kind: CodeSignatureKind,
        leafAuthority: String?,
        teamIdentifier: String?,
        cdHash: String?,
        designatedRootSHA1: String? = nil
    ) {
        self.kind = kind
        self.leafAuthority = leafAuthority
        self.teamIdentifier = teamIdentifier
        self.cdHash = cdHash
        self.designatedRootSHA1 = designatedRootSHA1
    }

    public var isAdHoc: Bool { kind == .adHoc }
    public var isDeveloperID: Bool { kind == .developerID }
    public var isLocalCertificate: Bool { kind == .localCertificate }
    public var isStableCertificate: Bool { kind == .developerID || kind == .localCertificate }

    public var logTag: String {
        switch kind {
        case .adHoc:            return "adhoc"
        case .developerID:      return "devid"
        case .localCertificate: return "local"
        case .unknown:          return "unknown"
        }
    }
}

/// 钥匙串中的一条有效代码签名身份（来自 `security find-identity -v -p codesigning`）
public struct SigningIdentity: Sendable {
    public let sha1: String
    public let name: String

    public init(sha1: String, name: String) {
        self.sha1 = sha1
        self.name = name
    }
}

/// 检查更新与应用内自更新的纯校验逻辑（零网络与全局状态，100% 可单测）
public enum UpdateCheck {
    public static var bundleIdentifier: String { "top.xy.msnip" }
    public static var localSignerCommonName: String { "MSnip Local Signer" }
    public static var audioInputEntitlementKey: String { "com.apple.security.device.audio-input" }
    public static var developerIDPrefix: String { "Developer ID Application:" }
    public static var appleDevelopmentPrefix: String { "Apple Development:" }
    public static var defaultEntitlementsPlist: Data {
        Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>".utf8)
    }
    public static let mirrorLatestReleaseAPI = URL(string: "https://msnip.online/dl/latest.json")!
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/xy-tuoren/MSnip/releases/latest")!
    /// 检查更新端点顺序：优先官网 Cloudflare 边缘缓存镜像，失败自动无缝回退 GitHub 官方 API
    public static let releaseAPIEndpoints: [URL] = [mirrorLatestReleaseAPI, latestReleaseAPI]
    public static let repositoryPage = URL(string: "https://github.com/xy-tuoren/MSnip")!
    public static let releasesPage = URL(string: "https://github.com/xy-tuoren/MSnip/releases/latest")!
    public static let checkInterval: TimeInterval = 24 * 3600
    /// 展开状态栏菜单时静默复核最新版本的冷却间隔（复用 ETag，无更新返回 304 不占限额）
    public static let menuRefreshInterval: TimeInterval = 10 * 60
    /// 点击「更新」真正开始下载前的缓存新鲜期：超过此时长先核对一次 `releases/latest`，避免连续发版后误装旧版本
    public static let preInstallFreshnessWindow: TimeInterval = 30

    #if arch(arm64)
    public static let currentArch = "arm64"
    #else
    public static let currentArch = "x86_64"
    #endif

    /// 解析 `releases/latest` 的 JSON；草稿、预发布或版本号不规范时返回 nil。
    /// 发布页与安装包下载地址均严格限定在本仓库 github.com https 路径下，安装包必须携带合法 64 位 SHA-256 摘要。
    public static func parseLatestRelease(_ data: Data, arch: String = currentArch) -> ReleaseInfo? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let version = AppVersion(tag),
              obj["draft"] as? Bool != true,
              obj["prerelease"] as? Bool != true else { return nil }
        var page = releasesPage
        if let raw = obj["html_url"] as? String, let url = URL(string: raw), isTrustedReleasePage(url) { page = url }

        let expectedName = "MSnip-v\(version.description)-macOS-\(arch).zip"
        var matchedAsset: ReleaseAsset?
        if let assets = obj["assets"] as? [[String: Any]] {
            for item in assets {
                guard let name = item["name"] as? String, name == expectedName,
                      let rawURL = item["browser_download_url"] as? String,
                      let url = URL(string: rawURL), isTrustedAssetURL(url),
                      let rawDigest = item["digest"] as? String,
                      let sha = parseSHA256Digest(rawDigest) else { continue }
                let size = (item["size"] as? NSNumber)?.int64Value ?? 0
                matchedAsset = ReleaseAsset(name: name, downloadURL: url, sha256: sha, size: max(0, size))
                break
            }
        }
        let notes = summarizeReleaseNotes(obj["body"] as? String)
        return ReleaseInfo(version: version, pageURL: page, asset: matchedAsset, releaseNotes: notes)
    }

    /// 清洗 GitHub Release Markdown 正文为适合悬停 Tips 卡片的多行要点摘要：
    /// 去掉 HTML 注释、常见下载/校验模板段落、Markdown 标记（`#`/`**`/反引号/链接），优先提取列表条目并限制总行与字数。
    public static func summarizeReleaseNotes(
        _ raw: String?,
        maxLines: Int = 5,
        maxLineChars: Int = 66,
        maxTotalChars: Int = 340
    ) -> String? {
        guard let raw else { return nil }
        let normalized = stripHTMLComments(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var bullets: [String] = []
        var fallbackLines: [String] = []
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmedSpaces
            if trimmed.isEmpty || isHorizontalRule(trimmed) { continue }
            if trimmed.hasPrefix("#") {
                let heading = cleanInlineMarkdown(String(trimmed.drop(while: { $0 == "#" || $0 == " " })))
                if isBoilerplateSection(heading) { break }
                if !heading.isEmpty { fallbackLines.append(heading) }
                continue
            }
            if isBoilerplateSection(cleanInlineMarkdown(trimmed)) { break }
            if let item = extractBulletBody(trimmed) {
                let clean = cleanInlineMarkdown(String(item))
                if !clean.isEmpty { bullets.append(clean) }
            } else {
                let clean = cleanInlineMarkdown(trimmed)
                if !clean.isEmpty { fallbackLines.append(clean) }
            }
        }

        let source = !bullets.isEmpty ? bullets : fallbackLines
        guard !source.isEmpty else { return nil }

        var out: [String] = []
        var total = 0
        var omitted = false
        for item in source {
            if out.count >= maxLines { omitted = true; break }
            let clipped = clipLine(item, limit: maxLineChars)
            let formatted = "· \(clipped)"
            if !out.isEmpty, total + 1 + formatted.count > maxTotalChars {
                omitted = true
                break
            }
            out.append(formatted)
            total += (out.count == 1 ? 0 : 1) + formatted.count
        }
        guard !out.isEmpty else { return nil }
        if omitted, !out[out.count - 1].hasSuffix("…") {
            out[out.count - 1] += " …"
        }
        return out.joined(separator: "\n")
    }

    private static func stripHTMLComments(_ text: String) -> String {
        var result = text
        while let start = result.range(of: "<!--"), let end = result.range(of: "-->", range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return result
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "")
        return stripped.count >= 3 && (stripped.allSatisfy { $0 == "-" } || stripped.allSatisfy { $0 == "*" } || stripped.allSatisfy { $0 == "_" })
    }

    private static func isBoilerplateSection(_ text: String) -> Bool {
        let low = text.lowercased()
        let markers = ["下载说明", "安装说明", "download", "installation", "full changelog", "checksum", "sha256", "sha-256"]
        return markers.contains { low.contains($0) }
    }

    private static func extractBulletBody(_ line: String) -> Substring? {
        for prefix in ["- ", "* ", "+ ", "• ", "· "] where line.hasPrefix(prefix) {
            return line.dropFirst(prefix.count)
        }
        return nil
    }

    private static func cleanInlineMarkdown(_ input: String) -> String {
        var s = input
        // [text](url) -> text
        while let open = s.firstIndex(of: "["),
              let mid = s[open...].range(of: "]("),
              let close = s[mid.upperBound...].firstIndex(of: ")") {
            let label = String(s[s.index(after: open)..<mid.lowerBound])
            s.replaceSubrange(open...close, with: label)
        }
        for token in ["**", "__", "`", "~~"] {
            s = s.replacingOccurrences(of: token, with: "")
        }
        if s.hasPrefix("> ") { s = String(s.dropFirst(2)) }
        return s.splitWhitespace().joined(separator: " ").trimmed
    }

    private static func clipLine(_ line: String, limit: Int) -> String {
        guard line.count > limit, limit > 4 else { return line }
        let prefix = String(line.prefix(limit - 1))
        let minBreak = Int(Double(limit) * 0.65)
        if let idx = prefix.lastIndex(where: { ch in
            ch == "。" || ch == "；" || ch == "，" || ch == ";" || ch == "," || ch == " "
        }),
           prefix.distance(from: prefix.startIndex, to: idx) >= minBreak {
            let head = String(prefix[..<idx]).trimmed
            if !head.isEmpty { return head + "…" }
        }
        return prefix.trimmed + "…"
    }

    public static func isTrustedReleasePage(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix("/xy-tuoren/MSnip/releases/")
    }

    public static func isTrustedAssetURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com"
            && url.path.hasPrefix("/xy-tuoren/MSnip/releases/download/")
            && url.path.hasSuffix(".zip")
    }

    /// 将受信任的 GitHub 安装包直链映射为官网边缘镜像地址（严格限定 `v<数字>` 与 `arm64/x86_64` 命名）
    public static func mirrorDownloadURL(for githubAssetURL: URL) -> URL? {
        guard isTrustedAssetURL(githubAssetURL) else { return nil }
        let prefix = "/xy-tuoren/MSnip/releases/download/"
        let parts = githubAssetURL.path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let tag = String(parts[0]), name = String(parts[1])
        guard tag.hasPrefix("v"), let ver = AppVersion(tag), tag == "v\(ver.description)",
              name == "MSnip-\(tag)-macOS-arm64.zip" || name == "MSnip-\(tag)-macOS-x86_64.zip" else { return nil }
        return URL(string: "https://msnip.online/dl/\(tag)/\(name)")
    }

    /// 返回安装包下载候选链：优先官网边缘加速镜像，失败或校验不通过时自动回退 GitHub 官方直链
    public static func downloadCandidates(for asset: ReleaseAsset) -> [URL] {
        guard let mirror = mirrorDownloadURL(for: asset.downloadURL), mirror != asset.downloadURL else {
            return [asset.downloadURL]
        }
        return [mirror, asset.downloadURL]
    }

    /// 判断下载失败是否属于可自动重试 / 断点续传的瞬时网络错误
    public static func isRetryableDownloadError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
             .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed,
             .cannotLoadFromNetwork, .internationalRoamingOff, .callIsActive,
             .dataNotAllowed, .resourceUnavailable, .badServerResponse, .zeroByteResource:
            return true
        default:
            return false
        }
    }

    /// 解析 GitHub API 的 `"sha256:<64位十六进制>"` 摘要（严格校验长度与十六进制字符）
    public static func parseSHA256Digest(_ raw: String) -> String? {
        let trimmed = raw.trimmed
        let prefix = "sha256:"
        guard trimmed.lowercased().hasPrefix(prefix) else { return nil }
        let hex = String(trimmed.dropFirst(prefix.count)).lowercased()
        guard hex.count == 64, hex.allSatisfy({ ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }) else { return nil }
        return hex
    }

    /// 判断当前应用包路径是否适合原地原子替换（排除开发构建、App Translocation 沙盒隔离路径及只读挂载卷）
    public static func isSelfReplaceable(bundlePath: String) -> Bool {
        guard bundlePath.hasSuffix(".app"),
              !bundlePath.contains("/AppTranslocation/"),
              !bundlePath.hasPrefix("/Volumes/") else { return false }
        return true
    }

    /// 从 `codesign -dv` 输出中提取 `TeamIdentifier=`；临时签名/本地证书返回 `not set` 时返回 nil
    public static func parseTeamIdentifier(codesignOutput: String) -> String? {
        parseCodeSignature(codesignOutput: codesignOutput).teamIdentifier
    }

    /// 判断 `codesign -dv` 输出是否为临时 ad-hoc 签名（仅此场景下替换后需清理旧 CDHash 残留的失效 TCC 项）
    public static func isAdHocSigned(codesignOutput: String) -> Bool {
        parseCodeSignature(codesignOutput: codesignOutput).isAdHoc
    }

    /// 若 `codesign -dvvv` 输出确认为临时 ad-hoc 签名，提取其唯一 `CDHash`（证书签名或提取失败一律返回 nil）
    public static func parseAdHocCDHash(codesignOutput: String) -> String? {
        let info = parseCodeSignature(codesignOutput: codesignOutput)
        return info.isAdHoc ? info.cdHash : nil
    }

    /// 解析 `codesign -dvvv` 与 `codesign -dr -` 完整签名信息，精准区分官方 Developer ID、本机固定证书与 ad-hoc
    @inline(never)
    public static func parseCodeSignature(codesignOutput: String, designatedOutput: String = "") -> CodeSignatureInfo {
        var leafAuthority: String?
        var teamID: String?
        var cdHash: String?
        var hasAdHoc = false

        for rawLine in codesignOutput.splitLines() {
            let line = trimASCII(rawLine)
            if line == "Signature=adhoc" {
                hasAdHoc = true
            } else if leafAuthority == nil, line.hasPrefix("Authority=") {
                let auth = trimASCII(line.dropFirst(10))
                if !auth.isEmpty { leafAuthority = String(auth) }
            } else if teamID == nil, line.hasPrefix("TeamIdentifier=") {
                let val = trimASCII(line.dropFirst(15))
                if !val.isEmpty && val != "not set" { teamID = String(val) }
            } else if cdHash == nil, line.hasPrefix("CDHash=") {
                if let hash = normalizeHexLower(line.dropFirst(7), minLength: 20) { cdHash = hash }
            }
        }

        let kind: CodeSignatureKind
        if let leaf = leafAuthority {
            kind = leaf.hasPrefix(developerIDPrefix) ? (teamID != nil ? .developerID : .unknown) : .localCertificate
        } else {
            kind = hasAdHoc ? .adHoc : .unknown
        }
        let rootSHA1 = parseDesignatedRootSHA1(designatedOutput: designatedOutput)
        return CodeSignatureInfo(kind: kind, leafAuthority: leafAuthority, teamIdentifier: teamID, cdHash: cdHash, designatedRootSHA1: rootSHA1)
    }

    /// 从 `codesign -dr -` 输出中提取 `certificate root = H"<40位SHA-1>"` 的大写指纹
    public static func parseDesignatedRootSHA1(designatedOutput: String) -> String? {
        let marker = "certificate root = H\""
        guard let start = designatedOutput.range(of: marker) else { return nil }
        let rest = designatedOutput[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return normalizeHex40(rest[..<end])
    }

    /// 校验下载的更新包签名是否允许替换当前运行包：
    /// - 仅当当前运行包为真正的官方 `Developer ID Application:` 时，要求更新包同为 `Developer ID Application:` 且 Team ID 一致（严格防降级）；
    /// - 本机固定证书（含带 TeamIdentifier 的 `Apple Development:` 及 `MSnip Local Signer`）与 `ad-hoc` 可接收经 SHA-256 校验的官方包。
    public static func validateUpdateSignature(current: CodeSignatureInfo, staged: CodeSignatureInfo) -> Bool {
        current.kind != .developerID || (staged.kind == .developerID && staged.teamIdentifier == current.teamIdentifier && current.teamIdentifier != nil)
    }

    /// 解析 `security find-identity -v -p codesigning` 输出中的有效签名身份（仅接受合法 40 位 SHA-1 且无 CSSMERR 标记的条目）
    @inline(never)
    public static func parseSigningIdentities(securityOutput: String) -> [SigningIdentity] {
        var result: [SigningIdentity] = []
        for rawLine in securityOutput.splitLines() {
            let line = trimASCII(rawLine)
            guard !line.contains("(CSSMERR_"), let paren = line.range(of: ") ") else { continue }
            let rest = line[paren.upperBound...]
            guard let q1 = rest.firstIndex(of: "\""), let q2 = rest.lastIndex(of: "\""), q2 > q1 else { continue }
            let sha = normalizeHex40(rest[..<q1])
            let name = trimASCII(rest[rest.index(after: q1)..<q2])
            if let sha, !name.isEmpty { result.append(SigningIdentity(sha1: sha, name: String(name))) }
        }
        return result
    }

    /// 应用内更新重签候选证书列表（按优先级排序）：
    /// - 若下载的新包已是官方 `Developer ID`，不覆写签名（返回空）；
    /// - 若当前运行包使用本机固定证书，仅沿用同名证书，且优先匹配当前 `designatedRootSHA1` 完全一致的那一张（确保 TCC 指纹不变）；
    /// - 若当前运行包为 `ad-hoc`，仅当钥匙串已有 `MSnip Local Signer` 时选用它。
    public static func resignIdentityCandidates(
        current: CodeSignatureInfo,
        staged: CodeSignatureInfo,
        availableIdentities: [SigningIdentity]
    ) -> [SigningIdentity] {
        guard !staged.isDeveloperID else { return [] }
        let target: String
        if current.kind == .localCertificate, let auth = current.leafAuthority { target = auth }
        else if current.kind == .adHoc { target = localSignerCommonName }
        else { return [] }
        var exact: [SigningIdentity] = []
        var sameName: [SigningIdentity] = []
        for item in availableIdentities where item.name == target {
            if let root = current.designatedRootSHA1, item.sha1 == root { exact.append(item) }
            else { sameName.append(item) }
        }
        return exact + sameName
    }

    /// 一键开启升级免重授权限时，从钥匙串中按优先级筛选可用本机证书（`MSnip Local Signer` 优先，其次 `Apple Development:`）
    public static func preferredLocalIdentityCandidates(
        from availableIdentities: [SigningIdentity],
        preferredSHA1: String? = nil
    ) -> [SigningIdentity] {
        var pinned: [SigningIdentity] = []
        var primary: [SigningIdentity] = []
        var secondary: [SigningIdentity] = []
        for item in availableIdentities {
            if let preferredSHA1, item.sha1 == preferredSHA1 { pinned.append(item) }
            else if item.name == localSignerCommonName { primary.append(item) }
            else if item.name.hasPrefix(appleDevelopmentPrefix) { secondary.append(item) }
        }
        return pinned + primary + secondary
    }

    /// 替换应用包后是否需要调用 `tccutil reset` 清理旧记录：
    /// - 当旧包与新包使用同一张本机固定证书（名称、Team ID 与根证书 SHA-1 指纹均一致）或同一 Developer ID 时返回 `false`，100% 保留系统权限；
    /// - 当替换结果为 `ad-hoc`，或从 `ad-hoc` 首次切换至固定证书，或同名证书指纹已更换时返回 `true`，清掉失效僵尸记录。
    public static func shouldResetTCCAfterReplace(previous: CodeSignatureInfo, final: CodeSignatureInfo) -> Bool {
        if final.kind == .adHoc { return true }
        if previous.kind == .localCertificate && final.kind == .localCertificate {
            if previous.leafAuthority != final.leafAuthority || previous.teamIdentifier != final.teamIdentifier {
                return true
            }
            if previous.designatedRootSHA1 != nil || final.designatedRootSHA1 != nil {
                return previous.designatedRootSHA1 != final.designatedRootSHA1
            }
            return false
        }
        if previous.kind == .developerID && final.kind == .developerID {
            return previous.teamIdentifier != final.teamIdentifier || previous.teamIdentifier == nil
        }
        return true
    }

    /// 规范化重签所用的 Entitlements XML 数据：保留原包合法权限项并兜底确保含 `com.apple.security.device.audio-input = true`
    @inline(never)
    public static func resolvedEntitlementsData(extracted: Data?) -> Data {
        guard let extracted, var dict = parsePlistDict(extracted) else { return defaultEntitlementsPlist }
        if dict[audioInputEntitlementKey] as? Bool == true { return extracted }
        dict[audioInputEntitlementKey] = true
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)) ?? defaultEntitlementsPlist
    }

    /// 检查 `codesign -d --entitlements - --xml` 输出是否声明了麦克风权限
    public static func hasAudioInputEntitlement(_ data: Data) -> Bool {
        parsePlistDict(data)?[audioInputEntitlementKey] as? Bool == true
    }

    private static func parsePlistDict(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// 从 `openssl x509 -noout -fingerprint -sha1` 输出中提取 40 位大写十六进制 SHA-1 指纹
    public static func parseCertificateSHA1(opensslFingerprintOutput: String) -> String? {
        guard let eq = opensslFingerprintOutput.firstIndex(of: "=") else { return nil }
        return normalizeHex40(opensslFingerprintOutput[opensslFingerprintOutput.index(after: eq)...])
    }

    /// 从 `security find-certificate -a -Z` 输出中提取所有证书的 40 位大写 SHA-1 指纹
    public static func parseCertificateSHA1s(securityFindCertificateOutput: String) -> [String] {
        var hashes: [String] = []
        for rawLine in securityFindCertificateOutput.splitLines() {
            let line = trimASCII(rawLine)
            if line.hasPrefix("SHA-1 hash:"), let hex = normalizeHex40(line.dropFirst(11)) {
                hashes.append(hex)
            }
        }
        return hashes
    }

    /// 从 `security login-keychain` 输出提取当前用户的登录钥匙串路径（兼容 `login.keychain-db` 与老账号 `login.keychain`）
    public static func parseLoginKeychainPath(securityOutput: String) -> String? {
        for rawLine in securityOutput.splitLines() {
            let line = trimASCII(rawLine)
            guard !line.isEmpty else { continue }
            if line.first == "\"", line.last == "\"", line.count >= 2 {
                let path = String(line.dropFirst().dropLast())
                if path.hasPrefix("/") { return path }
            } else if line.hasPrefix("/") {
                return String(line)
            }
        }
        return nil
    }

    /// 判断 `security add-trusted-cert` 是否因用户取消系统授权弹窗而退出
    public static func isUserCancelledTrustError(status: Int32, stderr: String) -> Bool {
        guard status != 0 else { return false }
        return status == 128 || stderr.range(of: "cancel", options: .caseInsensitive) != nil
    }

    private static func trimASCII(_ s: Substring) -> Substring {
        var sub = s
        while let first = sub.first, first == " " || first == "\t" || first == "\r" { sub = sub.dropFirst() }
        while let last = sub.last, last == " " || last == "\t" || last == "\r" { sub = sub.dropLast() }
        return sub
    }

    private static func normalizeHex40(_ s: Substring) -> String? {
        normalizeHex(s, uppercase: true, exactLength: 40, minLength: 40, skipSeparators: true)
    }

    private static func normalizeHexLower(_ s: Substring, minLength: Int) -> String? {
        normalizeHex(trimASCII(s), uppercase: false, exactLength: nil, minLength: minLength, skipSeparators: false)
    }

    @inline(never)
    private static func normalizeHex(_ s: Substring, uppercase: Bool, exactLength: Int?, minLength: Int, skipSeparators: Bool) -> String? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(exactLength ?? minLength)
        for b in s.utf8 {
            if skipSeparators && (b == 58 || b == 32 || b == 9 || b == 10 || b == 13) { continue }
            if b >= 48 && b <= 57 { bytes.append(b) }
            else if b >= 65 && b <= 70 { bytes.append(uppercase ? b : b + 32) }
            else if b >= 97 && b <= 102 { bytes.append(uppercase ? b - 32 : b) }
            else { return nil }
        }
        if let exactLength { return bytes.count == exactLength ? String(decoding: bytes, as: UTF8.self) : nil }
        return bytes.count >= minLength ? String(decoding: bytes, as: UTF8.self) : nil
    }

    /// 校验解压出的可执行文件 Mach-O 头是否包含目标架构（防止错包替换）
    public static func matchesMachOArchitecture(headerData: Data, arch: String = currentArch) -> Bool {
        guard headerData.count >= 8 else { return false }
        let b = headerData.startIndex
        let magic = UInt32(headerData[b])
            | (UInt32(headerData[b + 1]) << 8)
            | (UInt32(headerData[b + 2]) << 16)
            | (UInt32(headerData[b + 3]) << 24)
        let cputype = UInt32(headerData[b + 4])
            | (UInt32(headerData[b + 5]) << 8)
            | (UInt32(headerData[b + 6]) << 16)
            | (UInt32(headerData[b + 7]) << 24)
        guard magic == 0xFEED_FACF else { return false } // MH_MAGIC_64 (little-endian)
        let expectedCPU: UInt32 = (arch == "arm64") ? 0x0100_000C : 0x0100_0007
        return cputype == expectedCPU
    }

    /// 距上次成功检查满 `interval`（默认 24 小时）才再查；从没查过，或系统时间被往回调过（上次时间在未来）时立即检查
    public static func isDue(lastCheck: Date?, now: Date, interval: TimeInterval = checkInterval) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed >= interval || elapsed < 0
    }

    /// 只有比当前版本新的正式版才提醒；当前版本号读不出来（开发构建）时一律不提醒
    public static func isNewer(_ release: ReleaseInfo, than current: String?) -> Bool {
        guard let current, let installed = AppVersion(current) else { return false }
        return release.version > installed
    }
}
