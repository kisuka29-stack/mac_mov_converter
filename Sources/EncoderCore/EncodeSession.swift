import Foundation

/// 変換時のエラー。メッセージはそのまま画面に表示する。
public enum EncodeError: LocalizedError, Equatable {
    case ffmpegNotFound
    case probeFailed(log: String)
    case noVideoStream
    case drmProtected
    case encoderUnavailable(String)
    case ffmpegFailed(exitCode: Int32, log: String)
    case cancelled
    case outputMoveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .ffmpegNotFound:
            return "FFmpeg が見つかりません。Homebrew で `brew install ffmpeg` を実行するか、設定で ffmpeg の場所を指定してください。"
        case .probeFailed:
            return "ファイルを読み込めません。壊れているか、未対応の形式です。"
        case .noVideoStream:
            return "映像が含まれていないファイルです。"
        case .drmProtected:
            return "DRM で保護されているため変換できません。"
        case let .encoderUnavailable(name):
            return "この FFmpeg は \(name) に対応していません。別のプリセットを選んでください。"
        case let .ffmpegFailed(code, log):
            let summary = Self.summarize(log)
            return summary.isEmpty
                ? "変換に失敗しました（終了コード \(code)）。"
                : "変換に失敗しました（終了コード \(code)）：\(summary)"
        case .cancelled:
            return "キャンセルしました。"
        case let .outputMoveFailed(reason):
            return "出力ファイルを保存できませんでした：\(reason)"
        }
    }

    /// 詳細表示用の FFmpeg ログ。
    public var log: String? {
        switch self {
        case let .probeFailed(log), let .ffmpegFailed(_, log): return log
        default: return nil
        }
    }

    /// ログの末尾から、意味のある行を最大 2 行取り出す。
    static func summarize(_ log: String) -> String {
        let lines = log.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("frame=") && !$0.hasPrefix("size=") }
        return lines.suffix(2).joined(separator: " / ")
    }
}

/// 1 ファイル分の調査（ffprobe）と変換（ffmpeg）を行う。
/// 1 つのインスタンスで同時に変換するのは 1 ファイルまで。
public final class EncodeSession: @unchecked Sendable {
    public let tools: FFmpegTools
    /// GPU（VideoToolbox）でデコードするか。FFmpegCapabilities.supportsVideoToolboxDecoding を渡す
    public var hardwareDecoding = false

    private let lock = NSLock()
    private var runner: ProcessRunner?
    private var partialURL: URL?

    public init(tools: FFmpegTools) {
        self.tools = tools
    }

    /// ffprobe で入力ファイルを調べる。
    public func probe(_ input: URL) async throws -> MediaInfo {
        let result: ProcessRunner.Result
        do {
            result = try await ProcessRunner.capture(tools.ffprobe, FFmpegCommandBuilder.probeArguments(input: input))
        } catch is CancellationError {
            throw EncodeError.cancelled
        } catch {
            throw EncodeError.probeFailed(log: error.localizedDescription)
        }
        guard result.exitCode == 0, let data = result.stdout.data(using: .utf8) else {
            throw EncodeError.probeFailed(log: result.stderr)
        }
        let info: MediaInfo
        do {
            info = try MediaInfoParser.parse(json: data, stderr: result.stderr)
        } catch {
            throw EncodeError.probeFailed(log: result.stderr + "\n" + error.localizedDescription)
        }
        if info.isDRMProtected { throw EncodeError.drmProtected }
        guard info.video != nil else { throw EncodeError.noVideoStream }
        return info
    }

    /// 変換する。成功すると出力ファイルの URL を返す。
    ///
    /// 一時ファイル（`*.mp4.part`）に書き出し、完了後に正式な名前へ変更する。
    /// 失敗・キャンセル時は一時ファイルを削除する。入力ファイルには一切書き込まない。
    public func encode(input: URL, media: MediaInfo, preset: Preset, outputDirectory: URL,
                       onProgress: @escaping @Sendable (EncodeProgress) -> Void) async throws -> URL {
        let output = OutputNaming.outputURL(for: input, in: outputDirectory)
        let partial = OutputNaming.partialURL(for: output)
        let args = FFmpegCommandBuilder.arguments(input: input, output: partial, preset: preset, media: media,
                                                  hardwareDecoding: hardwareDecoding)

        let runner = ProcessRunner()
        setActive(runner: runner, partial: partial)
        defer { setActive(runner: nil, partial: nil) }

        let started = Date()
        let parser = LockedParser(ProgressParser(totalDuration: media.duration, frameRate: media.video?.frameRate))
        onProgress(EncodeProgress())

        let result: ProcessRunner.Result
        do {
            result = try await runner.run(tools.ffmpeg, args) { line in
                for p in parser.feed(line, elapsed: Date().timeIntervalSince(started)) {
                    onProgress(p)
                }
            }
        } catch {
            removeIfExists(partial)
            if error is CancellationError { throw EncodeError.cancelled }
            throw EncodeError.ffmpegFailed(exitCode: -1, log: error.localizedDescription)
        }

        if result.wasTerminated || Task.isCancelled {
            removeIfExists(partial)
            throw EncodeError.cancelled
        }
        guard result.exitCode == 0 else {
            removeIfExists(partial)
            throw EncodeError.ffmpegFailed(exitCode: result.exitCode, log: result.stderr)
        }

        let final = try moveToFinal(partial: partial, preferred: output, input: input,
                                    directory: outputDirectory)
        onProgress(EncodeProgress(fraction: 1, processedSeconds: media.duration ?? 0,
                                  remainingSeconds: 0, isFinished: true))
        return final
    }

    private func setActive(runner: ProcessRunner?, partial: URL?) {
        lock.lock()
        self.runner = runner
        self.partialURL = partial
        lock.unlock()
    }

    /// 変換を止める（Task のキャンセルと同じ効果）。
    public func cancel() {
        lock.lock()
        let r = runner
        lock.unlock()
        r?.terminate()
    }

    /// アプリ終了時用：止めて終了を待ち、一時ファイルを削除する。
    public func cancelAndWait() {
        lock.lock()
        let r = runner
        let partial = partialURL
        lock.unlock()
        r?.terminateAndWait()
        if let partial { removeIfExists(partial) }
    }

    /// 一時ファイルを正式な名前へ変更する。変換中に同名ファイルができていたら次の連番にする。
    private func moveToFinal(partial: URL, preferred: URL, input: URL, directory: URL) throws -> URL {
        let fm = FileManager.default
        var target = preferred
        for _ in 0..<100 {
            if !fm.fileExists(atPath: target.path) {
                do {
                    try fm.moveItem(at: partial, to: target)
                    return target
                } catch {
                    if fm.fileExists(atPath: target.path) { continue }
                    removeIfExists(partial)
                    throw EncodeError.outputMoveFailed(error.localizedDescription)
                }
            }
            target = OutputNaming.outputURL(for: input, in: directory) { url in
                url != partial && fm.fileExists(atPath: url.path)
            }
        }
        removeIfExists(partial)
        throw EncodeError.outputMoveFailed("出力ファイル名を決められませんでした。")
    }

    private func removeIfExists(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// 別スレッドから呼ばれる進捗解析を排他制御する。
private final class LockedParser: @unchecked Sendable {
    private let lock = NSLock()
    private var parser: ProgressParser

    init(_ parser: ProgressParser) { self.parser = parser }

    func feed(_ text: String, elapsed: TimeInterval) -> [EncodeProgress] {
        lock.lock(); defer { lock.unlock() }
        return parser.feed(text, elapsed: elapsed)
    }
}
