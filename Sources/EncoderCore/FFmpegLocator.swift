import Foundation

/// 使用する ffmpeg / ffprobe の場所。
public struct FFmpegTools: Equatable, Sendable {
    public var ffmpeg: URL
    public var ffprobe: URL

    public init(ffmpeg: URL, ffprobe: URL) {
        self.ffmpeg = ffmpeg
        self.ffprobe = ffprobe
    }
}

/// ffmpeg を探す。
///
/// GUI アプリはシェルの PATH を引き継がないため、決まった場所を順に探す：
/// 1. 設定で指定したパス
/// 2. アプリに同梱したもの（Contents/Resources/ffmpeg）
/// 3. Homebrew（/opt/homebrew/bin）
/// 4. /usr/local/bin、/usr/bin
public enum FFmpegLocator {
    public static let searchDirectories = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]

    public static func locate(customFFmpegPath: String? = nil, bundle: Bundle = .main) -> FFmpegTools? {
        var candidates: [URL] = []
        if let custom = customFFmpegPath, !custom.isEmpty {
            candidates.append(URL(fileURLWithPath: (custom as NSString).expandingTildeInPath))
        }
        if let resources = bundle.resourceURL {
            candidates.append(resources.appendingPathComponent("ffmpeg"))
        }
        candidates += searchDirectories.map { URL(fileURLWithPath: $0).appendingPathComponent("ffmpeg") }

        for ffmpeg in candidates where isExecutable(ffmpeg) {
            let ffprobe = ffmpeg.deletingLastPathComponent().appendingPathComponent("ffprobe")
            if isExecutable(ffprobe) {
                return FFmpegTools(ffmpeg: ffmpeg, ffprobe: ffprobe)
            }
        }
        return nil
    }

    static func isExecutable(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            && !isDir.boolValue
            && FileManager.default.isExecutableFile(atPath: url.path)
    }
}

/// ffmpeg が対応しているエンコーダ。
public struct FFmpegCapabilities: Equatable, Sendable {
    public var availableEncoders: Set<VideoEncoder>
    public var hasAAC: Bool
    public var versionLine: String
    /// 使えるハードウェアデコード（`ffmpeg -hwaccels`）。例: videotoolbox
    public var hwaccels: Set<String> = []

    /// VideoToolbox（Apple Silicon のメディアエンジン）でデコードできるか
    public var supportsVideoToolboxDecoding: Bool { hwaccels.contains("videotoolbox") }

    public func supports(_ preset: Preset) -> Bool {
        availableEncoders.contains(preset.encoder) && hasAAC
    }

    /// `ffmpeg -hide_banner -encoders` の出力を解析する。
    public static func parse(encodersOutput: String, versionOutput: String,
                             hwaccelsOutput: String = "") -> FFmpegCapabilities {
        var names = Set<String>()
        for line in encodersOutput.split(separator: "\n") {
            // 例：" V....D libx264              libx264 H.264 / AVC ..."
            let cols = line.split(separator: " ", omittingEmptySubsequences: true)
            if cols.count >= 2 { names.insert(String(cols[1])) }
        }
        let encoders = Set(VideoEncoder.allCases.filter { names.contains($0.ffmpegName) })
        let version = versionOutput.split(separator: "\n").first.map(String.init) ?? ""
        // 例: "Hardware acceleration methods:\nvideotoolbox\n"
        let hw = Set(hwaccelsOutput.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasSuffix(":") })
        return FFmpegCapabilities(availableEncoders: encoders, hasAAC: names.contains("aac"),
                                  versionLine: version, hwaccels: hw)
    }

    /// ffmpeg を実行して対応状況を調べる。
    public static func detect(tools: FFmpegTools) async -> FFmpegCapabilities? {
        guard let encoders = try? await ProcessRunner.capture(tools.ffmpeg, ["-hide_banner", "-encoders"]),
              let version = try? await ProcessRunner.capture(tools.ffmpeg, ["-version"]) else {
            return nil
        }
        let hwaccels = try? await ProcessRunner.capture(tools.ffmpeg, ["-hide_banner", "-hwaccels"])
        return parse(encodersOutput: encoders.stdout, versionOutput: version.stdout,
                     hwaccelsOutput: hwaccels?.stdout ?? "")
    }
}
