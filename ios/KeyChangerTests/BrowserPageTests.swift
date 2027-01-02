import WebKit
import XCTest
@testable import KeyChanger

/// いろいろなページを開いたとき、鳴っている相手を見つけて、そのキーを変えられるか。
/// つなぐ先は、Mac の中の「にせのサイト」(ci/fake-site.py)。
@MainActor
final class BrowserPageTests: XCTestCase {
    private static let song = "https://media.test/play?autoplay&tag=audio&src=/media/cbr.mp3"
    private var page: BrowserPage!
    private var book: SongBook!
    private var history: History!

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        book = SongBook(folder: folder)
        history = History(file: folder.appendingPathComponent("history.json"))
        page = BrowserPage(book: book, history: history)
        page.webView.frame = CGRect(x: 0, y: 0, width: 300, height: 500)
        try show(page.webView)
    }

    override func tearDown() async throws {
        page.stop()
        page.webView.removeFromSuperview()
        page = nil
    }

    /// ブラウザの画面が外れても、ページは見えない窓へ移るだけで、音が止まらないこと。画面へ戻ると、ページも戻ること
    func testPageKeepsPlayingWhenScreenIsRemoved() async throws {
        page.open(Self.song)
        try await wait("ページが鳴る") { self.page.isPlaying }
        let web = page.webView, first = PageStage(web)
        first.frame = web.frame
        try show(first)
        XCTAssertTrue(web.superview === first, "台に、ページが載らない")
        let screen = first.window

        first.removeFromSuperview()
        XCTAssertNotNil(web.window, "画面を外すと、ページがどの窓にもなくなる(iPhone が音を止める)")
        XCTAssertFalse(web.window === screen, "画面を外しても、ページが同じ窓に残っている")
        XCTAssertEqual(web.window?.isHidden, true, "ページを移した窓が、見えている")
        let left = await page.now() ?? 0
        try await wait("見えない窓でも、曲が進む") { await self.page.now() ?? 0 > left + 1 }
        XCTAssertTrue(page.isPlaying)

        let second = PageStage(web)
        second.frame = web.frame
        try show(second)
        defer { second.removeFromSuperview() }
        XCTAssertTrue(web.superview === second, "画面へ戻っても、ページが戻らない")
        let back = await page.now() ?? 0
        try await wait("戻ったあとも、曲が進む") { await self.page.now() ?? 0 > back + 1 }
    }

    private func wait(_ what: String, line: UInt = #line, until isDone: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await isDone() { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        // 記録には 1 行目しか残らないので、詳しい中身を 1 行にする
        let details = await page.details().replacingOccurrences(of: "\n", with: " | ")
        throw NeverHappened(description: "\(line) 行目: \(what)のを待ったが、そうならない: 再生中 \(page.isPlaying) \(page.errorMessage ?? "") \(details)")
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

    private func changeKey(to key: Double, line: UInt = #line) async throws {
        // 見本の曲は 12 秒。仮想の iPhone がページごと 6 秒固まると、音の用意ができる前に曲が終わり、いつまでも鳴らない(iOS 18 で 1 回)。くり返しておく
        _ = try await page.webView.callAsyncJavaScript("const media = document.querySelector('audio, video'); if (media) media.loop = true;", contentWorld: .page)
        page.key = KeyChange(key)
        try await wait("変えた音が鳴る", line: line) { await page.details().contains("\"running\":true") }
        XCTAssertNil(page.errorMessage, line: line)
    }

    /// 音楽のページのキーを変え、別のページへ移ると元に戻り、また開くと、前に選んだキーになる
    func testRemembersKeyOfMusicPage() async throws {
        try await whileDecoderWorks {
            page.open(Self.song + "&token=abc")  // 合言葉は、覚えるときに取り除く
            try await wait("再生が始まる") { page.isPlaying }
            XCTAssertEqual(page.songID, "page:" + Self.song)
            try await changeKey(to: 2)
            page.speed = Speed(percent: 90)
            let time = await page.now()
            XCTAssertGreaterThan(try XCTUnwrap(time), 0)
            page.stop()
            try await wait("止まる") { !page.isPlaying }
            try await wait("履歴に、名前付きで残る") { history.songs.map(\.title) == ["テストの音"] }
            XCTAssertEqual(history.songs.map(\.source.id), ["page:" + Self.song])

            page.open("https://media.test/empty")
            try await wait("別のページに移る") { page.songID == nil }
            XCTAssertEqual(page.key, KeyChange(0))
            XCTAssertEqual(book.songs.map(\.id), ["page:" + Self.song])
            XCTAssertEqual(book.songs.map(\.title), ["テストの音"])
            XCTAssertEqual(history.songs.count, 1, "聴いていないページが、履歴に残っている")

            page.open(Self.song)
            try await wait("もう一度再生が始まる") { page.isPlaying }
            XCTAssertEqual(page.key, KeyChange(2))
            XCTAssertEqual(page.speed, Speed(percent: 90))
            try await wait("変えた音が鳴る") { await page.details().contains("\"running\":true") }
        }
    }

    /// ブログに埋め込まれた YouTube の動画
    func testChangesKeyOfEmbeddedVideo() async throws {
        try await whileDecoderWorks {
            page.open("https://blog.test/embed")
            try await wait("埋め込みの動画の再生が始まる") { page.isPlaying }
            XCTAssertEqual(page.songID, "page:https://blog.test/embed")
            try await changeKey(to: 3)
            let details = await page.details()
            XCTAssertTrue(details.contains("blog.test の中の www.youtube.com"), details)
            let time = await page.now()
            XCTAssertNotNil(time)
            page.stop()
            try await wait("止まる") { !page.isPlaying }
        }
    }

    /// 聴いている間に、ページが場所だけを変えても、選んだキーのまま聴ける
    func testKeepsKeyWhenOnlyAddressChanges() async throws {
        try await whileDecoderWorks {
            page.open(Self.song)
            try await wait("再生が始まる") { page.isPlaying }
            try await changeKey(to: 2)
            _ = try await page.webView.callAsyncJavaScript("history.pushState({}, '', '/other'); document.title = '別の題名'", contentWorld: .page)
            try await wait("場所が変わる") { page.url?.path() == "/other" }
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertEqual(page.songID, "page:" + Self.song)
            XCTAssertEqual(page.key, KeyChange(2))
            XCTAssertEqual(book.songs.map(\.title), ["テストの音"], "聴いている曲の名前が、別のページの題名に変わった")
        }
    }

    func testTellsWhenPageCannotOpenAndTriesAgain() async throws {
        page.open("https://nowhere.test/")
        try await wait("開けないと知らせる") { page.errorMessage != nil }
        XCTAssertEqual(page.url?.absoluteString, "https://nowhere.test/", "打った場所が消えた")
        page.reload()
        XCTAssertNil(page.errorMessage)
        try await wait("もう一度知らせる") { page.errorMessage != nil }

        page.open("https://media.test/media/key/key.bin")
        try await wait("アプリの中では開けないと知らせる") { page.errorMessage?.contains("このファイルは") == true }
    }

    func testClearsSiteData() async throws {
        page.open("https://media.test/empty")
        try await wait("開く") { page.webView.url != nil && !page.webView.isLoading }
        let cookies = page.webView.configuration.websiteDataStore.httpCookieStore
        let cookie = HTTPCookie(properties: [.domain: "media.test", .path: "/", .name: "a", .value: "b"])
        await cookies.setCookie(try XCTUnwrap(cookie))
        let before = await cookies.allCookies()
        XCTAssertEqual(before.map(\.name), ["a"])
        await page.clearSiteData()
        let after = await cookies.allCookies()
        XCTAssertEqual(after, [])
    }
}
