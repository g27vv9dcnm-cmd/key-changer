import AVFoundation
import WebKit
import XCTest
@testable import KeyChanger

/// YouTube のページを開いたとき、いまの動画を見分け、そのキーを変えられるか。開けないときや、アプリを離れたときに、どうなるか。
/// つなぐ先は、Mac の中の「にせのサイト」(ci/fake-site.py)。
@MainActor
final class BrowserPageTests: XCTestCase {
    private static let video = "https://m.youtube.com/watch?v=AAAAAAAAAAA&app=m"
    private var page: BrowserPage!

    override func setUp() async throws {
        page = BrowserPage()
        page.webView.frame = CGRect(x: 0, y: 0, width: 300, height: 500)
        try show(page.webView)
    }

    override func tearDown() async throws {
        page.stop()
        page.webView.removeFromSuperview()
        page = nil
    }

    private func wait(_ what: String, line: UInt = #line, until isDone: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await isDone() { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        // 記録には 1 行目しか残らないので、詳しい中身を 1 行にする
        let details = await page.details().replacingOccurrences(of: "\n", with: " | ")
        throw NeverHappened(description: "\(line) 行目: \(what)のを待ったが、そうならない: 再生中 \(page.isPlaying) \(page.notice ?? "") \(details)")
    }

    private struct NeverHappened: Error, CustomStringConvertible { let description: String }

    /// 音を波に戻す部品が動いているときに、テストを行う。
    /// 待っている間に、仮想の iPhone の部品が止まっていたら(DecoderWatch)、ページを作り直して、初めからやり直す
    private func whileDecoderWorks(_ test: () async throws -> Void) async throws {
        var triesLeft = DecoderWatch.tries
        while true {
            await DecoderWatch.shared.waitUntilAnswers()
            DecoderWatch.shared.start()
            do {
                try await test()
                _ = await DecoderWatch.shared.stop()
                return
            } catch {
                guard await DecoderWatch.shared.stop(), triesLeft > 0 else { throw error }
                triesLeft -= 1
                print("MEASURE 待っている間に、音を波に戻す部品が止まっていたので、やり直す: \(error)")
                try await tearDown()
                try await setUp()
            }
        }
    }

    private func run(_ script: String) async throws {
        _ = try await page.webView.callAsyncJavaScript(script, contentWorld: .page)
    }

    /// ページの「再生する」を押す
    private func play(line: UInt = #line) async throws {
        try await wait("再生ボタンが使えるようになる", line: line) {
            let isReady = try? await page.webView.callAsyncJavaScript("return document.querySelector('#play')?.disabled === false", contentWorld: .page)
            return isReady as? Bool == true
        }
        try await run("document.querySelector('#play').click()")
        try await wait("再生が始まる", line: line) { page.isPlaying }
    }

    private func waitUntilChanged(line: UInt = #line) async throws {
        try await wait("変えた音が鳴る", line: line) { await page.details().contains("\"running\":true") }
        XCTAssertNil(page.notice, line: line)
    }

    /// 聴いている間に、ページが場所だけを変えても、同じ動画なら、選んだキーのまま聴ける
    func testKeepsKeyWhenOnlyAddressChanges() async throws {
        try await whileDecoderWorks {
            page.open(Self.video)
            try await play()
            XCTAssertEqual(page.videoID, "AAAAAAAAAAA")
            page.key = KeyChange(2)
            try await waitUntilChanged()
            try await run("history.pushState({}, '', '/watch?v=AAAAAAAAAAA&list=abc'); document.title = '別の題名'")
            try await wait("場所が変わる") { page.url?.query()?.contains("list=abc") == true }
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertEqual(page.videoID, "AAAAAAAAAAA")
            XCTAssertEqual(page.key, KeyChange(2), "同じ動画なのに、キーが戻った")
            try await waitUntilChanged()
        }
    }

    /// 別の動画へ移ったら、キーは原曲に戻る。動画のないページ(検索の結果など)でも同じ
    func testKeyReturnsToOriginalForAnotherVideo() async throws {
        try await whileDecoderWorks {
            page.open(Self.video)
            try await play()
            page.key = KeyChange(2)
            try await waitUntilChanged()
            try await run("document.querySelector('#next').click()")
            try await wait("次の動画だと気づく") { page.videoID == "BBBBBBBBBBB" }
            XCTAssertEqual(page.key, KeyChange(0), "別の動画なのに、前のキーのまま")
            try await wait("元の音に戻る") { await page.details().contains("\"running\":false") }

            page.key = KeyChange(-3)
            try await waitUntilChanged()
            try await run("document.querySelector('#list').click()")
            try await wait("動画のページでないと気づく") { page.videoID == nil }
            XCTAssertEqual(page.key, KeyChange(0))
        }
    }

    /// 次のページを開けなくても、いまの動画とキーは変わらず、もう一度再生できること
    func testFailedPageKeepsVideoAndKey() async throws {
        try await whileDecoderWorks {
            page.open(Self.video)
            try await play()
            page.key = KeyChange(2)
            try await waitUntilChanged()
            // 住所がまちがっているとき(つながらないサイト)と、次の動画につながらないとき
            for bad in ["https://nowhere.test/", "https://m.youtube.com:4439/watch?v=ZZZZZZZZZZZ"] {
                page.open(bad)
                XCTAssertNil(page.notice, "\(bad): 前の案内が残っている")
                try await wait("\(bad): 開けないと知らせる") { page.notice != nil }
                XCTAssertEqual(page.videoID, "AAAAAAAAAAA", "\(bad): 開けなかったのに、別の動画に替わった")
                XCTAssertEqual(page.key, KeyChange(2), "\(bad): 開けなかったのに、キーが戻った")
                XCTAssertEqual(page.url.flatMap(YouTubeLink.videoID(of:)), "AAAAAAAAAAA", "\(bad): 上の欄が、いまのページに戻らない")
                page.stop()
                try await wait("\(bad): 止まる") { !page.isPlaying }
                try await play()
                try await wait("\(bad): また、変えた音が鳴る") { await page.details().contains("\"running\":true") }
            }
        }
    }

    func testTellsWhenPageCannotOpenAndTriesAgain() async throws {
        page.open("https://nowhere.test/")
        try await wait("開けないと知らせる") { page.notice != nil }
        XCTAssertEqual(page.url?.absoluteString, "https://nowhere.test/", "打った場所が消えた")
        page.reload()
        XCTAssertNil(page.notice)
        try await wait("もう一度知らせる") { page.notice != nil }

        page.open("https://media.test/media/key/key.bin")
        try await wait("アプリの中では開けないと知らせる") { page.notice?.contains("このファイルは") == true }
    }

    /// イヤホンが外れたら、まわりに音が漏れないように止める。つないだときは、止めない。鳴っている間だけ、画面が暗くならないようにする
    func testStopsWhenEarphonesAreUnplugged() async throws {
        func tell(_ reason: AVAudioSession.RouteChangeReason) {
            NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
                                            userInfo: [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
        }
        page.open(Self.video)
        try await play()
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "聴いている間に、画面が暗くなる")
        tell(.newDeviceAvailable)
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(page.isPlaying, "イヤホンをつないだだけで止まった")
        tell(.oldDeviceUnavailable)
        try await wait("止まる") { !page.isPlaying }
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "止めたあとも、画面が暗くならない")
    }

    /// アプリを離れたら止まり、離れている間にページが再生しようとしても鳴らず、戻っても、ひとりでには鳴らないこと
    func testStaysStoppedAfterLeavingApp() async throws {
        page.open(Self.video)
        try await play()
        page.appWentToBackground()
        try await wait("止まる") { !page.isPlaying }
        try await run("document.querySelector('video').play().catch(() => {})")
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(page.isPlaying, "離れている間に、ページが鳴り始めた")
        page.appCameBack()
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertFalse(page.isPlaying, "戻っただけで、ひとりでに鳴り始めた")
        }
        try await play()
    }
}
