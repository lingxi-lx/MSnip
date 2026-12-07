import AppKit
import CoreGraphics
import Foundation

/// 主线程三层无感剪贴板动态投影控制器：
/// - 第 1 层（App 级，零权限）：独立终端自动附带临时 PNG 路径，访达自动附带文件 URL，普通应用保持纯净图像；
/// - 第 2a 层（编辑器 AX 焦点级）：仅当剪贴板归 MSnip 截图所有且前台是编辑器/IDE 时，在专用后台队列异步探测焦点切换，
///   命中内置终端立即投影路径，切回 AI 聊天框/Markdown/代码区立即还原纯净图像（主线程零 AX IPC，杜绝与剪贴板 Promise 互锁）；
/// - 第 2b 层（不透明 Electron/GPUI 编辑器消费探针）：以纯净图像优先粘贴，AI 聊天框/Markdown 消费 PNG 后零干扰结束；
///   内置终端忽略 PNG（120ms 未消费）时异步复核焦点后升格路径并补发一次带标记 `⌘V`，随后 220ms 自动回落纯净图像；
/// - 一旦用户在任意应用复制新内容（`changeCount` 变化），立即释放图像引用并销毁所有监听句柄，严格保持零驻留。
@MainActor
public final class SmartClipboardProjectionManager {
    public static let shared = SmartClipboardProjectionManager()

    private static let axProbeQueue = DispatchQueue(
        label: "top.xy.msnip.editor-focus-probe",
        qos: .userInteractive
    )

    private final class ProbeGeneration: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 0

        @discardableResult
        func advance() -> UInt64 {
            lock.withLock {
                value &+= 1
                return value
            }
        }

        func isCurrent(_ token: UInt64) -> Bool {
            lock.withLock { value == token }
        }
    }

    public var isAdaptiveEnabled: Bool = true {
        didSet {
            if !isAdaptiveEnabled {
                cancelPendingTasks(); editorMonitor.stop()
                activeEditorPID = 0; activeEditorFocus = .indeterminate
                reprojectIfStillOwned(forApp: nil)
            } else if trackedBacking != nil {
                reprojectIfStillOwned(forApp: NSWorkspace.shared.frontmostApplication)
            }
        }
    }

    private let editorMonitor = EditorPasteMonitor()
    private var trackedBacking: ClipboardImageBacking?
    private var trackedFileBox: ClipboardFileBox?
    private var trackedChangeCount: Int = -1
    private var isInternalReproject = false
    private var transientBorrowDepth = 0
    /// 借用剪贴板时被暂停的计时器，归还时恢复（撤回终端路径模式、刷新探针）
    private var resumeAfterBorrow: (revertPID: pid_t?, refreshProbe: Bool)?
    private var lastMode: ClipboardProjectionMode = .imageOnly
    private var isForcedPathMode = false
    private var activeEditorPID: pid_t = 0
    private var activeEditorFocus: EditorFocusClassification = .indeterminate
    private var currentProbe: ClipboardConsumptionProbe?
    private var pendingPasteFallback: DispatchWorkItem?
    private var pendingRevertWork: DispatchWorkItem?
    private var pendingProbeRefresh: DispatchWorkItem?
    private var pendingOwnershipCheck: DispatchWorkItem?
    private let focusProbeGeneration = ProbeGeneration()
    private var observerRegistered = false

    private init() {}

    public func writeImage(_ cgImage: CGImage, scaleFactor: CGFloat, forceIncludePath: Bool = false) {
        registerObserversIfNeeded()
        cancelPendingTasks()

        trackedBacking?.releaseAll()
        trackedBacking = ClipboardImageBacking(cgImage: cgImage, scaleFactor: max(1.0, scaleFactor))
        trackedFileBox = ClipboardFileBox()
        isForcedPathMode = forceIncludePath

        if forceIncludePath {
            editorMonitor.stop(); activeEditorPID = 0; activeEditorFocus = .indeterminate
            writeProjection(mode: .terminalImageAndPath, transient: false, attachProbe: false)
            return
        }

        let state = resolveImmediateTargetState(for: effectiveFrontmostApp())
        activeEditorPID = state.editorPID
        activeEditorFocus = .indeterminate
        syncEditorMonitor(forPID: state.editorPID)
        writeProjection(mode: state.mode, transient: false, attachProbe: state.editorPID > 0 && state.mode == .imageOnly)
        if state.editorPID > 0 {
            refreshEditorFocusAsync(forPID: state.editorPID)
        }
    }

    public func clearTrackedState() {
        cancelPendingTasks()
        editorMonitor.stop()
        trackedBacking?.releaseAll(); trackedBacking = nil
        trackedFileBox = nil; currentProbe = nil
        trackedChangeCount = -1; lastMode = .imageOnly; isForcedPathMode = false
        activeEditorPID = 0; activeEditorFocus = .indeterminate
    }

    /// 供划词翻译 `⌘C` 兜底临时借用系统剪贴板：若当前剪贴板正归 MSnip 延迟截图所有，借用期间暂停失效清理，归还时无损重挂原投影（避免触发整图 PNG 同步编码）
    public func beginTransientPasteboardBorrow() -> Bool {
        let owned = (trackedBacking != nil && trackedFileBox != nil && NSPasteboard.general.changeCount == trackedChangeCount)
        transientBorrowDepth += 1
        if owned {
            if resumeAfterBorrow == nil {
                resumeAfterBorrow = (pendingRevertWork != nil ? activeEditorPID : nil, pendingProbeRefresh != nil)
            }
            cancelPendingTasks()
        }
        return owned
    }

    public func endTransientPasteboardBorrow(restoreOwnedProjection: Bool) {
        transientBorrowDepth = max(0, transientBorrowDepth - 1)
        guard transientBorrowDepth == 0 else { return }
        let resume = resumeAfterBorrow
        resumeAfterBorrow = nil
        if restoreOwnedProjection, trackedBacking != nil, trackedFileBox != nil {
            let needsProbe = !isForcedPathMode && activeEditorPID > 0 && lastMode == .imageOnly
            writeProjection(mode: lastMode, transient: true, attachProbe: needsProbe)
        }
        // 借用期间暂停的计时器要接着跑：否则刚在终端粘贴过的截图会一直停在「路径」模式。
        // ⌘V 后的补粘贴只在几十毫秒内有意义，借用结束时已过期，不再恢复
        guard let resume, checkOwnershipOrClear() else { return }
        if let pid = resume.revertPID { scheduleOpaqueEditorRevert(expectedPID: pid) }
        if resume.refreshProbe { handleImageConsumedInEditor() }
    }

    // MARK: - Observers & State Transitions

    private func registerObserversIfNeeded() {
        guard !observerRegistered else { return }
        observerRegistered = true

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in self?.reprojectIfStillOwned(forApp: app) }
        }

        editorMonitor.onFocusChanged = { [weak self] in self?.handleEditorFocusChanged() }
        editorMonitor.onCommandVPressed = { [weak self] in self?.handleEditorCommandVPressed() }
        editorMonitor.onOtherKeyPressed = { [weak self] in self?.handleEditorOtherKeyPressed() }
    }

    private func reprojectIfStillOwned(forApp app: NSRunningApplication?) {
        guard checkOwnershipOrClear(), !isForcedPathMode else { return }
        if let bid = app?.bundleIdentifier, bid == Bundle.main.bundleIdentifier { return }

        cancelPendingTasks()
        let state = resolveImmediateTargetState(for: app)
        activeEditorPID = state.editorPID
        activeEditorFocus = .indeterminate
        syncEditorMonitor(forPID: state.editorPID)

        let needsProbe = state.editorPID > 0 && state.mode == .imageOnly
        if state.mode != lastMode || (needsProbe && currentProbe == nil) {
            writeProjection(mode: state.mode, transient: true, attachProbe: needsProbe)
        }
        if state.editorPID > 0 {
            refreshEditorFocusAsync(forPID: state.editorPID)
        }
    }

    private func handleEditorFocusChanged() {
        guard isActiveEditorContext(pid: activeEditorPID) else { return }
        pendingPasteFallback?.cancel(); pendingPasteFallback = nil
        pendingRevertWork?.cancel(); pendingRevertWork = nil
        refreshEditorFocusAsync(forPID: activeEditorPID)
    }

    private func handleEditorCommandVPressed() {
        // 先确认剪贴板仍是本次截图：用户用菜单或带 ⌃ 的快捷键复制了别的内容时，不能再把旧截图路径写回剪贴板
        guard isActiveEditorContext(pid: activeEditorPID), checkOwnershipOrClear() else { return }
        if lastMode == .terminalImageAndPath {
            if pendingRevertWork != nil { scheduleOpaqueEditorRevert(expectedPID: activeEditorPID) }
            return
        }

        // 绝不在 ⌘V 瞬间于主线程同步调用 AX IPC，否则目标编辑器等剪贴板 Promise 时会与 MSnip 主线程形成 AB-BA 死锁
        guard let probe = currentProbe, !probe.wasImageRequested else { return }

        let targetPID = activeEditorPID
        let expectedCount = trackedChangeCount
        let waitSeconds: TimeInterval = (activeEditorFocus == .terminal) ? 0.045 : 0.12

        pendingPasteFallback = scheduleDelayed(replacing: pendingPasteFallback, after: waitSeconds) { [weak self] in
            guard let self else { return }
            self.pendingPasteFallback = nil
            guard self.isActiveEditorContext(pid: targetPID),
                  self.trackedChangeCount == expectedCount,
                  self.lastMode == .imageOnly,
                  !probe.wasImageRequested else { return }

            self.requestAsyncFocusProbe(forPID: targetPID) { [weak self] liveFocus in
                guard let self,
                      self.isActiveEditorContext(pid: targetPID),
                      self.trackedChangeCount == expectedCount,
                      self.lastMode == .imageOnly,
                      !probe.wasImageRequested else { return }

                self.activeEditorFocus = liveFocus
                guard liveFocus != .nonTerminalInput else { return }

                self.writeProjection(mode: .terminalImageAndPath, transient: true, attachProbe: false)
                EditorPasteMonitor.postSyntheticCommandV()
                if liveFocus == .indeterminate { self.scheduleOpaqueEditorRevert(expectedPID: targetPID) }
            }
        }
    }

    private func handleEditorOtherKeyPressed() {
        pendingPasteFallback?.cancel(); pendingPasteFallback = nil
        pendingOwnershipCheck = scheduleDelayed(replacing: pendingOwnershipCheck, after: 0.06) { [weak self] in
            self?.pendingOwnershipCheck = nil
            _ = self?.checkOwnershipOrClear()
        }
    }

    private func handleImageConsumedInEditor() {
        pendingPasteFallback?.cancel(); pendingPasteFallback = nil
        guard isActiveEditorContext(pid: activeEditorPID), lastMode == .imageOnly else { return }
        let targetPID = activeEditorPID
        pendingProbeRefresh = scheduleDelayed(replacing: pendingProbeRefresh, after: 0.30) { [weak self] in
            guard let self else { return }
            self.pendingProbeRefresh = nil
            guard self.isActiveEditorContext(pid: targetPID), self.lastMode == .imageOnly else { return }
            self.writeProjection(mode: .imageOnly, transient: true, attachProbe: true)
        }
    }

    private func scheduleOpaqueEditorRevert(expectedPID: pid_t) {
        pendingRevertWork = scheduleDelayed(replacing: pendingRevertWork, after: 0.22) { [weak self] in
            guard let self else { return }
            self.pendingRevertWork = nil
            guard self.isActiveEditorContext(pid: expectedPID), self.lastMode == .terminalImageAndPath else { return }
            self.requestAsyncFocusProbe(forPID: expectedPID) { [weak self] liveFocus in
                guard let self,
                      self.isActiveEditorContext(pid: expectedPID),
                      self.lastMode == .terminalImageAndPath else { return }
                self.activeEditorFocus = liveFocus
                guard liveFocus != .terminal else { return }
                self.writeProjection(mode: .imageOnly, transient: true, attachProbe: true)
            }
        }
    }

    // MARK: - Helpers

    private func isActiveEditorContext(pid: pid_t) -> Bool {
        guard pid > 0, checkOwnershipOrClear(), !isForcedPathMode, isAdaptiveEnabled else { return false }
        return activeEditorPID == pid && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private func resolveImmediateTargetState(
        for app: NSRunningApplication?
    ) -> (mode: ClipboardProjectionMode, editorPID: pid_t) {
        let bundleID = app?.bundleIdentifier
        guard isAdaptiveEnabled else { return (.imageOnly, 0) }
        if ClipboardTerminalAdapter.isEditorBundleID(bundleID), let pid = app?.processIdentifier, pid > 0 {
            return (.imageOnly, pid)
        }
        return (ClipboardTerminalAdapter.projectionMode(forBundleID: bundleID, adaptiveEnabled: true), 0)
    }

    private func refreshEditorFocusAsync(forPID targetPID: pid_t) {
        requestAsyncFocusProbe(forPID: targetPID) { [weak self] focus in
            guard let self, self.isActiveEditorContext(pid: targetPID) else { return }
            self.activeEditorFocus = focus
            let nextMode: ClipboardProjectionMode = (focus == .terminal) ? .terminalImageAndPath : .imageOnly
            if nextMode != self.lastMode {
                self.writeProjection(mode: nextMode, transient: true, attachProbe: nextMode == .imageOnly)
            }
        }
    }

    private func requestAsyncFocusProbe(
        forPID pid: pid_t,
        onComplete: @escaping @MainActor (EditorFocusClassification) -> Void
    ) {
        let generation = focusProbeGeneration
        let token = generation.advance()
        Self.axProbeQueue.async {
            guard generation.isCurrent(token) else { return }
            let focus = EditorTerminalFocusDetector.detectFocusedTarget(pid: pid)
            guard generation.isCurrent(token) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard generation.isCurrent(token) else { return }
                    onComplete(focus)
                }
            }
        }
    }

    private func writeProjection(mode: ClipboardProjectionMode, transient: Bool, attachProbe: Bool) {
        guard let backing = trackedBacking, let box = trackedFileBox else { return }
        let probe: ClipboardConsumptionProbe? = attachProbe
            ? ClipboardConsumptionProbe { [weak self] in
                Task { @MainActor [weak self] in self?.handleImageConsumedInEditor() }
            }
            : nil
        isInternalReproject = true
        trackedChangeCount = ClipboardImagePromise.write(
            backing: backing, mode: mode, transient: transient, fileBox: box, probe: probe
        ) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isInternalReproject, self.transientBorrowDepth == 0 else { return }
                _ = self.checkOwnershipOrClear()
            }
        }
        isInternalReproject = false
        lastMode = mode
        currentProbe = probe
    }

    private func syncEditorMonitor(forPID pid: pid_t) {
        if isAdaptiveEnabled && !isForcedPathMode && pid > 0 { editorMonitor.start(forPID: pid) }
        else { editorMonitor.stop() }
    }

    @discardableResult
    private func checkOwnershipOrClear() -> Bool {
        guard trackedBacking != nil, trackedFileBox != nil else { return false }
        if transientBorrowDepth > 0 { return true }
        if NSPasteboard.general.changeCount != trackedChangeCount { clearTrackedState(); return false }
        return true
    }

    private func effectiveFrontmostApp() -> NSRunningApplication? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return front
    }

    private func scheduleDelayed(
        replacing existing: DispatchWorkItem?,
        after delay: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> DispatchWorkItem {
        existing?.cancel()
        let work = DispatchWorkItem { Task { @MainActor in action() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        return work
    }

    private func cancelPendingTasks() {
        focusProbeGeneration.advance()
        pendingPasteFallback?.cancel(); pendingPasteFallback = nil
        pendingRevertWork?.cancel(); pendingRevertWork = nil
        pendingProbeRefresh?.cancel(); pendingProbeRefresh = nil
        pendingOwnershipCheck?.cancel(); pendingOwnershipCheck = nil
    }
}
