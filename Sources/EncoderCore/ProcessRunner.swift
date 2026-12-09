import Foundation

/// サブプロセス（ffmpeg / ffprobe）の実行。
///
/// - 標準出力は 1 行ずつコールバックに渡す（進捗の解析用）
/// - 標準エラー出力は末尾を保持する（エラー表示用）
/// - Swift の Task がキャンセルされると、プロセスに SIGTERM を送って止める
public final class ProcessRunner: @unchecked Sendable {

    public struct Result: Sendable {
        public var exitCode: Int32
        public var stdout: String
        public var stderr: String
        public var wasTerminated: Bool
    }

    /// 保持する標準エラー出力の上限（バイト）。
    static let stderrLimit = 512 * 1024

    private let lock = NSLock()
    private var process: Process?
    private var terminateRequested = false

    public init() {}

    /// 実行して終了まで待つ。
    /// - Parameter onStdoutLine: 標準出力の各行（改行付き）。別スレッドから呼ばれる。
    public func run(_ executable: URL, _ arguments: [String],
                    collectStdout: Bool = false,
                    onStdoutLine: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Result, Error>) in
                start(executable, arguments, collectStdout: collectStdout,
                      onStdoutLine: onStdoutLine, continuation: continuation)
            }
        } onCancel: {
            self.terminate()
        }
    }

    /// 実行中のプロセスを止める（SIGTERM）。何度呼んでもよい。
    public func terminate() {
        lock.lock()
        terminateRequested = true
        let p = process
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    /// 止めて、終了するまで待つ（アプリ終了時用）。
    public func terminateAndWait(timeout: TimeInterval = 3) {
        terminate()
        lock.lock()
        let p = process
        lock.unlock()
        guard let p else { return }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }

    private func start(_ executable: URL, _ arguments: [String], collectStdout: Bool,
                       onStdoutLine: (@Sendable (String) -> Void)?,
                       continuation: CheckedContinuation<Result, Error>) {
        let p = Process()
        p.executableURL = executable
        p.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice

        let collector = OutputCollector(collectStdout: collectStdout, onLine: onStdoutLine)

        outPipe.fileHandleForReading.readabilityHandler = { h in
            collector.appendStdout(h.availableData)
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            collector.appendStderr(h.availableData)
        }

        p.terminationHandler = { [weak self] proc in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            // 残りを読み切る
            collector.appendStdout(outPipe.fileHandleForReading.readDataToEndOfFile())
            collector.appendStderr(errPipe.fileHandleForReading.readDataToEndOfFile())
            collector.flush()

            var terminated = false
            if let self {
                self.lock.lock()
                terminated = self.terminateRequested
                self.lock.unlock()
            }
            continuation.resume(returning: Result(
                exitCode: proc.terminationStatus,
                stdout: collector.stdoutText,
                stderr: collector.stderrText,
                wasTerminated: terminated || proc.terminationReason == .uncaughtSignal))
        }

        lock.lock()
        let cancelledBeforeStart = terminateRequested
        process = p
        lock.unlock()

        if cancelledBeforeStart {
            continuation.resume(throwing: CancellationError())
            return
        }

        do {
            try p.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            continuation.resume(throwing: error)
        }
    }

    /// 出力を簡単に取得する。
    public static func capture(_ executable: URL, _ arguments: [String]) async throws -> Result {
        try await ProcessRunner().run(executable, arguments, collectStdout: true)
    }
}

/// パイプから届くデータをまとめる。
private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let collectStdout: Bool
    private let onLine: (@Sendable (String) -> Void)?
    private var stdoutData = Data()
    private var lineBuffer = Data()
    private var stderrData = Data()

    init(collectStdout: Bool, onLine: (@Sendable (String) -> Void)?) {
        self.collectStdout = collectStdout
        self.onLine = onLine
    }

    func appendStdout(_ data: Data) {
        guard !data.isEmpty else { return }
        var lines: [String] = []
        lock.lock()
        if collectStdout { stdoutData.append(data) }
        lineBuffer.append(data)
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let lineData = lineBuffer[lineBuffer.startIndex...nl]
            lines.append(String(decoding: lineData, as: UTF8.self))
            lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
        }
        lock.unlock()
        if let onLine { lines.forEach(onLine) }
    }

    func appendStderr(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        stderrData.append(data)
        if stderrData.count > ProcessRunner.stderrLimit {
            stderrData.removeFirst(stderrData.count - ProcessRunner.stderrLimit)
        }
        lock.unlock()
    }

    func flush() {
        lock.lock()
        let rest = lineBuffer
        lineBuffer = Data()
        lock.unlock()
        if !rest.isEmpty, let onLine {
            onLine(String(decoding: rest, as: UTF8.self) + "\n")
        }
    }

    var stdoutText: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: stdoutData, as: UTF8.self)
    }

    var stderrText: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: stderrData, as: UTF8.self)
    }
}
