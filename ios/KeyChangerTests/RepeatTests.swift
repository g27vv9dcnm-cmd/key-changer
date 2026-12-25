import XCTest
@testable import KeyChanger

final class RepeatTests: XCTestCase {
    func testMakesPartOnlyWhenEndIsAfterStart() {
        XCTAssertEqual(Repeat.between(10, 20), .part(from: 10, to: 20))
        XCTAssertEqual(Repeat.between(10, 10.5), .part(from: 10, to: 10.5))
        XCTAssertNil(Repeat.between(10, 10.4), "短すぎる")
        XCTAssertNil(Repeat.between(10, 10))
        XCTAssertNil(Repeat.between(20, 10), "前後が逆")
        XCTAssertNil(Repeat.between(.nan, 10))
    }

    func testPicksPartWithTwoButtons() {
        var picker = RepeatPicker()
        XCTAssertEqual(picker.markStart(at: 10, current: .song), .song)
        XCTAssertEqual(picker.start, 10)
        XCTAssertNil(picker.markEnd(at: 9, current: .song), "始まりより前では決まらない")
        XCTAssertEqual(picker.start, 10, "押し間違えても、「ここから」は残す")
        XCTAssertEqual(picker.markEnd(at: 20, current: .song), .part(from: 10, to: 20))
        XCTAssertNil(picker.start)
    }

    func testAdjustsExistingPart() {
        var picker = RepeatPicker()
        let part = Repeat.part(from: 10, to: 20)
        XCTAssertEqual(picker.markStart(at: 12, current: part), .part(from: 12, to: 20))
        XCTAssertEqual(picker.markEnd(at: 18, current: part), .part(from: 10, to: 18))
        // 区間の終わりより後で「ここから」を押したら、新しい区間を選び始める
        XCTAssertEqual(picker.markStart(at: 25, current: part), .off)
        XCTAssertEqual(picker.markEnd(at: 30, current: .off), .part(from: 25, to: 30))
    }

    func testPartStartsAtBeginningWithoutStart() {
        var picker = RepeatPicker()
        XCTAssertEqual(picker.markEnd(at: 20, current: .off), .part(from: 0, to: 20))
    }
}
