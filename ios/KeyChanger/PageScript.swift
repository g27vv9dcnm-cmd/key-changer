import WebKit

/// ページの中で動かすプログラム(Web フォルダの .js)を組み込み、知らせを受け取る
@MainActor
enum PageScript {
    /// 音の高さを変える部分からの知らせ。protected から後は、変えられない理由。
    /// pressed は、封じている間に、本人がページの中の再生ボタンを押したこと
    enum Sound: String {
        case ready, active, pressed, failed, protected, live, stream
    }

    /// 再生の様子。song は、音の出る再生が始まった曲の番号で、まだなら 0。hasMedia は、鳴らせるものがあるか
    struct Playing: Equatable {
        let isPlaying: Bool
        let song: Int
        let hasMedia: Bool
    }

    /// ページ自身と同じ場所。ページが受け取る音のデータを扱う
    static let page = WKContentWorld.page
    /// ページのプログラムからは見えない、切り離した場所。アプリが代わりに取ってきたデータは、ここから外へ出さない
    static let apart = WKContentWorld.defaultClient

    private static let shared = ["play-log", "start-plan", "pv-shifter", "mp4", "sound-shaper", "key-engine"]
    private static let parts = [
        (page, shared + ["page-media"]),
        (apart, shared + ["remote-file", "file-track", "file-media", "page-controls"]),
    ]

    /// ページの中のページ(埋め込みの動画など)にも入れる。どこからの知らせかは WKFrameInfo で分かる。
    static func install(in controller: WKUserContentController, loader: any WKScriptMessageHandlerWithReply,
                        onSound: @escaping @MainActor (Sound, WKFrameInfo) -> Void,
                        onPlaying: @escaping @MainActor (Playing, WKFrameInfo) -> Void) {
        for (world, files) in parts {
            // 全体を 1 つの関数で包み、ページのプログラムと名前がぶつからないようにする
            let source = "(() => {\n" + files.map { load($0) }.joined(separator: "\n") + "\n})();"
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false, in: world))
            controller.add(Receiver { body, frame in
                if let sound = (body as? String).flatMap(Sound.init(rawValue:)) { onSound(sound, frame) }
            }, contentWorld: world, name: "keyShift")
        }
        controller.add(Receiver { body, frame in
            guard let body = body as? [String: Any], let isPlaying = body["isPlaying"] as? Bool, let song = body["song"] as? Int else { return }
            onPlaying(Playing(isPlaying: isPlaying, song: song, hasMedia: body["hasMedia"] as? Bool ?? false), frame)
        }, contentWorld: apart, name: "pageControls")
        controller.addScriptMessageHandler(loader, contentWorld: apart, name: "mediaLoader")
    }

    /// 2 つの場所の記録(play-log.js)を、起きた順に並べて、新しいほうから count 件を返す。頭の数字が、ページを開いてからの秒数
    static func merged(_ logs: [[String]], last count: Int) -> [String] {
        func time(_ line: String) -> Double { Double(line.prefix { $0 != " " }) ?? 0 }
        return logs.joined().sorted { time($0) < time($1) }.suffix(count)
    }

    static func load(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("\(name).js がアプリに入っていません")
        }
        return text
    }

    private final class Receiver: NSObject, WKScriptMessageHandler {
        let onMessage: @MainActor (Any, WKFrameInfo) -> Void

        init(onMessage: @escaping @MainActor (Any, WKFrameInfo) -> Void) {
            self.onMessage = onMessage
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            onMessage(message.body, message.frameInfo)
        }
    }
}

extension SoundEffects {
    /// key-engine.js の effects に渡す書き方
    var script: String {
        let turns = self.turns.map { "{ from: \($0.time), by: \($0.semitones) }" }.joined(separator: ", ")
        return "{ isLinked: \(isLinked), keepsVoice: \(keepsVoice), center: \(quietVoice.centerCut), bass: \(bass.decibels), echo: \(echo.echoSize), turns: [\(turns)] }"
    }
}

extension Repeat {
    /// page-controls.js に渡す書き方
    var script: String {
        switch self {
        case .off: "null"
        case .song: "'song'"
        case .part(let from, let to): "{ from: \(from), to: \(to) }"
        }
    }
}
