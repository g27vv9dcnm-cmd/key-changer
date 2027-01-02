import XCTest
@testable import KeyChanger

/// 曲を替えたとき、前の曲の設定を引きずらず、覚えた曲では前の設定に戻ることを確かめる
@MainActor
final class RememberingTests: XCTestCase {
    private var folder: URL!
    private var book: SongBook!
    private var history: History!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        book = SongBook(folder: folder)
        history = History(file: folder.appendingPathComponent("history.json"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testEachVideoKeepsItsOwnSettings() {
        let page = BrowserPage(book: book)
        page.show(.youTube(id: "AAAAAAAAAAA"))
        page.key = KeyChange(-3)
        page.speed = Speed(percent: 85)
        page.repeatMode = .part(from: 1, to: 9)
        page.show(.youTube(id: "BBBBBBBBBBB"))
        XCTAssertEqual(page.key, KeyChange(0), "前の曲のキーが残っている")
        XCTAssertEqual(page.speed, Speed(percent: 100))
        XCTAssertEqual(page.repeatMode, .off)
        XCTAssertEqual(book.songs.map(\.id), ["youtube:AAAAAAAAAAA"], "何も変えていない曲は足さない")
        page.show(.youTube(id: "AAAAAAAAAAA"))
        XCTAssertEqual(page.key, KeyChange(-3))
        XCTAssertEqual(page.speed, Speed(percent: 85))
        XCTAssertEqual(page.repeatMode, .part(from: 1, to: 9))
        page.show(nil)  // 動画ではないページ
        page.key = KeyChange(5)
        XCTAssertEqual(book.songs.count, 1)
    }

    /// 指で動かしている途中の値は残さず、離したあとの値だけを残す
    func testDoesNotRememberWhileSliding() {
        let page = BrowserPage(book: book)
        page.show(.youTube(id: "AAAAAAAAAAA"))
        page.isSlidingKey = true
        page.key = KeyChange(1.3)
        XCTAssertEqual(book.songs, [])
        page.isSlidingKey = false
        page.key = page.key.rounded
        XCTAssertEqual(book.songs.map(\.key), [KeyChange(1.3)])
    }

    /// ほかのサイトも、曲のように、ページごとに覚える
    func testEachPageKeepsItsOwnSettings() {
        let page = BrowserPage(book: book), song = URL(string: "https://example.com/song?id=1")!
        page.show(.page(url: song))
        page.key = KeyChange(2)
        page.show(.page(url: URL(string: "https://example.com/song?id=2")!))
        XCTAssertEqual(page.key, KeyChange(0))
        page.show(.page(url: URL(string: "https://example.com/song?id=1#part")!))  // # から後は、同じページの中の場所
        XCTAssertEqual(page.key, KeyChange(2))
        XCTAssertEqual(book.songs.map(\.id), ["page:https://example.com/song?id=1"])
        XCTAssertEqual(book.songs.map(\.title), ["example.com"], "題名が分からないときは、サイトの名前")
    }

    /// 映像と音のずれの直しは、どの曲でも同じ値を使い、アプリを開き直しても残る
    func testRemembersSyncForAllSongs() {
        UserDefaults.standard.removeObject(forKey: SoundLead.savedName)
        defer { UserDefaults.standard.removeObject(forKey: SoundLead.savedName) }
        let page = BrowserPage(book: book)
        XCTAssertEqual(page.lead, SoundLead())
        page.show(.youTube(id: "AAAAAAAAAAA"))
        page.lead = SoundLead(0.1)
        page.show(.youTube(id: "BBBBBBBBBBB"))
        XCTAssertEqual(page.lead, SoundLead(0.1))
        XCTAssertEqual(book.songs, [], "ずれを直しただけの曲が、マイキー帳に足された")
        XCTAssertEqual(BrowserPage(book: book).lead, SoundLead(0.1))
    }

    /// 名前がまだ分からないうちは、仮の名前で出し、覚えた名前があれば、それを使う
    func testKnowsWhetherSongHasTitle() throws {
        let page = BrowserPage(book: book), video = SavedSong.Source.youTube(id: "AAAAAAAAAAA")
        page.show(video)
        XCTAssertNil(page.songTitle)
        XCTAssertEqual(page.currentSong?.title, "YouTubeの動画")
        book.setFavorite(true, for: SavedSong(id: video.id, title: "わたしの曲", source: video, lastUsed: .now))
        page.show(nil)
        XCTAssertNil(page.songTitle)
        page.show(video)
        XCTAssertEqual(page.songTitle, "わたしの曲")
    }

    func testReadsSongTitleFromPage() {
        XCTAssertEqual(BrowserPage.songTitle("わたしの曲 - YouTube"), "わたしの曲")
        XCTAssertEqual(BrowserPage.songTitle("A - B - YouTube"), "A - B")
        XCTAssertNil(BrowserPage.songTitle("YouTube"))
        XCTAssertNil(BrowserPage.songTitle(" - YouTube"))
        XCTAssertNil(BrowserPage.songTitle(nil))
    }

    /// お気に入りに入れるのは、いま開いている曲。名前と設定も一緒に残る
    func testMakesOpenSongFavorite() throws {
        let page = BrowserPage(book: book)
        XCTAssertNil(page.currentSong)
        page.show(.youTube(id: "AAAAAAAAAAA"))
        book.setFavorite(true, for: try XCTUnwrap(page.currentSong))
        page.key = KeyChange(2)
        page.show(.youTube(id: "BBBBBBBBBBB"))
        page.show(.youTube(id: "AAAAAAAAAAA"))
        XCTAssertEqual(page.key, KeyChange(2))
        XCTAssertEqual(book.favorites.map(\.id), ["youtube:AAAAAAAAAAA"])
    }

    /// 聴いただけの曲は、マイキー帳に足さない。キーを変えたら足し、そこから開ける
    func testPlayedSongIsNotAddedToBook() async throws {
        let file = folder.appendingPathComponent("一曲目.wav")
        try SampleSong.writeTone([(440, 2)], to: file)
        let player = SongPlayer(book: book)
        try await player.load(.file(file))
        player.play()
        XCTAssertTrue(player.isPlaying, player.errorMessage ?? "")
        player.pause()
        XCTAssertEqual(book.songs, [], "聴いただけの曲が、マイキー帳に足された")
        player.key = KeyChange(1)
        XCTAssertEqual(book.songs.map(\.title), ["一曲目"])
        guard case .file(let bookmark) = try XCTUnwrap(book.songs.first).source else { return XCTFail("ファイルの控えがない") }
        try await player.load(.savedFile(bookmark, id: try XCTUnwrap(player.songID)))
        XCTAssertEqual(player.song?.title, "一曲目")
        XCTAssertEqual(player.key, KeyChange(1))
    }

    /// ファイルは、開いただけでは履歴に残さず、再生したら残す。履歴からも開ける
    func testFileIsInHistoryAfterPlaying() async throws {
        let file = folder.appendingPathComponent("一曲目.wav")
        try SampleSong.writeTone([(440, 2)], to: file)
        let player = SongPlayer(book: book, history: history)
        await player.open(file)
        XCTAssertEqual(history.songs, [], "まだ聴いていない曲が残っている")
        player.play()
        player.pause()
        XCTAssertEqual(history.songs.map(\.title), ["一曲目"])
        XCTAssertEqual(book.songs, [], "設定を変えていない曲は、マイキー帳には足さない")
        guard case .file(let bookmark) = try XCTUnwrap(history.songs.first).source else { return XCTFail("ファイルの控えがない") }
        await player.open(bookmark: bookmark)
        XCTAssertNil(player.errorMessage)
        XCTAssertEqual(player.song?.title, "一曲目")
    }

    func testReopensFileWithItsSettings() async throws {
        let first = folder.appendingPathComponent("一曲目.wav"), second = folder.appendingPathComponent("二曲目.wav")
        try SampleSong.writeTone([(440, 2)], to: first)
        try SampleSong.writeTone([(550, 2)], to: second)
        let player = SongPlayer(book: book)
        await player.open(first)
        player.key = KeyChange(4)
        player.repeatMode = .song
        await player.open(second)
        XCTAssertEqual(player.key, KeyChange(0), "前の曲のキーが残っている")
        XCTAssertEqual(player.repeatMode, .off)
        XCTAssertEqual(book.songs.map(\.title), ["一曲目"])

        guard case .file(let bookmark) = try XCTUnwrap(book.songs.first).source else { return XCTFail("ファイルの控えがない") }
        await player.open(bookmark: bookmark)
        XCTAssertEqual(player.song?.title, "一曲目")
        XCTAssertEqual(player.key, KeyChange(4))
        XCTAssertEqual(player.repeatMode, .song)

        try FileManager.default.removeItem(at: first)
        await player.open(bookmark: bookmark)
        XCTAssertEqual(player.errorMessage, SongError.missing.errorDescription)
        XCTAssertEqual(player.song?.title, "一曲目", "開けなかったときは、いまの曲を残す")
    }

    /// マイキー帳をあとから読めたら、開いている曲に、覚えてあった設定を当てる。もう自分で変えていたら、その値を残す
    func testTakesSavedSettingsWhenBookBecomesReady() async throws {
        let late = try BookFolder()
        defer { late.remove() }
        let file = folder.appendingPathComponent("一曲目.wav")
        try SampleSong.writeTone([(440, 2)], to: file)
        let first = SongPlayer()
        await first.open(file)
        let fileID = try XCTUnwrap(first.songID)
        late.rememberWithVersion02([
            .init(id: "youtube:AAAAAAAAAAA", title: "動画", source: .youTube(id: "AAAAAAAAAAA"), key: .init(-3), speed: .init(percent: 85), lastUsed: .now),
            .init(id: "youtube:BBBBBBBBBBB", title: "変えた動画", source: .youTube(id: "BBBBBBBBBBB"), key: .init(-3), lastUsed: .now),
            .init(id: fileID, title: "一曲目", source: .file(bookmark: try file.bookmarkData()), key: .init(4), lastUsed: .now),
        ])
        try late.letRead(false, late.old)
        let book = late.open(), page = BrowserPage(book: book), changed = BrowserPage(book: book), player = SongPlayer(book: book)
        XCTAssertFalse(book.isReady, "まだ読めないはずなのに、使い始めている")
        page.show(.youTube(id: "AAAAAAAAAAA"))
        changed.show(.youTube(id: "BBBBBBBBBBB"))
        changed.key = KeyChange(7)
        await player.open(file)
        XCTAssertEqual([page.key, player.key], [KeyChange(0), KeyChange(0)], "まだ読めないはずなのに、設定が当たっている")

        try late.letRead(true, late.old)
        for _ in 0..<100 where !book.isReady {
            if book.notice != nil { book.retry() }  // 遅い Mac で、曲を開いている間に、読み直しが 3 回とも終わったとき
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(page.key, KeyChange(-3))
        XCTAssertEqual(page.speed, Speed(percent: 85))
        XCTAssertEqual(page.songTitle, "動画")
        XCTAssertEqual(player.key, KeyChange(4))
        XCTAssertEqual(changed.key, KeyChange(7), "自分で変えた値が、前の値に戻った")
        XCTAssertEqual(book.song("youtube:BBBBBBBBBBB")?.key, KeyChange(7), "自分で変えた値を覚えていない")
        XCTAssertEqual(book.song("youtube:AAAAAAAAAAA")?.key, KeyChange(-3))
        XCTAssertEqual(book.song(fileID)?.key, KeyChange(4))
    }
}

@MainActor
final class LatestOnlyTests: XCTestCase {
    /// 前の用事が終わるのを待ち、間にたまったものは飛ばして、いちばん新しいものを行う
    func testSkipsOldWork() async throws {
        let sender = LatestOnly()
        var done: [Int] = []
        for i in 1...5 {
            sender.run {
                try? await Task.sleep(for: .milliseconds(50))
                done.append(i)
            }
            if i == 1 { try await Task.sleep(for: .milliseconds(10)) }
        }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(done, [1, 5])
        sender.run { done.append(6) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(done, [1, 5, 6])
    }
}
