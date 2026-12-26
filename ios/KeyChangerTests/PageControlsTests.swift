import WebKit
import XCTest
@testable import KeyChanger

/// ページの中の動画を、アプリから再生・移動・速さ変更・くり返しできるかを、機械で作った音で確かめる
@MainActor
final class PageControlsTests: XCTestCase {
    private struct Result: Decodable {
        struct Watch: Decodable { let latest, last: Double; let wraps, ended: Int; let paused: Bool }
        struct Ad: Decodable { let time, rate: Double; let loop, hidesTime: Bool? }
        struct Speeds: Decodable, Equatable {
            let rate, normal: Double, keepsPitch: Bool
            init(_ rate: Double, _ normal: Double, _ keepsPitch: Bool) {
                self.rate = rate
                self.normal = normal
                self.keepsPitch = keepsPitch
            }
            init(from decoder: Decoder) throws {
                var list = try decoder.unkeyedContainer()
                self.init(try list.decode(Double.self), try list.decode(Double.self), try list.decode(Bool.self))
            }
        }
        let skips: [Double]
        let playing, pausedAgain: Bool
        let time, pageSpeed, beforePart, lastPartTime: Double
        let speed, speedKept, speedBack: Speeds
        let part, lastPart, song, off: Watch
        let ad, afterAd: Ad
    }

    func testControlsVideoInPage() async throws {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        var states: [Bool] = []
        PageControlsScript.install(in: config.userContentController) { states.append($0) }
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: config)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        view.loadHTMLString("""
            <!doctype html><meta http-equiv="Content-Security-Policy"
              content="script-src 'self'; worker-src 'self'; require-trusted-types-for 'script'"><body><video playsinline></video>
            """, baseURL: YouTubeLink.home)
        while view.isLoading { try await Task.sleep(for: .milliseconds(100)) }

        let bundle = Bundle(for: Self.self)
        let check = try String(contentsOf: XCTUnwrap(bundle.url(forResource: "page-controls-check", withExtension: "js")), encoding: .utf8)
        let tone = try Data(contentsOf: XCTUnwrap(bundle.url(forResource: "tone-fragmented", withExtension: "mp4"))).base64EncodedString()
        let text = try await view.callAsyncJavaScript(check, arguments: ["tone": tone], contentWorld: PageControlsScript.world) as? String
        let json = try XCTUnwrap(text)
        print("MEASURE", json, states)
        let result = try JSONDecoder().decode(Result.self, from: Data(json.utf8))

        for (time, expected) in zip(result.skips, [8, 12, 0.0]) { XCTAssertEqual(time, expected, accuracy: 0.05, "5 秒の移動") }
        XCTAssertTrue(result.playing)
        XCTAssertTrue(result.pausedAgain)
        XCTAssertEqual(result.time, 0, accuracy: 0.01)
        XCTAssertEqual(result.pageSpeed, 1.25, "100%のときは、ページで選んだ速さのまま")
        XCTAssertEqual(result.speed, .init(0.7, 0.7, true))
        XCTAssertEqual(result.speedKept, .init(0.7, 0.7, true), "ページに速さを戻された")
        XCTAssertEqual(result.speedBack, .init(1, 1, true))

        XCTAssertLessThan(result.part.latest, 4.3, "区間の終わりを行きすぎた")
        XCTAssertGreaterThanOrEqual(result.part.wraps, 2)
        XCTAssertLessThan(result.beforePart, 1.9, "区間より前へ動かしたのに、区間に戻された")
        XCTAssertEqual(result.lastPart.ended, 0, "曲の終わりまでの区間で、曲が終わってしまった")
        XCTAssertGreaterThanOrEqual(result.lastPart.wraps, 2)
        XCTAssertGreaterThan(result.lastPartTime, 10.7)
        XCTAssertEqual(result.song.ended, 0)
        XCTAssertEqual(result.song.wraps, 1)
        XCTAssertFalse(result.song.paused)

        XCTAssertGreaterThan(result.ad.time, 6, "広告の間に区間へ戻された")
        XCTAssertLessThan(result.ad.time, 9, "広告を飛ばした")
        XCTAssertEqual(result.ad.rate, 1)
        XCTAssertEqual(result.ad.loop, false)
        XCTAssertEqual(result.ad.hidesTime, true, "広告の位置を、曲の位置として渡している")
        XCTAssertEqual(result.afterAd.rate, 0.7)
        XCTAssertLessThan(result.afterAd.time, 4.3, "広告のあと、くり返しが戻らない")
        XCTAssertEqual(result.off.ended, 1, "くり返しをやめたのに終わらない")
        XCTAssertEqual(states.last, false)
        XCTAssertTrue(states.contains(true))
    }

    func testWritesRepeatForPage() {
        XCTAssertEqual(Repeat.off.script, "null")
        XCTAssertEqual(Repeat.song.script, "'song'")
        XCTAssertEqual(Repeat.part(from: 1.5, to: 20).script, "{ from: 1.5, to: 20.0 }")
    }
}
