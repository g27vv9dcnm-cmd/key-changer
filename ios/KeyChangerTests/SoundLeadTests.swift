import XCTest
@testable import KeyChanger

final class SoundLeadTests: XCTestCase {
    func testMovesByStepsInsideRange() {
        var lead = SoundLead()
        for _ in 0..<3 { lead = lead.moved(1) }
        XCTAssertEqual(lead, SoundLead(0.15))
        for _ in 0..<30 { lead = lead.moved(1) }
        XCTAssertEqual(lead.seconds, 0.5)
        for _ in 0..<30 { lead = lead.moved(-1) }
        XCTAssertEqual(lead.seconds, -0.5)
        for _ in 0..<10 { lead = lead.moved(1) }
        XCTAssertEqual(lead, SoundLead(), "往復すると、小さな誤差が残る")
        XCTAssertEqual(SoundLead(.nan), SoundLead())
    }

    func testTellsWhatItDoes() {
        XCTAssertEqual(SoundLead().label, "直していません")
        XCTAssertEqual(SoundLead(0.1).label, "音を0.10秒早くしています")
        XCTAssertEqual(SoundLead(-0.25).label, "音を0.25秒遅くしています")
    }
}
