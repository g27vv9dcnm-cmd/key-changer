import WebKit
import XCTest
@testable import KeyChanger

/// YouTube 以外のサイトで使われる、いろいろな届き方の音で、キーが本当に変わるかを確かめる。
/// 音は、Mac の中の「にせのサイト」(ci/fake-site.py)から受け取る。
@MainActor
final class DeliveryTests: XCTestCase {
    private var page: TestPage!

    private struct Result: Decodable {
        struct Step: Decodable {
            let semitones, rate, time, peak: Double
            let hz, wobble, drift: Double?
            let reallyMuted: Bool
            let seenMuted: String?
        }
        struct After: Decodable { let reallyMuted: Bool; let seenMuted: String?; let peak: Double }
        let quietBeforeChange, started: Bool
        let steps: [Step]
        let changeAt, peakWhenPaused: Double?
        let after: After?
    }

    override func setUp() async throws {
        page = try TestPage()
    }

    override func tearDown() async throws {
        page.view.removeFromSuperview()
        page = nil
    }

    func testMP4() async throws { try await check("src=/media/head.mp4") }
    /// 中身の表がファイルの終わりにある
    func testMP4WithTableAtEnd() async throws { try await check("src=/media/tail.mp4") }
    func testM4A() async throws { try await check("tag=audio&src=/media/song.m4a") }
    func testMP3() async throws { try await check("tag=audio&src=/media/cbr.mp3") }
    /// 1 秒あたりの大きさが変わる mp3
    func testVaryingMP3() async throws { try await check("tag=audio&src=/media/vbr.mp3") }
    func testWave() async throws { try await check("tag=audio&src=/media/tone.wav") }
    /// 細切れの動画を、つないで 1 つのファイルにしたもの
    func testFragmentedMP4() async throws { try await check("src=/media/muxed.mp4") }
    /// 短いファイルを並べたもの(HLS)
    func testHLS() async throws { try await check("src=/media/ts/index.m3u8") }
    func testHLSOfMP4() async throws { try await check("src=/media/fmp4/index.m3u8") }
    func testHLSWithSeparateSound() async throws { try await check("src=/media/split/master.m3u8") }
    func testScrambledHLS() async throws { try await check("src=/media/key/index.m3u8") }
    /// 映像と音が一緒に入ったデータが、細切れで届く
    func testSoundMixedWithPicture() async throws { try await check("how=mse&src=/media/mixed.mp4", in: PageScript.page) }

    private func check(_ options: String, in world: WKContentWorld = PageScript.apart) async throws {
        try await page.open("https://media.test/play?" + options)
        let result: Result = try await page.measure("file-media-check", in: world)
        XCTAssertTrue(result.quietBeforeChange, "キーを変える前から、音の出口を作っている")
        guard result.started else { return XCTFail("キーを変えても、変えた音が鳴らない") }
        for step in result.steps {
            let name = "\(step.semitones) 半音、速さ \(step.rate)"
            let expected = (step.time < 6 ? 440 : 660) * pow(2, step.semitones / 12)
            guard let hz = step.hz, let wobble = step.wobble, let drift = step.drift else {
                XCTFail("\(name): 音が出ていない")
                continue
            }
            XCTAssertLessThan(abs(1200 * log2(hz / expected)), 10, "\(name): \(hz)Hz")
            XCTAssertLessThan(wobble, 0.02, "\(name): 音が途切れている")
            XCTAssertLessThan(abs(drift), 0.08, "\(name): 映像とずれている")
            XCTAssertTrue(step.reallyMuted, "\(name): 元の音が重なっている")
            XCTAssertEqual(step.seenMuted, "false", "\(name): ページに消音と見えている")
        }
        XCTAssertEqual(try XCTUnwrap(result.changeAt), 6, accuracy: 0.2, "音の変わり目が映像とずれている")
        XCTAssertLessThan(try XCTUnwrap(result.peakWhenPaused), 0.001, "止めても音が残っている")
        let after = try XCTUnwrap(result.after)
        XCTAssertFalse(after.reallyMuted, "原曲キーに戻したら元の音に戻る")
        XCTAssertEqual(after.seenMuted, "false")
        XCTAssertLessThan(after.peak, 0.001, "原曲キーに戻しても変えた音が残っている")
        XCTAssertTrue(page.sounds.contains(.active))
        XCTAssertFalse(page.sounds.contains(.failed), "変えられる音なのに、変えられないと知らせた")
    }

    /// 頭にすき間のある動画は、アプリのプログラムがなくても始まらないのか
    func testProbeGap() async throws {
        for (name, file, installs) in [("すき間あり", "muxed", true), ("すき間あり・プログラムなし", "muxed", false), ("すき間なし", "mixed", true)] {
            let config = WKWebViewConfiguration()
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = []
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: config)
            if installs { PageScript.install(in: config.userContentController, loader: MediaLoader()) { _, _ in } onPlaying: { _, _ in } }
            try show(view)
            view.load(URLRequest(url: URL(string: "https://media.test/play?how=mse&src=/media/\(file).mp4")!))
            try await Task.sleep(for: .seconds(3))
            let text = try await view.callAsyncJavaScript("""
                const v = document.querySelector('video'); let state = '待ったまま';
                v.play().then(() => { state = '始まった'; }, e => { state = String(e); });
                await new Promise(r => setTimeout(r, 6000));
                return `${state} time=${v.currentTime} ready=${v.readyState} buffered=${v.buffered.length ? v.buffered.start(0) + '-' + v.buffered.end(0) : 'なし'} error=${v.error?.message}`;
                """, contentWorld: .page) as? String
            print("MEASURE", name, text ?? "なし")
            view.removeFromSuperview()
        }
    }

    func testProbe() async throws {
        try await page.open("https://media.test/empty")
        let places = ["cbr.mp3", "vbr.mp3", "song.m4a", "index.m3u8"].map { "/media/chirp/" + $0 }
        let library = ["mp4", "remote-file", "file-track"].map { PageScript.load($0) }.joined(separator: "\n")
        let source = try library + "\n" + String(contentsOf: TestPage.fixture("offset-probe", "js"), encoding: .utf8)
        let text = try await page.view.callAsyncJavaScript(source, arguments: ["places": places], contentWorld: PageScript.apart) as? String
        print("MEASURE", text ?? "なし")
    }

    /// 音を 2 秒ずつに分けて波に戻しても、つなぎ目で雑音が出ないこと
    func testPiecesJoinSmoothly() async throws {
        struct Seams: Decodable { let pieces, seams: Int; let worst, length: Double }
        try await page.open("https://media.test/empty")
        let places = ["cbr.mp3", "vbr.mp3", "song.m4a", "head.mp4", "tail.mp4", "muxed.mp4", "ts/index.m3u8", "fmp4/index.m3u8",
                      "split/master.m3u8", "key/index.m3u8"].map { "/media/" + $0 }
        let library = ["mp4", "remote-file", "file-track"].map { PageScript.load($0) }.joined(separator: "\n")
        let result: [String: Seams] = try await page.measure("seam-check", after: library, arguments: ["places": places], in: PageScript.apart)
        for place in places {
            let seams = try XCTUnwrap(result[place], place)
            XCTAssertGreaterThan(seams.pieces, 4, place)
            XCTAssertEqual(seams.seams, seams.pieces - 1, "\(place): となりの切れと重なっていない所がある")
            XCTAssertLessThan(seams.worst, 0.02, "\(place): つなぎ目の波がずれている(元の大きさは 0.36)")
            XCTAssertEqual(seams.length, 12, accuracy: 0.1, place)
        }
    }

    /// 生放送は、変えられない理由を知らせて、元の音のままにする
    func testTellsThatLiveSoundCannotChange() async throws {
        try await checkLive("src=/media/ts/live.m3u8")
    }

    /// 終わりのない mp3(ネットのラジオ)も同じ
    func testTellsThatRadioCannotChange() async throws {
        try await checkLive("tag=audio&src=/media/radio.mp3")
    }

    private func checkLive(_ options: String) async throws {
        try await page.open("https://media.test/play?" + options)
        let muted = try await page.view.callAsyncJavaScript("""
            const media = document.querySelector("video, audio");
            await media.play();
            keyShift.set(3);
            for (let i = 0; i < 100 && keyShift.status.problem === null; i++) await new Promise(r => setTimeout(r, 100));
            await new Promise(r => setTimeout(r, 300));
            return media.muted;
            """, contentWorld: PageScript.apart) as? Bool
        XCTAssertEqual(muted, false)
        XCTAssertTrue(page.sounds.contains(.live), "\(page.sounds)")
        XCTAssertFalse(page.sounds.contains(.active))
    }
}
