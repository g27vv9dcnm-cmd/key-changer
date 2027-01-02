import XCTest
@testable import KeyChanger

/// アプリの保存場所のまね
@MainActor
struct BookFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    /// 0.2 のデータ
    var old: URL { url.appendingPathComponent("songbook.json") }
    var new: URL { url.appendingPathComponent("KeyChanger") }
    var list: URL { new.appendingPathComponent("songs-v2.json") }
    var unfinished: URL { new.appendingPathComponent("songs-v2.new.json") }
    var backup: URL { new.appendingPathComponent("songs-v2.backup.json") }

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        try? letWrite(true)
        try? FileManager.default.removeItem(at: url)
    }

    /// アプリを開く
    func open() -> SongBook { SongBook(folder: url) }

    /// 0.2 のアプリに覚えさせる
    func rememberWithVersion02(_ songs: [Version02.SavedSong]) {
        let book = Version02.SongBook(file: old)
        songs.forEach(book.remember)
        book.save()
    }

    /// 0.2 が書いたデータの、曲の並びを書きかえる
    func changeOld(_ change: (inout [Any]) -> Void) throws {
        var songs = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: old)) as? [Any])
        change(&songs)
        try JSONSerialization.data(withJSONObject: songs).write(to: old)
    }

    /// 読む権利を付けるか、外す。にせの部品を使わず、本当に読めないようにする
    func letRead(_ canRead: Bool, _ file: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: canRead ? 0o600 : 0], ofItemAtPath: file.path)
    }

    /// 保存する権利を付けるか、外す。本当に書けないようにする
    func letWrite(_ canWrite: Bool) throws {
        for folder in [url, new] where has(folder) {
            try FileManager.default.setAttributes([.posixPermissions: canWrite ? 0o700 : 0o500], ofItemAtPath: folder.path)
        }
    }

    func has(_ place: URL) -> Bool { FileManager.default.fileExists(atPath: place.path) }
}

/// 0.2 で覚えた曲を、新しい一覧へ移す。材料は、本物の 0.2 のプログラム(Version02)に書かせる
@MainActor
final class SongMigrationTests: XCTestCase {
    private var folder: BookFolder!

    override func setUp() async throws { folder = try BookFolder() }
    override func tearDown() async throws { folder.remove() }

    private func old(_ id: String, key: Double = 1, usedAt time: TimeInterval = 0) -> Version02.SavedSong {
        .init(id: "youtube:\(id)", title: "曲 \(id)", source: .youTube(id: id), key: .init(key), lastUsed: Date(timeIntervalSinceReferenceDate: time))
    }

    private func song(_ id: String, key: Double = 1) -> SavedSong {
        SavedSong(id: "youtube:\(id)", title: "曲 \(id)", source: .youTube(id: id), key: KeyChange(key), lastUsed: .now)
    }

    private func wait(_ what: String, seconds: Double, until isDone: () -> Bool) async throws {
        let limit = Date.now + seconds
        while !isDone() {
            guard Date.now < limit else { return XCTFail("\(seconds) 秒待っても、\(what)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func testMovesWhatVersion02Wrote() throws {
        let file = folder.url.appendingPathComponent("一曲目.wav")
        try Data("音".utf8).write(to: file)
        let written: [Version02.SavedSong] = [  // 新しく使った順
            .init(id: "youtube:AAAAAAAAAAA", title: "曲「A」 \"\\/ 🎵", source: .youTube(id: "AAAAAAAAAAA"), key: .init(-3.1),
                  lastUsed: Date(timeIntervalSinceReferenceDate: 788_800_000.123456)),
            .init(id: "file:0a1b", title: "一曲目", source: .file(bookmark: try file.bookmarkData()), key: .init(12), speed: .init(percent: 85),
                  repeatMode: .part(from: 1.5, to: 9), lastUsed: Date(timeIntervalSinceReferenceDate: 700_000_000)),
            .init(id: "youtube:BBBBBBBBBBB", title: "速さだけ", source: .youTube(id: "BBBBBBBBBBB"), speed: .init(percent: 199),
                  lastUsed: Date(timeIntervalSinceReferenceDate: 600_000_000)),
            .init(id: "youtube:CCCCCCCCCCC", title: "リピートだけ", source: .youTube(id: "CCCCCCCCCCC"), repeatMode: .song,
                  lastUsed: Date(timeIntervalSinceReferenceDate: 500_000_000)),
        ]
        folder.rememberWithVersion02(written)

        let book = folder.open()
        XCTAssertNil(book.notice)
        XCTAssertTrue(folder.has(folder.list), "新しい一覧ができていない")
        XCTAssertEqual(book.songs.map(\.id), written.map(\.id))
        for (new, old) in zip(book.songs, written) {
            XCTAssertEqual(new.title, old.title)
            XCTAssertEqual(new.key.semitones, old.key.semitones, old.title)
            XCTAssertEqual(new.speed.percent, old.speed.percent, old.title)
            XCTAssertEqual(new.lastUsed, old.lastUsed, old.title)
            switch old.source {
            case .youTube(let id): XCTAssertEqual(new.source, .youTube(id: id))
            case .file(let bookmark): XCTAssertEqual(new.source, .file(bookmark: bookmark))
            }
        }
        XCTAssertEqual(folder.open().songs, book.songs, "開き直すと変わっている")
        XCTAssertFalse(String(decoding: try Data(contentsOf: folder.list), as: UTF8.self).contains("repeatMode"), "リピートは移さない")

        guard case .file(let bookmark) = book.songs[1].source else { return XCTFail("ファイルの場所の控えがない") }
        var isStale = false
        let found = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        XCTAssertEqual(try Data(contentsOf: found), Data("音".utf8), "場所の控えから、元のファイルが見つからない")

        try measureManySongs()
    }

    /// 曲がとても多いときの秒数を、記録に残す(合格の条件ではない)
    private func measureManySongs() throws {
        let many = try BookFolder()
        defer { many.remove() }
        many.rememberWithVersion02((0..<500).map { old("\($0)", usedAt: Double($0)) })
        let clock = ContinuousClock()
        let moving = clock.measure { XCTAssertEqual(many.open().songs.count, 500) }
        let opening = clock.measure { XCTAssertEqual(many.open().songs.count, 500) }
        let book = many.open()
        let saving = clock.measure { book.save() }
        print("MEASURE マイキー帳 500 曲: 0.2 から移す \(moving)、次に開く \(opening)、保存する \(saving)")
    }

    func testNeverTouchesOldFile() throws {
        folder.rememberWithVersion02([old("A", usedAt: 2), old("B", usedAt: 1)])
        func look() throws -> String {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { $0 != folder.new.lastPathComponent }
            let changed = try FileManager.default.attributesOfItem(atPath: folder.old.path)[.modificationDate] as? Date
            return "\(names) \(changed?.timeIntervalSinceReferenceDate ?? 0) \(try String(contentsOf: folder.old, encoding: .utf8))"
        }
        let before = try look()
        let book = folder.open()
        XCTAssertEqual(book.songs.count, 2)
        book.remember(song("A", key: 5))
        book.setFavorite(true, for: song("C"))
        book.remove("youtube:B")
        book.save()
        XCTAssertEqual(folder.open().songs.count, 2)
        XCTAssertEqual(try look(), before, "0.2 のデータが変わった")
    }

    func testRemovedSongDoesNotComeBack() throws {
        folder.rememberWithVersion02([old("A", usedAt: 2), old("B", usedAt: 1)])
        folder.open().remove("youtube:A")
        XCTAssertTrue(try String(contentsOf: folder.old, encoding: .utf8).contains("youtube:A"), "0.2 のデータから消えていて、戻るかを確かめられない")
        for _ in 0..<2 { XCTAssertEqual(folder.open().songs.map(\.id), ["youtube:B"], "消した曲が戻った") }
    }

    func testStartsEmptyWithoutOldData() {
        let book = folder.open()
        XCTAssertEqual(book.songs, [])
        XCTAssertNil(book.notice)
        XCTAssertTrue(book.isReady)
        folder.rememberWithVersion02([old("A")])
        XCTAssertEqual(folder.open().songs, [], "移し終わったことになっていない")
    }

    func testMovesEmptyList() throws {
        folder.rememberWithVersion02([])
        XCTAssertEqual(try String(contentsOf: folder.old, encoding: .utf8), "[]")
        let book = folder.open()
        XCTAssertEqual(book.songs, [])
        XCTAssertNil(book.notice)
        XCTAssertTrue(folder.has(folder.list), "新しい一覧ができていない")
        book.remember(song("A"))
        book.save()
        XCTAssertEqual(folder.open().songs.map(\.id), ["youtube:A"])
    }

    /// 読めない曲があっても、ほかの曲は移す。何曲読めなかったかを、「閉じる」を押すまで知らせる
    func testMovesReadableSongsAndTellsCount() throws {
        func changed(_ item: String, to value: Any?) -> (Any) -> Any {
            { song in
                var song = song as? [String: Any] ?? [:]
                song[item] = value
                return song
            }
        }
        let damages: [(String, (Any) -> Any)] = [
            ("キーがない", changed("key", to: nil)), ("曲名がない", changed("title", to: nil)), ("日時が文字", changed("lastUsed", to: "きのう")),
            ("知らない場所", changed("source", to: ["radio": ["id": "A"]])), ("曲が空っぽ", { _ in NSNull() }), ("曲が文字", { _ in "曲" }),
        ]
        for (name, damage) in damages {
            let folder = try BookFolder()
            defer { folder.remove() }
            folder.rememberWithVersion02((0..<12).map { old("\($0)", usedAt: -Double($0)) })
            try folder.changeOld { $0[4] = damage($0[4]) }
            let rest = (0..<12).filter { $0 != 4 }.map { "youtube:\($0)" }
            for _ in 0..<2 {
                let book = folder.open()
                XCTAssertEqual(book.songs.map(\.id), rest, name)
                XCTAssertEqual(book.notice, .movedSome(moved: 11, unread: 1), name)
            }
            let book = folder.open()
            book.closeNotice()
            XCTAssertNil(book.notice, name)
            XCTAssertNil(folder.open().notice, "\(name): 閉じたのに、また知らせている")
            XCTAssertEqual(folder.open().songs.map(\.id), rest, name)
        }
    }

    func testAsksWhenNoSongIsReadable() throws {
        folder.rememberWithVersion02([old("A"), old("B"), old("C")])
        try folder.changeOld { $0 = $0.map { _ in ["id": "?"] } }
        let before = try Data(contentsOf: folder.old)
        for _ in 0..<2 { try checkAsks(folder) }

        let book = folder.open()
        book.startOver(fromOld: false)
        XCTAssertNil(book.notice)
        XCTAssertTrue(book.isReady)
        book.remember(song("D"))
        book.save()
        let next = folder.open()
        XCTAssertNil(next.notice, "選んだのに、また聞いている")
        XCTAssertEqual(next.songs.map(\.id), ["youtube:D"])
        XCTAssertEqual(try Data(contentsOf: folder.old), before, "0.2 のデータが変わった")
    }

    func testAsksWhenOldFileIsBroken() throws {
        folder.rememberWithVersion02([old("A"), old("B")])
        let whole = try Data(contentsOf: folder.old)
        for broken in [Data("こわれた中身".utf8), Data(), Data(#"{"songs":[]}"#.utf8), whole.prefix(whole.count / 2)] {
            let folder = try BookFolder()
            defer { folder.remove() }
            try broken.write(to: folder.old)
            let book = try checkAsks(folder)
            XCTAssertEqual(try Data(contentsOf: folder.old), broken, "0.2 のデータが変わった")
            try whole.write(to: folder.old)
            book.retry()
            XCTAssertNil(book.notice)
            XCTAssertEqual(Set(book.songs.map(\.id)), ["youtube:A", "youtube:B"], "読めるようになったのに、移していない")
        }
    }

    /// 0.2 のデータを読めないときは、何も書かず、何も覚えずに、本人に聞く
    @discardableResult
    private func checkAsks(_ folder: BookFolder, line: UInt = #line) throws -> SongBook {
        let book = folder.open()
        XCTAssertEqual(book.notice, .oldUnreadable, line: line)
        XCTAssertFalse(book.isReady, line: line)
        book.remember(song("X"))
        book.setFavorite(true, for: song("Y"))
        book.save()
        XCTAssertEqual(book.songs, [], "選ぶ前に覚えている", line: line)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.url.path), ["songbook.json"], "選ぶ前に、何かを書いている", line: line)
        return book
    }

    func testKeepsWorkingWhenItCannotSave() throws {
        folder.rememberWithVersion02([old("A")])
        try folder.letWrite(false)
        for _ in 0..<2 {
            let book = folder.open()
            XCTAssertEqual(book.songs.map(\.id), ["youtube:A"], "保存できないと、移した曲を使えない")
            XCTAssertEqual(book.notice, .notSaved)
        }
        let book = folder.open()
        book.remember(song("B"))
        book.save()
        XCTAssertEqual(book.songs.map(\.id), ["youtube:B", "youtube:A"])
        XCTAssertEqual(book.notice, .notSaved)
        try folder.letWrite(true)
        book.remember(song("C"))
        book.save()
        XCTAssertNil(book.notice, "保存できたのに、知らせが残っている")
        XCTAssertEqual(folder.open().songs.map(\.id), ["youtube:C", "youtube:B", "youtube:A"])
    }

    func testStartsOverAfterInterruption() throws {
        folder.rememberWithVersion02([old("A"), old("B")])
        let other = try BookFolder()
        defer { other.remove() }
        other.rememberWithVersion02([old("C")])
        _ = other.open()
        let written = try Data(contentsOf: other.list)
        for unfinished in [written, written.prefix(written.count / 2), Data()] {  // 書き終わる前に、いろいろな所で止まった
            try? FileManager.default.removeItem(at: folder.new)
            try FileManager.default.createDirectory(at: folder.new, withIntermediateDirectories: true)
            try unfinished.write(to: folder.unfinished)
            let book = folder.open()
            XCTAssertNil(book.notice)
            XCTAssertEqual(Set(book.songs.map(\.id)), ["youtube:A", "youtube:B"])
            XCTAssertFalse(folder.has(folder.unfinished), "書きかけが残っている")
            XCTAssertEqual(folder.open().songs, book.songs)
        }
    }

    /// いま読めないだけ(iPhone を起動した直後など)なら、壊れたとみなさず、読めるのを待つ
    func testWaitsWhenItCannotReadYet() async throws {
        for isMoved in [false, true] {
            let name = isMoved ? "新しい一覧" : "0.2 のデータ"
            func lockedFolder() throws -> (BookFolder, URL) {
                let folder = try BookFolder(), place = isMoved ? folder.list : folder.old
                folder.rememberWithVersion02([old("A")])
                if isMoved { _ = folder.open() }
                try folder.letRead(false, place)
                return (folder, place)
            }
            // すぐに読めるようになれば、自分で読む
            let (folder, place) = try lockedFolder()
            defer { folder.remove() }
            let book = folder.open()
            XCTAssertFalse(book.isReady, name)
            XCTAssertNil(book.notice, "\(name): 読み直しているうちから知らせている")
            book.remember(song("A", key: 9))
            book.save()
            try folder.letRead(true, place)
            try await wait("\(name)を読まない", seconds: 5) { book.isReady }
            XCTAssertEqual(book.songs.map(\.key), [KeyChange(1)], name)
            XCTAssertNil(book.notice, name)

            // ずっと読めなければ、「もう一度」を出す
            let (longer, stillLocked) = try lockedFolder()
            defer { longer.remove() }
            let waiting = longer.open()
            try await wait("\(name)を読めないと知らせない", seconds: 10) { waiting.notice != nil }
            XCTAssertEqual(waiting.notice, .notReadableYet, name)
            waiting.retry()
            XCTAssertEqual(waiting.notice, .notReadableYet, name)
            XCTAssertFalse(waiting.isReady, name)
            try longer.letRead(true, stillLocked)
            waiting.retry()
            XCTAssertNil(waiting.notice, name)
            XCTAssertEqual(waiting.songs.map(\.key), [KeyChange(1)], name)
        }
    }
}
