import CoreGraphics
import Darwin
import Foundation
import MSnipCore

/// 离线 Vision 子进程（`--vision-worker`）入口：
/// - 独立承载 Apple `VNRecognizeTextRequest` / `VNDetectBarcodesRequest` 的 `Espresso` / `BNNS` 神经网络模型缓存，
/// - 闲置 25 秒或父进程关闭 stdin 管道后直接 `_exit(0)`，将百 MB 级模型内存 100% 归还系统（Intel 无 ANE 机型收益尤为显著）。
enum VisionWorkerProcess {
    static func runMainLoop() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let respFD = dup(STDOUT_FILENO)
        guard respFD >= 0 else { _exit(1) }
        // 重定向 stdout 至 /dev/null，防止系统 Vision / CoreML 偶发控制台输出污染二进制响应帧
        let devNull = open("/dev/null", O_WRONLY)
        if devNull >= 0 {
            dup2(devNull, STDOUT_FILENO)
            close(devNull)
        }

        while true {
            guard VisionPipeIO.waitFD(STDIN_FILENO, events: Int16(POLLIN), timeoutMs: 25_000),
                  let headerData = VisionPipeIO.readExact(fd: STDIN_FILENO, count: VisionWorkerRequestHeader.byteSize, timeoutMs: 10_000),
                  let header = VisionWorkerRequestHeader.decode(headerData),
                  let rgbaData = VisionPipeIO.readExact(fd: STDIN_FILENO, count: header.payloadLength, timeoutMs: 15_000) else {
                break
            }

            let frame: Data = autoreleasepool {
                guard let cgImage = VisionWorkerCodec.makeCGImage(rgba: rgbaData, width: header.width, height: header.height) else {
                    return VisionWorkerResponse().encodeFrame()
                }
                return VisionTextExtractor.runInProcess(
                    op: header.op,
                    cgImage: cgImage,
                    exactCodeMode: header.exactCodeMode,
                    detectBarcodes: header.detectBarcodes
                ).encodeFrame()
            }

            if !VisionPipeIO.writeAll(fd: respFD, data: frame) { break }
        }
        close(respFD)
        _exit(0)
    }
}

/// 主进程侧离线 Vision 子进程客户端（单串行队列按需拉起、闲置自动回收、异常时透明回退进程内执行）
final class VisionWorkerClient: @unchecked Sendable {
    static let shared = VisionWorkerClient()

    private let queue = DispatchQueue(label: "top.xy.msnip.vision-worker", qos: .userInitiated)
    private var process: Process?
    private var inPipe: Pipe?
    private var outPipe: Pipe?
    private var sigPipeIgnored = false

    private init() {}

    func request(
        op: VisionWorkerOp,
        image: CGImage,
        exactCodeMode: Bool = false,
        detectBarcodes: Bool = false
    ) async -> VisionWorkerResponse {
        await withCheckedContinuation { cont in
            queue.async { [self] in
                let result = self.sendLocked(op: op, image: image, exactCodeMode: exactCodeMode, detectBarcodes: detectBarcodes)
                    ?? VisionTextExtractor.runInProcess(
                        op: op,
                        cgImage: image,
                        exactCodeMode: exactCodeMode,
                        detectBarcodes: detectBarcodes
                    )
                cont.resume(returning: result)
            }
        }
    }

    func shutdown() {
        queue.sync { self.teardownLocked() }
    }

    private func sendLocked(
        op: VisionWorkerOp,
        image: CGImage,
        exactCodeMode: Bool,
        detectBarcodes: Bool
    ) -> VisionWorkerResponse? {
        if !sigPipeIgnored {
            signal(SIGPIPE, SIG_IGN)
            sigPipeIgnored = true
        }
        guard let rgba = VisionWorkerCodec.extractRGBA(from: image) else {
            MSnipLog.warning(.ocr, "Vision worker RGBA extract failed (\(image.width)×\(image.height)); falling back in-process")
            return nil
        }
        let header = VisionWorkerRequestHeader(
            op: op,
            exactCodeMode: exactCodeMode,
            detectBarcodes: detectBarcodes,
            width: rgba.width,
            height: rgba.height,
            payloadLength: rgba.data.count
        ).encode()

        // 最多尝试 2 次：首次命中闲置已退出的子进程时静默拉起新进程重试；异常退出或重试仍失败时记入诊断日志
        var lastStage = "unknown"
        for attempt in 0..<2 {
            guard let (inFD, outFD) = ensureWorkerLocked() else { return nil }
            let wrote = VisionPipeIO.writeAll(fd: inFD, data: header, timeoutMs: 10_000)
                && VisionPipeIO.writeAll(fd: inFD, data: rgba.data, timeoutMs: 15_000)
            if !wrote {
                lastStage = "pipe-write"
            } else if let respHdr = VisionPipeIO.readExact(fd: outFD, count: VisionWorkerResponse.headerByteSize, timeoutMs: 30_000) {
                if let parsed = VisionWorkerResponse.decodeHeader(respHdr), parsed.ok {
                    if let body = VisionPipeIO.readExact(fd: outFD, count: parsed.payloadLength, timeoutMs: 15_000) {
                        if let resp = VisionWorkerResponse.decodeBody(body) {
                            return resp
                        }
                        lastStage = "decode-body"
                    } else {
                        lastStage = "read-body"
                    }
                } else {
                    lastStage = "decode-header"
                }
            } else {
                lastStage = "read-header"
            }
            let exitDetail = workerExitDetailLocked()
            teardownLocked()
            if attempt == 0 && exitDetail == "idle-exit" { continue }
            if attempt == 1 || exitDetail != "running" {
                MSnipLog.warning(.ocr, "Vision worker failed op=\(op.rawValue) stage=\(lastStage) worker=\(exitDetail) attempt=\(attempt + 1); \(attempt == 0 ? "retrying" : "falling back in-process")")
            }
        }
        return nil
    }

    private func workerExitDetailLocked() -> String {
        guard let proc = process else { return "none" }
        if proc.isRunning { return "running" }
        if proc.terminationReason == .exit && proc.terminationStatus == 0 { return "idle-exit" }
        let reason = proc.terminationReason == .uncaughtSignal ? "signal" : "exit"
        return "\(reason)#\(proc.terminationStatus)"
    }

    private func ensureWorkerLocked() -> (Int32, Int32)? {
        if let proc = process, proc.isRunning, let inp = inPipe, let outp = outPipe {
            return (inp.fileHandleForWriting.fileDescriptor, outp.fileHandleForReading.fileDescriptor)
        }
        teardownLocked()
        guard let exe = Bundle.main.executableURL else { return nil }

        let inp = Pipe()
        let outp = Pipe()
        let proc = Process()
        proc.executableURL = exe
        proc.arguments = ["--vision-worker"]
        proc.standardInput = inp
        proc.standardOutput = outp
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            inp.fileHandleForWriting.closeFile(); inp.fileHandleForReading.closeFile()
            outp.fileHandleForWriting.closeFile(); outp.fileHandleForReading.closeFile()
            MSnipLog.warning(.ocr, "Vision worker launch failed, falling back in-process", error: error)
            return nil
        }
        // 关闭父进程侧不需要的远端句柄，确保仅子进程持有读/写端，子进程退出时立即触发 EOF
        inp.fileHandleForReading.closeFile()
        outp.fileHandleForWriting.closeFile()
        let inFD = inp.fileHandleForWriting.fileDescriptor
        let fl = fcntl(inFD, F_GETFL)
        if fl >= 0 { _ = fcntl(inFD, F_SETFL, fl | O_NONBLOCK) }

        process = proc; inPipe = inp; outPipe = outp
        return (inFD, outp.fileHandleForReading.fileDescriptor)
    }

    private func teardownLocked() {
        inPipe?.fileHandleForWriting.closeFile()
        outPipe?.fileHandleForReading.closeFile()
        if let proc = process, proc.isRunning { proc.terminate() }
        process = nil; inPipe = nil; outPipe = nil
    }
}

private enum VisionPipeIO {
    static func waitFD(_ fd: Int32, events: Int16, timeoutMs: Int32) -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds &+ UInt64(max(1, timeoutMs)) * 1_000_000
        return waitFD(fd, events: events, deadline: deadline)
    }

    static func waitFD(_ fd: Int32, events: Int16, deadline: UInt64) -> Bool {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= deadline { return false }
            let remainMs = Int32(min(UInt64(Int32.max), (deadline - now) / 1_000_000 + 1))
            var pfd = pollfd(fd: fd, events: events, revents: 0)
            let ready = poll(&pfd, 1, remainMs)
            if ready > 0 { return true }
            if ready < 0 && errno == EINTR { continue }
            return false
        }
    }

    static func writeAll(fd: Int32, data: Data, timeoutMs: Int32 = 15_000) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            let deadline = DispatchTime.now().uptimeNanoseconds &+ UInt64(max(1, timeoutMs)) * 1_000_000
            while sent < raw.count {
                let n = Darwin.write(fd, base.advanced(by: sent), raw.count - sent)
                if n > 0 {
                    sent += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    if !waitFD(fd, events: Int16(POLLOUT), deadline: deadline) { return false }
                } else {
                    return false
                }
            }
            return true
        }
    }

    static func readExact(fd: Int32, count: Int, timeoutMs: Int32) -> Data? {
        guard count >= 0 else { return nil }
        if count == 0 { return Data() }
        var out = Data(count: count)
        let ok: Bool = out.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var got = 0
            let deadline = DispatchTime.now().uptimeNanoseconds &+ UInt64(max(1, timeoutMs)) * 1_000_000
            while got < count {
                if !waitFD(fd, events: Int16(POLLIN), deadline: deadline) { return false }
                let n = Darwin.read(fd, base.advanced(by: got), count - got)
                if n > 0 {
                    got += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
        return ok ? out : nil
    }
}
