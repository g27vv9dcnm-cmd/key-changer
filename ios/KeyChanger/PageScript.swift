import WebKit

/// ページの中で動かすプログラム(Web フォルダの .js)を組み込み、知らせを受け取るための共通の部分
@MainActor
enum PageScript {
    static func install(_ files: [String], in controller: WKUserContentController, world: WKContentWorld,
                        name: String, onMessage: @escaping @MainActor (Any) -> Void) {
        let source = files.map(load).joined(separator: "\n")
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: world))
        controller.add(Receiver(onMessage: onMessage), contentWorld: world, name: name)
    }

    private static func load(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("\(name).js がアプリに入っていません")
        }
        return text
    }

    private final class Receiver: NSObject, WKScriptMessageHandler {
        let onMessage: @MainActor (Any) -> Void

        init(onMessage: @escaping @MainActor (Any) -> Void) {
            self.onMessage = onMessage
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            onMessage(message.body)
        }
    }
}
