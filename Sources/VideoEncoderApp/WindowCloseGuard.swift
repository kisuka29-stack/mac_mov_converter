#if os(macOS)
import SwiftUI
import AppKit

/// 変換中にウィンドウを閉じようとしたら確認ダイアログを出す。
///
/// SwiftUI が設定したウィンドウのデリゲートを保持したまま、windowShouldClose だけを差し込む。
struct WindowCloseGuardView: NSViewRepresentable {
    let store: QueueStore

    func makeNSView(context: Context) -> GuardView {
        GuardView(store: store)
    }

    func updateNSView(_ nsView: GuardView, context: Context) {}

    final class GuardView: NSView {
        private let store: QueueStore
        private var closeGuard: WindowCloseDelegate?

        init(store: QueueStore) {
            self.store = store
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, closeGuard == nil else { return }
            let delegate = WindowCloseDelegate(original: window.delegate) { [weak self] in
                MainActor.assumeIsolated {
                    guard let store = self?.store else { return true }
                    guard store.isRunning, !store.quitConfirmed else { return true }
                    if store.confirmStopForQuit() {
                        store.terminateNow()
                        return true
                    }
                    return false
                }
            }
            closeGuard = delegate
            window.delegate = delegate
        }
    }
}

/// 元のデリゲートへほかのメッセージを転送するプロキシ。
final class WindowCloseDelegate: NSObject, NSWindowDelegate {
    // window.delegate は weak のため、元のデリゲートはここで保持する
    private let original: NSWindowDelegate?
    private let shouldClose: () -> Bool

    init(original: NSWindowDelegate?, shouldClose: @escaping () -> Bool) {
        self.original = original
        self.shouldClose = shouldClose
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard shouldClose() else { return false }
        return original?.windowShouldClose?(sender) ?? true
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original, original.responds(to: aSelector) { return original }
        return super.forwardingTarget(for: aSelector)
    }
}
#endif
