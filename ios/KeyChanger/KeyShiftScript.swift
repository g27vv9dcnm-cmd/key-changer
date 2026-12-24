import WebKit

/// ページの中で動かすプログラム(Web/key-shift.js と Web/pv-shifter.js)を組み込み、知らせを受け取る
enum KeyShiftScript {
    enum State: String {
        case ready, active, failed
    }

    @MainActor
    static func install(in controller: WKUserContentController, world: WKContentWorld,
                        onState: @escaping @MainActor (State) -> Void) {
        let source = "globalThis.keyShiftWorklet = \(quoted(load("pv-shifter")));\n" + load("key-shift")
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

    /// JavaScript の文字列として書ける形にする
    private static func quoted(_ text: String) -> String {
        String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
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
