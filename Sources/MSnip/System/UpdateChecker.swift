import AppKit
import CryptoKit
import Foundation
import MSnipCore

/// 检查更新与应用内一键更新：
/// - 仅在打开设置面板、点击设置窗左上角版本号，或展开状态栏菜单且距上次检查超过 10 分钟时查询最新正式版（优先官网边缘缓存镜像，失败自动回退 GitHub 官方 API），平时常驻待机不联网；
/// - 点击更新前若缓存已超出 30 秒，会先轻量核对一次最新版本，确保连续发版后直接下载并安装最新版本；
/// - 安装路径可写时（含声明了 `auto_updates true` 的 Homebrew 安装），直接在应用内优先走官网边缘镜像下载当前芯片安装包（支持断点续传与 GitHub 回退），完成 SHA-256 / 签名 / 架构校验与本机证书自动续签后原子替换并重启。
@MainActor
final class UpdateChecker {
    enum Outcome {
        case upToDate
        case available(ReleaseInfo)
        case failed
    }

    /// 已知可用的新版本（启动时从上次检查结果恢复）；变化时回调 onAvailabilityChanged 同步菜单与设置窗顶栏
    private(set) var available: ReleaseInfo?
    private(set) var isInstalling = false
    var onAvailabilityChanged: (() -> Void)?

    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let defaults = UserDefaults.standard
    private var isChecking = false
    private var isResolvingBeforeInstall = false
    private var lastAttemptAt: Date?
    private var downloadSessionToken: UInt64 = 0
    private var isDownloadingPhase = false
    private var lastProgressFraction: Double = 0.02
    private var pendingCompletions: [(Outcome) -> Void] = []

    private enum Key {
        static var latestVersion: String { "MSnipUpdateLatestVersion" }
        static var latestPage: String { "MSnipUpdateLatestPage" }
        static var latestAssetName: String { "MSnipUpdateLatestAssetName" }
        static var latestAssetURL: String { "MSnipUpdateLatestAssetURL" }
        static var latestAssetSHA256: String { "MSnipUpdateLatestAssetSHA256" }
        static var latestAssetSize: String { "MSnipUpdateLatestAssetSize" }
        static var latestNotes: String { "MSnipUpdateLatestNotes" }
        static var latestNotesChecked: String { "MSnipUpdateLatestNotesChecked" }
        static var lastCheckedAt: String { "MSnipUpdateLastCheckedAt" }
        static var etag: String { "MSnipUpdateETag" }
        static var etagEndpoint: String { "MSnipUpdateETagEndpoint" }
    }

    private var lastCheckedDate: Date? {
        let ts = defaults.double(forKey: Key.lastCheckedAt)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    func start() {
        guard currentVersion != nil else { return }
        restoreLastResult()
    }

    /// 打开设置面板时静默检查一次；无弹窗打扰，发现新版本后直接点亮设置窗左上角版本胶囊与菜单入口
    func checkSilently() {
        guard currentVersion != nil, !isInstalling else { return }
        check(userInitiated: false)
    }

    /// 展开状态栏菜单时按冷却间隔静默刷新（复用 ETag，无更新返回 304 不占限额；离线时 60 秒内不重试）
    func checkSilentlyFromMenu() {
        guard currentVersion != nil, !isInstalling else { return }
        let now = Date()
        if let lastAttemptAt {
            let sinceAttempt = now.timeIntervalSince(lastAttemptAt)
            if sinceAttempt >= 0 && sinceAttempt < 60 { return }
        }
        guard UpdateCheck.isDue(lastCheck: lastCheckedDate, now: now, interval: UpdateCheck.menuRefreshInterval) else { return }
        check(userInitiated: false)
    }

    func canInstallInPlace(for release: ReleaseInfo) -> Bool {
        guard currentVersion != nil, release.asset != nil else { return false }
        let appURL = Bundle.main.bundleURL
        guard UpdateCheck.isSelfReplaceable(bundlePath: appURL.path) else { return false }
        let fm = FileManager.default
        return fm.isWritableFile(atPath: appURL.path)
            && fm.isWritableFile(atPath: appURL.deletingLastPathComponent().path)
    }

    func check(userInitiated: Bool, completion: ((Outcome) -> Void)? = nil) {
        if let completion { pendingCompletions.append(completion) }
        guard !isChecking else { return }
        guard let currentVersion else { finish(.failed); return }
        isChecking = true
        lastAttemptAt = Date()

        let cached = cachedRelease()
        let canReuseETag = cached?.asset != nil && defaults.bool(forKey: Key.latestNotesChecked)
        let savedETag = canReuseETag ? defaults.string(forKey: Key.etag) : nil
        let savedETagEndpoint = canReuseETag ? defaults.string(forKey: Key.etagEndpoint) : nil
        let session = URLSession(configuration: .ephemeral)
        Self.probeEndpoints(
            index: 0,
            currentVersion: currentVersion,
            cached: cached,
            savedETag: savedETag,
            savedETagEndpoint: savedETagEndpoint,
            session: session
        ) { [weak self] outcome, parsedRelease, newETag, newETagEndpoint, clearCache in
            session.finishTasksAndInvalidate()
            DispatchQueue.onMain { [weak self] in
                self?.finish(outcome, parsedRelease: parsedRelease, newETag: newETag, newETagEndpoint: newETagEndpoint, clearCache: clearCache)
            }
        }
    }

    private nonisolated static func probeEndpoints(
        index: Int,
        currentVersion: String,
        cached: ReleaseInfo?,
        savedETag: String?,
        savedETagEndpoint: String?,
        session: URLSession,
        done: @escaping @Sendable (Outcome, ReleaseInfo?, String?, String?, Bool) -> Void
    ) {
        let endpoints = UpdateCheck.releaseAPIEndpoints
        guard index < endpoints.count else {
            done(.failed, nil, nil, nil, false)
            return
        }
        let endpoint = endpoints[index]
        var request = URLRequest(
            url: endpoint,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: (endpoint == UpdateCheck.mirrorLatestReleaseAPI) ? 10 : 15
        )
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MSnip/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let matchesETag = savedETagEndpoint == endpoint.absoluteString
            || (savedETagEndpoint == nil && endpoint == UpdateCheck.latestReleaseAPI)
        if let savedETag, !savedETag.isEmpty, matchesETag {
            request.setValue(savedETag, forHTTPHeaderField: "If-None-Match")
        }
        let host = endpoint.host ?? "-"
        session.dataTask(with: request) { data, response, error in
            if let error {
                MSnipLog.warning(.app, "Update check (\(host)) failed: URLError \((error as? URLError)?.code.rawValue ?? -1)")
                probeEndpoints(index: index + 1, currentVersion: currentVersion, cached: cached, savedETag: savedETag, savedETagEndpoint: savedETagEndpoint, session: session, done: done)
                return
            }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 304, let cached {
                done(UpdateCheck.isNewer(cached, than: currentVersion) ? .available(cached) : .upToDate, nil, nil, nil, false)
            } else if status == 200, let data, let release = UpdateCheck.parseLatestRelease(data) {
                MSnipLog.info(.app, "Update check (\(host)): latest=\(release.version) installed=\(currentVersion)")
                done(
                    UpdateCheck.isNewer(release, than: currentVersion) ? .available(release) : .upToDate,
                    release,
                    http?.value(forHTTPHeaderField: "ETag"),
                    endpoint.absoluteString,
                    false
                )
            } else if status == 404, endpoint == UpdateCheck.latestReleaseAPI {
                done(.upToDate, nil, nil, nil, true)
            } else {
                MSnipLog.warning(.app, "Update check (\(host)) failed: HTTP \(status)")
                probeEndpoints(index: index + 1, currentVersion: currentVersion, cached: cached, savedETag: savedETag, savedETagEndpoint: savedETagEndpoint, session: session, done: done)
            }
        }.resume()
    }

    /// 统一更新入口：点击更新前若缓存超过新鲜期先核对一次最新版本防止安装过时包；路径可写时原地原子替换，受限路径回退发布页
    func performUpdate() {
        if isInstalling {
            if !ToastHUD.isShowingProgress, let release = available {
                showInstallProgress(
                    downloading: isDownloadingPhase,
                    version: release.version.description,
                    subtitle: isDownloadingPhase ? L("正在下载更新，请稍候…") : L("完成后将自动校验并重启"),
                    fraction: isDownloadingPhase ? lastProgressFraction : 1.0
                )
            }
            return
        }
        guard !isResolvingBeforeInstall else { return }
        let fallback = available
        let isFresh = !UpdateCheck.isDue(lastCheck: lastCheckedDate, now: Date(), interval: UpdateCheck.preInstallFreshnessWindow)
        if isFresh, let fallback {
            executeUpdate(for: fallback)
            return
        }
        isResolvingBeforeInstall = true
        ToastHUD.show(message: L("正在检查更新…"), essential: true)
        check(userInitiated: true) { [weak self] outcome in
            guard let self else { return }
            self.isResolvingBeforeInstall = false
            switch outcome {
            case .available(let latest):
                self.executeUpdate(for: latest)
            case .upToDate:
                ToastHUD.show(message: L("✓ 已是最新版本（%@）", self.currentVersion ?? "-"), essential: true)
            case .failed:
                if let fallback {
                    self.executeUpdate(for: fallback)
                } else {
                    ToastHUD.show(message: L("检查更新失败，请检查网络后重试"), essential: true)
                }
            }
        }
    }

    private func executeUpdate(for release: ReleaseInfo) {
        guard let asset = release.asset else {
            openReleasePage(for: release)
            return
        }
        guard canInstallInPlace(for: release) else {
            ToastHUD.show(message: L("当前安装位置无法自动覆盖，已打开发布页"), essential: true)
            openReleasePage(for: release)
            return
        }
        installInPlace(release: release, asset: asset)
    }

    /// 打开发布页
    func openReleasePage(for release: ReleaseInfo? = nil) {
        let isFresh = !UpdateCheck.isDue(lastCheck: lastCheckedDate, now: Date(), interval: UpdateCheck.menuRefreshInterval)
        let targetURL = release?.pageURL ?? (isFresh ? available?.pageURL : nil) ?? UpdateCheck.releasesPage
        NSWorkspace.shared.open(targetURL)
    }

    // MARK: - In-App Download, Verify & Atomic Replace

    @inline(never)
    private func showInstallProgress(downloading: Bool, version: String, subtitle: String, fraction: Double) {
        ToastHUD.showProgress(
            message: downloading ? L("正在下载 MSnip %@…", version) : L("正在校验并安装 MSnip %@…", version),
            subtitle: subtitle,
            progress: fraction
        )
    }

    private func installInPlace(release: ReleaseInfo, asset: ReleaseAsset) {
        isInstalling = true
        isDownloadingPhase = true
        downloadSessionToken &+= 1
        let sessionToken = downloadSessionToken
        lastProgressFraction = 0.02
        let versionLabel = release.version.description
        showInstallProgress(downloading: true, version: versionLabel, subtitle: L("正在连接下载服务器…"), fraction: 0.02)

        let targetAppURL = Bundle.main.bundleURL
        let userAgent = "MSnip/\(currentVersion ?? "0")"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        cfg.waitsForConnectivity = false

        let reportStatus: @Sendable (String, Double?) -> Void = { [weak self] subtitle, resetFraction in
            DispatchQueue.onMain { [weak self] in
                guard let self, self.downloadSessionToken == sessionToken, self.isDownloadingPhase else { return }
                if let resetFraction { self.lastProgressFraction = resetFraction }
                self.showInstallProgress(downloading: true, version: versionLabel, subtitle: subtitle, fraction: self.lastProgressFraction)
            }
        }
        let reportProgress: @Sendable (Int64, Int64) -> Void = { [weak self] written, expected in
            DispatchQueue.onMain { [weak self] in
                guard let self, self.downloadSessionToken == sessionToken, self.isDownloadingPhase else { return }
                let total = expected > 0 ? expected : asset.size
                let frac: Double
                let sub: String
                if total > 0 {
                    let ratio = min(1.0, max(0.0, Double(written) / Double(total)))
                    frac = min(0.99, max(0.03, ratio))
                    sub = "\(min(99, Int((ratio * 100.0).rounded())))% · \(Self.formatMB(written)) / \(Self.formatMB(total)) MB"
                } else {
                    frac = min(0.95, 0.1 + Double(written) / 4_000_000.0)
                    sub = L("已下载 %@ MB", Self.formatMB(written))
                }
                self.lastProgressFraction = frac
                self.showInstallProgress(downloading: true, version: versionLabel, subtitle: sub, fraction: frac)
            }
        }
        let reportInstalling: @Sendable () -> Void = { [weak self] in
            DispatchQueue.onMain { [weak self] in
                guard let self, self.downloadSessionToken == sessionToken else { return }
                self.isDownloadingPhase = false
                self.lastProgressFraction = 1.0
                self.showInstallProgress(downloading: false, version: versionLabel, subtitle: L("完成后将自动校验并重启"), fraction: 1.0)
            }
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: Result<Void, Error> = Self.downloadVerifyAndReplace(
                release: release,
                asset: asset,
                userAgent: userAgent,
                configuration: cfg,
                targetAppURL: targetAppURL,
                onStatus: reportStatus,
                onProgress: reportProgress,
                onStartInstall: reportInstalling
            )
            DispatchQueue.onMain { [weak self] in
                guard let self else { return }
                self.isDownloadingPhase = false
                self.isInstalling = false
                self.lastProgressFraction = 0.02
                switch result {
                case .success:
                    MSnipLog.info(.app, "In-app update installed: \(release.version)")
                    self.clearCachedRelease()
                    self.setAvailable(nil)
                    ToastHUD.show(message: L("✓ 更新已就绪，正在重启 MSnip…"), essential: true)
                    DispatchQueue.mainAfter(0.25) { MSnipRelauncher.relaunch() }
                case .failure(let error):
                    let reason = (error as? UpdateInstallError)?.userMessage ?? L("下载超时或网络中断")
                    let tag = (error as? UpdateInstallError)?.logTag ?? "net-\((error as? URLError)?.code.rawValue ?? -1)"
                    MSnipLog.warning(.app, "In-app update failed: \(tag)")
                    ToastHUD.show(message: L("自动更新失败：%@", reason), actionTitle: L("打开发布页 ›"), essential: true) { [weak self] in
                        self?.openReleasePage()
                    }
                }
            }
        }
    }

    private nonisolated static func downloadVerifyAndReplace(
        release: ReleaseInfo,
        asset: ReleaseAsset,
        userAgent: String,
        configuration: URLSessionConfiguration,
        targetAppURL: URL,
        onStatus: @escaping @Sendable (String, Double?) -> Void,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onStartInstall: @escaping @Sendable () -> Void
    ) -> Result<Void, Error> {
        guard let stageDir = LocalCertificateSigner.makePrivateTempDir("upd") else {
            return .failure(UpdateInstallError.replaceFailed)
        }
        defer { try? FileManager.default.removeItem(at: stageDir) }
        let zipURL = stageDir.appendingPathComponent("update.zip")
        let candidates = UpdateCheck.downloadCandidates(for: asset)
        var lastError: Error = UpdateInstallError.downloadFailed
        var downloaded = false

        for (idx, candidateURL) in candidates.enumerated() {
            let hasNext = idx + 1 < candidates.count
            if idx > 0 { onStatus(L("正在切换备用线路下载…"), 0.02) }
            do {
                try downloadCandidateWithRetry(
                    url: candidateURL,
                    userAgent: userAgent,
                    destinationURL: zipURL,
                    configuration: configuration,
                    allowFreshRetry: !hasNext,
                    onStatus: { onStatus($0, nil) },
                    onProgress: onProgress
                )
                try verifyZipDigestSync(zipURL: zipURL, expectedSHA256: asset.sha256)
                downloaded = true
                break
            } catch {
                try? FileManager.default.removeItem(at: zipURL)
                lastError = error
                let tag = (error as? UpdateInstallError)?.logTag ?? "net-\((error as? URLError)?.code.rawValue ?? -1)"
                MSnipLog.warning(.app, "Update download (\(candidateURL.host ?? "-")) failed: \(tag)")
            }
        }
        guard downloaded else { return .failure(lastError) }
        onStartInstall()
        do {
            try verifyAndReplaceApp(
                zipURL: zipURL,
                stageDir: stageDir,
                expectedVersion: release.version,
                expectedSHA256: asset.sha256,
                targetAppURL: targetAppURL
            )
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func formatMB(_ bytes: Int64) -> String {
        String(format: "%.1f", max(0.0, Double(bytes) / 1_048_576.0))
    }

    private nonisolated static func downloadCandidateWithRetry(
        url: URL,
        userAgent: String,
        destinationURL: URL,
        configuration: URLSessionConfiguration,
        allowFreshRetry: Bool,
        onStatus: @escaping @Sendable (String) -> Void,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) throws {
        let delegate = UpdateDownloadDelegate(destinationURL: destinationURL, onProgress: onProgress)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var resumeData: Data?
        var didFreshRetry = false
        for attempt in 0..<3 {
            let res: Result<Void, Error>
            if let data = resumeData {
                res = delegate.runSync(session: session, resumeData: data)
            } else {
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
                req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                res = delegate.runSync(session: session, request: req)
            }
            switch res {
            case .success:
                return
            case .failure(let error):
                let nextResume = ((error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data)
                    .flatMap { $0.isEmpty ? nil : $0 }
                let canRetry = (attempt + 1 < 3) && UpdateCheck.isRetryableDownloadError(error)
                if canRetry, let nextResume {
                    resumeData = nextResume
                    onStatus(L("网络波动，正在断点续传…"))
                    Thread.sleep(forTimeInterval: attempt == 0 ? 0.8 : 1.6)
                    continue
                }
                if canRetry, allowFreshRetry, !didFreshRetry {
                    didFreshRetry = true
                    resumeData = nil
                    onStatus(L("正在连接下载服务器…"))
                    Thread.sleep(forTimeInterval: 1.0)
                    continue
                }
                throw error
            }
        }
    }

    private nonisolated static func verifyZipDigestSync(zipURL: URL, expectedSHA256: String) throws {
        let attrs = try? FileManager.default.attributesOfItem(atPath: zipURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, size <= 64 * 1024 * 1024, try sha256Hex(of: zipURL) == expectedSHA256 else {
            throw UpdateInstallError.checksumMismatch
        }
    }

    nonisolated static func verifyAndReplaceApp(
        zipURL: URL,
        stageDir: URL,
        expectedVersion: AppVersion,
        expectedSHA256: String,
        targetAppURL: URL
    ) throws {
        let fm = FileManager.default
        try verifyZipDigestSync(zipURL: zipURL, expectedSHA256: expectedSHA256)

        // 2) 使用系统 ditto 无 shell 解压至私有临时目录
        let extractDir = stageDir.appendingPathComponent("extract", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        guard LocalCertificateSigner.exec("/usr/bin/ditto", ["-xk", zipURL.path, extractDir.path], 0).0 == 0 else {
            throw UpdateInstallError.extractFailed
        }

        // 3) 核验包身份、版本号、目标芯片架构与代码签名
        let stagedAppURL = extractDir.appendingPathComponent("MSnip.app", isDirectory: true)
        let plistURL = stagedAppURL.appendingPathComponent("Contents/Info.plist")
        let binURL = stagedAppURL.appendingPathComponent("Contents/MacOS/MSnip")
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == UpdateCheck.bundleIdentifier,
              let rawVer = plist["CFBundleShortVersionString"] as? String,
              AppVersion(rawVer) == expectedVersion,
              let binHandle = try? FileHandle(forReadingFrom: binURL) else {
            throw UpdateInstallError.invalidPackage
        }
        let headerData = binHandle.readData(ofLength: 8)
        binHandle.closeFile()
        guard UpdateCheck.matchesMachOArchitecture(headerData: headerData) else {
            throw UpdateInstallError.invalidPackage
        }
        guard LocalCertificateSigner.exec("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedAppURL.path], 0).0 == 0 else {
            throw UpdateInstallError.invalidSignature
        }
        let currentSignature = LocalCertificateSigner.inspectSignature(of: targetAppURL)
        let stagedSignature = LocalCertificateSigner.inspectSignature(of: stagedAppURL)
        guard UpdateCheck.validateUpdateSignature(current: currentSignature, staged: stagedSignature) else {
            throw UpdateInstallError.invalidSignature
        }

        // 3.5) 若本机有匹配指纹的固定证书（或 ad-hoc 升级且钥匙串已有可用 MSnip Local Signer），在独立副本重签以保留系统权限
        let (installAppURL, finalSignature) = LocalCertificateSigner.resignStagedUpdateIfApplicable(
            stagedAppURL: stagedAppURL,
            stageDir: stageDir,
            currentSignature: currentSignature,
            stagedSignature: stagedSignature
        )

        // 4) 原子替换目标 .app（失败自动保留原版），并按签名与根证书指纹精确决定是否清理旧 TCC 记录
        guard LocalCertificateSigner.atomicReplaceAndResetTCC(
            targetAppURL: targetAppURL,
            stagedAppURL: installAppURL,
            backupName: "MSnip.app.update-backup",
            previousSignature: currentSignature,
            finalSignature: finalSignature
        ) else {
            throw UpdateInstallError.replaceFailed
        }
    }

    private nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: fileURL)
        defer { fh.closeFile() }
        var hasher = SHA256()
        while true {
            let chunk = fh.readData(ofLength: 262_144)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return CloudRequestHelper.hexString(Data(hasher.finalize()))
    }

    // MARK: - Cache & State

    private func setOrRemove(_ value: String?, forKey key: String) {
        if let value, !value.isEmpty { defaults.set(value, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    private func finish(
        _ outcome: Outcome,
        parsedRelease: ReleaseInfo? = nil,
        newETag: String? = nil,
        newETagEndpoint: String? = nil,
        clearCache: Bool = false
    ) {
        isChecking = false
        if clearCache {
            clearCachedRelease()
        } else if let parsedRelease {
            defaults.set(parsedRelease.version.description, forKey: Key.latestVersion)
            defaults.set(parsedRelease.pageURL.absoluteString, forKey: Key.latestPage)
            if let asset = parsedRelease.asset {
                defaults.set(asset.name, forKey: Key.latestAssetName)
                defaults.set(asset.downloadURL.absoluteString, forKey: Key.latestAssetURL)
                defaults.set(asset.sha256, forKey: Key.latestAssetSHA256)
                defaults.set(asset.size, forKey: Key.latestAssetSize)
            } else {
                clearCachedAsset()
            }
            setOrRemove(parsedRelease.releaseNotes, forKey: Key.latestNotes)
            defaults.set(true, forKey: Key.latestNotesChecked)
            if let newETag, !newETag.isEmpty {
                defaults.set(newETag, forKey: Key.etag)
                setOrRemove(newETagEndpoint, forKey: Key.etagEndpoint)
            } else {
                defaults.removeObject(forKey: Key.etag)
                defaults.removeObject(forKey: Key.etagEndpoint)
            }
        }
        switch outcome {
        case .available(let release):
            defaults.set(Date().timeIntervalSince1970, forKey: Key.lastCheckedAt)
            setAvailable(release)
        case .upToDate:
            defaults.set(Date().timeIntervalSince1970, forKey: Key.lastCheckedAt)
            setAvailable(nil)
        case .failed:
            break
        }
        let completions = pendingCompletions
        pendingCompletions = []
        completions.forEach { $0(outcome) }
    }

    private func clearCachedAsset() {
        for key in [Key.latestAssetName, Key.latestAssetURL, Key.latestAssetSHA256, Key.latestAssetSize] {
            defaults.removeObject(forKey: key)
        }
    }

    private func clearCachedRelease() {
        for key in [Key.latestVersion, Key.latestPage, Key.latestNotes, Key.latestNotesChecked, Key.lastCheckedAt, Key.etag, Key.etagEndpoint] {
            defaults.removeObject(forKey: key)
        }
        clearCachedAsset()
    }

    private func cachedRelease() -> ReleaseInfo? {
        guard let raw = defaults.string(forKey: Key.latestVersion), let version = AppVersion(raw) else { return nil }
        let page = defaults.string(forKey: Key.latestPage).flatMap(URL.init(string:)).flatMap { UpdateCheck.isTrustedReleasePage($0) ? $0 : nil }
        var asset: ReleaseAsset?
        if let name = defaults.string(forKey: Key.latestAssetName),
           let rawURL = defaults.string(forKey: Key.latestAssetURL),
           let url = URL(string: rawURL), UpdateCheck.isTrustedAssetURL(url),
           let sha = defaults.string(forKey: Key.latestAssetSHA256), sha.count == 64 {
            let size = (defaults.object(forKey: Key.latestAssetSize) as? NSNumber)?.int64Value ?? 0
            asset = ReleaseAsset(name: name, downloadURL: url, sha256: sha, size: size)
        }
        let notes = defaults.string(forKey: Key.latestNotes)
        return ReleaseInfo(version: version, pageURL: page ?? UpdateCheck.releasesPage, asset: asset, releaseNotes: notes)
    }

    private func restoreLastResult() {
        guard let release = cachedRelease() else { return }
        setAvailable(UpdateCheck.isNewer(release, than: currentVersion) ? release : nil)
    }

    private func setAvailable(_ release: ReleaseInfo?) {
        guard release != available else { return }
        available = release
        onAvailabilityChanged?()
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var semaphore: DispatchSemaphore?
    private var outcome: Result<Void, Error>?
    private var activeTaskID: Int?
    private var lastReportUptime: TimeInterval = 0

    init(destinationURL: URL, onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
    }

    func runSync(session: URLSession, request: URLRequest) -> Result<Void, Error> {
        runTask(session.downloadTask(with: request))
    }

    func runSync(session: URLSession, resumeData: Data) -> Result<Void, Error> {
        runTask(session.downloadTask(withResumeData: resumeData))
    }

    private func runTask(_ task: URLSessionDownloadTask) -> Result<Void, Error> {
        let sem = DispatchSemaphore(value: 0)
        lock.lock()
        semaphore = sem
        outcome = nil
        activeTaskID = task.taskIdentifier
        lastReportUptime = 0
        lock.unlock()
        task.resume()
        sem.wait()
        lock.lock()
        let result = outcome ?? .failure(UpdateInstallError.downloadFailed)
        lock.unlock()
        return result
    }

    private func finish(taskID: Int, _ result: Result<Void, Error>) {
        lock.lock()
        guard activeTaskID == taskID else { lock.unlock(); return }
        activeTaskID = nil
        outcome = result
        let sem = semaphore
        semaphore = nil
        lock.unlock()
        sem?.signal()
    }

    private func emitProgress(taskID: Int, written: Int64, expected: Int64, force: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard activeTaskID == taskID else { lock.unlock(); return }
        let shouldReport = force || (now - lastReportUptime) >= 0.08 || (expected > 0 && written >= expected)
        if shouldReport { lastReportUptime = now }
        lock.unlock()
        if shouldReport { onProgress(written, expected) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didResumeAtOffset fileOffset: Int64, expectedTotalBytes: Int64) {
        emitProgress(taskID: downloadTask.taskIdentifier, written: fileOffset, expected: expectedTotalBytes, force: true)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        emitProgress(taskID: downloadTask.taskIdentifier, written: totalBytesWritten, expected: totalBytesExpectedToWrite, force: false)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse,
              http.statusCode == 200 || http.statusCode == 206,
              downloadTask.response?.url?.scheme == "https" else {
            finish(taskID: downloadTask.taskIdentifier, .failure(UpdateInstallError.downloadFailed))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: location, to: destinationURL)
            finish(taskID: downloadTask.taskIdentifier, .success(()))
        } catch {
            finish(taskID: downloadTask.taskIdentifier, .failure(UpdateInstallError.downloadFailed))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(taskID: task.taskIdentifier, .failure(error ?? UpdateInstallError.downloadFailed))
    }
}

private enum UpdateInstallError: Error {
    case downloadFailed
    case checksumMismatch
    case extractFailed
    case invalidPackage
    case invalidSignature
    case replaceFailed

    var logTag: String {
        switch self {
        case .downloadFailed:   return "download"
        case .checksumMismatch: return "sha256"
        case .extractFailed:    return "extract"
        case .invalidPackage:   return "package"
        case .invalidSignature: return "codesign"
        case .replaceFailed:    return "replace"
        }
    }

    var userMessage: String {
        switch self {
        case .downloadFailed:   return L("下载失败，请检查网络")
        case .checksumMismatch: return L("安装包完整性校验未通过")
        case .extractFailed:    return L("安装包解压失败")
        case .invalidPackage:   return L("安装包版本或架构校验失败")
        case .invalidSignature: return L("安装包签名校验未通过")
        case .replaceFailed:    return L("替换应用失败，请确认权限")
        }
    }
}
