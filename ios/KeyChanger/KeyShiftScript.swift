import WebKit

/// ページの中で動かすプログラム(Web/key-shift.js と Web/pv-shifter.js)を組み込み、知らせを受け取る
enum KeyShiftScript {
    enum State: String {
        case ready, active, failed
    }

    /// ページが受け取る音のデータを扱うので、ページ自身と同じ場所で動かす
    static let world = WKContentWorld.page

    @MainActor
    static func install(in controller: WKUserContentController, onState: @escaping @MainActor (State) -> Void) {
        let source = load("pv-shifter") + "\n" + load("key-shift")
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: world))
        controller.add(Receiver(onState: onState), contentWorld: world, name: "keyShift")
    }

    private static func load(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("\(name).js がアプリに入っていません")
        }
        return text
    }

    private final class Receiver: NSObject, WKScriptMessageHandler {
        let onState: @MainActor (State) -> Void

        init(onState: @escaping @MainActor (State) -> Void) {
            self.onState = onState
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let text = message.body as? String, let state = State(rawValue: text) { onState(state) }
        }
    }
}
