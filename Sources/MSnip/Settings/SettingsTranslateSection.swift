import AppKit
import ApplicationServices
import Foundation
import MSnipCore

/// 设置页「识字与翻译」的「翻译」与「划词与文本翻译」双卡片构建与排版扩展
extension TranslationSettingsWindow {
    func buildTranslateAndSelectionSections(
        in content: GeekFlippedView,
        cardX: CGFloat, cardW: CGFloat, headerX: CGFloat, ctrlX: CGFloat, ctrlW: CGFloat, switchX: CGFloat
    ) {
        let insetX: CGFloat = 16, rowH: CGFloat = 44, ctrlH: CGFloat = 28, ctrlY: CGFloat = 8, switchH: CGFloat = 22, switchY: CGFloat = 11

        // 1) 翻译（默认引擎与目标语种同时作用于截图翻译与划词/文本翻译；截图专属项明确标出）
        let trHdr = NSTextField(labelWithString: L("翻译"))
        trHdr.font = .systemFont(ofSize: 12.0, weight: .semibold); trHdr.textColor = GeekTheme.inkSecondary
        GeekTheme.placeCentered(trHdr, x: headerX, width: 180, centerY: 0)
        content.addSubview(trHdr); ocrLatex.transHeaderLabel = trHdr

        let trCard = GeekCardView(frame: NSRect(x: cardX, y: 0, width: cardW, height: rowH * 3))
        trCard.autoresizingMask = [.width]
        content.addSubview(trCard); ocrLatex.transCard = trCard

        addRowLabel(
            L("默认翻译引擎"), y: 0, height: rowH, in: trCard,
            toolTip: L("从「模型与服务」池中挑选默认翻译引擎（同时用于截图翻译与划词 / 文本翻译）")
        )
        let trEngPill = GeekDropdownPill(symbol: "cpu", items: [])
        trEngPill.frame = NSRect(x: ctrlX, y: ctrlY, width: ctrlW - 84, height: ctrlH)
        trEngPill.autoresizingMask = [.minXMargin]
        trEngPill.onSelect = { [weak self] idx in
            guard let self, self.ocrLatex.translationProfiles.indices.contains(idx) else { return }
            let pickedID = self.ocrLatex.translationProfiles[idx].id
            self.draft.activeProfileID = pickedID
            if let row = self.draft.profiles.firstIndex(where: { $0.id == pickedID }) {
                // 「模型与服务」页按需构建，没打开过时服务列表还不存在：只记下选中行，打开该页时按它显示
                if let table = self.tableView {
                    table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                } else {
                    self.selectedIndex = row
                }
            }
            self.persistDraft(); self.refreshTranslationEnginePill()
        }
        ocrLatex.transEnginePill = trEngPill; trCard.addSubview(trEngPill)
        let trManage = GeekButton(title: L("管理服务"), style: .subtle)
        trManage.frame = NSRect(x: cardW - insetX - 78, y: ctrlY, width: 78, height: ctrlH)
        trManage.autoresizingMask = [.minXMargin]
        trManage.onClick = { [weak self] in self?.switchTab(.translation) }
        trCard.addSubview(trManage)

        trCard.addHairline(atY: rowH)
        addRowLabel(L("默认目标语言"), y: rowH, height: rowH, in: trCard)
        targetLangPill = GeekDropdownPill(symbol: "globe")
        targetLangPill.customDisplayTitle = draft.targetLang.displayName
        targetLangPill.frame = NSRect(x: ctrlX, y: rowH + ctrlY, width: ctrlW, height: ctrlH)
        targetLangPill.autoresizingMask = [.minXMargin]
        targetLangPill.onCustomClick = { [weak self] anchor in self?.presentTargetLanguagePicker(from: anchor) }
        trCard.addSubview(targetLangPill)

        trCard.addHairline(atY: rowH * 2)
        let trModeTip = L("原位译文：在截图选区内直接悬浮替换译文；双栏面板：打开双栏流式翻译对照窗（按住 ⌥ 点击可临时切换）。只对截图时生效，翻译贴图和长截图总是打开双栏面板")
        addRowLabel(L("截图翻译展示方式"), y: rowH * 2, height: rowH, in: trCard, toolTip: trModeTip)
        let trModeSeg = GeekSegmentControl(items: [L("原位译文"), L("双栏面板")], selectedIndex: 0)
        trModeSeg.toolTip = trModeTip; trModeSeg.frame = NSRect(x: cardW - insetX - 200, y: rowH * 2 + ctrlY, width: 200, height: ctrlH)
        trModeSeg.autoresizingMask = [.minXMargin]
        trModeSeg.onSelect = { [weak self] idx in
            self?.onAppConfigMutated? { $0.translateAutoOpenDualPane = (idx == 1) }
        }
        ocrLatex.transModeSegment = trModeSeg; trCard.addSubview(trModeSeg)


        // 2) 划词与文本翻译（快捷键直达 + 可开关的悬浮译标 + 合并断行与词典偏好）
        let txtHdr = NSTextField(labelWithString: L("划词与文本翻译"))
        txtHdr.font = .systemFont(ofSize: 12.0, weight: .semibold); txtHdr.textColor = GeekTheme.inkSecondary
        GeekTheme.placeCentered(txtHdr, x: headerX, width: 240, centerY: 0)
        content.addSubview(txtHdr); ocrLatex.textTransHeaderLabel = txtHdr

        let hkBtn = GeekButton(title: L("绑定快捷键 ›"), style: .ghost)
        hkBtn.toolTip = L("在任意应用中选中文字后按此快捷键直接划词翻译，未选中则打开输入翻译小窗（点击前往「快捷键」修改）")
        hkBtn.autoresizingMask = [.minXMargin]
        hkBtn.onClick = { [weak self] in self?.revealGlobalShortcuts(.textTranslate, .translateReplace) }
        content.addSubview(hkBtn); ocrLatex.textTransHotKeyBtn = hkBtn

        let txtCard = GeekCardView(frame: NSRect(x: cardX, y: 0, width: cardW, height: rowH * 3))
        txtCard.autoresizingMask = [.width]
        content.addSubview(txtCard); ocrLatex.textTransCard = txtCard

        let bubbleTip = L("在其他应用中鼠标拖选或双击文字后，光标附近浮出轻巧译标，点击即翻；优先零剪贴板读取，终端与 Electron 自动无损兼容，右键译标可快速关闭（需「辅助功能」权限）")
        addRowLabel(L("选中文字后显示悬浮译标"), y: 0, height: rowH, in: txtCard, toolTip: bubbleTip)
        let bubbleSw = GeekToggleSwitch(isOn: true)
        bubbleSw.toolTip = bubbleTip
        bubbleSw.frame = NSRect(x: switchX, y: switchY, width: 38, height: switchH)
        bubbleSw.autoresizingMask = [.minXMargin]
        bubbleSw.onToggle = { [weak self] on in
            self?.onAppConfigMutated? { $0.selectionBubbleEnabled = on }
            self?.relayoutOCRLatexCards()
        }
        txtCard.addSubview(bubbleSw); ocrLatex.selectionBubbleSwitch = bubbleSw

        // 动态权限轻提醒（仅开启悬浮译标且未授「辅助功能」权限时展开）
        let axRow = GeekFlippedView(frame: NSRect(x: 0, y: 0, width: cardW, height: 40))
        axRow.autoresizingMask = [.width]
        let axDiv = GeekSurfaceView(frame: NSRect(x: insetX, y: 0, width: cardW - insetX * 2, height: 1), fill: GeekTheme.divider)
        axDiv.autoresizingMask = [.width]
        axRow.addSubview(axDiv)
        let axBtn = GeekButton(title: L("前往开启"), style: .accent)
        let axBtnW = axBtn.widthFitting(atLeast: 84)
        axBtn.frame = NSRect(x: cardW - insetX - axBtnW, y: 6, width: axBtnW, height: 28)
        axBtn.autoresizingMask = [.minXMargin]
        axBtn.onClick = { [weak self] in self?.onOpenPermissionGuide?(.accessibility) }
        axRow.addSubview(axBtn)
        let axDot = GeekDotLabel(frame: NSRect(x: insetX, y: 0, width: axBtn.frame.minX - insetX - 10, height: 40))
        axDot.autoresizingMask = [.width]
        axDot.dotColor = GeekTheme.amber
        axDot.text = L("自动划词取词与悬浮译标需要「辅助功能」权限")
        axRow.addSubview(axDot)
        txtCard.addSubview(axRow); ocrLatex.selectionAXHintRow = axRow

        let mergeTip = L("从 PDF、论文或终端划词取词时，自动将多行硬换行合并成连贯段落后再翻译（小窗内可随时点「合并断行」还原）")
        let mergeRow = makeOCRLatexDynRow(L("划词时自动合并断行"), cardW: cardW, in: txtCard, tip: mergeTip)
        let mergeSw = GeekToggleSwitch(isOn: draft.autoMergeLineBreaks)
        mergeSw.toolTip = mergeTip
        mergeSw.frame = NSRect(x: switchX, y: switchY, width: 38, height: switchH)
        mergeSw.autoresizingMask = [.minXMargin]
        mergeSw.onToggle = { [weak self] on in self?.draft.autoMergeLineBreaks = on; self?.persistDraft() }
        mergeRow.addSubview(mergeSw); ocrLatex.textAutoMergeSwitch = mergeSw; ocrLatex.textAutoMergeRow = mergeRow

        let dictTip = L("选中或输入 1–3 个词时，在译文上方同步展示 macOS 内建词典音标与释义")
        let dictRow = makeOCRLatexDynRow(L("查词自动显示系统词典"), cardW: cardW, in: txtCard, tip: dictTip)
        let dictSw = GeekToggleSwitch(isOn: true)
        dictSw.toolTip = dictTip
        dictSw.frame = NSRect(x: switchX, y: switchY, width: 38, height: switchH)
        dictSw.autoresizingMask = [.minXMargin]
        dictSw.onToggle = { [weak self] on in self?.onAppConfigMutated? { $0.textTranslateShowDictionary = on } }
        dictRow.addSubview(dictSw); ocrLatex.textDictSwitch = dictSw; ocrLatex.textDictRow = dictRow
    }

    func refreshTextTranslateHotKeyBadge() {
        guard let btn = ocrLatex.textTransHotKeyBtn, let card = ocrLatex.textTransCard else { return }
        let cfg = appConfigProvider?() ?? AppConfig()
        let combo = cfg.hotKeysEnabled ? cfg.activeCombo(for: .textTranslate)?.displayString : nil
        btn.title = combo.map { L("快捷键 · %@ ›", $0) } ?? L("绑定快捷键 ›")
        let btnW = btn.widthFitting(atLeast: 96)
        btn.frame.size = NSSize(width: btnW, height: 24)
        btn.frame.origin.x = card.frame.maxX - 16 - btnW
    }

    func layoutTextTranslateSection(belowTopY startY: CGFloat) -> CGFloat {
        guard let txtCard = ocrLatex.textTransCard else { return startY }
        if let hdr = ocrLatex.textTransHeaderLabel {
            GeekTheme.placeCentered(hdr, x: txtCard.frame.minX + 16, width: 240, centerY: startY + 8.0)
        }
        if let btn = ocrLatex.textTransHotKeyBtn {
            refreshTextTranslateHotKeyBadge()
            btn.frame.origin.y = startY - 4
        }
        txtCard.frame.origin.y = startY + 24

        let showAXHint = (ocrLatex.selectionBubbleSwitch?.isOn == true) && !AXIsProcessTrusted()
        let rows: [(GeekFlippedView?, Bool)] = [
            (ocrLatex.selectionAXHintRow, showAXHint),
            (ocrLatex.textAutoMergeRow, true),
            (ocrLatex.textDictRow, true)
        ]
        var y: CGFloat = 44
        for (row, vis) in rows {
            row?.isHidden = !vis
            if vis, let r = row { r.frame.origin.y = y; y += r.frame.height }
        }
        txtCard.frame.size.height = y
        return txtCard.frame.maxY
    }
}
