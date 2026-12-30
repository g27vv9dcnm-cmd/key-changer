import XCTest
@testable import KeyChanger

@MainActor
final class SongBookTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("songbook.json") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func song(_ id: String, key: Double = 0, usedAt time: TimeInterval = 0) -> SavedSong {
        SavedSong(id: "youtube:\(id)", title: "曲 \(id)", source: .youTube(id: id), key: KeyChange(key),
                  lastUsed: Date(timeIntervalSince1970: time))
    }

    func testRemembersAfterRestart() {
        var saved = song("A", key: -3, usedAt: 5)
        saved.speed = Speed(percent: 85)
        saved.repeatMode = .part(from: 1.5, to: 9)
        let fromFile = SavedSong(id: "file:B", title: "曲 B", source: .file(bookmark: Data([1, 2])), key: KeyChange(1),
                                 lastUsed: Date(timeIntervalSince1970: 9))
        let fromPage = SavedSong(id: "page:https://example.com/", title: "曲 C", source: .page(url: URL(string: "https://example.com/")!),
                                 key: KeyChange(1), lastUsed: Date(timeIntervalSince1970: 7))
        let book = SongBook(folder: folder)
        book.remember(saved)
        book.remember(fromFile)
        book.remember(fromPage)
        book.save()
        XCTAssertEqual(SongBook(folder: folder).songs, [fromFile, fromPage, saved], "新しい順に、同じ中身で戻る")
        XCTAssertEqual(SongBook(folder: folder).song("youtube:A"), saved)
        XCTAssertNil(SongBook(folder: folder).song("youtube:C"))
    }

    func testDoesNotAddSongLeftAsItIs() {
        let book = SongBook(folder: folder)
        book.remember(song("A"))
        XCTAssertEqual(book.songs, [], "何も変えていない曲は足さない")
        book.remember(song("A", key: 2))
        book.remember(song("A", key: 0, usedAt: 9))
        XCTAssertEqual(book.songs, [song("A", key: 0, usedAt: 9)], "一度足した曲は、元に戻しても残す")
    }

    func testUpdatesInsteadOfAddingTwice() {
        let book = SongBook(folder: folder)
        book.remember(song("A", key: 1, usedAt: 1))
        book.remember(song("B", key: 1, usedAt: 2))
        book.remember(song("A", key: 4, usedAt: 3))
        XCTAssertEqual(book.songs, [song("A", key: 4, usedAt: 3), song("B", key: 1, usedAt: 2)])
    }

    /// 保存のボタンを押さなくても、少し待てば残る
    func testSavesByItself() async throws {
        let book = SongBook(folder: folder)
        book.remember(song("A", key: 1))
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(SongBook(folder: folder).songs, [song("A", key: 1)])
    }

    func testRemovesSong() {
        let book = SongBook(folder: folder)
        book.remember(song("A", key: 1))
        book.remove("youtube:A")
        XCTAssertEqual(book.songs, [])
        XCTAssertEqual(SongBook(folder: folder).songs, [])
    }

    /// 速さだけを変えた曲も覚える
    func testRemembersSongWithOnlySpeedChanged() {
        let book = SongBook(folder: folder)
        var changed = song("A")
        changed.speed = Speed(percent: 101)
        book.remember(changed)
        book.save()
        XCTAssertEqual(SongBook(folder: folder).songs, [changed])
    }

    /// 音の効果だけを変えた曲も覚える
    func testRemembersEffects() {
        let book = SongBook(folder: folder)
        var changed = song("A")
        changed.effects.isLinked = true
        book.remember(changed)
        book.save()
        XCTAssertEqual(SongBook(folder: folder).songs, [changed])
    }

    /// 前の版(0.2)が書いた一覧を、そのまま読める
    func testReadsBookOfOlderVersion() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = """
            [{"id":"youtube:A","title":"曲 A","source":{"youTube":{"id":"A"}},"key":-3,"speed":85,
              "repeatMode":{"part":{"from":1.5,"to":9}},"lastUsed":9},
             {"id":"file:B","title":"曲 B","source":{"file":{"bookmark":"AQI="}},"key":1.3,"speed":100,
              "repeatMode":{"song":{}},"lastUsed":5}]
            """
        try Data(old.utf8).write(to: file)
        XCTAssertEqual(SongBook(folder: folder).songs, [
            SavedSong(id: "youtube:A", title: "曲 A", source: .youTube(id: "A"), key: KeyChange(-3), speed: Speed(percent: 85),
                      repeatMode: .part(from: 1.5, to: 9), lastUsed: Date(timeIntervalSinceReferenceDate: 9)),
            SavedSong(id: "file:B", title: "曲 B", source: .file(bookmark: Data([1, 2])), key: KeyChange(1.3),
                      repeatMode: .song, lastUsed: Date(timeIntervalSinceReferenceDate: 5)),
        ])
    }

    /// 設定を変えていない曲もお気に入りに入れられ、あとで設定を変えても、アプリを開き直しても、印は残る
    func testKeepsFavorite() {
        let book = SongBook(folder: folder)
        book.setFavorite(true, for: song("A", usedAt: 1))
        book.remember(song("B", key: 1, usedAt: 2))
        XCTAssertEqual(book.favorites.map(\.id), ["youtube:A"])
        book.remember(song("A", key: 4, usedAt: 3))
        book.save()
        let reopened = SongBook(folder: folder)
        XCTAssertEqual(reopened.favorites.map(\.id), ["youtube:A"])
        XCTAssertEqual(reopened.song("youtube:A")?.key, KeyChange(4))
        reopened.setFavorite(false, for: song("A"))
        XCTAssertEqual(SongBook(folder: folder).favorites, [])
        XCTAssertEqual(SongBook(folder: folder).song("youtube:A"), song("A", key: 4, usedAt: 3), "外しても、設定は残る")
    }

    func testKeepsBrokenFileAsideAndStartsEmpty() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("こわれた中身".utf8).write(to: file)
        let book = SongBook(folder: folder)
        XCTAssertEqual(book.songs, [])
        book.remember(song("A", key: 1))
        book.save()
        XCTAssertEqual(SongBook(folder: folder).songs.count, 1)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names.count, 2, "こわれた方も、別の名前で残す: \(names)")
    }
}
