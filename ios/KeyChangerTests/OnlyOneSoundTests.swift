import WebKit
import XCTest
@testable import KeyChanger

/// 本物のファイルと、仮のページ(ci/fake-site.py)を、再生の管理役につないで、2 つが同時に鳴らないことを確かめる
@MainActor
final class OnlyOneSoundTests: XCTestCase {
    /// 開くと、ひとりでに鳴り始めようとするページ
    private static let eager = URL(string: "https://media.test/play?autoplay&tag=audio&src=/media/cbr.mp3")!
    private static let quiet = URL(string: "https://media.test/play?tag=audio&src=/media/cbr.mp3")!

    private var folder: URL!
    private var book: SongBook!
    private var player: SongPlayer!
    private var page: BrowserPage!
    private var manager: PlaybackManager!
    private var watcher: Task<Void, Never>?
    /// 2 つが同時に鳴っていた回数と、見た回数
    private var overlaps = 0, looks = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        book = SongBook(folder: folder)
        player = SongPlayer(book: book)
        page = BrowserPage(book: book)
        manager = PlaybackManager(player: player, page: page)
        page.webView.frame = CGRect(x: 0, y: 0, width: 300, height: 500)
        try show(page.webView)
        (overlaps, looks) = (0, 0)
    }

    override func tearDown() async throws {
        watcher?.cancel()
        player.pause()
        page.stop()
        page.webView.removeFromSuperview()
        page = nil
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - 道具

    /// テストの間に終わらない、長い音。1 本のテストは 10 分で打ち切られる
    private static let longTone = Result {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        try SampleSong.writeTone([(440, 600)], to: url, sampleRate: 16_000, channels: 1)
        return url
    }

    /// 高さが一定の、長い音のファイルを鳴らす。途中で終わると、2 つが同時に鳴らないことを確かめられない
    private func playFile(line: UInt = #line) async throws -> SongRequest {
        let url = folder.appendingPathComponent("一曲目.wav")
        try FileManager.default.copyItem(at: Self.longTone.get(), to: url)
        await manager.choose(.file(url))
        XCTAssertTrue(player.isPlaying, "選んだファイルが鳴らない: \(player.errorMessage ?? "")", line: line)
        return .file(url)
    }

    /// 住所の欄から開くのと同じ
    private func openPage(_ url: URL) async throws {
        manager.pageIsOpening()
        page.open(url)
        try await wait("ページが開く") { self.page.webView.title == "テストの音" && !self.page.webView.isLoading }
    }

    private func wait(_ what: String, line: UInt = #line, until isDone: () -> Bool) async throws {
        for _ in 0..<400 {
            if isDone() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        let details = await page.details().replacingOccurrences(of: "\n", with: " | ")
        throw NeverHappened(description: "\(line) 行目: \(what)のを待ったが、そうならない: ファイル \(player.isPlaying) ページ \(page.isPlaying) \(details)")
    }

    private struct NeverHappened: Error, CustomStringConvertible { let description: String }

    /// ページが、本当に鳴っているか。アプリの思い込みではなく、iPhone に聞く。
    /// iPhone は、止めても封じてもいない動画があれば、まだ一度も鳴っていなくても「再生中」と答える。そのときは、動画にも聞く
    private func pageReallyPlays() async -> Bool { await isPlaying(in: page.webView) }

    private func isPlaying(in view: WKWebView) async -> Bool {
        guard await view.requestMediaPlaybackState() == .playing else { return false }
        return await isMediaRunning(in: view) ?? true  // 返事がなければ、見逃さないように、鳴っているとみなす
    }

    private func isMediaRunning(in view: WKWebView) async -> Bool? {
        try? await view.callAsyncJavaScript("return [...document.querySelectorAll('audio, video')].some(media => !media.paused)",
                                                    contentWorld: .page) as? Bool
    }

    /// 2 つが同時に鳴っていないかを、0.03 秒おきに見続ける
    private func watchOverlaps() {
        // 返事を待っている間にテストが終わると、self.page は片付けられて、なくなっている。始めに受け取っておく(4 回目の検査の iOS 26 で、ここで止まった)
        watcher = Task { [weak self, page = page!, player = player!] in
            while !Task.isCancelled, let self {
                let isPageHeard = await self.isPlaying(in: page.webView)
                if player.isPlaying, isPageHeard || page.isPlaying { self.overlaps += 1 }
                self.looks += 1
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// seconds 秒の間、ずっとその様子のままか
    private func stays(_ seconds: Double, _ isSo: () async -> Bool) async throws -> Bool {
        let limit = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < limit {
            if await !isSo() { return false }
            try await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    /// ページのプログラムが再生を頼む。鳴れば「鳴った」、断られたら、そのわけの名前
    private func askInPage() async throws -> String? {
        try await page.webView.callAsyncJavaScript("""
            const asked = document.querySelector('audio').play().then(() => '鳴った', error => error.name);
            return Promise.race([asked, new Promise(done => setTimeout(done, 5000, '返事がない'))]);
            """, contentWorld: .page) as? String
    }

    // MARK: - テスト

    /// ファイルとページを何度も替えても、2 つが同時に「再生中」にならない
    func testFileAndPageNeverPlayTogether() async throws {
        let song = try await playFile()
        watchOverlaps()
        try await openPage(Self.eager)
        let isQuiet = try await stays(3) { [self] in await !pageReallyPlays() && !page.isPlaying }
        XCTAssertTrue(isQuiet, "ファイルを聴いている間に、ページが自分で鳴り始めた")
        XCTAssertTrue(player.isPlaying, "ページを開いただけで、ファイルが止まった")

        for round in 1...3 {
            await manager.togglePlay(page)
            try await wait("\(round) 回目に、ページが鳴る") { self.page.isPlaying }
            XCTAssertFalse(player.isPlaying)
            await manager.togglePlay(player)
            try await wait("\(round) 回目に、ファイルが鳴る") { self.player.isPlaying }
        }
        // 曲を選んで替える。ページが鳴り始めても、アプリのほうが「電話などで止められた」と取り違えない
        await manager.choose(.page(Self.quiet))
        try await wait("選んだページが鳴る") { self.page.isPlaying }
        let keepsPlaying = try await stays(2) { [self] in page.isPlaying }
        XCTAssertTrue(keepsPlaying, "選んだページが、すぐ止まった")
        await manager.choose(song)
        XCTAssertTrue(player.isPlaying)
        let isQuietAgain = try await stays(1) { [self] in await !pageReallyPlays() }
        XCTAssertTrue(isQuietAgain, "ファイルに替えたのに、ページが鳴っている")

        // 聴いていた動画をページが片づけて、まだ鳴らしていない次の動画だけが残っていても、ファイルに替えられる
        await manager.togglePlay(page)
        try await wait("ページがまた鳴る") { self.page.isPlaying }
        _ = try await page.webView.callAsyncJavaScript("""
            const old = document.querySelector('audio'), next = document.createElement('audio');
            next.controls = true;
            next.src = old.currentSrc;
            const isLoaded = new Promise(done => { next.onloadedmetadata = done; setTimeout(done, 5000); });
            old.replaceWith(next);
            old.removeAttribute('src');
            old.load();
            await isLoaded;
            """, contentWorld: .page)
        await manager.choose(song)
        XCTAssertTrue(player.isPlaying, "鳴っていない動画が残っているだけで、ファイルに替えられない: \(manager.errorMessage(for: player) ?? "")")
        XCTAssertEqual(overlaps, 0, "\(looks) 回見たうち、2 つが同時に鳴っていた回数")
        XCTAssertGreaterThan(looks, 30, "見た回数が少なすぎる")
    }

    /// 封じている間にページが再生を頼んでも、やめた後に鳴らない。やめた後は、ページの再生ボタンで、ふつうに鳴らせる
    func testPageStaysQuietAfterUnblocking() async throws {
        // 前提: iPhone そのものの動き(iOS の版で違わないかを見るため、記録に残す)
        try await openPage(Self.quiet)
        await page.webView.setAllMediaPlaybackSuspended(true)
        let blocked = try await askInPage(), during = await page.webView.requestMediaPlaybackState().rawValue
        await page.webView.pauseAllMediaPlayback()
        await page.webView.setAllMediaPlaybackSuspended(false)
        try await Task.sleep(for: .seconds(1))
        let after = await page.webView.requestMediaPlaybackState().rawValue, free = try await askInPage()
        print("MEASURE 封じる: 頼むと \(blocked ?? "nil")、様子 \(during)。やめる: 様子 \(after)、頼むと \(free ?? "nil")")
        XCTAssertNotEqual(blocked, "鳴った", "封じても、ページが鳴らせる")
        XCTAssertEqual(free, "鳴った", "封じるのをやめても、ページが鳴らない")
        await page.webView.pauseAllMediaPlayback()

        _ = try await playFile()
        try await openPage(Self.eager)
        let answer = try await askInPage()
        XCTAssertNotEqual(answer, "鳴った", "ファイルを聴いている間に、ページが鳴らせる")
        await manager.togglePlay(player)
        XCTAssertFalse(player.isPlaying)
        let state = await page.webView.requestMediaPlaybackState().rawValue, isRunning = await isMediaRunning(in: page.webView)
        print("MEASURE ファイルを止めたすぐあと: 様子 \(state)、動画が動いている \(isRunning.map(String.init) ?? "返事なし")")
        let isQuiet = try await stays(3) { [self] in await !pageReallyPlays() && !page.isPlaying }
        XCTAssertTrue(isQuiet, "ファイルを止めたら、押していないのに、ページが鳴った")
        let pressed = try await askInPage()
        XCTAssertEqual(pressed, "鳴った", "ファイルを止めたあと、ページの再生ボタンで鳴らせない")
        try await wait("アプリにも、ページが鳴っていると伝わる") { self.page.isPlaying }
    }

    /// ファイルを鳴らしている間に、ページの再生ボタンを押すと、ファイルが止まってからページが鳴る
    func testPageButtonTakesOverFromFile() async throws {
        letTestsPress()
        _ = try await playFile()
        watchOverlaps()
        try await openPage(Self.quiet)
        let press = """
            const button = document.body.appendChild(document.createElement('button'));
            button.onclick = () => document.querySelector('audio').play().catch(() => {});
            globalThis.isPressedForReal = isReal;
            button.click();
            """
        // ページのプログラムが押したことにしただけでは、替わらない
        _ = try await page.webView.callAsyncJavaScript(press, arguments: ["isReal": false], contentWorld: .page)
        let keepsFile = try await stays(1.5) { [self] in player.isPlaying && !page.isPlaying }
        XCTAssertTrue(keepsFile, "本人が押していないのに、ページが鳴り始めた")
        _ = try await page.webView.callAsyncJavaScript(press, arguments: ["isReal": true], contentWorld: .page)
        try await wait("ページが鳴る") { self.page.isPlaying }
        XCTAssertFalse(player.isPlaying, "ファイルが止まっていない")
        XCTAssertEqual(overlaps, 0, "\(looks) 回見たうち、2 つが同時に鳴っていた回数")
    }

    /// 部品のテストからは、画面を本当に押すことができない。アプリのプログラムには、isPressedForReal の間だけ、本当に押したように見せる
    private func letTestsPress() {
        let controller = page.webView.configuration.userContentController
        let scripts = controller.userScripts.map { $0 }  // そのまま使うと、足すたびに一覧も伸びて、終わりなく足し続ける
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: """
            {
              const { addEventListener } = EventTarget.prototype;
              EventTarget.prototype.addEventListener = function (name, listener, options) {
                const isPress = name === 'click' && (this ?? window) === window && typeof listener === 'function';
                const shown = isPress ? event => listener({ isTrusted: event.isTrusted || globalThis.isPressedForReal === true }) : listener;
                return addEventListener.call(this ?? window, name, shown, options);
              };
            }
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        scripts.forEach(controller.addUserScript)
    }

    /// 開けないページを選んでも、元の曲・キー・速さが変わらない
    func testFailedPageKeepsSong() async throws {
        await manager.choose(.page(Self.eager))
        try await wait("ページが鳴る") { self.page.isPlaying && self.page.songID != nil }
        let song = try XCTUnwrap(page.songID)
        page.key = KeyChange(2)
        page.speed = Speed(percent: 90)
        try await wait("曲の名前が分かる") { self.page.songTitle == "テストの音" }
        // つながらないサイトと、つながらない動画のページ(1023 より小さい番号には、iPhone が使わせず、空のページになるものがある)
        // 1 回目は、鳴り始めてすぐ(音のデータを読み込んでいる途中)。2 回目は、2.5 秒より先まで聴いてから
        for (round, address) in ["https://nowhere.test/song", "https://m.youtube.com:4439/watch?v=ZZZZZZZZZZZ"].enumerated() {
            for _ in 0..<300 where round == 1 {
                if await page.now() ?? 0 >= 2.5 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            let before = await page.now() ?? 0
            await manager.choose(.page(URL(string: address)!))
            XCTAssertNotNil(manager.errorMessage(for: page), "\(address): 開けなかったわけが出ない")
            XCTAssertEqual(page.songID, song, "\(address): 開けなかったのに、曲が替わった")
            XCTAssertEqual(page.key, KeyChange(2), address)
            XCTAssertEqual(page.speed, Speed(percent: 90), address)
            XCTAssertEqual(page.songTitle, "テストの音", address)
            XCTAssertFalse(page.isPlaying, "\(address): 前の曲は、止めたまま残す")

            // 次のページを開こうとした時に、iPhone は前の曲の読み込みをやめている。それでも、続きから鳴らせること
            await manager.togglePlay(page)
            try await wait("\(address) のあとに、前の曲がまた鳴る") { self.page.isPlaying }
            try await Task.sleep(for: .seconds(1))
            let time = await page.now()
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(time), before, "\(address): 続きからではなく、頭から鳴った")
            XCTAssertNil(manager.errorMessage(for: page), "\(address): 鳴っているのに、開けなかったわけが残っている")
        }
        XCTAssertEqual(book.songs.map(\.id), [song], "開けなかったページが、前の曲の設定で、マイキー帳に入った")
    }

    /// 共有から開くと、ファイルが止まり、ページの曲に替わる
    func testSharedPageTakesOverFromFile() async throws {
        _ = try await playFile()
        watchOverlaps()
        let shared = try XCTUnwrap(Address.link(in: "この曲いいよ https://youtu.be/SSSSSSSSSSS?si=abc"))
        await manager.choose(.page(shared))
        try await wait("ページの曲が鳴る") { self.page.isPlaying }
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(page.songID, "youtube:SSSSSSSSSSS")
        XCTAssertEqual(overlaps, 0, "\(looks) 回見たうち、2 つが同時に鳴っていた回数")
        XCTAssertNil(manager.errorMessage(for: page))
        XCTAssertNil(manager.pageNotice)
    }
}
