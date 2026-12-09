import Foundation

/// 出力ファイル名の決定。同名ファイルがある場合は連番を付けて上書きを防ぐ。
public enum OutputNaming {
    public static let partialExtension = "part"

    /// 出力先の候補を返す。
    /// `動画.mp4` → 既にあれば `動画 (1).mp4`、`動画 (2).mp4` …
    /// 変換中の一時ファイル（`動画.mp4.part`）がある名前も使わない。
    ///
    /// - Parameter exists: 存在確認（テスト用に差し替え可能）
    public static func outputURL(for input: URL, in directory: URL, extension ext: String = "mp4",
                                 exists: (URL) -> Bool = defaultExists) -> URL {
        let base = input.deletingPathExtension().lastPathComponent
        var index = 0
        while true {
            let name = index == 0 ? "\(base).\(ext)" : "\(base) (\(index)).\(ext)"
            let candidate = directory.appendingPathComponent(name)
            let isInput = candidate.standardizedFileURL.path == input.standardizedFileURL.path
            if !isInput, !exists(candidate), !exists(partialURL(for: candidate)) {
                return candidate
            }
            index += 1
        }
    }

    /// 変換中に書き出す一時ファイル（`動画.mp4.part`）。完了後に正式な名前へ変更する。
    public static func partialURL(for output: URL) -> URL {
        output.appendingPathExtension(partialExtension)
    }

    public static func defaultExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}
