import XCTest
@testable import KeyChanger

/// 移したあとの一覧が壊れたとき、保存できないときにも、覚えた曲を失わないか
@MainActor
final class SongSafetyTests: XCTestCase {
    private var folder: BookFolder!

    override func setUp() async throws { folder = try BookFolder() }
    override func tearDown() async throws { folder.remove() }

    private func song(_ id: String, key: Double = 1, usedAt time: TimeInterval = 0) -> SavedSong {
        SavedSong(id: "youtube:\(id)", title: "曲 \(id)", source: .youTube(id: id), key: KeyChange(key), lastUsed: Date(timeIntervalSinceReferenceDate: time))
    }

    /// 0.2 で A と B を覚えていて、新しい版を 2 回開いた形。一覧にも控えにも、A と B がある
    private func moveTwoSongs(_ folder: BookFolder) {
        folder.rememberWithVersion02(["A", "B"].map {
            .init(id: "youtube:\($0)", title: "曲 \($0)", source: .youTube(id: $0), key: .init(1), lastUsed: Date(timeIntervalSinceReferenceDate: 0))
        })
        XCTAssertEqual(ids(folder.open()), ["youtube:A", "youtube:B"])
        XCTAssertTrue(folder.has(folder.list) && folder.has(folder.backup), "新しい一覧か、控えができていない")
        XCTAssertEqual(ids(folder.open()), ["youtube:A", "youtube:B"])
    }

    private func ids(_ book: SongBook) -> [String] { book.songs.map(\.id).sorted() }

    /// 壊れた一覧の写し
    private func brokenCopies(_ folder: BookFolder) throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: folder.new, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("songs-v2.broken-") }.map { try Data(contentsOf: $0) }
    }

    func testGoesBackToLastGoodList() throws {
        moveTwoSongs(folder)
        let good = try String(contentsOf: folder.list, encoding: .utf8)
        let damages = ["こわれた中身", "", String(good.prefix(good.count / 2)), good.replacingOccurrences(of: #""id":"youtube:A","#, with: "")]
        for damage in damages {
            XCTAssertNotEqual(damage, good)
            let folder = try BookFolder()
            defer { folder.remove() }
            moveTwoSongs(folder)
            try Data(damage.utf8).write(to: folder.list)
            let book = folder.open()
            XCTAssertEqual(ids(book), ["youtube:A", "youtube:B"], "「\(damage.prefix(20))」になると、曲がなくなる")
            XCTAssertEqual(book.notice, .wentBack)
            XCTAssertEqual(try brokenCopies(folder), [Data(damage.utf8)], "壊れた中身を残していない")
            book.closeNotice()
            XCTAssertNil(book.notice)
            let next = folder.open()
            XCTAssertNil(next.notice)
            XCTAssertEqual(ids(next), ["youtube:A", "youtube:B"])
        }
        // 一覧だけがなくなったときも、0.2 からではなく、控えから戻す
        let book = folder.open()
        book.remember(song("C"))
        book.save()
        _ = folder.open()
        try FileManager.default.removeItem(at: folder.list)
        XCTAssertEqual(ids(folder.open()), ["youtube:A", "youtube:B", "youtube:C"])
    }

    /// 控えまで壊れていたら、消した曲が戻らないように、勝手に 0.2 から移さず、本人に聞く
    func testDoesNotMigrateAgainWhenBothAreBroken() throws {
        moveTwoSongs(folder)
        folder.open().remove("youtube:A")
        let broken = Data("こわれた中身".utf8)
        func breakBoth() throws { for place in [folder.list, folder.backup] { try broken.write(to: place) } }
        try breakBoth()
        for _ in 0..<2 {
            let book = folder.open()
            XCTAssertEqual(book.notice, .unreadable(hasOld: true))
            XCTAssertFalse(book.isReady)
            book.remember(song("C"))
            book.save()
            XCTAssertEqual(book.songs, [], "選ぶ前に、曲がある")
            XCTAssertEqual(try Data(contentsOf: folder.list), broken, "選ぶ前に、書きかえている")
        }
        let book = folder.open()
        book.startOver(fromOld: true)
        XCTAssertNil(book.notice)
        XCTAssertEqual(ids(book), ["youtube:A", "youtube:B"])
        XCTAssertEqual(try brokenCopies(folder), [broken], "壊れた中身を残していない")
        XCTAssertEqual(ids(folder.open()), ["youtube:A", "youtube:B"])

        try FileManager.default.removeItem(at: folder.old)
        try breakBoth()
        let other = folder.open()
        XCTAssertEqual(other.notice, .unreadable(hasOld: false))
        other.startOver(fromOld: false)
        XCTAssertNil(other.notice)
        XCTAssertTrue(other.isReady)
        XCTAssertNil(folder.open().notice, "選んだのに、また聞いている")
        XCTAssertEqual(folder.open().songs, [])
    }

    func testRemovedSongIsNotInBackup() throws {
        moveTwoSongs(folder)
        folder.open().remove("youtube:A")
        try Data("こわれた中身".utf8).write(to: folder.list)
        XCTAssertEqual(ids(folder.open()), ["youtube:B"], "消した曲が、控えから戻った")

        // 控えを書き直せないときは、消した曲が残っている控えを捨てる(書き直せないように、控えの場所をフォルダにしておく)
        let book = folder.open()
        try FileManager.default.removeItem(at: folder.backup)
        try FileManager.default.createDirectory(at: folder.backup.appendingPathComponent("中身"), withIntermediateDirectories: true)
        book.remove("youtube:B")
        XCTAssertFalse(folder.has(folder.backup), "古い控えが残っている")
        XCTAssertEqual(folder.open().songs, [])
    }

    /// 保存に失敗したら、1 回だけ知らせる。変えた設定は持ったままで、保存できるようになったら残す
    func testTellsOnceWhenSavingFails() throws {
        moveTwoSongs(folder)
        let book = folder.open()
        XCTAssertNil(book.notice)
        try folder.letWrite(false)
        book.remember(song("A", key: 5, usedAt: 1))
        book.save()
        XCTAssertEqual(book.notice, .notSaved, "保存できなかったのに、知らせていない")
        book.closeNotice()
        book.remember(song("B", key: 6, usedAt: 2))
        book.save()
        XCTAssertNil(book.notice, "続けて失敗するたびに知らせている")
        try folder.letWrite(true)
        book.remember(song("C", key: 7, usedAt: 3))
        book.save()
        XCTAssertNil(book.notice)
        XCTAssertEqual(folder.open().songs.map(\.key), [KeyChange(7), KeyChange(6), KeyChange(5)], "保存できない間の変更がなくなった")

        try folder.letWrite(false)
        book.setFavorite(true, for: song("C"))
        XCTAssertEqual(book.notice, .notSaved, "次に失敗し始めたとき、知らせていない")
        try folder.letWrite(true)
        book.save()
        XCTAssertNil(book.notice, "保存できたのに、知らせが残っている")
    }

    /// 新しい版のアプリが書いた一覧は、読めなくても、1 文字も変えない
    func testLeavesNewerFileAlone() throws {
        moveTwoSongs(folder)
        try FileManager.default.removeItem(at: folder.backup)
        let newer = Data(#"{"version":3,"lists":[{"name":"練習"}]}"#.utf8)
        try newer.write(to: folder.list)
        for _ in 0..<2 {
            let book = folder.open()
            XCTAssertEqual(book.notice, .newer)
            XCTAssertFalse(book.isReady)
            XCTAssertEqual(book.songs, [])
            book.remember(song("C"))
            book.setFavorite(true, for: song("A"))
            book.remove("youtube:A")
            book.save()
            book.closeNotice()
            XCTAssertNil(book.notice)
            book.startOver(fromOld: false)  // 画面にこのボタンは出ないが、もし呼ばれても書かないこと
            XCTAssertEqual(try Data(contentsOf: folder.list), newer, "新しい版のデータを書きかえた")
        }
        XCTAssertFalse(folder.has(folder.backup))
    }

    /// 保存の形を決めておく。ここが落ちるように直すと、配ったあとのアプリの一覧が読めなくなる
    func testReadsVersion2AsWritten() throws {
        let written = """
            {"version": 2,
             "migration": {"from": "songbook.json", "date": 788800000, "read": 11, "unread": 1, "isAcknowledged": false},
             "songs": [
               {"id": "youtube:AAAAAAAAAAA", "title": "曲の名前", "source": {"youTube": {"id": "AAAAAAAAAAA"}},
                "key": -3, "speed": 85, "lastUsed": 788800000, "isFavorite": false},
               {"id": "page:https://example.com/a?b=1", "title": "ページ", "source": {"page": {"url": "https://example.com/a?b=1"}},
                "key": 1.3, "speed": 100, "lastUsed": 700000000.5, "isFavorite": true},
               {"id": "file:0a", "title": "ファイル", "source": {"file": {"bookmark": "AQI="}},
                "key": 0, "speed": 200, "lastUsed": 600000000, "isFavorite": false}]}
            """
        let songs = [
            SavedSong(id: "youtube:AAAAAAAAAAA", title: "曲の名前", source: .youTube(id: "AAAAAAAAAAA"), key: KeyChange(-3),
                      speed: Speed(percent: 85), lastUsed: Date(timeIntervalSinceReferenceDate: 788_800_000)),
            SavedSong(id: "page:https://example.com/a?b=1", title: "ページ", source: .page(url: URL(string: "https://example.com/a?b=1")!),
                      key: KeyChange(1.3), lastUsed: Date(timeIntervalSinceReferenceDate: 700_000_000.5), isFavorite: true),
            SavedSong(id: "file:0a", title: "ファイル", source: .file(bookmark: Data([1, 2])), speed: Speed(percent: 200),
                      lastUsed: Date(timeIntervalSinceReferenceDate: 600_000_000)),
        ]
        try FileManager.default.createDirectory(at: folder.new, withIntermediateDirectories: true)
        let withUnknown = written.replacingOccurrences(of: #""isFavorite": true"#, with: #""isFavorite": true, "color": "red""#)
            .replacingOccurrences(of: #"{"version": 2,"#, with: #"{"version": 2, "theme": {"a": [1]},"#)
        for text in [written, withUnknown] {
            try Data(text.utf8).write(to: folder.list)
            let book = folder.open()
            XCTAssertEqual(book.songs, songs)
            XCTAssertEqual(book.notice, .movedSome(moved: 11, unread: 1))
            book.save()
            let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.list)) as? NSDictionary
            XCTAssertEqual(saved, try JSONSerialization.jsonObject(with: Data(written.utf8)) as? NSDictionary, "書く形が変わった")
        }
    }
}
