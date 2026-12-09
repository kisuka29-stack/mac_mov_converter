import Foundation

/// 使用する映像エンコーダ。
public enum VideoEncoder: String, Codable, CaseIterable, Sendable {
    case libx264
    case libx265
    case h264VideoToolbox = "h264_videotoolbox"
    case hevcVideoToolbox = "hevc_videotoolbox"

    /// FFmpeg の `-c:v` に渡す名前。
    public var ffmpegName: String { rawValue }

    public var isHEVC: Bool { self == .libx265 || self == .hevcVideoToolbox }
    public var isHardware: Bool { self == .h264VideoToolbox || self == .hevcVideoToolbox }

    public var codecLabel: String { isHEVC ? "H.265" : "H.264" }
}

/// 映像の品質指定。
public enum VideoQuality: Hashable, Codable, Sendable {
    /// libx264 / libx265 の CRF と preset。
    case crf(Int, preset: String)
    /// VideoToolbox の品質指定（`-q:v`、1〜100。大きいほど高画質）。Apple Silicon で有効。
    case videoToolboxQuality(Int)
}

/// 変換プリセット。
public struct Preset: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let encoder: VideoEncoder
    public let quality: VideoQuality
    public let audioBitrateKbps: Int
    public let usage: String

    public init(id: String, name: String, encoder: VideoEncoder, quality: VideoQuality,
                audioBitrateKbps: Int, usage: String) {
        self.id = id
        self.name = name
        self.encoder = encoder
        self.quality = quality
        self.audioBitrateKbps = audioBitrateKbps
        self.usage = usage
    }

    /// 一覧表示用の短い説明（例：「H.264 · CRF 23 · AAC 192kbps」）。
    public var summary: String {
        let video: String
        switch quality {
        case let .crf(crf, preset):
            video = "CRF \(crf) / \(preset)"
        case let .videoToolboxQuality(q):
            video = "VideoToolbox q=\(q)"
        }
        return "\(encoder.codecLabel) · \(video) · AAC \(audioBitrateKbps)kbps"
    }
}

public extension Preset {
    static let highQuality = Preset(
        id: "high", name: "高画質", encoder: .libx265,
        quality: .crf(20, preset: "slow"), audioBitrateKbps: 256,
        usage: "保存用（容量を抑える）")

    static let standard = Preset(
        id: "standard", name: "標準", encoder: .libx264,
        quality: .crf(23, preset: "medium"), audioBitrateKbps: 192,
        usage: "一般用途")

    static let light = Preset(
        id: "light", name: "軽量", encoder: .libx264,
        quality: .crf(28, preset: "fast"), audioBitrateKbps: 128,
        usage: "共有・メール添付")

    /// VideoToolbox の品質値はフェーズ0の検証で調整する前提の初期値。
    static let fastH264 = Preset(
        id: "fast-h264", name: "高速（H.264）", encoder: .h264VideoToolbox,
        quality: .videoToolboxQuality(65), audioBitrateKbps: 192,
        usage: "時間優先")

    static let fastHEVC = Preset(
        id: "fast-h265", name: "高速（H.265）", encoder: .hevcVideoToolbox,
        quality: .videoToolboxQuality(60), audioBitrateKbps: 192,
        usage: "時間優先で容量を抑える")

    static let all: [Preset] = [highQuality, standard, light, fastH264, fastHEVC]

    /// 既定は「高速（H.264）」：GPU でデコード、メディアエンジン（VideoToolbox）でエンコード
    static let defaultPreset = fastH264

    static func preset(id: String) -> Preset? {
        all.first { $0.id == id }
    }
}
