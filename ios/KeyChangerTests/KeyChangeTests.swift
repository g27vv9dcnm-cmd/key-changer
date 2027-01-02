import XCTest
@testable import KeyChanger

final class KeyChangeTests: XCTestCase {
    func testKeyStaysWithinTwelveSemitones() {
        XCTAssertEqual(KeyChange(13).semitones, 12)
        XCTAssertEqual(KeyChange(-99).semitones, -12)
        XCTAssertEqual(KeyChange(3).cents, 300)
        XCTAssertEqual(KeyChange(-2.4).cents, -240)
        XCTAssertEqual(KeyChange(.nan).semitones, 0)
    }

    /// 指を離した高さのまま止まること。画面に出る値(0.1 刻み)と、鳴る高さは同じにする
    func testStopsBetweenSemitones() {
        for (released, stopped) in [(2.44, 2.4), (2.5, 2.5), (-2.46, -2.5), (-0.04, 0), (11.97, 12)] {
            XCTAssertEqual(KeyChange(released).rounded, KeyChange(stopped), "\(released)")
        }
    }

    /// 半音のボタンは、半音の間からでも、次の半音ぴったりに合うこと
    func testSemitoneButtonsLandOnSemitones() {
        for (now, up, down) in [(2.0, 3.0, 1.0), (2.4, 3, 2), (2.6, 3, 2), (-2.4, -2, -3), (0.1, 1, 0), (12, 12, 11), (-12, -11, -12)] {
            XCTAssertEqual(KeyChange(now).nextSemitone(1), KeyChange(up), "\(now) から上")
            XCTAssertEqual(KeyChange(now).nextSemitone(-1), KeyChange(down), "\(now) から下")
        }
    }

    /// 微調整は 0.1 ずつ。何度押しても、端数がたまらないこと
    func testFineTuning() {
        var key = KeyChange(0)
        for _ in 0..<3 { key = key.fineTuned(1) }
        XCTAssertEqual(key, KeyChange(0.3))
        for _ in 0..<7 { key = key.fineTuned(1) }
        XCTAssertEqual(key, KeyChange(1))
        XCTAssertEqual(KeyChange(-2).fineTuned(-1).label, "−2.1")
        XCTAssertEqual(KeyChange(12).fineTuned(1), KeyChange(12))
    }

    /// こわれた値を読んでも、範囲の外へ出ない
    func testReadsBackWithinRange() throws {
        XCTAssertEqual(try JSONDecoder().decode([KeyChange].self, from: Data("[-2.4, 99]".utf8)), [KeyChange(-2.4), KeyChange(12)])
        XCTAssertEqual(String(decoding: try JSONEncoder().encode([KeyChange(-2)]), as: UTF8.self), "[-2]")
    }

    func testLabels() {
        XCTAssertEqual(KeyChange(0).label, "原曲")
        XCTAssertEqual(KeyChange(3).label, "+3")
        XCTAssertEqual(KeyChange(-2).label, "−2")
        XCTAssertEqual(KeyChange(-2.4).label, "−2.4")
        XCTAssertEqual(KeyChange(10.96).label, "+11")
        XCTAssertEqual(KeyChange(-0.04).label, "原曲")
    }
}
