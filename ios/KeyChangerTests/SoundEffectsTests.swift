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

    /// 1 つの点: 横が速さ、縦がキー。触れただけでは飛ばず、指を動かした分だけ動く
    func testPointMovesSpeedAndKey() {
        let player = SongPlayer(), size = CGSize(width: 200, height: 100)
        XCTAssertEqual(player.point, SoundPoint(x: 0, y: 0))
        XCTAssertEqual(player.point.moved(by: .zero, half: size, isLinked: false), player.point)

        player.move(to: player.point.moved(by: CGSize(width: 100, height: -25), half: size, isLinked: false))
        XCTAssertEqual(player.speed, Speed(percent: 141), "右へ動かすと速くなる")
        XCTAssertEqual(player.key, KeyChange(3), "上へ動かすと高くなる")

        player.move(to: player.point.moved(by: CGSize(width: -900, height: 900), half: size, isLinked: false))
        XCTAssertEqual(player.speed, Speed(percent: 50), "端より先へは行かない")
        XCTAssertEqual(player.key, KeyChange(-12))

        let nearCenter = SoundPoint(x: 0.5, y: -0.5).moved(by: CGSize(width: -98, height: -51), half: size, isLinked: false)
        XCTAssertEqual(nearCenter, SoundPoint(x: 0, y: 0), "まん中の近くでは、元の速さと高さに止まりやすい")
    }

    /// いっしょに変えるときは、斜めの線の上だけを動く
    func testLinkedPointStaysOnLine() {
        let player = SongPlayer(), size = CGSize(width: 200, height: 100)
        player.link(true)
        for distance in [CGSize(width: 100, height: -50), CGSize(width: -120, height: 0), CGSize(width: 0, height: 70)] {
            let before = player.point
            player.move(to: before.moved(by: distance, half: size, isLinked: true))
            XCTAssertNotEqual(player.point, before)
            XCTAssertEqual(player.point.x, player.point.y, accuracy: 1e-9)
            XCTAssertEqual(player.key, player.speed.tapeKey)
        }
    }

    /// 音の荒れやすさ: 高さをどれだけ作り直すかで決まる。速さを変えたときに打ち消す分も数える
    func testShowsHowRoughSoundGets() {
        let player = SongPlayer()
        let cases: [(key: Double, percent: Int, Roughness)] = [
            (0, 100, .low), (5, 100, .low), (-5, 100, .low), (5.5, 100, .middle), (12, 100, .middle), (-12, 100, .middle),
            (0, 80, .low), (0, 50, .middle), (0, 200, .middle), (3, 80, .middle), (-4, 80, .low), (12, 50, .high), (-6, 160, .high),
        ]
        for (key, percent, expected) in cases {
            player.key = KeyChange(key)
            player.speed = Speed(percent: percent)
            XCTAssertEqual(player.roughness, expected, "キー \(key)、速さ \(percent)%")
        }
        player.link(true)
        XCTAssertEqual(player.roughness, .low, "いっしょに変えるときは、作り直さないので荒れない")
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

    /// 曲の途中で変える所: いつも時刻の順に並び、同じ所には 2 つ作らず、数にも限りがある
    func testTurnsStayInOrder() {
        var effects = SoundEffects()
        XCTAssertEqual(effects.turn(at: 100), 0)
        effects.addTurn(at: 60)
        effects.addTurn(at: 20)
        effects.addTurn(at: 60.3)
        XCTAssertEqual(effects.turns, [KeyTurn(time: 20, semitones: 1), KeyTurn(time: 60, semitones: 1)])
        effects.turns[1].semitones = -2
        XCTAssertEqual([0, 19.9, 20, 59, 60, 600].map { effects.turn(at: $0) }, [0, 0, 1, 1, -2, -2])

        effects.moveTurn(1, by: -0.2)
        XCTAssertEqual(effects.turns[1].time, 59.8, accuracy: 1e-9)
        effects.moveTurn(1, by: -50)
        XCTAssertEqual(effects.turns.map(\.semitones), [1, -2], "前の変わり目を追い越さない")
        XCTAssertGreaterThan(effects.turns[1].time, effects.turns[0].time)
        effects.moveTurn(0, by: -50)
        XCTAssertEqual(effects.turns[0].time, 0, "曲の頭より前には行かない")

        effects.raiseTurn(1, by: 20)
        XCTAssertEqual(effects.turns[1].semitones, 12)
        effects.removeTurn(1)
        XCTAssertEqual(effects.turns.count, 1)
        for index in [-1, 1, 9] {  // 消えたばかりの行のボタンが押されても、落ちない
            effects.removeTurn(index)
            effects.moveTurn(index, by: 1)
            effects.raiseTurn(index, by: 1)
        }
        XCTAssertEqual(effects.turns, [KeyTurn(time: 0, semitones: 1)])

        for minute in 2..<40 { effects.addTurn(at: Double(minute) * 60) }
        XCTAssertEqual(effects.turns.count, SoundEffects.mostTurns)
        XCTAssertFalse(effects.isOff)
    }

    /// 途中で大きく変わる曲は、いちばん荒れやすい所で知らせる
    func testRoughnessCountsTurns() {
        let player = SongPlayer()
        player.effects.turns = [KeyTurn(time: 5, semitones: 4), KeyTurn(time: 9, semitones: -7)]
        XCTAssertEqual(player.roughness, .middle)
        player.key = KeyChange(7)
        XCTAssertEqual(player.roughness, .middle)
        player.key = KeyChange(0)
        player.effects.turns = [KeyTurn(time: 5, semitones: 4)]
        XCTAssertEqual(player.roughness, .low)
    }

    /// 知らない項目や足りない項目があっても読める(前の版や、あとの版が書いた一覧)
    func testReadsOtherVersions() throws {
        XCTAssertEqual(try JSONDecoder().decode(SoundEffects.self, from: Data("{}".utf8)), SoundEffects())
        XCTAssertTrue(try JSONDecoder().decode(SoundEffects.self, from: Data(#"{"isLinked":true,"later":[1]}"#.utf8)).isLinked)
        let broken = try JSONDecoder().decode(SoundEffects.self, from: Data(#"{"bass":2,"turns":[{"time":"x"}]}"#.utf8))
        XCTAssertEqual(broken.turns, [])
        XCTAssertEqual(broken.bass, .middle)
        let unknown = try JSONDecoder().decode(SoundEffects.self, from: Data(#"{"isLinked":true,"bass":"strange","echo":9}"#.utf8))
        XCTAssertEqual(unknown.bass, .off, "知らない強さは、切ったことにする")
        XCTAssertFalse(unknown.keepsVoice, "書いてなければ、使わない")
        XCTAssertTrue(unknown.isLinked, "ほかの項目まで捨てている")
        let strange = try JSONDecoder().decode(SoundEffects.self, from: Data(#"{"isLinked":"x","keepsVoice":1,"quietVoice":2}"#.utf8))
        XCTAssertFalse(strange.isLinked)
        XCTAssertEqual(strange.quietVoice, .middle)
        var all = SoundEffects()
        all.isLinked = true
        all.keepsVoice = true
        all.quietVoice = .middle
        all.bass = .high
        all.echo = .low
        all.addTurn(at: 12.5)
        XCTAssertEqual(try JSONDecoder().decode(SoundEffects.self, from: JSONEncoder().encode(all)), all)
    }

    func testWritesEffectsForPage() {
        var effects = SoundEffects()
        XCTAssertEqual(effects.script, "{ isLinked: false, keepsVoice: false, center: 0.0, bass: 0.0, echo: 0.0, turns: [] }")
        effects.isLinked = true
        effects.keepsVoice = true
        effects.quietVoice = .high
        effects.bass = .middle
        effects.echo = .high
        effects.turns = [KeyTurn(time: 65.25, semitones: 1), KeyTurn(time: 90, semitones: -2)]
        XCTAssertEqual(effects.script, "{ isLinked: true, keepsVoice: true, center: 1.0, bass: 5.5, echo: 0.5, turns: [{ from: 65.25, by: 1 }, { from: 90.0, by: -2 }] }")
    }
}
