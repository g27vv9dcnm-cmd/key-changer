import XCTest
@testable import KeyChanger

@MainActor
final class HistoryTests: XCTestCase {
    private var file: URL!

    override func setUp() async throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("history.json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private func song(_ id: String, at time: TimeInterval = 0, key: Double = 0) -> SavedSong {
        SavedSong(id: "youtube:\(id)", title: "曲 \(id)", source: .youTube(id: id), key: KeyChange(key),
                  lastUsed: Date(timeIntervalSince1970: time))
    }

    /// 聴いた順に並び、アプリを開き直しても残る。同じ曲は 1 つだけ
    func testRemembersInOrderAfterRestart() {
        let history = History(file: file)
        history.heard(song("A", at: 1))
        history.heard(song("B", at: 2))
        history.heard(song("A", at: 3))
        history.save()
        let songs = History(file: file).songs
        XCTAssertEqual(songs.map(\.id), ["youtube:A", "youtube:B"])
        XCTAssertEqual(songs.map(\.title), ["曲 A", "曲 B"])
        XCTAssertEqual(songs.first?.source, .youTube(id: "A"))
        XCTAssertEqual(songs.first?.heardAt, Date(timeIntervalSince1970: 3))
    }

    /// 保存のボタンを押さなくても、少し待てば残る
    func testSavesByItself() async throws {
        let history = History(file: file)
        history.heard(song("A"))
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(History(file: file).songs, history.songs)
        XCTAssertEqual(history.songs.count, 1)
    }

    func testKeepsOnlyLatestHundred() {
        let history = History(file: file)
        for i in 1...120 { history.heard(song("\(i)", at: TimeInterval(i))) }
        XCTAssertEqual(history.songs.count, 100)
        XCTAssertEqual(history.songs.first?.id, "youtube:120")
        XCTAssertEqual(history.songs.last?.id, "youtube:21")
    }

    func testRemovesOneAndAll() {
        let history = History(file: file)
        for id in ["A", "B", "C"] { history.heard(song(id)) }
        history.remove("youtube:B")
        XCTAssertEqual(History(file: file).songs.map(\.id), ["youtube:C", "youtube:A"])
        history.removeAll()
        XCTAssertEqual(history.songs, [])
        XCTAssertEqual(History(file: file).songs, [])
    }

    func testStartsEmptyWhenFileIsBroken() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("こわれた中身".utf8).write(to: file)
        let history = History(file: file)
        XCTAssertEqual(history.songs, [])
        history.heard(song("A"))
        history.save()
        XCTAssertEqual(History(file: file).songs.count, 1)
    }
}
