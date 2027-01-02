import WebKit

/// ページの中で動かすプログラム(Web フォルダの .js)を組み込み、知らせを受け取る
@MainActor
enum PageScript {
    /// 音の高さを変える部分からの知らせ。failed から後は、変えられない理由
    enum Sound: String {
        case ready, active, failed, protected, stream, live, file
    }

    /// 再生の様子。cannot は、初めから変えられない届き方の音だったときの、そのわけ
    struct State: Equatable {
        let isPlaying: Bool
        let cannot: Sound?
    }

    /// 組み込む順に並べる。後ろのものは、前のものを使う
    private static let files = ["play-log", "start-plan", "pv-shifter", "mp4", "key-engine", "page-state", "page-media"]

    /// ページ自身と同じ場所に入れる。YouTube が受け取る音のデータを扱うため。ページの中に埋め込まれた、別のページには入れない
    static func install(in controller: WKUserContentController, onSound: @escaping @MainActor (Sound) -> Void,
                        onState: @escaping @MainActor (State) -> Void) {
        // 全体を 1 つの関数で包み、ページのプログラムと名前がぶつからないようにする
        let source = "(() => {\n" + files.map { load($0) }.joined(separator: "\n") + "\n})();"
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        controller.add(Receiver { body in
            if let sound = (body as? String).flatMap(Sound.init(rawValue:)) { onSound(sound) }
        }, contentWorld: .page, name: "keyShift")
        controller.add(Receiver { body in
            guard let body = body as? [String: Any], let isPlaying = body["isPlaying"] as? Bool else { return }
            onState(State(isPlaying: isPlaying, cannot: (body["cannot"] as? String).flatMap(Sound.init(rawValue:))))
        }, contentWorld: .page, name: "pageState")
    }

    /// キーを伝える。指で動かしている間は、音を途切れさせずに、高さだけを追いかけさせる
    static func setKey(_ key: KeyChange, isSliding: Bool) -> String {
        "globalThis.keyShift?.\(isSliding ? "slide" : "set")(\(key.semitones))"
    }

    /// 鳴っているものを止める
    static let stop = "globalThis.pageState?.stop()"

    static func load(_ name: String) -> String {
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
            if message.frameInfo.isMainFrame { onMessage(message.body) }
        }
    }
}
