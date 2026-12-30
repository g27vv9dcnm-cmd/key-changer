import SwiftUI
import XCTest
@testable import KeyChanger

/// マイキー帳のことを知らせる文とボタン
@MainActor
final class BookNoticeCardTests: XCTestCase {
    /// どの知らせも、狭い画面と大きな文字で、文やボタンが「…」で切れないこと
    func testShowsWholeMessages() {
        let notices: [(BookNotice, start: String, [BookNotice.Choice])] = [
            (.movedSome(moved: 11, unread: 1), "前の版で覚えた 12 曲のうち、11 曲を移しました。残りの 1 曲は読めませんでした。", [.close]),
            (.oldUnreadable, "前の版で覚えた曲を、読めませんでした。", [.retry, .startEmpty]),
            (.wentBack, "マイキー帳のデータが壊れていたので、前にアプリを開いたときの一覧に戻しました。", [.close]),
            (.unreadable(hasOld: true), "マイキー帳のデータが壊れていて、読めませんでした。", [.startFromOld, .startEmpty]),
            (.unreadable(hasOld: false), "マイキー帳のデータが壊れていて、読めませんでした。", [.startEmpty]),
            (.notSaved, "マイキー帳を保存できませんでした。", [.close]),
            (.notReadableYet, "いまは、マイキー帳を読めません。", [.retry]),
            (.newer, "マイキー帳のデータが、新しい版のアプリのものです。", [.close]),
        ]
        for (notice, start, choices) in notices {
            XCTAssertTrue(notice.message.hasPrefix(start), "\(notice) の文が違う: \(notice.message)")
            XCTAssertEqual(notice.choices, choices, "\(notice) のボタンが違う")
            var heights: [CGFloat] = []
            for size in [DynamicTypeSize.large, .accessibility5] {
                let host = UIHostingController(rootView: BookNoticeCard(notice: notice) { _ in }.dynamicTypeSize(size))
                let roomy = host.sizeThatFits(in: CGSize(width: 320, height: 5000)), tight = host.sizeThatFits(in: CGSize(width: 320, height: 60))
                XCTAssertEqual(tight.height, roomy.height, accuracy: 1, "\(notice) が、低い画面で切れる")
                XCTAssertLessThanOrEqual(roomy.width, 320, "\(notice) が、横にはみ出す")
                heights.append(roomy.height)
            }
            XCTAssertGreaterThan(heights[0], 80, "\(notice) に、文かボタンがない")
            XCTAssertGreaterThan(heights[1], heights[0] * 1.5, "\(notice) が、大きな文字で大きくならない")
        }
    }
}
