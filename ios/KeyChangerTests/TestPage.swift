import WebKit
import XCTest
@testable import KeyChanger

/// アプリと同じプログラムを組み込んだ、テスト用のページ。ページからの知らせを記録する
@MainActor
final class TestPage {
    let view: WKWebView
    private(set) var sounds: [PageScript.Sound] = []
    private(set) var playings: [PageScript.Playing] = []

    /// 外からのプログラムを厳しく禁じたページ。YouTube と同じように、これでも動かなければならない
    static let strict = """
        <!doctype html><meta http-equiv="Content-Security-Policy"
          content="script-src 'self'; worker-src 'self'; require-trusted-types-for 'script'"><body><video playsinline></video>
        """

    init() throws {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(WKUserScript(source: """
            globalThis.scriptErrors = [];
            addEventListener("error", e => scriptErrors.push(`${e.message} (${e.lineno})`));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        // 速さは、アプリと同じように page-controls.js に頼んで変える。ページと同じ場所で測るプログラムの分は、ここで取り次ぐ
        config.userContentController.addUserScript(WKUserScript(source: """
            document.addEventListener("keychanger-test-speed", e => globalThis.pageControls?.speed(e.detail));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: PageScript.apart))
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: config)
        PageScript.install(in: config.userContentController, loader: MediaLoader()) { [weak self] sound, frame in
            if frame.isMainFrame { self?.sounds.append(sound) }
        } onPlaying: { [weak self] playing, frame in
            if frame.isMainFrame { self?.playings.append(playing) }
        }
        try show(view)
    }

    func load(_ html: String, at url: URL = YouTubeLink.home) async throws {
        view.loadHTMLString(html, baseURL: url)
        try await waitUntilInstalled()
    }

    func open(_ url: String) async throws {
        view.load(URLRequest(url: try XCTUnwrap(URL(string: url))))
        try await waitUntilInstalled()
    }

    /// 読み込みを待つ。組み込めていなければ、原因の分かる形で失敗させる
    private func waitUntilInstalled() async throws {
        while view.isLoading { try await Task.sleep(for: .milliseconds(100)) }
        for world in [PageScript.page, PageScript.apart] {
            let problem = try await view.callAsyncJavaScript("""
                return globalThis.keyShift ? "" : globalThis.scriptErrors?.join(" / ") || "組み込まれていない: " + location.href;
                """, contentWorld: world) as? String
            XCTAssertEqual(problem, "")
        }
    }

    /// 測るプログラム(Fixtures の .js)をページの中で動かし、結果を読む
    func measure<Result: Decodable>(_ check: String, after library: String = "", arguments: [String: Any] = [:],
                                    in world: WKContentWorld) async throws -> Result {
        let source = try library + "\n" + String(contentsOf: Self.fixture(check, "js"), encoding: .utf8)
        let text = try await view.callAsyncJavaScript(source, arguments: arguments, contentWorld: world) as? String
        let json = try XCTUnwrap(text)
        print("MEASURE", json, sounds, playings.map { "\($0.isPlaying) \($0.song)" })
        return try JSONDecoder().decode(Result.self, from: Data(json.utf8))
    }

    static func fixture(_ name: String, _ kind: String) throws -> URL {
        try XCTUnwrap(Bundle(for: TestPage.self).url(forResource: name, withExtension: kind), "\(name).\(kind)")
    }

    /// 細切れで届く音の見本
    static func tone() throws -> String {
        try Data(contentsOf: fixture("tone-fragmented", "mp4")).base64EncodedString()
    }
}

/// 画面に置かないと動かないものがあるので、テストの間だけ、アプリの画面に重ねる
@MainActor
func show(_ view: UIView) throws {
    let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
    window.addSubview(view)
}
