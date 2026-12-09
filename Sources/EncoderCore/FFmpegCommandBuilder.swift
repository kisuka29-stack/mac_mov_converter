import Foundation

/// プリセットと入力情報から FFmpeg の引数を組み立てる。
public enum FFmpegCommandBuilder {

    /// 変換用の引数を返す（先頭の実行ファイルパスは含まない）。
    ///
    /// - Parameters:
    ///   - input: 入力ファイル
    ///   - output: 書き出し先（通常は一時ファイル `*.mp4.part`）
    ///   - preset: 変換プリセット
    ///   - media: ffprobe の結果（10bit 判定と奇数解像度の補正に使う。nil なら 8bit とみなす）
    ///   - reportProgress: `-progress pipe:1` を付けるか
    public static func arguments(input: URL, output: URL, preset: Preset,
                                 media: MediaInfo? = nil,
                                 reportProgress: Bool = true,
                                 hardwareDecoding: Bool = false) -> [String] {
        var args: [String] = [
            "-hide_banner",
            "-nostdin",
            "-n",                       // 既存ファイルは絶対に上書きしない
        ]
        // 入力のデコードを GPU（VideoToolbox）で行い、CPU はエンコードに使う。
        // 対応しないコーデック（WMV など）は ffmpeg が自動でソフトウェアデコードに切り替える。
        // フレームはメインメモリに戻るので、フィルタや libx264/libx265 もそのまま使える。
        if hardwareDecoding {
            args += ["-hwaccel", "videotoolbox"]
        }
        args += [
            "-i", input.path,
            // 映像はカバー画像を除く最初の 1 本
            "-map", "0:V:0",
        ] + audioMapArguments(media) + [
            // MP4 に入れられない字幕・データ（タイムコード等）は除外
            "-sn", "-dn",
            // 撮影日時などのメタデータを引き継ぐ
            "-map_metadata", "0",
        ]

        // yuv420p は幅・高さが偶数である必要がある
        if let v = media?.video, v.width % 2 != 0 || v.height % 2 != 0 {
            args += ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"]
        }

        args += ["-c:v", preset.encoder.ffmpegName]
        args += videoQualityArguments(preset.quality)
        args += pixelFormatArguments(encoder: preset.encoder, sourceBitDepth: media?.video?.bitDepth ?? 8)

        if preset.encoder.isHEVC {
            // QuickTime / Finder で H.265 の MP4 を再生できるようにする
            args += ["-tag:v", "hvc1"]
        }

        args += [
            "-c:a", "aac",
            "-b:a", "\(preset.audioBitrateKbps)k",
            "-movflags", "+faststart",
        ]

        if reportProgress {
            args += ["-progress", "pipe:1", "-nostats"]
        }

        // 一時ファイル名（.part）でも MP4 として書き出す
        args += ["-f", "mp4", output.path]
        return args
    }

    /// 音声の選び方。デコードできる音声トラックをすべて使う。
    /// 例：iPhone の MOV は AAC と Apple 空間オーディオ（apac）の 2 本があり、apac は変換から外す。
    /// 情報が無いときは従来どおり「音声はすべて（無くてもよい）」。
    static func audioMapArguments(_ media: MediaInfo?) -> [String] {
        guard let media, !media.audioStreams.isEmpty else { return ["-map", "0:a?"] }
        let decodable = media.audioStreams.filter(\.isDecodable)
        if decodable.isEmpty { return ["-an"] }
        return decodable.flatMap { ["-map", "0:\($0.index)"] }
    }

    static func videoQualityArguments(_ quality: VideoQuality) -> [String] {
        switch quality {
        case let .crf(crf, preset):
            return ["-crf", "\(crf)", "-preset", preset]
        case let .videoToolboxQuality(q):
            return ["-q:v", "\(q)"]
        }
    }

    /// ピクセルフォーマットの指定。
    /// - H.264：常に 8bit 4:2:0（10bit のままだと High 10 になり QuickTime で再生できない）
    /// - H.265：入力が 10bit 以上なら Main10、それ以外は 8bit 4:2:0
    static func pixelFormatArguments(encoder: VideoEncoder, sourceBitDepth: Int) -> [String] {
        let tenBit = sourceBitDepth > 8
        switch encoder {
        case .libx264, .h264VideoToolbox:
            return ["-pix_fmt", "yuv420p"]
        case .libx265:
            return ["-pix_fmt", tenBit ? "yuv420p10le" : "yuv420p"]
        case .hevcVideoToolbox:
            return tenBit
                ? ["-pix_fmt", "p010le", "-profile:v", "main10"]
                : ["-pix_fmt", "yuv420p"]
        }
    }

    /// ffprobe 用の引数。
    public static func probeArguments(input: URL) -> [String] {
        ["-v", "warning", "-print_format", "json", "-show_format", "-show_streams", input.path]
    }

    /// 表示・ログ用に、引数をシェルで貼り付けられる形の 1 行にする。
    public static func shellCommandLine(executable: String, arguments: [String]) -> String {
        ([executable] + arguments).map(shellQuote).joined(separator: " ")
    }

    static func shellQuote(_ s: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./:=+,%@"))
        if !s.isEmpty, s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
