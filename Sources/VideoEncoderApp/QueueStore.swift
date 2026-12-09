#if os(macOS)
import SwiftUI
import AppKit
import EncoderCore

/// キューの 1 件。
struct QueueItem: Identifiable, Equatable {
    enum Status: Equatable {
        case waiting
        case probing
        case encoding(EncodeProgress)
        case done(URL)
        case failed(String)
        case cancelled
    }

    let id = UUID()
    let url: URL
    var presetID: String
    var status: Status = .waiting
    /// 失敗時の FFmpeg ログ（標準エラー出力）
    var log: String?

    var isActive: Bool {
        switch status {
        case .probing, .encoding: return true
        default: return false
        }
    }

    var isFinished: Bool {
        switch status {
        case .done, .failed, .cancelled: return true
        default: return false
        }
    }
}

/// 空き容量不足の確認。
struct DiskWarning: Identifiable {
    let id = UUID()
    let fileName: String
    let required: Int64
    let available: Int64
}

/// キューと変換処理の管理。
@MainActor
final class QueueStore: ObservableObject {
    static let shared = QueueStore()

    static let supportedExtensions: Set<String> = ["mov", "wmv", "avi", "mkv", "m4v", "mp4"]

    private enum Key {
        static let preset = "selectedPresetID"
        static let useCustomOutput = "useCustomOutput"
        static let customOutputPath = "customOutputPath"
        static let ffmpegPath = "customFFmpegPath"
    }

    @Published var items: [QueueItem] = []
    @Published private(set) var isRunning = false
    @Published var notice: String?
    @Published var diskWarning: DiskWarning?
    @Published private(set) var tools: FFmpegTools?
    @Published private(set) var capabilities: FFmpegCapabilities?
    @Published private(set) var isDetectingTools = false

    @Published var selectedPresetID: String {
        didSet { defaults.set(selectedPresetID, forKey: Key.preset) }
    }
    @Published var useCustomOutput: Bool {
        didSet { defaults.set(useCustomOutput, forKey: Key.useCustomOutput) }
    }
    @Published var customOutputPath: String? {
        didSet { defaults.set(customOutputPath, forKey: Key.customOutputPath) }
    }
    @Published var customFFmpegPath: String {
        didSet { defaults.set(customFFmpegPath, forKey: Key.ffmpegPath) }
    }

    /// 終了の確認が済んだか（確認ダイアログを二重に出さないため）
    private(set) var quitConfirmed = false

    private let defaults = UserDefaults.standard
    private var workerTask: Task<Void, Never>?
    private var currentItemTask: Task<Void, Never>?
    private var currentItemID: UUID?
    private var session: EncodeSession?
    private var diskContinuation: CheckedContinuation<Bool, Never>?

    private init() {
        // すべてのプロパティを初期化し終えるまで self.defaults は使えないため、ローカル変数で読む
        let d = UserDefaults.standard
        let savedPreset = d.string(forKey: Key.preset) ?? Preset.defaultPreset.id
        selectedPresetID = Preset.preset(id: savedPreset) != nil ? savedPreset : Preset.defaultPreset.id
        useCustomOutput = d.bool(forKey: Key.useCustomOutput)
        customOutputPath = d.string(forKey: Key.customOutputPath)
        customFFmpegPath = d.string(forKey: Key.ffmpegPath) ?? ""
        refreshTools()
    }

    // MARK: - FFmpeg

    func refreshTools() {
        isDetectingTools = true
        let found = FFmpegLocator.locate(customFFmpegPath: customFFmpegPath)
        tools = found
        capabilities = nil
        guard let found else {
            isDetectingTools = false
            return
        }
        Task {
            let caps = await FFmpegCapabilities.detect(tools: found)
            if self.tools == found { self.capabilities = caps }
            self.isDetectingTools = false
        }
    }

    func isPresetAvailable(_ preset: Preset) -> Bool {
        guard let capabilities else { return tools != nil }
        return capabilities.supports(preset)
    }

    // MARK: - 追加・削除

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "変換する動画（またはフォルダ）を選択してください"
        panel.prompt = "追加"
        if panel.runModal() == .OK {
            add(urls: panel.urls)
        }
    }

    /// ファイル・フォルダを追加する。フォルダは中の対応ファイルをすべて追加する。
    func add(urls: [URL]) {
        var accepted: [URL] = []
        var rejected: [String] = []

        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let found = videoFiles(in: url)
                if found.isEmpty { rejected.append(url.lastPathComponent + "（対応ファイルなし）") }
                accepted += found
            } else if Self.supportedExtensions.contains(url.pathExtension.lowercased()) {
                accepted.append(url)
            } else {
                rejected.append(url.lastPathComponent)
            }
        }

        let queued = Set(items.filter { !$0.isFinished }.map { $0.url.standardizedFileURL })
        for url in accepted where !queued.contains(url.standardizedFileURL) {
            items.append(QueueItem(url: url, presetID: selectedPresetID))
        }

        if !rejected.isEmpty {
            notice = "未対応の形式のため追加しませんでした：" + rejected.joined(separator: "、")
                + "\n対応形式：" + Self.supportedExtensions.sorted().map { $0.uppercased() }.joined(separator: "、")
        }
    }

    private func videoFiles(in directory: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return []
        }
        return e.compactMap { $0 as? URL }
            .filter { Self.supportedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func remove(_ id: UUID) {
        guard let item = item(id), !item.isActive else { return }
        items.removeAll { $0.id == id }
    }

    func clearFinished() {
        items.removeAll { $0.isFinished }
    }

    func setPreset(_ presetID: String, for id: UUID) {
        update(id) { if $0.status == .waiting { $0.presetID = presetID } }
    }

    /// 待機中のすべてに、現在選択中のプリセットを適用する。
    func applySelectedPresetToWaiting() {
        for i in items.indices where items[i].status == .waiting {
            items[i].presetID = selectedPresetID
        }
    }

    func retry(_ id: UUID) {
        update(id) { item in
            switch item.status {
            case .failed, .cancelled:
                item.status = .waiting
                item.log = nil
            default: break
            }
        }
        if isRunning == false { start() }
    }

    // MARK: - 出力先

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "選択"
        panel.message = "変換したファイルの保存先を選択してください"
        if panel.runModal() == .OK, let url = panel.url {
            customOutputPath = url.path
            useCustomOutput = true
        }
    }

    func outputDirectory(for input: URL) -> URL {
        if useCustomOutput, let path = customOutputPath, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return input.deletingLastPathComponent()
    }

    // MARK: - 変換

    var hasWaitingItems: Bool { items.contains { $0.status == .waiting } }

    func start() {
        guard !isRunning, hasWaitingItems else { return }
        guard let tools else {
            notice = EncodeError.ffmpegNotFound.localizedDescription
            return
        }
        isRunning = true
        let session = EncodeSession(tools: tools)
        session.hardwareDecoding = capabilities?.supportsVideoToolboxDecoding ?? false
        self.session = session
        workerTask = Task { [weak self] in
            await self?.runQueue(session: session)
        }
    }

    private func runQueue(session: EncodeSession) async {
        defer {
            isRunning = false
            self.session = nil
            workerTask = nil
        }
        while !Task.isCancelled, let next = items.first(where: { $0.status == .waiting }) {
            let id = next.id
            currentItemID = id
            let task = Task { await self.process(id: id, session: session) }
            currentItemTask = task
            await task.value
            currentItemTask = nil
            currentItemID = nil
        }
    }

    private func process(id: UUID, session: EncodeSession) async {
        guard let item = item(id) else { return }
        let preset = Preset.preset(id: item.presetID) ?? .defaultPreset
        update(id) { $0.status = .probing; $0.log = nil }

        do {
            if let caps = capabilities, !caps.supports(preset) {
                throw EncodeError.encoderUnavailable(preset.encoder.ffmpegName)
            }
            let media = try await session.probe(item.url)
            try checkCancelled()

            let outDir = outputDirectory(for: item.url)
            guard FileManager.default.isWritableFile(atPath: outDir.path) else {
                throw EncodeError.outputMoveFailed("出力先フォルダに書き込めません（\(outDir.path)）")
            }

            if let s = DiskSpace.shortage(inputSize: media.fileSize, duration: media.duration,
                                          outputDirectory: outDir) {
                let proceed = await askDiskWarning(DiskWarning(fileName: item.url.lastPathComponent,
                                                               required: s.required, available: s.available))
                try checkCancelled()
                if !proceed { throw EncodeError.cancelled }
            }

            let output = try await session.encode(input: item.url, media: media, preset: preset,
                                                  outputDirectory: outDir) { [weak self] progress in
                Task { @MainActor in self?.applyProgress(progress, to: id) }
            }
            update(id) { $0.status = .done(output) }
        } catch let error as EncodeError {
            update(id) {
                $0.status = error == .cancelled ? .cancelled : .failed(error.localizedDescription)
                $0.log = error.log
            }
        } catch {
            update(id) {
                $0.status = Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
            }
        }
    }

    private func checkCancelled() throws {
        if Task.isCancelled { throw EncodeError.cancelled }
    }

    private func applyProgress(_ progress: EncodeProgress, to id: UUID) {
        update(id) { item in
            // 完了・失敗後に遅れて届いた進捗は無視する
            guard item.isActive else { return }
            item.status = .encoding(progress)
        }
    }

    /// 1 件をキャンセルする。待機中ならキューから外す（状態を「キャンセル」にする）。
    func cancel(_ id: UUID) {
        guard let item = item(id) else { return }
        if item.status == .waiting {
            update(id) { $0.status = .cancelled }
        } else if id == currentItemID {
            answerDiskWarning(false)
            currentItemTask?.cancel()
            session?.cancel()
        }
    }

    /// すべてキャンセルする。
    func cancelAll() {
        for i in items.indices where items[i].status == .waiting {
            items[i].status = .cancelled
        }
        if let id = currentItemID { cancel(id) }
        workerTask?.cancel()
    }

    // MARK: - 空き容量の確認

    private func askDiskWarning(_ warning: DiskWarning) async -> Bool {
        await withCheckedContinuation { continuation in
            diskContinuation = continuation
            diskWarning = warning
        }
    }

    func answerDiskWarning(_ proceed: Bool) {
        diskWarning = nil
        diskContinuation?.resume(returning: proceed)
        diskContinuation = nil
    }

    // MARK: - 終了

    /// 変換中に閉じる・終了するときの確認。true なら終了してよい。
    func confirmStopForQuit() -> Bool {
        let alert = NSAlert()
        alert.messageText = "変換中です。終了しますか？"
        alert.informativeText = "変換中のファイルは途中で中止され、作成途中のファイルは削除されます。待機中のファイルも変換されません。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "終了する")
        alert.addButton(withTitle: "キャンセル")
        let ok = alert.runModal() == .alertFirstButtonReturn
        if ok { quitConfirmed = true }
        return ok
    }

    /// 直ちに ffmpeg を止め、一時ファイルを削除する（アプリ終了時）。
    func terminateNow() {
        quitConfirmed = true
        answerDiskWarning(false)
        for i in items.indices where items[i].status == .waiting {
            items[i].status = .cancelled
        }
        workerTask?.cancel()
        currentItemTask?.cancel()
        session?.cancelAndWait()
    }

    // MARK: - ヘルパー

    private func item(_ id: UUID) -> QueueItem? {
        items.first { $0.id == id }
    }

    private func update(_ id: UUID, _ change: (inout QueueItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }
}
#endif
