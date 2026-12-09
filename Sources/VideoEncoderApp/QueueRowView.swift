#if os(macOS)
import SwiftUI
import AppKit
import EncoderCore

struct QueueRowView: View {
    @EnvironmentObject private var store: QueueStore
    let item: QueueItem
    @State private var showLog = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            statusIcon
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.url.lastPathComponent)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    presetLabel
                }
                detail
            }

            Spacer(minLength: 8)
            actions
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showLog) {
            LogSheet(title: item.url.lastPathComponent, message: failureMessage, log: item.log ?? "")
        }
    }

    // MARK: - 状態

    @ViewBuilder
    private var statusIcon: some View {
        switch item.status {
        case .waiting:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .probing, .encoding:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "xmark.circle").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var presetLabel: some View {
        let preset = Preset.preset(id: item.presetID) ?? .defaultPreset
        if item.status == .waiting {
            Menu(preset.name) {
                ForEach(Preset.all) { p in
                    Button(p.name) { store.setPreset(p.id, for: item.id) }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .font(.caption)
        } else {
            Text(preset.name)
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.secondary.opacity(0.15), in: Capsule())
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch item.status {
        case .waiting:
            Text("待機中").font(.caption).foregroundStyle(.secondary)
        case .probing:
            Text("ファイルを確認中…").font(.caption).foregroundStyle(.secondary)
        case let .encoding(p):
            VStack(alignment: .leading, spacing: 2) {
                ProgressView(value: p.fraction)
                HStack(spacing: 12) {
                    Text("\(Int((p.fraction * 100).rounded(.down)))%").monospacedDigit()
                    Text("残り " + TimeFormat.remaining(p.remainingSeconds))
                    if let speed = p.speed {
                        Text(String(format: "%.1fx", speed)).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        case let .done(url):
            Text("完了：" + url.lastPathComponent)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        case let .failed(message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
                .textSelection(.enabled)
        case .cancelled:
            Text("キャンセルしました").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var failureMessage: String {
        if case let .failed(message) = item.status { return message }
        return ""
    }

    // MARK: - 操作ボタン

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 6) {
            switch item.status {
            case .waiting, .probing, .encoding:
                iconButton("xmark.circle.fill", help: "キャンセル") { store.cancel(item.id) }
            case let .done(url):
                iconButton("magnifyingglass.circle", help: "Finder で表示") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            case .failed:
                if item.log?.isEmpty == false {
                    Button("詳細") { showLog = true }.controlSize(.small)
                }
                iconButton("arrow.clockwise.circle", help: "再試行") { store.retry(item.id) }
            case .cancelled:
                iconButton("arrow.clockwise.circle", help: "再試行") { store.retry(item.id) }
            }
            if !item.isActive {
                iconButton("trash", help: "リストから削除") { store.remove(item.id) }
            }
        }
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).imageScale(.large)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

/// 失敗時の FFmpeg ログ表示。
struct LogSheet: View {
    let title: String
    let message: String
    let log: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(message).foregroundStyle(.red).textSelection(.enabled)
            Text("FFmpeg の標準エラー出力").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(log)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color.secondary.opacity(0.3))
            HStack {
                Button("ログをコピー") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message + "\n\n" + log, forType: .string)
                }
                Spacer()
                Button("閉じる") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(minWidth: 560, minHeight: 380)
    }
}

enum TimeFormat {
    static func remaining(_ seconds: Double?) -> String {
        guard let s = seconds, s.isFinite, s >= 0 else { return "計算中…" }
        let t = Int(s.rounded())
        if t >= 3600 { return "\(t / 3600)時間\((t % 3600) / 60)分" }
        if t >= 60 { return "\(t / 60)分\(t % 60)秒" }
        return "\(t)秒"
    }
}
#endif
