import XCTest
@testable import KeyChanger

final class SpeedTests: XCTestCase {
    func testSliderCenterIsOriginalSpeed() {
        XCTAssertEqual(Speed(position: 0).percent, 100)
        XCTAssertEqual(Speed(position: -1).percent, 50)
        XCTAssertEqual(Speed(position: 1).percent, 200)
        XCTAssertEqual(Speed(percent: 50).position, -1)
        XCTAssertEqual(Speed(percent: 200).position, 1)
    }

    func testEveryPercentComesBackFromSlider() {
        for percent in Speed.range {
            let speed = Speed(percent: percent)
            XCTAssertEqual(Speed(position: speed.position), speed)
        }
    }

    func testStaysWithinRange() throws {
        XCTAssertEqual(Speed(percent: 10).percent, 50)
        XCTAssertEqual(Speed(percent: 900).percent, 200)
        XCTAssertEqual(Speed(position: 3).percent, 200)
        XCTAssertEqual(Speed(position: .nan).percent, 100)
        XCTAssertEqual(try JSONDecoder().decode([Speed].self, from: Data("[85, 900]".utf8)).map(\.percent), [85, 200])
    }

    func testRateAndLabel() {
        XCTAssertEqual(Speed(percent: 85).rate, 0.85)
        XCTAssertEqual(Speed(percent: 85).label, "85%")
    }
}
