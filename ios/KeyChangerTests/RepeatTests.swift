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
}
