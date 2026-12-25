import WebKit
import XCTest
@testable import KeyChanger

/// iPhone のブラウザ部品の中で、動画の音のキーが本当に変わるかを確かめる。
/// YouTube と同じ形のページを機械で作った音で再現し、YouTube にはつながない。
@MainActor
final class KeyShiftScriptTests: XCTestCase {
    private var view: WKWebView!
    private var states: [KeyShiftScript.State] = []

    private struct Result: Decodable {
        struct Mute: Decodable { let muted, reallyMuted: Bool; let peak: Double? }
        struct Step: Decodable {
            let semitones, rate, time, peak: Double
            let hz, wobble, drift: Double?
            let muted, reallyMuted: Bool
        }
        struct Slide: Decodable {
            struct Sound: Decodable {
                let time: Double
                let hz: Double?
            }
            let usual, quietest: Double
            let drift: Double?
            let readyAfterTouch: Bool
            let held, released: Sound
        }
        struct Ad: Decodable { let runningDuring, mutedDuring, runningAfter: Bool }
        let before, after: Mute
        let slide: Slide
        let ad: Ad
        let steps: [Step]
        let changeAt: Double?
        let peakWhenPaused, loudestWhenSlow: Double
        let decodedAtStart: Int
        let runningBeforeSeek, stopsWhenSeeking, runningWhenPaused: Bool
        let warm, quietBeforeChange: Bool
    }

    override func setUp() async throws {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(WKUserScript(source: """
            globalThis.scriptErrors = [];
            addEventListener("error", e => scriptErrors.push(`${e.message} (${e.lineno})`));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        KeyShiftScript.install(in: config.userContentController) { [weak self] in self?.states.append($0) }
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: config)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        window.addSubview(view)
        // 外からのプログラムを厳しく禁じたページでも動くこと
        view.loadHTMLString("""
            <!doctype html><meta http-equiv="Content-Security-Policy"
              content="script-src 'self'; worker-src 'self'; require-trusted-types-for 'script'"><body><video playsinline></video>
            """, baseURL: YouTubeLink.home)
        while view.isLoading { try await Task.sleep(for: .milliseconds(100)) }
        try await checkInstalled()
    }

    /// 組み込めていなければ、原因の分かる形で失敗させる
    private func checkInstalled() async throws {
        let problem = try await view.callAsyncJavaScript("""
            return globalThis.keyShift ? "" : globalThis.scriptErrors.join(" / ") || "組み込まれていない: " + location.href;
            """, contentWorld: .page) as? String
        XCTAssertEqual(problem, "")
    }

    override func tearDown() async throws {
        view.removeFromSuperview()
        view = nil
    }

    private var tone: String {
        get throws {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "tone-fragmented", withExtension: "mp4"))
            return try Data(contentsOf: url).base64EncodedString()
        }
    }

    func testChangesPitchInSyncWithVideo() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "key-shift-check", withExtension: "js"))
        let text = try await view.callAsyncJavaScript(String(contentsOf: url, encoding: .utf8),
                                                      arguments: ["tone": tone], contentWorld: .page) as? String
        let json = try XCTUnwrap(text)
        print("MEASURE", json, states)
        let result = try JSONDecoder().decode(Result.self, from: Data(json.utf8))

        XCTAssertTrue(result.warm, "再生が始まっても、音を波に戻す準備をしていない")
        XCTAssertTrue(result.quietBeforeChange, "キーを変える前から、音の出口を作っている")
        XCTAssertLessThan(result.decodedAtStart, 5, "何秒も先の分まで波に戻してから鳴らし始めている(1つが1秒ぶん)")
        for step in result.steps {
            let name = "\(step.semitones) 半音、速さ \(step.rate)"
            let expected = (step.time < 6 ? 440 : 660) * pow(2, step.semitones / 12)
            guard let hz = step.hz, let wobble = step.wobble, let drift = step.drift else {
                XCTFail("\(name): 音が出ていない")
                continue
            }
            XCTAssertLessThan(abs(1200 * log2(hz / expected)), 10, "\(name): \(hz)Hz")
            XCTAssertLessThan(wobble, 0.02, "\(name): 音が途切れている")
            XCTAssertLessThan(abs(drift), 0.08, "\(name): 動画とずれている")
            XCTAssertTrue(step.reallyMuted, "\(name): 元の音が重なっている")
            XCTAssertFalse(step.muted, "\(name): ページに消音と見えている")
        }
        let slide = result.slide
        XCTAssertTrue(slide.readyAfterTouch, "指が触れても、変えた音の用意が始まらない")
        XCTAssertGreaterThan(slide.quietest, slide.usual / 2, "スライダーを動かしている間に音が途切れる")
        for (sound, semitones, name) in [(slide.held, -5.0, "動かしている間"), (slide.released, -4.6, "離したあと")] {
            let expected = (sound.time < 6 ? 440 : 660) * pow(2, semitones / 12)
            XCTAssertLessThan(abs(1200 * log2(try XCTUnwrap(sound.hz, name) / expected)), 10, "\(name)の高さ")
        }
        XCTAssertLessThan(abs(try XCTUnwrap(slide.drift)), 0.08, "離したあとも動画とずれている")
        XCTAssertFalse(result.ad.runningDuring, "広告の音まで変えている")
        XCTAssertFalse(result.ad.mutedDuring, "広告の音を消している")
        XCTAssertTrue(result.ad.runningAfter, "広告のあと、キーが戻らない")
        XCTAssertEqual(try XCTUnwrap(result.changeAt), 6, accuracy: 0.15, "音の変わり目が動画とずれている")
        XCTAssertLessThan(result.loudestWhenSlow, 0.45, "処理が遅いと音が二重に鳴る(元の大きさは 0.36)")
        XCTAssertTrue(result.runningBeforeSeek)
        XCTAssertTrue(result.stopsWhenSeeking, "位置を移しても、前の位置の音が鳴り続けている")
        XCTAssertFalse(result.runningWhenPaused, "止めたのに、すぐには止まらない")
        XCTAssertLessThan(result.peakWhenPaused, 0.001, "止めても音が残っている")
        XCTAssertFalse(result.after.reallyMuted, "原曲キーに戻したら元の音に戻る")
        XCTAssertLessThan(try XCTUnwrap(result.after.peak), 0.001, "原曲キーに戻しても変えた音が残っている")
        XCTAssertEqual(states.first, .ready)
        XCTAssertTrue(states.contains(.active))
        XCTAssertFalse(states.contains(.failed), "音を変えられる動画なのに、変えられないと知らせた")
    }

    /// 音を写し取れない動画では、変えられないと知らせて、元の音を鳴らしたままにする
    func testKeepsOriginalSoundWhenItCannotChangeKey() async throws {
        let muted = try await view.callAsyncJavaScript("""
            const video = document.querySelector("video"), isMuted = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, "muted").get;
            video.src = URL.createObjectURL(new Blob([Uint8Array.from(atob(tone), c => c.charCodeAt(0))], { type: "video/mp4" }));
            await video.play();
            keyShift.set(3);
            await new Promise(r => setTimeout(r, 5000));
            return isMuted.call(video);
            """, arguments: ["tone": tone], contentWorld: .page) as? Bool
        XCTAssertEqual(muted, false)
        XCTAssertEqual(states, [.ready, .failed])
    }
}
