import SwiftUI
import XCTest
@testable import KeyChanger

@MainActor
final class ErrorCardTests: XCTestCase {
    /// 画面が狭くても、案内の文が「…」で切れないこと
    func testShowsWholeMessageEvenWhenSpaceIsTight() {
        let card = ErrorCard(message: "この動画の音は変えられませんでした。原曲キーに戻すか、別の動画で試してください。")
        let host = UIHostingController(rootView: card)
        let roomy = host.sizeThatFits(in: CGSize(width: 330, height: 1000)).height
        let tight = host.sizeThatFits(in: CGSize(width: 330, height: 60)).height
        XCTAssertGreaterThan(roomy, 60)
        XCTAssertEqual(tight, roomy, accuracy: 1)
    }
}
