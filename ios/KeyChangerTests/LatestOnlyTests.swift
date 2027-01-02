import XCTest
@testable import KeyChanger

@MainActor
final class LatestOnlyTests: XCTestCase {
    /// 前の用事が終わるのを待ち、間にたまったものは飛ばして、いちばん新しいものを行う
    func testSkipsOldWork() async throws {
        let sender = LatestOnly()
        var done: [Int] = []
        for i in 1...5 {
            sender.run {
                try? await Task.sleep(for: .milliseconds(50))
                done.append(i)
            }
            if i == 1 { try await Task.sleep(for: .milliseconds(10)) }
        }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(done, [1, 5])
        sender.run { done.append(6) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(done, [1, 5, 6])
    }
}
