import XCTest
@testable import KeyChanger

@MainActor
final class SongBookTests: XCTestCase {
    private var folder: URL!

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
}
