import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import MSnipCore

/// 本机固定代码签名证书管理与应用续签（纯 Swift 编排系统工具，零拼接 shell 脚本）：
/// - 应用内更新时沿用本机固定证书（精确匹配 `certificate root` SHA-1 指纹）对独立副本重签，失败自动回退未改动官方包；
/// - 提供带前置确认弹窗的 App 内「一键开启升级免重授权限」及「移除证书」完整闭环。
enum LocalCertificateSigner {
    // 1 字节状态位：低 4 位 = 缓存签名类别（0x0F 未初始化），0x40 = 使用本机 MSnip Local Signer，0x80 = 操作进行中
    nonisolated(unsafe) private static var stateBits: UInt8 = 0x0F

    @inline(never)
    private static func ensureCurrentSignatureCached() {
        guard (stateBits & 0x0F) == 0x0F else { return }
        let info = inspectSignature(of: Bundle.main.bundleURL)
        var bits = (stateBits & 0x80) | (info.kind.rawValue & 0x0F)
        if info.isLocalCertificate && info.leafAuthority == UpdateCheck.localSignerCommonName { bits |= 0x40 }
        stateBits = bits
    }

    private static var currentKind: CodeSignatureKind {
        ensureCurrentSignatureCached()
        return CodeSignatureKind(rawValue: stateBits & 0x0F) ?? .unknown
    }

    static var isLocalCertificateSigned: Bool { currentKind == .localCertificate }
    static var isUsingManagedLocalSigner: Bool {
        ensureCurrentSignatureCached()
        return (stateBits & 0x40) != 0
    }

    /// 当前运行包是否可原地原子替换（正式包、非只读挂载/转译目录、且目录可写）
    @inline(never)
    static var canReplaceCurrentBundle: Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") != nil else { return false }
        let appURL = Bundle.main.bundleURL
        guard UpdateCheck.isSelfReplaceable(bundlePath: appURL.path) else { return false }
        let fm = FileManager.default
        return fm.isWritableFile(atPath: appURL.path)
            && fm.isWritableFile(atPath: appURL.deletingLastPathComponent().path)
    }

    /// 当运行的是 `ad-hoc` 正式包，或受管本机证书已被移除且安装目录可原地替换时，允许一键（重新）开启
    @inline(never)
    static var canOfferOneClickEnable: Bool {
        guard canReplaceCurrentBundle else { return false }
        return currentKind == .adHoc || (isUsingManagedLocalSigner && !hasInstalledLocalSignerInKeychain())
    }

    /// 检查登录钥匙串中是否仍存在有效的 `MSnip Local Signer` 身份
    @inline(never)
    static func hasInstalledLocalSignerInKeychain() -> Bool {
        listValidIdentities().contains { $0.name == UpdateCheck.localSignerCommonName }
    }

    // MARK: - 系统工具调用与签名检查

    /// 执行外部系统工具：capture 0=丢弃输出 / 1=读 stdout / 2=读 stderr（单向读避免管道死锁）
    @inline(never)
    static func exec(_ path: String, _ args: [String], _ capture: Int8) -> (Int32, Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        let pipe = (capture != 0) ? Pipe() : nil
        proc.standardOutput = (capture == 1) ? pipe : FileHandle.nullDevice
        proc.standardError = (capture == 2) ? pipe : FileHandle.nullDevice
        do { try proc.run() } catch { return (-1, Data()) }
        let data = pipe?.fileHandleForReading.readDataToEndOfFile() ?? Data()
        proc.waitUntilExit()
        return (proc.terminationStatus, data)
    }

    /// 纯 Swift 模板参数展开（不经过 shell，杜绝注入并避免长 `[String]` 字面量膨胀 `__TEXT`）
    @inline(never)
    private static func execSpec(_ path: String, _ spec: String, _ vars: [String] = [], _ capture: Int8 = 0) -> (Int32, Data) {
        var args: [String] = []
        for token in spec.split(separator: " ") {
            if token.first == "$", let idx = Int(token.dropFirst()), idx >= 1, idx <= vars.count {
                args.append(vars[idx - 1])
            } else {
                args.append(String(token))
            }
        }
        return exec(path, args, capture)
    }

    @inline(never)
    static func makePrivateTempDir(_ tag: String) -> URL? {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("msnip-\(tag)-\(UUID().uuidString)", isDirectory: true)
        return (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil ? dir : nil
    }

    private static func execText(_ path: String, _ spec: String, _ vars: [String] = [], _ capture: Int8 = 1) -> (Int32, String) {
        let (st, data) = execSpec(path, spec, vars, capture)
        return (st, String(decoding: data, as: UTF8.self))
    }

    private static func execOK(_ path: String, _ spec: String, _ vars: [String] = []) -> Bool {
        execSpec(path, spec, vars, 0).0 == 0
    }

    @inline(never)
    static func inspectSignature(of appURL: URL) -> CodeSignatureInfo {
        let (_, dv) = execText("/usr/bin/codesign", "-dvvv $1", [appURL.path], 2)
        let (_, dr) = execText("/usr/bin/codesign", "-dr - $1", [appURL.path], 1)
        return UpdateCheck.parseCodeSignature(codesignOutput: dv, designatedOutput: dr)
    }

    private static func loginKeychainPath() -> String {
        let (st, out) = execText("/usr/bin/security", "login-keychain")
        if st == 0, let parsed = UpdateCheck.parseLoginKeychainPath(securityOutput: out) { return parsed }
        return NSHomeDirectory() + "/Library/Keychains/login.keychain-db"
    }

    private static func listValidIdentities() -> [SigningIdentity] {
        let (st, out) = execText("/usr/bin/security", "find-identity -v -p codesigning")
        return st == 0 ? UpdateCheck.parseSigningIdentities(securityOutput: out) : []
    }

    /// 对临时 Mach-O 副本实际执行签名与严格校验，排除未受信任或私钥不可用的半成品证书
    @inline(never)
    private static func findVerifiedIdentity(in candidates: [SigningIdentity]) -> SigningIdentity? {
        guard !candidates.isEmpty, let dir = makePrivateTempDir("probe") else { return nil }
        defer { try? FileManager.default.removeItem(at: dir) }
        let probePath = dir.path + "/probe"
        guard (try? FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: probePath)) != nil else { return nil }
        for item in candidates {
            if execOK("/usr/bin/codesign", "-f -o runtime -s $1 $2", [item.sha1, probePath]),
               execOK("/usr/bin/codesign", "-v --strict $1", [probePath]) {
                return item
            }
        }
        return nil
    }

    /// 拷贝源 `.app` 至临时目录独立副本、保留并兜底音频 entitlement 后完成重签与严格验证；返回 `(重签路径, 是否用户取消)`
    @inline(never)
    private static func stageAndResign(source: URL, identity: SigningIdentity, in dir: URL) -> (URL?, Bool) {
        let stagedPath = dir.path + "/MSnip.app"
        let staged = URL(fileURLWithPath: stagedPath, isDirectory: true)
        guard exec("/usr/bin/ditto", [source.path, stagedPath], 0).0 == 0 else { return (nil, false) }
        // 浏览器下载的官方包可能仍带 com.apple.quarantine；重签改变 CDHash 后需清掉隔离标记，防止自动重启被 Gatekeeper 拦截
        _ = execSpec("/usr/bin/xattr", "-dr com.apple.quarantine $1", [stagedPath])

        let (extSt, extData) = execSpec("/usr/bin/codesign", "-d --entitlements - --xml $1", [stagedPath], 1)
        let entData = UpdateCheck.resolvedEntitlementsData(extracted: extSt == 0 ? extData : nil)
        let entPath = dir.path + "/e.plist"
        guard (try? entData.write(to: URL(fileURLWithPath: entPath), options: .atomic)) != nil else { return (nil, false) }

        let vars = [entPath, UpdateCheck.bundleIdentifier, identity.sha1, stagedPath]
        let (signSt, signErr): (Int32, String)
        if identity.name == UpdateCheck.localSignerCommonName {
            let first = execText("/usr/bin/codesign", "-f -o runtime --entitlements $1 -i $2 -s $3 --signature-size=2048 $4", vars, 2)
            // 钥匙串拒签/取消（含 errSecInternalComponent）绝不重试，避免二次弹出密码框
            if first.0 != 0 && !UpdateCheck.isUserCancelledTrustError(status: first.0, stderr: first.1)
                && !first.1.contains("errSec") {
                (signSt, signErr) = execText("/usr/bin/codesign", "-f -o runtime --entitlements $1 -i $2 -s $3 $4", vars, 2)
            } else {
                (signSt, signErr) = first
            }
        } else {
            (signSt, signErr) = execText("/usr/bin/codesign", "-f -o runtime --entitlements $1 -i $2 -s $3 $4", vars, 2)
        }
        if signSt != 0 {
            return (nil, UpdateCheck.isUserCancelledTrustError(status: signSt, stderr: signErr))
        }
        guard execOK("/usr/bin/codesign", "-v --deep --strict $1", [stagedPath]) else { return (nil, false) }

        let (postSt, postEntData) = execSpec("/usr/bin/codesign", "-d --entitlements - --xml $1", [stagedPath], 1)
        guard postSt == 0, UpdateCheck.hasAudioInputEntitlement(postEntData) else { return (nil, false) }

        let info = inspectSignature(of: staged)
        guard info.isStableCertificate, info.leafAuthority == identity.name else { return (nil, false) }
        if let rootSHA1 = info.designatedRootSHA1, rootSHA1 != identity.sha1 { return (nil, false) }
        return (staged, false)
    }

    /// 原子替换目标 `.app` 并按签名与根证书指纹变化精确决定是否清理旧 TCC 僵尸记录
    @inline(never)
    static func atomicReplaceAndResetTCC(
        targetAppURL: URL,
        stagedAppURL: URL,
        backupName: String,
        previousSignature: CodeSignatureInfo,
        finalSignature: CodeSignatureInfo
    ) -> Bool {
        let fm = FileManager.default
        guard (try? fm.replaceItemAt(
            targetAppURL,
            withItemAt: stagedAppURL,
            backupItemName: backupName,
            options: .usingNewMetadataOnly
        )) != nil else { return false }
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: targetAppURL.path)
        if UpdateCheck.shouldResetTCCAfterReplace(previous: previousSignature, final: finalSignature) {
            for service in ["ScreenCapture", "Accessibility", "Microphone"] {
                _ = execSpec("/usr/bin/tccutil", "reset $1 $2", [service, UpdateCheck.bundleIdentifier])
            }
        }
        return true
    }

    /// 应用内更新安全续签：在独立副本上尝试用匹配指纹的本机证书重签，任意步骤失败自动回退未改动的官方原包
    @inline(never)
    static func resignStagedUpdateIfApplicable(
        stagedAppURL: URL,
        stageDir: URL,
        currentSignature: CodeSignatureInfo,
        stagedSignature: CodeSignatureInfo
    ) -> (appURL: URL, finalSignature: CodeSignatureInfo) {
        let candidates = UpdateCheck.resignIdentityCandidates(
            current: currentSignature,
            staged: stagedSignature,
            availableIdentities: listValidIdentities()
        )
        guard let identity = findVerifiedIdentity(in: candidates) else {
            return (stagedAppURL, stagedSignature)
        }
        let resignedDir = stageDir.appendingPathComponent("resigned", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: resignedDir, withIntermediateDirectories: true)) != nil,
              let resignedApp = stageAndResign(source: stagedAppURL, identity: identity, in: resignedDir).0 else {
            try? FileManager.default.removeItem(at: resignedDir)
            MSnipLog.warning(.app, "Update resign fallback to ad-hoc")
            return (stagedAppURL, stagedSignature)
        }
        let finalSig = inspectSignature(of: resignedApp)
        MSnipLog.info(.app, "Update resigned: sig=\(finalSig.logTag)")
        return (resignedApp, finalSig)
    }

    // MARK: - App 内确认、一键建证与移除证书

    @MainActor @inline(never)
    private static func confirmAlert(title: String, body: String, confirm: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = body
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: L("取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor @inline(never)
    private static func runAsyncOp(_ work: @escaping @Sendable () -> Int32, onDone: @escaping @MainActor (Int32) -> Void) {
        stateBits |= 0x80
        DispatchQueue.global(qos: .userInitiated).async {
            let code = work()
            DispatchQueue.onMain {
                stateBits &= 0x7F
                onDone(code)
            }
        }
    }

    /// 带前置确认提示的一键开启入口（权限引导窗与设置页共用）；返回 true 表示已开始异步配置，false 表示未开始或用户取消
    @MainActor @inline(never) @discardableResult
    static func confirmAndStartOneClickEnable(onBusyChanged: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard (stateBits & 0x80) == 0 else { return false }
        guard canOfferOneClickEnable else {
            ToastHUD.show(message: L("当前安装位置无法自动启用本机证书"), essential: true)
            return false
        }
        let hasGranted = ScreenCapturer.runtimeVerifiedAccess || CGPreflightScreenCaptureAccess() || AXIsProcessTrusted()
        let body = hasGranted
            ? L("将在本机随机生成专属代码签名证书（仅用于本机签名，不信任网页证书）。首次配置时系统会弹出 2 次确认：第 1 次信任证书（支持触控 ID），第 2 次 codesign 请求密钥时请务必点击「始终允许」，此后更新不再询问。\n\n开启后 MSnip 会自动重启，需重新授权一次；此后每次应用内更新都将自动保留系统权限。")
            : L("将在本机随机生成专属代码签名证书（仅用于本机签名，不信任网页证书）。首次配置时系统会弹出 2 次确认：第 1 次信任证书（支持触控 ID），第 2 次 codesign 请求密钥时请务必点击「始终允许」，此后更新不再询问。\n\n开启后 MSnip 会自动重启，随后再授予录屏与辅助功能权限，此后每次应用内更新都将自动保留授权。")
        guard confirmAlert(title: L("开启升级免重授权限"), body: body, confirm: L("继续开启")) else { return false }

        onBusyChanged(true)
        let reportStage: @Sendable (String, String, Double) -> Void = { msg, sub, prog in
            DispatchQueue.onMain { ToastHUD.showProgress(message: msg, subtitle: sub, progress: prog) }
        }
        ToastHUD.showProgress(
            message: L("正在配置本机签名证书…"),
            subtitle: L("请按系统提示完成 2 次确认（第 2 次请点「始终允许」）"),
            progress: 0.20
        )
        let targetAppURL = Bundle.main.bundleURL
        runAsyncOp({ enablePersistentLocalSigning(targetAppURL: targetAppURL, onStage: reportStage) }) { code in
            onBusyChanged(false)
            let msg = (code == 0) ? L("✓ 已开启升级免重授权限，正在重启 MSnip…")
                : (code == 1 ? L("已取消配置本机证书") : L("开启本机证书失败，请检查钥匙串权限后重试"))
            ToastHUD.show(message: msg, essential: true)
            if code == 0 {
                DispatchQueue.mainAfter(0.25) { MSnipRelauncher.relaunch() }
            }
        }
        return true
    }

    /// 带前置确认的移除本机证书入口（保留当前运行权限，下次更新自动退回官方默认签名）；返回 true 表示已开始异步移除
    @MainActor @inline(never) @discardableResult
    static func confirmAndRemoveLocalSigner(onComplete: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard (stateBits & 0x80) == 0 else { return false }
        guard confirmAlert(
            title: L("移除本机签名证书"),
            body: L("将从登录钥匙串移除「MSnip Local Signer」证书与私钥。当前已授权限不受影响，下次应用内更新时将恢复默认签名。"),
            confirm: L("移除证书")
        ) else { return false }

        runAsyncOp({ removeLocalSignerCertificates() ? 1 : 0 }) { code in
            let removed = (code == 1)
            ToastHUD.show(
                message: removed ? L("✓ 已移除本机签名证书") : L("移除本机证书失败，可在钥匙串访问中手动删除"),
                essential: true
            )
            onComplete(removed)
        }
        return true
    }

    /// 幂等开启流程（后台执行）：0 成功 / 1 用户取消 / 2 失败
    @inline(never)
    private static func enablePersistentLocalSigning(
        targetAppURL: URL,
        onStage: @escaping @Sendable (String, String, Double) -> Void
    ) -> Int32 {
        let currentSig = inspectSignature(of: targetAppURL)
        let existing = UpdateCheck.preferredLocalIdentityCandidates(from: listValidIdentities())
        let identity: SigningIdentity
        var newlyCreatedSHA1: String?
        if !existing.isEmpty {
            onStage(L("正在重签 MSnip…"), L("第 2 步：若弹出 codesign 密码框请点「始终允许」"), 0.55)
        }
        if let verified = findVerifiedIdentity(in: existing) {
            identity = verified
        } else {
            let (created, cancelled) = createAndTrustLocalSignerCertificate(onStage: onStage)
            guard let created else { return cancelled ? 1 : 2 }
            identity = created
            newlyCreatedSHA1 = created.sha1
        }

        // 严禁原地重签运行中的 Bundle.main（Apple Silicon 内核会直接 SIGKILL），必须在独立临时目录重签副本
        onStage(L("正在重签 MSnip…"), L("第 2 步：若弹出 codesign 密码框请点「始终允许」"), 0.72)
        guard let stageDir = makePrivateTempDir("resign") else {
            if let sha = newlyCreatedSHA1 { deleteCertificateIdentity(sha1: sha, in: loginKeychainPath()) }
            return 2
        }
        defer { try? FileManager.default.removeItem(at: stageDir) }
        let (stagedAppURL, signCancelled) = stageAndResign(source: targetAppURL, identity: identity, in: stageDir)
        guard let stagedAppURL else {
            if let sha = newlyCreatedSHA1 { deleteCertificateIdentity(sha1: sha, in: loginKeychainPath()) }
            if !signCancelled { MSnipLog.warning(.app, "Enable local signing failed: resign") }
            return signCancelled ? 1 : 2
        }

        onStage(L("正在替换应用…"), L("即将自动重启 MSnip"), 0.95)
        let finalSig = inspectSignature(of: stagedAppURL)
        guard atomicReplaceAndResetTCC(
            targetAppURL: targetAppURL,
            stagedAppURL: stagedAppURL,
            backupName: "MSnip.app.resign-backup",
            previousSignature: currentSig,
            finalSignature: finalSig
        ) else {
            if let sha = newlyCreatedSHA1 { deleteCertificateIdentity(sha1: sha, in: loginKeychainPath()) }
            MSnipLog.warning(.app, "Enable local signing failed: replace")
            return 2
        }
        MSnipLog.info(.app, "Enabled local signing: sig=\(finalSig.logTag)")
        return 0
    }

    @inline(never)
    private static func createAndTrustLocalSignerCertificate(
        onStage: @escaping @Sendable (String, String, Double) -> Void
    ) -> (SigningIdentity?, Bool) {
        let keychain = loginKeychainPath()
        guard let tmpDir = makePrivateTempDir("certgen") else { return (nil, false) }
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        cleanUntrustedLocalSignerCerts(in: keychain)

        let base = tmpDir.path
        let confPath = base + "/o.cnf", keyPath = base + "/k.pem", certPath = base + "/c.pem"
        let p12Path = base + "/c.p12", passPath = base + "/p.txt"
        let passphrase = UUID().uuidString
        let cnf = "[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=\(UpdateCheck.localSignerCommonName)\nO=MSnip Local Development\n[e]\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\nsubjectKeyIdentifier=hash\n"
        guard (try? Data(cnf.utf8).write(to: URL(fileURLWithPath: confPath))) != nil,
              FileManager.default.createFile(atPath: passPath, contents: Data(passphrase.utf8), attributes: [.posixPermissions: 0o600]),
              execOK("/usr/bin/openssl", "req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout $1 -out $2 -config $3", [keyPath, certPath, confPath]) else {
            MSnipLog.warning(.app, "Enable local signing failed: openssl-req")
            return (nil, false)
        }

        let (_, fpOut) = execText("/usr/bin/openssl", "x509 -noout -fingerprint -sha1 -in $1", [certPath])
        let createdSHA1 = UpdateCheck.parseCertificateSHA1(opensslFingerprintOutput: fpOut)

        let p12Vars = [keyPath, certPath, p12Path, "file:" + passPath]
        let p12OK = execOK("/usr/bin/openssl", "pkcs12 -export -legacy -inkey $1 -in $2 -out $3 -passout $4", p12Vars)
            || execOK("/usr/bin/openssl", "pkcs12 -export -inkey $1 -in $2 -out $3 -passout $4", p12Vars)
        guard p12OK,
              execOK("/usr/bin/security", "import $1 -k $2 -P $3 -T /usr/bin/codesign", [p12Path, keychain, passphrase]) else {
            MSnipLog.warning(.app, "Enable local signing failed: import")
            return (nil, false)
        }

        onStage(L("等待系统信任确认…"), L("第 1 步：请验证密码或触控 ID 信任证书"), 0.45)
        let (trustSt, trustErr) = execText("/usr/bin/security", "add-trusted-cert -r trustRoot -p codeSign -k $1 $2", [keychain, certPath], 2)
        if trustSt != 0 {
            if let sha = createdSHA1 { deleteCertificateIdentity(sha1: sha, in: keychain) }
            let cancelled = UpdateCheck.isUserCancelledTrustError(status: trustSt, stderr: trustErr)
            if !cancelled { MSnipLog.warning(.app, "Enable local signing failed: trust-\(trustSt)") }
            return (nil, cancelled)
        }

        // 新建证书跳过单独的 /usr/bin/true 探针签名，由紧接着的 stageAndResign 一次性完成真实 codesign 与 --deep --strict 校验，
        // 避免尚未写入 apple: 分区前多触发一轮钥匙串密码框（若重签失败由调用方按 newlyCreatedSHA1 立即回滚删除）
        let candidates = UpdateCheck.preferredLocalIdentityCandidates(from: listValidIdentities(), preferredSHA1: createdSHA1)
        if let matched = candidates.first(where: { createdSHA1 == nil || $0.sha1 == createdSHA1 }) {
            return (matched, false)
        }
        if let sha = createdSHA1 { deleteCertificateIdentity(sha1: sha, in: keychain) }
        MSnipLog.warning(.app, "Enable local signing failed: verify")
        return (nil, false)
    }

    private static func findLocalSignerHashes(in keychain: String) -> [String] {
        let (_, findOut) = execText("/usr/bin/security", "find-certificate -a -Z -c $1 $2", [UpdateCheck.localSignerCommonName, keychain])
        return UpdateCheck.parseCertificateSHA1s(securityFindCertificateOutput: findOut)
    }

    private static func cleanUntrustedLocalSignerCerts(in keychain: String) {
        let valid = listValidIdentities()
        for sha in findLocalSignerHashes(in: keychain) where !valid.contains(where: { $0.sha1 == sha }) {
            deleteCertificateIdentity(sha1: sha, in: keychain)
        }
    }

    private static func removeLocalSignerCertificates() -> Bool {
        let keychain = loginKeychainPath()
        let hashes = findLocalSignerHashes(in: keychain)
        guard !hashes.isEmpty else { return true }
        var allOK = true
        for sha in hashes where !deleteCertificateIdentity(sha1: sha, in: keychain) { allOK = false }
        return allOK && !hasInstalledLocalSignerInKeychain()
    }

    @discardableResult
    private static func deleteCertificateIdentity(sha1: String, in keychain: String) -> Bool {
        execOK("/usr/bin/security", "delete-identity -Z $1 $2", [sha1, keychain])
            || execOK("/usr/bin/security", "delete-certificate -Z $1 $2", [sha1, keychain])
    }
}
