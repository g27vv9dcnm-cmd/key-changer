import XCTest
@testable import KeyChanger

/// 選んだ何曲かを、続けて流せるか
@MainActor
final class SongQueueTests: XCTestCase {
    private var folder: URL!
    private var book: SongBook!
    private var player: SongPlayer!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        book = SongBook(file: folder.appendingPathComponent("songbook.json"))
        player = SongPlayer(book: book)
    }

    override func tearDown() async throws {
        player.pause()
        try? FileManager.default.removeItem(at: folder)
    }

    /// 曲ごとに高さの違う、短い音のファイル
    private func files(_ names: [String], seconds: Double = 0.6) throws -> [URL] {
        try names.enumerated().map { i, name in
            let url = folder.appendingPathComponent(name + ".wav")
            try SampleSong.writeTone([(440 + 50 * Double(i), seconds)], to: url)
            return url
        }
    }

    private func wait(_ what: String, line: UInt = #line, until isDone: () -> Bool) async throws {
        for _ in 0..<200 {
            if isDone() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("\(what)のを待ったが、そうならない: \(player.song?.title ?? "なし") \(player.errorMessage ?? "")", line: line)
        throw CancellationError()
    }

    /// 名前の順に流れ、曲ごとに覚えた設定に変わり、最後の曲で止まる
    func testPlaysSongsInOrder() async throws {
        let songs = try files(["1 はじめ", "2 つぎ", "10 おわり"])
        await player.open(songs[1])
        player.key = KeyChange(4)
        await player.open([songs[2], songs[0], songs[1]])
        XCTAssertEqual(player.queue.map(\.title), ["1 はじめ", "2 つぎ", "10 おわり"])
        XCTAssertEqual(player.song?.title, "1 はじめ")
        XCTAssertEqual(player.key, KeyChange(0))
        XCTAssertFalse(player.isPlaying, "選んだだけで鳴り始めた")

        player.play()
        try await wait("2 曲目になる") { player.place == 1 && player.isPlaying }
        XCTAssertEqual(player.song?.title, "2 つぎ")
        XCTAssertEqual(player.key, KeyChange(4), "覚えておいた設定に変わらない")
        try await wait("3 曲目になる") { player.place == 2 && player.isPlaying }
        XCTAssertEqual(player.key, KeyChange(0), "前の曲のキーが残っている")
        try await wait("止まる") { !player.isPlaying }
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(player.place, 2)
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.errorMessage)
    }

    /// 全部くり返すなら、最後の曲のあと、最初の曲へ戻る
    func testStartsOverWhenRepeatingAll() async throws {
        await player.open(try files(["1", "2"]))
        player.repeatsQueue = true
        await player.next()
        XCTAssertEqual(player.place, 1)
        XCTAssertFalse(player.isPlaying, "止まっているときに曲を替えたら、鳴り始めた")
        player.play()
        try await wait("最初の曲に戻る") { player.place == 0 && player.isPlaying }
    }

    /// 5 秒進むなどで曲の終わりを越えたときも、次の曲へ進む
    func testGoesToNextSongWhenSkippingPastEnd() async throws {
        await player.open(try files(["1", "2"], seconds: 4))
        player.play()
        player.skip(5)
        try await wait("2 曲目になる") { player.place == 1 && player.isPlaying }
        XCTAssertLessThan(player.currentTime, 2)
    }

    /// 1 曲のくり返しと区間のくり返しのときは、次へ進まない
    func testStaysOnRepeatedSong() async throws {
        await player.open(try files(["1", "2"]))
        player.repeatMode = .song
        player.play()
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(player.place, 0)
        XCTAssertTrue(player.isPlaying)
    }

    /// 開けない曲は飛ばして、どの曲かを知らせる
    func testSkipsSongThatCannotOpen() async throws {
        let songs = try files(["1", "2", "3"])
        await player.open(songs)
        try FileManager.default.removeItem(at: songs[1])
        player.play()
        try await wait("3 曲目になる") { player.place == 2 && player.isPlaying }
        XCTAssertEqual(player.errorMessage, "「2」は開けなかったので、飛ばしました。")
        await player.previous()
        XCTAssertEqual(player.place, 0)
    }

    /// 次の曲を用意している間に止めたら、用意ができても鳴らさない
    func testDoesNotStartAfterPause() async throws {
        await player.open(try files(["1", "2"], seconds: 5))
        player.play()
        let changing = Task { await player.next() }
        for _ in 0..<1000 where !player.isLoading { await Task.yield() }
        XCTAssertTrue(player.isLoading)
        player.pause()
        await changing.value
        XCTAssertEqual(player.place, 1)
        XCTAssertFalse(player.isPlaying, "止めたのに、次の曲が鳴り始めた")
    }

    /// 1 曲だけ選んだり、マイキー帳から開いたりしたら、続けて流す一覧は終わりにする
    func testOneSongEndsQueue() async throws {
        let songs = try files(["1", "2", "3"])
        await player.open([songs[0], songs[1]])
        await player.play(at: 1)
        XCTAssertEqual(player.song?.title, "2")
        XCTAssertTrue(player.isPlaying, "一覧の曲を押しても鳴らない")
        await player.open([songs[2]])
        XCTAssertEqual(player.song?.title, "3")
        XCTAssertEqual(player.queue, [])
        XCTAssertNil(player.place)
    }

    /// どれも開けないときは、いまの曲を残して、理由を知らせる
    func testKeepsSongWhenNothingOpens() async throws {
        let songs = try files(["1", "2", "3"])
        await player.open(songs[0])
        for song in songs[1...] { try Data("x".utf8).write(to: song) }
        await player.open(Array(songs[1...]))
        XCTAssertEqual(player.song?.title, "1")
        XCTAssertEqual(player.queue, [])
        XCTAssertNotNil(player.errorMessage)
    }
}
