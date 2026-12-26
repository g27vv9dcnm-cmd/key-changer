import XCTest
@testable import KeyChanger

@MainActor
final class SongBookTests: XCTestCase {
    private var file: URL!

    override func setUp() async throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("songbook.json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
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
        let book = SongBook(file: file)
        book.remember(saved)
        book.remember(fromFile)
        book.remember(fromPage)
        book.save()
        XCTAssertEqual(SongBook(file: file).songs, [fromFile, fromPage, saved], "新しい順に、同じ中身で戻る")
        XCTAssertEqual(SongBook(file: file).song("youtube:A"), saved)
        XCTAssertNil(SongBook(file: file).song("youtube:C"))
    }

    func testDoesNotAddSongLeftAsItIs() {
        let book = SongBook(file: file)
        book.remember(song("A"))
        XCTAssertEqual(book.songs, [], "何も変えていない曲は足さない")
        book.remember(song("A", key: 2))
        book.remember(song("A", key: 0, usedAt: 9))
        XCTAssertEqual(book.songs, [song("A", key: 0, usedAt: 9)], "一度足した曲は、元に戻しても残す")
    }

    func testUpdatesInsteadOfAddingTwice() {
        let book = SongBook(file: file)
        book.remember(song("A", key: 1, usedAt: 1))
        book.remember(song("B", key: 1, usedAt: 2))
        book.remember(song("A", key: 4, usedAt: 3))
        XCTAssertEqual(book.songs, [song("A", key: 4, usedAt: 3), song("B", key: 1, usedAt: 2)])
    }

    /// 保存のボタンを押さなくても、少し待てば残る
    func testSavesByItself() async throws {
        let book = SongBook(file: file)
        book.remember(song("A", key: 1))
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(SongBook(file: file).songs, [song("A", key: 1)])
    }

    func testRemovesSong() {
        let book = SongBook(file: file)
        book.remember(song("A", key: 1))
        book.remove("youtube:A")
        XCTAssertEqual(book.songs, [])
        XCTAssertEqual(SongBook(file: file).songs, [])
    }

    func testKeepsBrokenFileAsideAndStartsEmpty() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("こわれた中身".utf8).write(to: file)
        let book = SongBook(file: file)
        XCTAssertEqual(book.songs, [])
        book.remember(song("A", key: 1))
        book.save()
        XCTAssertEqual(SongBook(file: file).songs.count, 1)
        let names = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(names.count, 2, "こわれた方も、別の名前で残す: \(names)")
    }
}
