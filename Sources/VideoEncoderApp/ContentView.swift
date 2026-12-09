#if os(macOS)
import SwiftUI
import AppKit
import EncoderCore

struct ContentView: View {
    @EnvironmentObject private var store: QueueStore
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            settingsBar
            Divider()
            queueArea
            Divider()
            bottomBar
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.add(urls: urls)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .alert("確認", isPresented: noticeBinding) {
            Button("OK") { store.notice = nil }
        } message: {
            Text(store.notice ?? "")
        }
        .alert("空き容量が不足する可能性があります",
               isPresented: diskWarningBinding, presenting: store.diskWarning) { _ in
            Button("続行する") { store.answerDiskWarning(true) }
            Button("このファイルをスキップ", role: .cancel) { store.answerDiskWarning(false) }
        } message: { w in
            Text("\(w.fileName)\n出力サイズの見積もり：\(DiskSpace.format(w.required))\n出力先の空き容量：\(DiskSpace.format(w.available))")
        }
    }

    // MARK: - 上部：プリセットと出力先

    private var settingsBar: some View {
        HStack(spacing: 16) {
            Picker("プリセット", selection: $store.selectedPresetID) {
                ForEach(Preset.all) { preset in
                    Text(preset.name + (preset.id == Preset.defaultPreset.id ? "（既定）" : ""))
                        .tag(preset.id)
                }
            }
            .frame(maxWidth: 240)
            .help(selectedPreset.map { "\($0.summary) — \($0.usage)" } ?? "")

            if let preset = selectedPreset {
                Text(preset.summary)
                    .font(.caption)
                    .foregroundStyle(store.isPresetAvailable(preset) ? Color.secondary : Color.red)
                    .lineLimit(1)
                if !store.isPresetAvailable(preset) {
                    Label("この FFmpeg では使えません", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Spacer()

            Picker("出力先", selection: $store.useCustomOutput) {
                Text("元ファイルと同じフォルダ").tag(false)
                Text(customFolderName).tag(true)
            }
            .frame(maxWidth: 300)
            .disabled(store.customOutputPath == nil && !store.useCustomOutput)

            Button("フォルダを選択…") { store.chooseOutputFolder() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var customFolderName: String {
        guard let path = store.customOutputPath else { return "指定フォルダ（未選択）" }
        return "指定：" + (path as NSString).lastPathComponent
    }

    private var selectedPreset: Preset? { Preset.preset(id: store.selectedPresetID) }

    // MARK: - 中央：キュー

    @ViewBuilder
    private var queueArea: some View {
        if store.items.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("ここに動画をドロップ")
                    .font(.title3)
                Text("MOV・WMV・AVI・MKV・M4V・MP4 に対応（フォルダも可）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("ファイルを選択…") { store.presentOpenPanel() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isDropTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
        } else {
            List {
                ForEach(store.items) { item in
                    QueueRowView(item: item)
                }
            }
            .listStyle(.inset)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.accentColor, lineWidth: isDropTargeted ? 3 : 0)
            )
        }
    }

    // MARK: - 下部：操作

    private var bottomBar: some View {
        HStack(spacing: 12) {
            ffmpegStatus
            Spacer()
            Button("ファイルを追加…") { store.presentOpenPanel() }
            Button("完了を消去") { store.clearFinished() }
                .disabled(!store.items.contains { $0.isFinished })
            if store.isRunning {
                Button(role: .destructive) { store.cancelAll() } label: {
                    Label("すべてキャンセル", systemImage: "stop.fill")
                }
            } else {
                Button { store.start() } label: {
                    Label("変換開始", systemImage: "play.fill")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!store.hasWaitingItems || store.tools == nil)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var ffmpegStatus: some View {
        if let tools = store.tools {
            Label(tools.ffmpeg.path, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(StatusLabelStyle(color: .green))
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            HStack(spacing: 6) {
                Label("FFmpeg が見つかりません", systemImage: "xmark.octagon.fill")
                    .font(.caption)
                    .labelStyle(StatusLabelStyle(color: .red))
                OpenSettingsButton()
                    .font(.caption)
            }
        }
    }

    // MARK: - Binding

    private var noticeBinding: Binding<Bool> {
        Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })
    }

    private var diskWarningBinding: Binding<Bool> {
        Binding(get: { store.diskWarning != nil }, set: { _ in })
    }
}

/// 設定画面を開くボタン（macOS 14 以降は SettingsLink、13 はメニューのアクションを送る）。
struct OpenSettingsButton: View {
    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink { Text("設定…") }
        } else {
            Button("設定…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
    }
}

/// アイコンだけ色を付けるラベル。
struct StatusLabelStyle: LabelStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}
#endif
