import Foundation

/// 進捗の状態。
public struct EncodeProgress: Equatable, Sendable {
    /// 0.0〜1.0
    public var fraction: Double
    /// 処理済みの再生位置（秒）
    public var processedSeconds: Double
    /// 変換速度（1.0 = 実時間と同じ速さ）
    public var speed: Double?
    /// 残り時間の推定（秒）
    public var remainingSeconds: Double?
    /// `progress=end` を受け取ったか
    public var isFinished: Bool

    public init(fraction: Double = 0, processedSeconds: Double = 0, speed: Double? = nil,
                remainingSeconds: Double? = nil, isFinished: Bool = false) {
        self.fraction = fraction
        self.processedSeconds = processedSeconds
        self.speed = speed
        self.remainingSeconds = remainingSeconds
        self.isFinished = isFinished
    }
}

/// `ffmpeg -progress pipe:1` の出力（key=value 形式の行）を解析する。
///
/// 出力例：
/// ```
/// out_time_us=12345678
/// speed=2.5x
/// progress=continue
/// ```
/// `progress=` の行で 1 回分の報告が区切られる。
public struct ProgressParser {
    public let totalDuration: Double?
    public let frameRate: Double?
    private var outTimeSeconds: Double = 0
    private var frames: Int?
    private var processedSeconds: Double = 0
    private var speed: Double?
    private var buffer = ""

    /// - Parameter frameRate: 入力のフレームレート。指定すると映像のフレーム数でも進捗を計算し、
    ///   小さいほうを採用する（`out_time` は先に書き出される音声で先行することがあるため）。
    public init(totalDuration: Double?, frameRate: Double? = nil) {
        self.totalDuration = totalDuration
        self.frameRate = frameRate
    }

    /// 受け取ったテキストを渡す。報告の区切りごとに進捗を返す。
    /// - Parameter elapsed: 変換開始からの経過時間（秒）。残り時間の推定に使う。
    public mutating func feed(_ text: String, elapsed: TimeInterval) -> [EncodeProgress] {
        buffer += text
        var results: [EncodeProgress] = []
        while let range = buffer.range(of: "\n") {
            let line = String(buffer[buffer.startIndex..<range.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            if let progress = handle(line: line, elapsed: elapsed) {
                results.append(progress)
            }
        }
        return results
    }

    private mutating func handle(line: String, elapsed: TimeInterval) -> EncodeProgress? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let key = line[line.startIndex..<eq]
        let value = String(line[line.index(after: eq)...])

        switch key {
        case "frame":
            frames = Int(value)
        case "out_time_us":
            if let us = Double(value), us >= 0 { outTimeSeconds = us / 1_000_000 }
        case "out_time":
            if let s = Self.parseTimestamp(value) { outTimeSeconds = s }
        case "speed":
            let v = value.trimmingCharacters(in: CharacterSet(charactersIn: "x "))
            speed = Double(v)
        case "progress":
            processedSeconds = outTimeSeconds
            if let fps = frameRate, fps > 0, let frames {
                processedSeconds = min(outTimeSeconds, Double(frames) / fps)
            }
            return makeProgress(finished: value == "end", elapsed: elapsed)
        default:
            break
        }
        return nil
    }

    private func makeProgress(finished: Bool, elapsed: TimeInterval) -> EncodeProgress {
        guard let total = totalDuration, total > 0 else {
            return EncodeProgress(fraction: finished ? 1 : 0, processedSeconds: processedSeconds,
                                  speed: speed, remainingSeconds: nil, isFinished: finished)
        }
        let fraction = finished ? 1 : min(max(processedSeconds / total, 0), 1)

        var remaining: Double?
        if finished {
            remaining = 0
        } else if fraction > 0.01, elapsed > 1 {
            // 経過時間からの推定（速度表示より安定する）
            remaining = elapsed * (1 - fraction) / fraction
        } else if let speed, speed > 0 {
            remaining = (total - processedSeconds) / speed
        }
        return EncodeProgress(fraction: fraction, processedSeconds: processedSeconds,
                              speed: speed, remainingSeconds: remaining, isFinished: finished)
    }

    /// "00:01:02.500000" → 62.5
    static func parseTimestamp(_ s: String) -> Double? {
        let parts = s.split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]), let m = Double(parts[1]), let sec = Double(parts[2]) else {
            return nil
        }
        return h * 3600 + m * 60 + sec
    }
}
