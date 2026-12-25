import Foundation
import MSnipCore

/// 检查更新：版本号解析与比较、GitHub 发布信息解析（含不可信链接与预发布过滤）、检查间隔
func testUpdateCheck() {
    // 1) 版本号：允许 v 前缀，缺的段补 0，逐段按数字而不是按字符串比较
    check(AppVersion("v1.2.0")?.description == "1.2.0" && AppVersion("1.2")?.components == [1, 2], "应解析 v 前缀与两段版本号")
    check(AppVersion("1.2") == AppVersion("1.2.0"), "1.2 与 1.2.0 应视为同一版本")
    check(AppVersion("1.10.0")! > AppVersion("1.9.9")!, "1.10.0 应比 1.9.9 新（按数字而非字符串比较）")
    check(AppVersion("2.0")! > AppVersion("1.99.99")! && AppVersion("1.1.1")! > AppVersion("1.1")!, "主版本与补丁号比较应正确")
    for bad in ["", "v", "1.x", "1.2.0-beta", "+1.0", "1..2", "1.2.3.4.5", "nightly"] {
        check(AppVersion(bad) == nil, "不规范的版本号应解析失败: '\(bad)'")
    }

    // 2) GitHub releases/latest 响应
    func json(_ obj: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: obj) }
    let ok = UpdateCheck.parseLatestRelease(json([
        "tag_name": "v1.2.0", "html_url": "https://github.com/xy-tuoren/MSnip/releases/tag/v1.2.0",
        "draft": false, "prerelease": false
    ]))
    check(ok?.version == AppVersion("1.2.0") && ok?.pageURL.absoluteString == "https://github.com/xy-tuoren/MSnip/releases/tag/v1.2.0",
          "正式版应解析出版本号与本仓库发布页")
    check(UpdateCheck.parseLatestRelease(json(["tag_name": "v1.3.0", "prerelease": true])) == nil, "预发布版不应提醒")
    check(UpdateCheck.parseLatestRelease(json(["tag_name": "v1.3.0", "draft": true])) == nil, "草稿不应提醒")
    check(UpdateCheck.parseLatestRelease(json(["tag_name": "nightly"])) == nil, "不规范的标签不应提醒")
    check(UpdateCheck.parseLatestRelease(Data("not json".utf8)) == nil && UpdateCheck.parseLatestRelease(json(["name": "x"])) == nil,
          "无法解析或缺少 tag_name 时应返回 nil")
    for untrusted in ["https://evil.example/xy-tuoren/MSnip/releases/tag/v9", "http://github.com/xy-tuoren/MSnip/releases/tag/v9",
                      "https://github.com/someone/MSnip/releases/tag/v9", "javascript:alert(1)"] {
        let r = UpdateCheck.parseLatestRelease(json(["tag_name": "v9.0.0", "html_url": untrusted]))
        check(r?.pageURL == UpdateCheck.releasesPage, "不可信的发布页链接应改用固定的最新发布页: \(untrusted)")
    }

    // 3) 是否比当前版本新：开发构建（读不到版本号）一律不提醒
    let release = ReleaseInfo(version: AppVersion("1.2.0")!, pageURL: UpdateCheck.releasesPage)
    check(UpdateCheck.isNewer(release, than: "1.1.0") && !UpdateCheck.isNewer(release, than: "1.2"), "只有更新的版本才提醒")
    check(!UpdateCheck.isNewer(release, than: "1.3.0") && !UpdateCheck.isNewer(release, than: nil) && !UpdateCheck.isNewer(release, than: "dev"),
          "已是更新版本或开发构建时不应提醒")

    // 4) 检查间隔：默认 24 小时、菜单展开 10 分钟冷却、点击更新前 30 秒新鲜期；从没查过或时间回拨时立即重查
    let now = Date()
    check(UpdateCheck.menuRefreshInterval == 10 * 60, "菜单展开刷新冷却间隔应为 10 分钟")
    check(UpdateCheck.preInstallFreshnessWindow == 30, "点击更新前缓存新鲜期应为 30 秒")
    check(UpdateCheck.isDue(lastCheck: nil, now: now), "从没检查过应立即检查")
    check(!UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-3600), now: now), "1 小时前刚查过不应再查")
    check(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-25 * 3600), now: now), "超过 24 小时应再查")
    check(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(3600), now: now), "上次检查时间在未来（时间回拨）应立即检查")
    check(UpdateCheck.isDue(lastCheck: nil, now: now, interval: UpdateCheck.menuRefreshInterval), "菜单刷新从未查过应立即检查")
    check(!UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-599), now: now, interval: UpdateCheck.menuRefreshInterval), "未满 10 分钟冷却不应再查")
    check(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-600), now: now, interval: UpdateCheck.menuRefreshInterval), "满 10 分钟冷却应再查")
    check(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(60), now: now, interval: UpdateCheck.menuRefreshInterval), "菜单刷新遇系统时间回拨应立即检查")
    check(!UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-29), now: now, interval: UpdateCheck.preInstallFreshnessWindow), "30 秒内缓存视为新鲜，无需二次核验")
    check(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-30), now: now, interval: UpdateCheck.preInstallFreshnessWindow), "满 30 秒缓存过期，安装前应重新核验")

    // 5) 安装包资产解析与安全边界（架构匹配、可信下载地址、64 位 SHA-256 摘要）
    let armSha = String(repeating: "a", count: 64)
    let x64Sha = String(repeating: "b", count: 64)
    let withAssets = json([
        "tag_name": "v1.2.0",
        "html_url": "https://github.com/xy-tuoren/MSnip/releases/tag/v1.2.0",
        "assets": [
            [
                "name": "MSnip-v1.2.0-macOS-arm64.zip",
                "browser_download_url": "https://github.com/xy-tuoren/MSnip/releases/download/v1.2.0/MSnip-v1.2.0-macOS-arm64.zip",
                "digest": "sha256:\(armSha.uppercased())",
                "size": 1_555_975
            ],
            [
                "name": "MSnip-v1.2.0-macOS-x86_64.zip",
                "browser_download_url": "https://github.com/xy-tuoren/MSnip/releases/download/v1.2.0/MSnip-v1.2.0-macOS-x86_64.zip",
                "digest": "sha256:\(x64Sha)",
                "size": 1_844_198
            ]
        ]
    ])
    let parsedArm = UpdateCheck.parseLatestRelease(withAssets, arch: "arm64")
    check(parsedArm?.asset?.name == "MSnip-v1.2.0-macOS-arm64.zip" && parsedArm?.asset?.sha256 == armSha && parsedArm?.asset?.size == 1_555_975,
          "应按 arm64 匹配对应安装包并规范化小写 SHA-256")
    let parsedX64 = UpdateCheck.parseLatestRelease(withAssets, arch: "x86_64")
    check(parsedX64?.asset?.name == "MSnip-v1.2.0-macOS-x86_64.zip" && parsedX64?.asset?.sha256 == x64Sha,
          "应按 x86_64 匹配对应安装包")

    let badAssetHost = json([
        "tag_name": "v1.2.0",
        "assets": [[
            "name": "MSnip-v1.2.0-macOS-arm64.zip",
            "browser_download_url": "https://evil.example/MSnip-v1.2.0-macOS-arm64.zip",
            "digest": "sha256:\(armSha)"
        ]]
    ])
    check(UpdateCheck.parseLatestRelease(badAssetHost, arch: "arm64")?.asset == nil, "不可信主机的安装包下载链接必须被拒绝")

    let badDigest = json([
        "tag_name": "v1.2.0",
        "assets": [[
            "name": "MSnip-v1.2.0-macOS-arm64.zip",
            "browser_download_url": "https://github.com/xy-tuoren/MSnip/releases/download/v1.2.0/MSnip-v1.2.0-macOS-arm64.zip",
            "digest": "sha256:short"
        ]]
    ])
    check(UpdateCheck.parseLatestRelease(badDigest, arch: "arm64")?.asset == nil, "缺少合法 64 位 SHA-256 摘要时必须拒绝自动安装")

    // 5b) 官网边缘缓存镜像双通道映射、候选优先级与可重试网络错误分类
    check(UpdateCheck.releaseAPIEndpoints == [UpdateCheck.mirrorLatestReleaseAPI, UpdateCheck.latestReleaseAPI],
          "检查更新端点应优先官网镜像、回退 GitHub 官方 API")
    if let armAsset = parsedArm?.asset {
        let candidates = UpdateCheck.downloadCandidates(for: armAsset)
        check(candidates.count == 2
              && candidates[0].absoluteString == "https://msnip.online/dl/v1.2.0/MSnip-v1.2.0-macOS-arm64.zip"
              && candidates[1] == armAsset.downloadURL,
              "arm64 安装包应优先映射官网边缘镜像并保留 GitHub 官方直链作为回退")
    } else {
        check(false, "parsedArm?.asset 不应为空")
    }
    if let x64Asset = parsedX64?.asset {
        let candidates = UpdateCheck.downloadCandidates(for: x64Asset)
        check(candidates.count == 2
              && candidates[0].absoluteString == "https://msnip.online/dl/v1.2.0/MSnip-v1.2.0-macOS-x86_64.zip"
              && candidates[1] == x64Asset.downloadURL,
              "x86_64 安装包应优先映射官网边缘镜像并保留 GitHub 官方直链作为回退")
    } else {
        check(false, "parsedX64?.asset 不应为空")
    }
    for badMirrorSource in [
        "https://evil.example/xy-tuoren/MSnip/releases/download/v1.2.0/MSnip-v1.2.0-macOS-arm64.zip",
        "https://github.com/xy-tuoren/MSnip/releases/download/v1.2.0/MSnip-v1.1.0-macOS-arm64.zip",
        "https://github.com/xy-tuoren/MSnip/releases/download/v1.2.0/MSnip-v1.2.0-macOS-universal.zip",
        "https://github.com/xy-tuoren/MSnip/releases/download/v1.2.0-beta/MSnip-v1.2.0-beta-macOS-arm64.zip",
        "https://github.com/xy-tuoren/MSnip/releases/download/v1.2.0/sub/MSnip-v1.2.0-macOS-arm64.zip",
        "http://github.com/xy-tuoren/MSnip/releases/download/v1.2.0/MSnip-v1.2.0-macOS-arm64.zip"
    ] {
        check(UpdateCheck.mirrorDownloadURL(for: URL(string: badMirrorSource)!) == nil,
              "不合规或跨版本直链不得映射为官网镜像: \(badMirrorSource)")
    }
    check(UpdateCheck.isRetryableDownloadError(URLError(.timedOut))
          && UpdateCheck.isRetryableDownloadError(URLError(.networkConnectionLost))
          && UpdateCheck.isRetryableDownloadError(URLError(.cannotConnectToHost)),
          "超时与断连应判为可重试/断点续传网络错误")
    check(!UpdateCheck.isRetryableDownloadError(URLError(.cancelled))
          && !UpdateCheck.isRetryableDownloadError(URLError(.badURL))
          && !UpdateCheck.isRetryableDownloadError(NSError(domain: "test", code: 1)),
          "主动取消或非网络瞬时错误不应触发重试")

    // 6) 原地替换路径校验、Team ID 解析与 Mach-O 架构魔数校验
    check(UpdateCheck.isSelfReplaceable(bundlePath: "/Applications/MSnip.app"), "/Applications/MSnip.app 应允许原地替换")
    check(UpdateCheck.isSelfReplaceable(bundlePath: "/Users/xy/Applications/MSnip.app"), "用户目录 Applications 应允许原地替换")
    check(!UpdateCheck.isSelfReplaceable(bundlePath: "/private/var/folders/xx/AppTranslocation/123/d/MSnip.app"), "App Translocation 路径应拒绝原地替换")
    check(!UpdateCheck.isSelfReplaceable(bundlePath: "/Volumes/MSnip/MSnip.app"), "挂载卷路径应拒绝原地替换")
    check(!UpdateCheck.isSelfReplaceable(bundlePath: "/Users/xy/code/MSnip/.build/debug/MSnip"), "非 .app 开发二进制应拒绝原地替换")

    check(UpdateCheck.parseTeamIdentifier(codesignOutput: "Format=app bundle\nTeamIdentifier=ABC1234567\n") == "ABC1234567", "应提取 Developer ID TeamIdentifier")
    check(UpdateCheck.parseTeamIdentifier(codesignOutput: "Signature=adhoc\nTeamIdentifier=not set\n") == nil, "ad-hoc / 本地签名 not set 应返回 nil")
    check(UpdateCheck.isAdHocSigned(codesignOutput: "Format=app bundle\nSignature=adhoc\nTeamIdentifier=not set\n"), "应识别 ad-hoc 签名")
    check(!UpdateCheck.isAdHocSigned(codesignOutput: "Authority=Developer ID Application: Foo\nTeamIdentifier=ABC1234567\n"), "Developer ID 不应判为 ad-hoc")
    check(!UpdateCheck.isAdHocSigned(codesignOutput: "Authority=MSnip Local Signer\nTeamIdentifier=not set\n"), "本地证书签名不应判为 ad-hoc")
    check(UpdateCheck.parseAdHocCDHash(codesignOutput: "CDHash=22d4a9bd47046e551ae99cc63e613ef60d6d7933\nSignature=adhoc\n") == "22d4a9bd47046e551ae99cc63e613ef60d6d7933", "应提取 ad-hoc 二进制 CDHash")
    check(UpdateCheck.parseAdHocCDHash(codesignOutput: "CDHash=22d4a9bd47046e551ae99cc63e613ef60d6d7933\nAuthority=MSnip Local Signer\n") == nil, "非 ad-hoc 签名不得返回需重置的 CDHash")

    let armHeader = Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01])
    let x64Header = Data([0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01])
    check(UpdateCheck.matchesMachOArchitecture(headerData: armHeader, arch: "arm64"), "应识别 arm64 64 位 Mach-O 头")
    check(!UpdateCheck.matchesMachOArchitecture(headerData: x64Header, arch: "arm64"), "arm64 不应接受 x86_64 二进制")
    check(UpdateCheck.matchesMachOArchitecture(headerData: x64Header, arch: "x86_64"), "应识别 x86_64 64 位 Mach-O 头")
    check(!UpdateCheck.matchesMachOArchitecture(headerData: Data([0x00, 0x01]), arch: "arm64"), "截断数据应校验失败")

    // 7) GitHub Release 更新说明 Markdown 清洗与摘要提炼（供版本胶囊悬停气泡展示）
    let rawBody = """
    <!-- release comment -->
    ### ✨ 新功能
    - 新增 **鼠标划词悬浮译标**：支持 `24×24` 圆形微译标与 [设置入口](https://github.com/xy-tuoren/MSnip)。
    - 重构双栏「识字与翻译」窗口，顶栏更清爽。

    ### 🛠 修复
    - 修复输入框失焦问题。
    - 优化长截图拼接性能。
    - 改进表格识别准确率。
    - 第六条会被省略。

    ### 下载说明
    - Apple 芯片：`MSnip-v1.1.1-macOS-arm64.zip`
    """
    let withBody = UpdateCheck.parseLatestRelease(json([
        "tag_name": "v1.1.1",
        "html_url": "https://github.com/xy-tuoren/MSnip/releases/tag/v1.1.1",
        "body": rawBody
    ]))
    let notes = withBody?.releaseNotes ?? ""
    check(!notes.isEmpty, "应从 releases/latest 的 body 中提炼出更新摘要")
    check(!notes.contains("<!--") && !notes.contains("**") && !notes.contains("`") && !notes.contains("https://"),
          "更新摘要应去除 HTML 注释、Markdown 粗体/反引号与链接 URL")
    check(!notes.contains("下载说明") && !notes.contains("arm64.zip"), "更新摘要应在「下载说明」模板段之前截止")
    check(notes.contains("鼠标划词悬浮译标") && notes.contains("设置入口"), "更新摘要应保留正文与链接文案")
    let noteLines = notes.split(separator: "\n")
    check(noteLines.count == 5 && notes.hasSuffix("…"), "超过最大行数时应截断至 5 行并标出省略号")
    check(UpdateCheck.summarizeReleaseNotes("<!-- only comment -->\n### 下载说明\n- zip") == nil,
          "仅含注释与下载模板时应返回 nil")
    let plainNotes = UpdateCheck.summarizeReleaseNotes("修复启动偶发闪退与内存占用问题。")
    check(plainNotes == "· 修复启动偶发闪退与内存占用问题。", "无列表符号的纯文本更新说明也应提取为单条要点")

    // 8) 加固运行时麦克风权限声明文件完整性守门 (#40)
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let entitlementsURL = repoRoot.appendingPathComponent("Resources/MSnip.entitlements")
    if let entData = try? Data(contentsOf: entitlementsURL),
       let entDict = (try? PropertyListSerialization.propertyList(from: entData, format: nil)) as? [String: Any] {
        check(entDict["com.apple.security.device.audio-input"] as? Bool == true,
              "Resources/MSnip.entitlements 必须声明 com.apple.security.device.audio-input = true 以支持加固运行时下申请麦克风权限")
    } else {
        check(false, "Resources/MSnip.entitlements 必须存在且为合法的 PropertyList XML")
    }

    // 9) 代码签名类别解析、designated root SHA-1 指纹与防降级校验
    let devIDOutput = """
    Executable=/Applications/MSnip.app/Contents/MacOS/MSnip
    Identifier=top.xy.msnip
    Format=app bundle with Mach-O thin (arm64)
    CDHash=1111111111111111111111111111111111111111
    Authority=Developer ID Application: Example Studio (TEAM123456)
    Authority=Developer ID Certification Authority
    Authority=Apple Root CA
    TeamIdentifier=TEAM123456
    """
    let devIDOtherTeamOutput = """
    Identifier=top.xy.msnip
    Authority=Developer ID Application: Evil Corp (EVIL999999)
    TeamIdentifier=EVIL999999
    """
    let appleDevOutput = """
    Executable=/Applications/MSnip.app/Contents/MacOS/MSnip
    Identifier=top.xy.msnip
    Authority=Apple Development: dev@example.com (DEV1234567)
    Authority=Apple Worldwide Developer Relations Certification Authority
    TeamIdentifier=MYTEAM8888
    """
    let localSignerOutput = """
    Executable=/Applications/MSnip.app/Contents/MacOS/MSnip
    Identifier=top.xy.msnip
    Authority=MSnip Local Signer
    TeamIdentifier=not set
    """
    let rootHexA = String(repeating: "A", count: 40)
    let rootHexB = String(repeating: "B", count: 40)
    let rootHexC = String(repeating: "C", count: 40)
    let localSignerDRA = "designated => identifier \"top.xy.msnip\" and certificate root = H\"\(rootHexA.lowercased())\"\n"
    let localSignerDRC = "designated => identifier \"top.xy.msnip\" and certificate root = H\"\(rootHexC.lowercased())\"\n"
    let adHocOutput = """
    Executable=/Applications/MSnip.app/Contents/MacOS/MSnip
    Identifier=top.xy.msnip
    Signature=adhoc
    CDHash=22d4a9bd47046e551ae99cc63e613ef60d6d7933
    TeamIdentifier=not set
    """

    let devIDSig = UpdateCheck.parseCodeSignature(codesignOutput: devIDOutput)
    let devIDOtherSig = UpdateCheck.parseCodeSignature(codesignOutput: devIDOtherTeamOutput)
    let appleDevSig = UpdateCheck.parseCodeSignature(codesignOutput: appleDevOutput)
    let localSignerSigA = UpdateCheck.parseCodeSignature(codesignOutput: localSignerOutput, designatedOutput: localSignerDRA)
    let localSignerSigC = UpdateCheck.parseCodeSignature(codesignOutput: localSignerOutput, designatedOutput: localSignerDRC)
    let adHocSig = UpdateCheck.parseCodeSignature(codesignOutput: adHocOutput)

    check(devIDSig.kind == .developerID && devIDSig.teamIdentifier == "TEAM123456" && devIDSig.isDeveloperID && devIDSig.isStableCertificate && devIDSig.logTag == "devid",
          "应准确识别官方 Developer ID Application 签名与 Team ID")
    check(appleDevSig.kind == .localCertificate && appleDevSig.leafAuthority == "Apple Development: dev@example.com (DEV1234567)"
          && appleDevSig.teamIdentifier == "MYTEAM8888" && appleDevSig.isLocalCertificate && !appleDevSig.isDeveloperID && appleDevSig.logTag == "local",
          "带 TeamIdentifier 的 Apple Development 应归类为本机固定证书而非 Developer ID")
    check(localSignerSigA.kind == .localCertificate && localSignerSigA.leafAuthority == "MSnip Local Signer"
          && localSignerSigA.teamIdentifier == nil && localSignerSigA.designatedRootSHA1 == rootHexA,
          "MSnip Local Signer 应归类为本机固定证书并解析出大写 certificate root SHA-1 指纹")
    check(adHocSig.kind == .adHoc && adHocSig.isAdHoc && !adHocSig.isStableCertificate && adHocSig.cdHash == "22d4a9bd47046e551ae99cc63e613ef60d6d7933",
          "ad-hoc 签名应准确识别并提取 CDHash")

    // 防降级校验
    check(UpdateCheck.validateUpdateSignature(current: devIDSig, staged: devIDSig), "相同 Team ID 的 Developer ID 升级应通过")
    check(!UpdateCheck.validateUpdateSignature(current: devIDSig, staged: adHocSig), "Developer ID 绝不可降级为 ad-hoc")
    check(!UpdateCheck.validateUpdateSignature(current: devIDSig, staged: devIDOtherSig), "Developer ID 绝不可切换至其他 Team ID")
    check(!UpdateCheck.validateUpdateSignature(current: devIDSig, staged: appleDevSig), "Developer ID 绝不可降级为 Apple Development")
    check(!UpdateCheck.validateUpdateSignature(current: devIDSig, staged: localSignerSigA), "Developer ID 绝不可降级为本机自签证书")
    check(UpdateCheck.validateUpdateSignature(current: appleDevSig, staged: adHocSig),
          "Apple Development 本地签名包升级官方 ad-hoc 更新包不得再误抛 invalidSignature")
    check(UpdateCheck.validateUpdateSignature(current: localSignerSigA, staged: adHocSig),
          "MSnip Local Signer 本机签名包应允许接收官方 ad-hoc 更新包")
    check(UpdateCheck.validateUpdateSignature(current: adHocSig, staged: adHocSig)
          && UpdateCheck.validateUpdateSignature(current: adHocSig, staged: devIDSig),
          "ad-hoc 包应允许升级至官方 ad-hoc 或 Developer ID 包")

    // 10) 钥匙串身份解析与指纹优先续签候选选择
    let securityList = """
      1) \(rootHexC) "MSnip Local Signer"
      2) \(rootHexA) "MSnip Local Signer"
      3) \(rootHexB) "Apple Development: dev@example.com (DEV1234567)"
      4) DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD "MSnip Local Signer" (CSSMERR_TP_NOT_TRUSTED)
      5) NOTAHEX "Broken"
         3 valid identities found
    """
    let identities = UpdateCheck.parseSigningIdentities(securityOutput: securityList)
    check(identities.count == 3 && identities[0].sha1 == rootHexC && identities[1].sha1 == rootHexA && identities[2].sha1 == rootHexB,
          "应解析有效 40 位 SHA-1 身份并过滤 CSSMERR 未受信任条目与非法行")

    let resignForLocalA = UpdateCheck.resignIdentityCandidates(current: localSignerSigA, staged: adHocSig, availableIdentities: identities)
    check(resignForLocalA.map(\.sha1) == [rootHexA, rootHexC],
          "存在多张同名 MSnip Local Signer 时应优先匹配当前运行包的 certificate root SHA-1 指纹")
    let resignForAppleDev = UpdateCheck.resignIdentityCandidates(current: appleDevSig, staged: adHocSig, availableIdentities: identities)
    check(resignForAppleDev.map(\.name) == ["Apple Development: dev@example.com (DEV1234567)"],
          "Apple Development 运行包升级时应精确沿用当前同名证书")
    let resignForAdHocWithLocal = UpdateCheck.resignIdentityCandidates(current: adHocSig, staged: adHocSig, availableIdentities: identities)
    check(resignForAdHocWithLocal.map(\.name) == ["MSnip Local Signer", "MSnip Local Signer"],
          "ad-hoc 运行包在钥匙串已有可用 MSnip Local Signer 时应选用它重签")
    check(UpdateCheck.resignIdentityCandidates(current: adHocSig, staged: adHocSig, availableIdentities: [identities[2]]).isEmpty,
          "ad-hoc 运行包在没有 MSnip Local Signer 时不得擅自选用其他开发证书")
    check(UpdateCheck.resignIdentityCandidates(current: localSignerSigA, staged: devIDSig, availableIdentities: identities).isEmpty,
          "下载包已是官方 Developer ID 时绝不用本机证书覆写")

    let preferredForEnable = UpdateCheck.preferredLocalIdentityCandidates(from: [identities[2], identities[0], identities[1]], preferredSHA1: rootHexA)
    check(preferredForEnable.map(\.sha1) == [rootHexA, rootHexC, rootHexB],
          "一键开启应优先使用指定指纹，其次 MSnip Local Signer，再其次 Apple Development")

    // 11) tccutil reset 精确跳过判定（含同名不同指纹证书必须重置）
    check(!UpdateCheck.shouldResetTCCAfterReplace(previous: localSignerSigA, final: localSignerSigA),
          "同一 MSnip Local Signer（同名且根证书指纹一致）续签绝不可调用 tccutil reset")
    check(UpdateCheck.shouldResetTCCAfterReplace(previous: localSignerSigA, final: localSignerSigC),
          "同名 MSnip Local Signer 但根证书 SHA-1 指纹已变化时必须清理旧 TCC 僵尸记录")
    check(!UpdateCheck.shouldResetTCCAfterReplace(previous: appleDevSig, final: appleDevSig),
          "同 Apple Development 证书续签绝不可调用 tccutil reset")
    check(!UpdateCheck.shouldResetTCCAfterReplace(previous: devIDSig, final: devIDSig),
          "同 Developer ID 续签绝不可调用 tccutil reset")
    check(UpdateCheck.shouldResetTCCAfterReplace(previous: adHocSig, final: localSignerSigA),
          "从 ad-hoc 首次切换为本机固定证书时须清理旧 ad-hoc 僵尸 TCC 记录")
    check(UpdateCheck.shouldResetTCCAfterReplace(previous: localSignerSigA, final: adHocSig),
          "续签失败回退为官方 ad-hoc 包时须清理旧 TCC 记录")
    check(UpdateCheck.shouldResetTCCAfterReplace(previous: adHocSig, final: adHocSig),
          "ad-hoc 升级到新 ad-hoc 时须清理旧 CDHash 僵尸 TCC 记录")
    check(UpdateCheck.shouldResetTCCAfterReplace(previous: appleDevSig, final: localSignerSigA),
          "更换不同本机证书身份时须清理旧 TCC 记录")

    // 12) Entitlements 保留/兜底、登录钥匙串解析、证书 SHA-1 与取消检测
    let fallbackEnt = UpdateCheck.resolvedEntitlementsData(extracted: nil)
    check(UpdateCheck.hasAudioInputEntitlement(fallbackEnt), "空 entitlements 必须兜底补齐 com.apple.security.device.audio-input = true")
    check(UpdateCheck.hasAudioInputEntitlement(UpdateCheck.resolvedEntitlementsData(extracted: Data("not-a-plist".utf8))),
          "损坏 entitlements 必须安全回退默认 plist")
    let customPlist = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>
    """.utf8)
    let mergedEnt = UpdateCheck.resolvedEntitlementsData(extracted: customPlist)
    let mergedDict = (try? PropertyListSerialization.propertyList(from: mergedEnt, format: nil)) as? [String: Any]
    check(mergedDict?["com.apple.security.cs.allow-jit"] as? Bool == true
          && mergedDict?["com.apple.security.device.audio-input"] as? Bool == true,
          "缺音频项的合法 entitlements 应保留原有键值并补齐音频权限")

    let fp = "SHA1 Fingerprint=AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01\n"
    check(UpdateCheck.parseCertificateSHA1(opensslFingerprintOutput: fp) == "ABCDEF0123456789ABCDEF0123456789ABCDEF01",
          "应正确提取 openssl SHA-1 指纹用于失败时清理半成品证书")
    let findCertOut = """
    SHA-256 hash: 0000
    SHA-1 hash: 1111111111111111111111111111111111111111
    keychain: "/Users/test/Library/Keychains/login.keychain-db"
    SHA-1 hash: 2222222222222222222222222222222222222222
    """
    check(UpdateCheck.parseCertificateSHA1s(securityFindCertificateOutput: findCertOut)
          == [String(repeating: "1", count: 40), String(repeating: "2", count: 40)],
          "应提取所有待清理的半成品证书 SHA-1 列表")
    check(UpdateCheck.parseLoginKeychainPath(securityOutput: "    \"/Users/xy/Library/Keychains/login.keychain-db\"\n")
          == "/Users/xy/Library/Keychains/login.keychain-db",
          "应解析 security login-keychain 返回的带引号路径")
    check(UpdateCheck.parseLoginKeychainPath(securityOutput: "  \"/Users/legacy/Library/Keychains/login.keychain\"\n")
          == "/Users/legacy/Library/Keychains/login.keychain",
          "应兼容老账号的 login.keychain 路径")
    check(UpdateCheck.isUserCancelledTrustError(status: 1, stderr: "SecTrustSettingsSetTrustSettings: User canceled the operation."),
          "应识别系统信任弹窗取消错误")
    check(UpdateCheck.isUserCancelledTrustError(status: 128, stderr: ""), "退出码 128 应识别为用户取消")
    check(!UpdateCheck.isUserCancelledTrustError(status: 0, stderr: "")
          && !UpdateCheck.isUserCancelledTrustError(status: 1, stderr: "permission denied"),
          "成功或其他错误不得误判为用户取消")
}
