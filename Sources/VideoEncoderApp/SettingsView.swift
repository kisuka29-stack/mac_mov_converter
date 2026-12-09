#if os(macOS)
import SwiftUI
import AppKit
import EncoderCore

struct SettingsView: View {
    @EnvironmentObject private var store: QueueStore

    var body: some View {
        Form {
            Section("FFmpeg") {
                HStack {
                    TextField("ffmpeg の場所（空欄なら自動検出）", text: $store.customFFmpegPath)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { store.refreshTools() }
                    Button("選択…") { chooseFFmpeg() }
                    Button("再検出") { store.refreshTools() }
                }
                Text("自動検出の順序：アプリに同梱したもの → /opt/homebrew/bin → /usr/local/bin。ffprobe は ffmpeg と同じフォルダから探します。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let tools = store.tools {
                    LabeledContent("ffmpeg", value: tools.ffmpeg.path)
                    LabeledContent("ffprobe", value: tools.ffprobe.path)
                    if let caps = store.capabilities {
                        LabeledContent("バージョン", value: caps.versionLine)
                    } else if store.isDetectingTools {
                        ProgressView().controlSize(.small)
                    }
                } else {
                    Label("FFmpeg が見つかりません。ターミナルで `brew install ffmpeg` を実行してください。",
                          systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
            }

            Section("プリセットの対応状況") {
                ForEach(Preset.all) { preset in
                    HStack {
                        Image(systemName: store.isPresetAvailable(preset) ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(store.isPresetAvailable(preset) ? .green : .red)
                        Text(preset.name).frame(width: 110, alignment: .leading)
                        Text(preset.summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .padding(.vertical, 8)
    }

    private func chooseFFmpeg() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        panel.message = "ffmpeg の実行ファイルを選択してください"
        if panel.runModal() == .OK, let url = panel.url {
            store.customFFmpegPath = url.path
            store.refreshTools()
        }
    }
}
#endif
