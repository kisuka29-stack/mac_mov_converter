import Foundation

/// ffprobe で取得した入力ファイルの情報。
public struct MediaInfo: Equatable, Sendable {
    public var duration: Double?          // 秒
    public var fileSize: Int64?
    public var formatName: String?
    public var video: VideoStream?
    public var audioStreamCount: Int
    /// 音声トラック（ffprobe の stream index 付き）
    public var audioStreams: [AudioStream]
    /// DRM（WMDRM / PlayReady / FairPlay）で保護されているとみられる場合 true。
    public var isDRMProtected: Bool

    public struct AudioStream: Equatable, Sendable {
        public var index: Int
        public var codecName: String

        /// ffmpeg でデコードできないため、変換から外す音声コーデック（Apple 空間オーディオ）。
        public static let undecodableCodecs: Set<String> = ["apple_apac", "apac"]
        public var isDecodable: Bool { !Self.undecodableCodecs.contains(codecName) }
    }

    public struct VideoStream: Equatable, Sendable {
        public var codecName: String
        public var width: Int
        public var height: Int
        public var pixelFormat: String?
        public var bitDepth: Int
        /// 平均フレームレート（fps）。不明なら nil
        public var frameRate: Double?

        public init(codecName: String, width: Int, height: Int, pixelFormat: String?, bitDepth: Int,
                    frameRate: Double? = nil) {
            self.codecName = codecName
            self.width = width
            self.height = height
            self.pixelFormat = pixelFormat
            self.bitDepth = bitDepth
            self.frameRate = frameRate
        }
    }

    public init(duration: Double?, fileSize: Int64?, formatName: String?, video: VideoStream?,
                audioStreamCount: Int, isDRMProtected: Bool, audioStreams: [AudioStream] = []) {
        self.audioStreams = audioStreams
        self.duration = duration
        self.fileSize = fileSize
        self.formatName = formatName
        self.video = video
        self.audioStreamCount = audioStreamCount
        self.isDRMProtected = isDRMProtected
    }
}

// MARK: - ffprobe JSON の解析

public enum MediaInfoParser {
    /// `ffprobe -print_format json -show_format -show_streams` の出力と、標準エラー出力を解析する。
    public static func parse(json: Data, stderr: String = "") throws -> MediaInfo {
        let probe = try JSONDecoder().decode(ProbeOutput.self, from: json)
        let streams = probe.streams ?? []

        // カバー画像（attached_pic）は映像として扱わない
        let videoStream = streams.first {
            $0.codec_type == "video" && ($0.disposition?.attached_pic ?? 0) == 0
        }
        let audio = streams.filter { $0.codec_type == "audio" }
            .map { MediaInfo.AudioStream(index: $0.index ?? 0, codecName: $0.codec_name ?? "unknown") }

        let video = videoStream.map { s in
            MediaInfo.VideoStream(
                codecName: s.codec_name ?? "unknown",
                width: s.width ?? 0,
                height: s.height ?? 0,
                pixelFormat: s.pix_fmt,
                bitDepth: bitDepth(pixelFormat: s.pix_fmt, bitsPerRawSample: s.bits_per_raw_sample),
                frameRate: frameRate(s.avg_frame_rate) ?? frameRate(s.r_frame_rate))
        }

        var duration = probe.format?.duration.flatMap(Double.init)
        if duration == nil || duration == 0 {
            duration = videoStream?.duration.flatMap(Double.init)
        }

        return MediaInfo(
            duration: duration,
            fileSize: probe.format?.size.flatMap(Int64.init),
            formatName: probe.format?.format_name,
            video: video,
            audioStreamCount: audio.count,
            isDRMProtected: detectDRM(streams: streams, stderr: stderr),
            audioStreams: audio)
    }

    /// ピクセルフォーマット名からビット深度を推定する（例：yuv422p10le → 10、p010le → 10）。
    public static func bitDepth(pixelFormat: String?, bitsPerRawSample: String?) -> Int {
        if let pf = pixelFormat?.lowercased() {
            if pf.hasPrefix("p010") || pf.hasPrefix("p210") || pf.hasPrefix("p410") { return 10 }
            if pf.hasPrefix("p012") { return 12 }
            if pf.hasPrefix("p016") || pf.hasPrefix("p216") || pf.hasPrefix("p416") { return 16 }
            for depth in [16, 14, 12, 10, 9] where pf.contains("p\(depth)") {
                return depth
            }
        }
        if let raw = bitsPerRawSample.flatMap(Int.init), raw > 8 { return raw }
        return 8
    }

    /// "30000/1001" → 29.97。"0/0" などは nil。
    public static func frameRate(_ s: String?) -> Double? {
        guard let s else { return nil }
        let parts = s.split(separator: "/")
        if parts.count == 2, let n = Double(parts[0]), let d = Double(parts[1]), d > 0, n > 0 {
            return n / d
        }
        if parts.count == 1, let v = Double(s), v > 0 { return v }
        return nil
    }

    /// DRM の検出。
    /// - WMV（ASF）：FFmpeg が「DRM protected stream detected」と警告する
    /// - M4V（FairPlay）：コーデックタグが drmi / drms になる
    static func detectDRM(streams: [ProbeStream], stderr: String) -> Bool {
        if stderr.localizedCaseInsensitiveContains("DRM protected") { return true }
        let drmTags: Set<String> = ["drmi", "drms", "drmc"]
        return streams.contains { drmTags.contains(($0.codec_tag_string ?? "").lowercased()) }
    }

    // ffprobe JSON の構造（必要な項目のみ）
    struct ProbeOutput: Decodable {
        var format: ProbeFormat?
        var streams: [ProbeStream]?
    }

    struct ProbeFormat: Decodable {
        var format_name: String?
        var duration: String?
        var size: String?
    }

    struct ProbeStream: Decodable {
        var index: Int?
        var codec_type: String?
        var codec_name: String?
        var codec_tag_string: String?
        var width: Int?
        var height: Int?
        var pix_fmt: String?
        var bits_per_raw_sample: String?
        var duration: String?
        var avg_frame_rate: String?
        var r_frame_rate: String?
        var disposition: Disposition?

        struct Disposition: Decodable {
            var attached_pic: Int?
        }
    }
}
