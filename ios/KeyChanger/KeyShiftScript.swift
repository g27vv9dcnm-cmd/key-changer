import WebKit

/// 音の高さを変えるプログラム(Web/key-shift.js と Web/pv-shifter.js)
@MainActor
enum KeyShiftScript {
    enum State: String {
        case ready, active, failed
    }

    /// ページが受け取る音のデータを扱うので、ページ自身と同じ場所で動かす
    static let world = WKContentWorld.page

    static func install(in controller: WKUserContentController, onState: @escaping @MainActor (State) -> Void) {
        PageScript.install(["pv-shifter", "key-shift"], in: controller, world: world, name: "keyShift") { message in
            if let text = message as? String, let state = State(rawValue: text) { onState(state) }
        }
    }
}
