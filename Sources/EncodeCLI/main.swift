import Foundation
import EncoderCore

// フェーズ0用 CLI：単一ファイルを指定プリセットで変換する。
//
//   encode-cli <入力ファイル> [--preset standard] [--out 出力フォルダ] [--ffmpeg /path/to/ffmpeg] [--dry-run]
//   encode-cli --list-presets

func printUsage() {
    print("""
    使い方: encode-cli <入力ファイル> [オプション]
      --preset <id>     プリセット（既定: \(Preset.defaultPreset.id)）
      --out <フォルダ>  出力先（既定: 入力ファイルと同じフォルダ）
      --ffmpeg <パス>   使用する ffmpeg（ffprobe は同じフォルダから探す）
      --dry-run         実行せずにコマンドだけ表示する
      --list-presets    プリセット一覧を表示する
    """)
}

func listPresets() {
    for p in Preset.all {
        let mark = p.id == Preset.defaultPreset.id ? "（既定）" : ""
        print("  \(p.id.padding(toLength: 10, withPad: " ", startingAt: 0)) \(p.name)\(mark)  \(p.summary)  — \(p.usage)")
    }
}

func formatTime(_ seconds: Double?) -> String {
    guard let s = seconds, s.isFinite else { return "--:--" }
    let t = Int(s.rounded())
    return t >= 3600
        ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        : String(format: "%02d:%02d", t / 60, t % 60)
}

var args = Array(CommandLine.arguments.dropFirst())
var presetID = Preset.defaultPreset.id
var outDir: String?
var ffmpegPath: String?
var dryRun = false
var inputPath: String?

while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--preset": presetID = args.isEmpty ? "" : args.removeFirst()
    case "--out": outDir = args.isEmpty ? nil : args.removeFirst()
    case "--ffmpeg": ffmpegPath = args.isEmpty ? nil : args.removeFirst()
    case "--dry-run": dryRun = true
    case "--list-presets": listPresets(); exit(0)
    case "-h", "--help": printUsage(); exit(0)
    default:
        if a.hasPrefix("--") { FileHandle.standardError.write("不明なオプション: \(a)\n".data(using: .utf8)!); exit(2) }
        inputPath = a
    }
}

guard let inputPath else { printUsage(); exit(2) }
guard let preset = Preset.preset(id: presetID) else {
    print("不明なプリセット: \(presetID)")
    listPresets()
    exit(2)
}
guard let tools = FFmpegLocator.locate(customFFmpegPath: ffmpegPath) else {
    print(EncodeError.ffmpegNotFound.localizedDescription)
    exit(1)
}

let input = URL(fileURLWithPath: inputPath).standardizedFileURL
let outputDirectory = outDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? input.deletingLastPathComponent()

let session = EncodeSession(tools: tools)

// Ctrl+C で変換を止めて一時ファイルを消す
signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler { session.cancel() }
sigint.resume()

let exitCode: Int32 = await {
    do {
        if let caps = await FFmpegCapabilities.detect(tools: tools) {
            if !caps.supports(preset) { throw EncodeError.encoderUnavailable(preset.encoder.ffmpegName) }
            session.hardwareDecoding = caps.supportsVideoToolboxDecoding
        }
        let media = try await session.probe(input)
        print("入力: \(input.lastPathComponent)  \(media.video.map { "\($0.codecName) \($0.width)x\($0.height) \($0.bitDepth)bit" } ?? "")  長さ \(formatTime(media.duration))")
        print("プリセット: \(preset.name)  \(preset.summary)")
        print("デコード: \(session.hardwareDecoding ? "GPU（VideoToolbox）" : "CPU")")

        if dryRun {
            let out = OutputNaming.outputURL(for: input, in: outputDirectory)
            let cmd = FFmpegCommandBuilder.arguments(input: input, output: out, preset: preset,
                                                     media: media, reportProgress: false,
                                                     hardwareDecoding: session.hardwareDecoding)
            print(FFmpegCommandBuilder.shellCommandLine(executable: tools.ffmpeg.path, arguments: cmd))
            return 0
        }

        if let s = DiskSpace.shortage(inputSize: media.fileSize, duration: media.duration,
                                      outputDirectory: outputDirectory) {
            print("⚠️ 空き容量が不足する可能性があります（見積もり \(DiskSpace.format(s.required)) / 空き \(DiskSpace.format(s.available))）")
        }

        let started = Date()
        let output = try await session.encode(input: input, media: media, preset: preset,
                                              outputDirectory: outputDirectory) { p in
            let pct = Int((p.fraction * 100).rounded(.down))
            let speed = p.speed.map { String(format: "%.2fx", $0) } ?? "-"
            print("\r進捗 \(String(format: "%3d", pct))%  速度 \(speed)  残り \(formatTime(p.remainingSeconds))   ", terminator: "")
            fflush(stdout)
        }
        print("\n完了: \(output.path)（\(formatTime(Date().timeIntervalSince(started)))）")
        return 0
    } catch let e as EncodeError {
        print("\nエラー: \(e.localizedDescription)")
        if let log = e.log, !log.isEmpty { print("--- FFmpeg のログ ---\n\(log)") }
        return e == .cancelled ? 130 : 1
    } catch {
        print("\nエラー: \(error.localizedDescription)")
        return 1
    }
}()

exit(exitCode)
