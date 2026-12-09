#if os(macOS)
import SwiftUI
import AppKit
import EncoderCore

@main
struct VideoEncoderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = QueueStore.shared

    var body: some Scene {
        Window("VideoEncoder", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 640, minHeight: 420)
                .background(WindowCloseGuardView(store: store))
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("ファイルを追加…") { store.presentOpenPanel() }
                    .keyboardShortcut("o")
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // swift run / Xcode から起動したときも通常のアプリとして前面に出す
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let store = QueueStore.shared
        guard store.isRunning, !store.quitConfirmed else { return .terminateNow }
        if store.confirmStopForQuit() {
            store.terminateNow()
            return .terminateNow
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 念のため：ffmpeg を止めて一時ファイルを消す
        QueueStore.shared.terminateNow()
    }
}

#else
// SwiftUI は macOS 専用。Linux では EncoderCore と encode-cli のみ使用できる。
@main
enum VideoEncoderApp {
    static func main() {
        print("VideoEncoder の画面は macOS 専用です。Linux では encode-cli を使用してください。")
    }
}
#endif
