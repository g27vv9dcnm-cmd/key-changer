import WebKit
import XCTest
@testable import KeyChanger

/// 調査用: iPhone の WebKit で、動画の音をどの方法なら加工できるかを記録する(YouTube にはつながない)
@MainActor
final class ProbeTests: XCTestCase {
    func testProbeAudioRoutes() async throws {
        let bundle = Bundle(for: ProbeTests.self)
        let script = try String(contentsOf: XCTUnwrap(bundle.url(forResource: "probe", withExtension: "js")), encoding: .utf8)
        let tone = try Data(contentsOf: XCTUnwrap(bundle.url(forResource: "tone-fragmented", withExtension: "mp4"))).base64EncodedString()
        let shifter = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "pv-shifter", withExtension: "js")), encoding: .utf8)
        for strict in [false, true] {
            for world in [WKContentWorld.page, .world(name: "KeyShift")] {
                let config = WKWebViewConfiguration()
                config.allowsInlineMediaPlayback = true
                config.mediaTypesRequiringUserActionForPlayback = []
                let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: config)
                let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
                window.addSubview(view)
                let csp = strict ? #"<meta http-equiv="Content-Security-Policy" content="script-src 'self'; worker-src 'self'; require-trusted-types-for 'script'">"# : ""
                view.loadHTMLString("<!doctype html><head>\(csp)</head><body></body>", baseURL: URL(string: "https://test.example/"))
                while view.isLoading { try await Task.sleep(for: .milliseconds(100)) }
                let result: Any?
                do {
                    result = try await view.callAsyncJavaScript(script, arguments: ["toneBase64": tone, "shifterSource": shifter], contentWorld: world)
                } catch { result = "\(error)" }
                print("PROBE strict=\(strict) world=\(world.name ?? "page") \(result ?? "nil")")
                view.removeFromSuperview()
            }
        }
    }
}
