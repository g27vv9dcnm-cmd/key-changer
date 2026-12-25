import WebKit

/// 動画の再生・5 秒の移動・速さ・くり返しを操作するプログラム(Web/page-controls.js)
@MainActor
enum PageControlsScript {
    /// ページのプログラムと混ざらないよう、切り離した場所で動かす
    static let world = WKContentWorld.defaultClient

    static func install(in controller: WKUserContentController, onPlaying: @escaping @MainActor (Bool) -> Void) {
        PageScript.install(["page-controls"], in: controller, world: world, name: "pageControls") { message in
            if let isPlaying = message as? Bool { onPlaying(isPlaying) }
        }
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
