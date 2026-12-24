import WebKit
import XCTest
@testable import KeyChanger

/// iPhone のブラウザ部品の中で、動画の音のキーが本当に変わるかを確かめる(YouTube にはつながない)
@MainActor
final class KeyShiftScriptTests: XCTestCase {
    private let world = WKContentWorld.world(name: "KeyShift")
    private var view: WKWebView!
    private var states: [KeyShiftScript.State] = []

    override func setUp() async throws {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // 出口に流れる音を測れるようにする
        config.userContentController.addUserScript(WKUserScript(source: """
            const connect = AudioNode.prototype.connect;
            AudioNode.prototype.connect = function (to, ...rest) {
              if (to instanceof AudioDestinationNode) {
                globalThis.tap = new AnalyserNode(this.context, { fftSize: 8192 });
                connect.call(this, globalThis.tap);
              }
              return connect.call(this, to, ...rest);
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        KeyShiftScript.install(in: config.userContentController, world: world) { [weak self] in self?.states.append($0) }
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: config)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        window.addSubview(view)
    }

    override func tearDown() async throws {
        view.removeFromSuperview()
        view = nil
    }

    func testChangesPitchOnPageWithStrictRules() async throws {
        // YouTube と同じように、外からのプログラムを厳しく禁じたページで試す
        view.loadHTMLString("""
            <!doctype html><meta http-equiv="Content-Security-Policy"
              content="script-src 'self'; worker-src 'self'; require-trusted-types-for 'script'"><video playsinline loop></video>
            """, baseURL: URL(string: "https://test.example/"))
        while view.isLoading { try await Task.sleep(for: .milliseconds(100)) }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "tone-fragmented", withExtension: "mp4"))
        _ = try await view.callAsyncJavaScript("""
            const bytes = Uint8Array.from(atob(tone), c => c.charCodeAt(0));
            const video = document.querySelector("video");
            video.src = URL.createObjectURL(new Blob([bytes], { type: "video/mp4" }));
            await video.play();
            """, arguments: ["tone": Data(contentsOf: url).base64EncodedString()], contentWorld: .page)

        for (semitones, expected) in [(12, 880.0), (-5, 329.6), (0, 440.0)] {
            let hz = try await view.callAsyncJavaScript("""
                await keyShift.set(semitones);
                await new Promise(r => setTimeout(r, 1500));
                const x = new Float32Array(8192); tap.getFloatTimeDomainData(x);
                let count = 0, first = -1, last = 0;
                for (let i = 1; i < x.length; i++) if (x[i - 1] < 0 && x[i] >= 0) { if (first < 0) first = i; last = i; count++; }
                return count > 1 ? (count - 1) / (last - first) * tap.context.sampleRate : 0;
                """, arguments: ["semitones": semitones], contentWorld: world) as? Double
            XCTAssertEqual(try XCTUnwrap(hz), expected, accuracy: 5, "\(semitones) 半音")
        }
        XCTAssertEqual(states, [.ready, .active])
    }
}
