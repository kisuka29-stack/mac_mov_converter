import Foundation

/// 出力先の空き容量の確認。
public enum DiskSpace {

    /// 出力サイズの見積もり（バイト）。
    ///
    /// CRF 指定では事前にサイズが分からないため、次の小さいほうを使う：
    /// - 入力ファイルサイズの 1.5 倍
    /// - 再生時間 × 50Mbps（ProRes など巨大な入力で過大にならないようにする上限）
    public static func estimatedOutputBytes(inputSize: Int64?, duration: Double?) -> Int64? {
        let bySize = inputSize.map { Double($0) * 1.5 }
        let byDuration = duration.map { $0 * 50_000_000 / 8 }
        switch (bySize, byDuration) {
        case let (a?, b?): return Int64(min(a, b))
        case let (a?, nil): return Int64(a)
        case let (nil, b?): return Int64(b)
        default: return nil
        }
    }

    /// 指定フォルダのボリュームの空き容量（バイト）。
    public static func availableBytes(at directory: URL) -> Int64? {
        #if os(macOS)
        if let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage {
            return capacity
        }
        #endif
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: directory.path),
           let free = attrs[.systemFreeSize] as? NSNumber {
            return free.int64Value
        }
        return nil
    }

    /// 容量不足の可能性があれば (必要量, 空き容量) を返す。問題なければ nil。
    public static func shortage(inputSize: Int64?, duration: Double?, outputDirectory: URL)
        -> (required: Int64, available: Int64)? {
        guard let required = estimatedOutputBytes(inputSize: inputSize, duration: duration),
              let available = availableBytes(at: outputDirectory) else { return nil }
        return available < required ? (required, available) : nil
    }

    public static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
