import XCTest
@testable import KeyChanger

/// 音の効果(キーと速さのほかの変え方)の、選び方と覚え方
@MainActor
final class SoundEffectsTests: XCTestCase {
    /// いっしょに変えるときは、テープを速く回したときと同じ組み合わせだけになる
    func testSpeedAndKeyMoveTogether() {
        let player = SongPlayer()
        player.link(true)
        XCTAssertEqual(player.key, KeyChange(0))
        XCTAssertEqual(player.speed, Speed(percent: 100))
        for (key, percent) in [(12.0, 200), (-12, 50), (7, 150), (1, 106)] {
            player.choose(KeyChange(key))
            XCTAssertEqual(player.speed, Speed(percent: percent))
            XCTAssertEqual(player.key.semitones, 12 * log2(Double(percent) / 100), accuracy: 1e-9)
            XCTAssertEqual(player.key.label, KeyChange(key).label)
        }
        player.choose(Speed(percent: 84))
        XCTAssertEqual(player.key.semitones, -3.0, accuracy: 0.05)
        player.link(false)
        XCTAssertEqual(player.speed, Speed(percent: 84), "やめても、いまの速さと高さのまま")
        XCTAssertEqual(player.key, KeyChange(-3))
        player.choose(KeyChange(2))
        XCTAssertEqual(player.speed, Speed(percent: 84), "やめたあとは、別々に動く")
    }

    /// 半音のボタンや微調整を続けて押しても、途中で止まらず、端まで行ける
    func testLinkedButtonsReachBothEnds() {
        let player = SongPlayer()
        player.link(true)
        for direction in [1.0, -1, 1] {
            for _ in 0..<32 { player.stepKey(direction) }
            XCTAssertEqual(player.key, KeyChange(12 * direction))
            var last = player.speed
            for _ in 0..<200 {
                player.fineTune(-direction)
                if player.speed.percent == (direction > 0 ? 50 : 200) { break }
                XCTAssertNotEqual(player.speed, last, "微調整が \(last.label) で止まる")
                last = player.speed
            }
            XCTAssertEqual(player.key, KeyChange(-12 * direction))
            for _ in 0..<32 { player.stepKey(direction) }
            XCTAssertEqual(player.key, KeyChange(12 * direction), "端から端まで行けない")
        }
    }

    /// つなげたとき、先に選んであったほうに合わせる
    func testLinkingFollowsWhatWasChosen() {
        let slow = SongPlayer(), low = SongPlayer()
        slow.speed = Speed(percent: 80)
        slow.key = KeyChange(5)
        slow.link(true)
        XCTAssertEqual(slow.speed, Speed(percent: 80))
        XCTAssertEqual(slow.key.label, "−3.9")
        low.key = KeyChange(-2)
        low.link(true)
        XCTAssertEqual(low.speed, Speed(percent: 89))
        XCTAssertEqual(low.key.label, "−2")
    }

    /// 曲ごとに覚え、次の曲には引きずらない
    func testEachSongKeepsItsOwnEffects() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/songbook.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let book = SongBook(file: file), page = BrowserPage(book: book)
        page.show(.youTube(id: "AAAAAAAAAAA"))
        page.link(true)
        page.choose(Speed(percent: 120))
        page.show(.youTube(id: "BBBBBBBBBBB"))
        XCTAssertTrue(page.effects.isOff, "前の曲の効果が残っている")
        XCTAssertEqual(page.key, KeyChange(0))
        book.save()
        let next = BrowserPage(book: SongBook(file: file))
        next.show(.youTube(id: "AAAAAAAAAAA"))
        XCTAssertTrue(next.effects.isLinked)
        XCTAssertEqual(next.speed, Speed(percent: 120))
        XCTAssertEqual(next.key.semitones, 12 * log2(1.2), accuracy: 1e-9)
    }

    /// 知らない項目や足りない項目があっても読める(前の版や、あとの版が書いた一覧)
    func testReadsOtherVersions() throws {
        XCTAssertEqual(try JSONDecoder().decode(SoundEffects.self, from: Data("{}".utf8)), SoundEffects())
        XCTAssertTrue(try JSONDecoder().decode(SoundEffects.self, from: Data(#"{"isLinked":true,"later":[1]}"#.utf8)).isLinked)
        var all = SoundEffects()
        all.isLinked = true
        XCTAssertEqual(try JSONDecoder().decode(SoundEffects.self, from: JSONEncoder().encode(all)), all)
    }

    func testWritesEffectsForPage() {
        var effects = SoundEffects()
        XCTAssertEqual(effects.script, "{ isLinked: false }")
        effects.isLinked = true
        XCTAssertEqual(effects.script, "{ isLinked: true }")
    }
}
