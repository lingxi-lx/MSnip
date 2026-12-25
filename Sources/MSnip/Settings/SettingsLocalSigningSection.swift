import AppKit
import Foundation
import MSnipCore

/// 设置「通用」页「系统权限」卡片与本机固定证书（升级免重授权限）入口
extension TranslationSettingsWindow {
    @inline(never)
    func buildPermissionsCard(y: CGFloat, cardX: CGFloat, cardW: CGFloat, in content: NSView) -> GeekCardView {
        let enabled = LocalCertificateSigner.isLocalCertificateSigned
        let showLocalSigning = enabled || LocalCertificateSigner.canOfferOneClickEnable
        let permCard = makeSettingsCard(title: L("系统权限"), rows: showLocalSigning ? 3 : 2, y: y, cardX: cardX, cardW: cardW, in: content)

        screenPermRow = addPermissionStatusRow(0, cardW: cardW, tip: nil, in: permCard)
        screenPermBtn = addPermissionActionBtn(0, cardW: cardW, title: L("前往开启"), style: .accent, fit: false, in: permCard) { [weak self] in
            self?.onOpenPermissionGuide?(.screenRecording)
        }
        axPermRow = addPermissionStatusRow(1, cardW: cardW, tip: L("用于窗口与控件自动吸附、选区读取与划词工具条、译文一键回填，以及编辑器内置终端粘贴适配"), in: permCard)
        axPermBtn = addPermissionActionBtn(1, cardW: cardW, title: L("前往开启"), style: .subtle, fit: false, in: permCard) { [weak self] in
            self?.onOpenPermissionGuide?(.accessibility)
        }

        if showLocalSigning {
            let row = addPermissionStatusRow(2, cardW: cardW, tip: L("配置本机固定证书，后续应用内更新自动保留系统权限"), in: permCard)
            if enabled {
                let usingManaged = LocalCertificateSigner.isUsingManagedLocalSigner
                let hasKeychainCert = usingManaged && LocalCertificateSigner.hasInstalledLocalSignerInKeychain()
                let certRemoved = usingManaged && !hasKeychainCert
                let canReenable = certRemoved && LocalCertificateSigner.canReplaceCurrentBundle
                let hasActionButton = hasKeychainCert || canReenable
                GeekDotLabel.update(
                    row,
                    dotColor: certRemoved ? (canReenable ? GeekTheme.amber : GeekTheme.inkMuted) : GeekTheme.emerald,
                    text: L("升级免重授权限"),
                    detail: certRemoved ? L("证书已移除") : L("已开启"),
                    alignDetailRight: !hasActionButton
                )
                if hasKeychainCert {
                    let actionBtn = addPermissionActionBtn(2, cardW: cardW, title: L("移除证书"), style: .subtle, fit: true, in: permCard) {}
                    actionBtn.onClick = { [weak self, weak row, weak actionBtn] in
                        guard let self, let row, let actionBtn else { return }
                        self.autoClose.cancel(); self.autoCloseGraceToken &+= 1; self.isSuppressingAutoClose = true
                        let started = LocalCertificateSigner.confirmAndRemoveLocalSigner { [weak self, weak row, weak actionBtn] removed in
                            guard let self else { return }
                            if removed, let row, let actionBtn {
                                let canReenableNow = LocalCertificateSigner.canReplaceCurrentBundle
                                GeekDotLabel.update(
                                    row,
                                    dotColor: canReenableNow ? GeekTheme.amber : GeekTheme.inkMuted,
                                    text: L("升级免重授权限"),
                                    detail: L("证书已移除"),
                                    alignDetailRight: !canReenableNow
                                )
                                if canReenableNow {
                                    actionBtn.title = L("一键开启")
                                    self.resizePermissionBtn(actionBtn, cardW: cardW)
                                    actionBtn.isEnabled = true
                                    self.bindOneClickEnable(actionBtn, cardW: cardW)
                                } else {
                                    actionBtn.isHidden = true
                                }
                            } else {
                                actionBtn?.isEnabled = true
                            }
                            self.beginShowingAutoCloseGrace(duration: 0.18)
                        }
                        if started {
                            actionBtn.isEnabled = false
                        } else {
                            self.beginShowingAutoCloseGrace(duration: 0.18)
                        }
                    }
                } else if canReenable {
                    let btn = addPermissionActionBtn(2, cardW: cardW, title: L("一键开启"), style: .subtle, fit: true, in: permCard) {}
                    bindOneClickEnable(btn, cardW: cardW)
                }
            } else {
                GeekDotLabel.update(row, dotColor: GeekTheme.amber, text: L("升级免重授权限"), detail: "")
                let btn = addPermissionActionBtn(2, cardW: cardW, title: L("一键开启"), style: .subtle, fit: true, in: permCard) {}
                bindOneClickEnable(btn, cardW: cardW)
            }
        }
        return permCard
    }

    @inline(never)
    private func bindOneClickEnable(_ btn: GeekButton, cardW: CGFloat) {
        btn.onClick = { [weak self, weak btn] in
            guard let self, let btn else { return }
            self.autoClose.cancel(); self.autoCloseGraceToken &+= 1; self.isSuppressingAutoClose = true
            let started = LocalCertificateSigner.confirmAndStartOneClickEnable { [weak self, weak btn] busy in
                guard let self, let btn else { return }
                btn.isEnabled = !busy
                btn.title = busy ? L("配置中…") : L("一键开启")
                self.resizePermissionBtn(btn, cardW: cardW)
                if !busy { self.beginShowingAutoCloseGrace(duration: 0.18) }
            }
            if !started {
                self.beginShowingAutoCloseGrace(duration: 0.18)
            }
        }
    }

    private func resizePermissionBtn(_ b: GeekButton, cardW: CGFloat) {
        let w = b.widthFitting(atLeast: 84)
        let hostW = b.superview?.bounds.width ?? cardW
        b.frame = NSRect(x: hostW - 16 - w, y: b.frame.origin.y, width: w, height: 28)
    }

    @inline(never)
    private func addPermissionStatusRow(_ idx: Int, cardW: CGFloat, tip: String?, in card: GeekCardView) -> GeekCustomDrawView {
        let rowY = 44 * CGFloat(idx)
        if idx > 0 { card.addHairline(atY: rowY) }
        let v = GeekCustomDrawView(frame: NSRect(x: 16, y: rowY, width: cardW - 32, height: 44), flipped: true)
        v.autoresizingMask = [.width]
        v.toolTip = tip
        card.addSubview(v)
        return v
    }

    @inline(never)
    private func addPermissionActionBtn(
        _ idx: Int,
        cardW: CGFloat,
        title: String,
        style: GeekButton.Style,
        fit: Bool,
        in card: GeekCardView,
        action: @escaping () -> Void
    ) -> GeekButton {
        let b = GeekButton(title: title, style: style)
        let w = fit ? b.widthFitting(atLeast: 84) : 84
        b.frame = NSRect(x: cardW - 16 - w, y: 44 * CGFloat(idx) + 8, width: w, height: 28)
        b.autoresizingMask = [.minXMargin]
        b.onClick = action
        card.addSubview(b)
        return b
    }
}
