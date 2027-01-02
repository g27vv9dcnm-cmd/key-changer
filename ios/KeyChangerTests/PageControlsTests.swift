import XCTest
@testable import KeyChanger

/// ページの中の動画を、アプリから再生・移動・速さ変更できるかを、機械で作った音で確かめる
@MainActor
final class PageControlsTests: XCTestCase {
    private struct Result: Decodable {
        struct Ad: Decodable { let time, rate: Double; let hidesTime: Bool }
        struct End: Decodable { let ended: Int; let isStopped: Bool }
        struct Speeds: Decodable, Equatable {
            let rate, normal: Double, keepsPitch: Bool
            init(_ rate: Double, _ normal: Double, _ keepsPitch: Bool) {
                self.rate = rate
                self.normal = normal
                self.keepsPitch = keepsPitch
            }
            init(from decoder: Decoder) throws {
                var list = try decoder.unkeyedContainer()
                self.init(try list.decode(Double.self), try list.decode(Double.self), try list.decode(Bool.self))
            }
        }
        struct Wish: Decodable { let early, found, later, canceled: Int; let isPlaying: Bool }
        struct Halted: Decodable {
            struct Seen: Decodable { let plays: Int; let isPlaying: Bool }
            let alone, byPage: Seen
        }
        struct Revived: Decodable {
            struct Seen: Decodable { let loads: Int; let time, at: Double; let isPlaying: Bool }
            let before, after, late: Seen
        }
        struct Slide: Decodable { let sets: Int; let took: Double; let end, back: Speeds }
        let skips: [Double]
        let playing, pausedAgain: Bool
        let time, pageSpeed, afterAd: Double
        let speed, speedKept, speedBack: Speeds
        let ad: Ad
        let end: End
        let slide: Slide
        let wish: Wish
        let halted: Halted
        let revived: Revived
        let cutForSure: Revived.Seen
    }

    func testControlsVideoInPage() async throws {
        let page = try TestPage()
        defer { page.view.removeFromSuperview() }
        try await page.load(TestPage.strict)
        let result: Result = try await page.measure("page-controls-check", arguments: ["tone": TestPage.tone()], in: PageScript.apart)

        XCTAssertEqual(result.wish.early, 0)
        XCTAssertEqual(result.wish.found, 1, "中身が見つかった時に、1 回だけ鳴らすはず")
        XCTAssertTrue(result.wish.isPlaying)
        XCTAssertEqual(result.wish.later, 1, "ページが止めたのに、また鳴らした")
        XCTAssertEqual(result.wish.canceled, 0, "「止める」を頼んだのに、中身が見つかった時に鳴らした")
        for (time, expected) in zip(result.skips, [8, 12, 0.0]) { XCTAssertEqual(time, expected, accuracy: 0.05, "5 秒の移動") }
        XCTAssertTrue(result.playing)
        XCTAssertTrue(result.pausedAgain)
        XCTAssertEqual(result.time, 0, accuracy: 0.01)
        XCTAssertEqual(result.pageSpeed, 1, "サイトの速さが 1.25 倍だと、100%なのに 1.25 倍で鳴る")
        XCTAssertEqual(result.speed, .init(0.7, 0.7, true))
        XCTAssertEqual(result.speedKept, .init(0.7, 0.7, true), "ページに速さを戻された")
        XCTAssertEqual(result.speedBack, .init(1, 1, true))
        XCTAssertLessThanOrEqual(Double(result.slide.sets), result.slide.took / 400 + 2, "指で動かしている間、動画の速さを細かく変えすぎている(iPhone では、動画の時計が止まって見える)")
        XCTAssertEqual(result.slide.end, .init(1.5, 1.5, true), "指を離したときの速さにならない")
        XCTAssertEqual(result.slide.back, .init(1, 1, true))

        XCTAssertGreaterThan(result.ad.time, 6, "広告の間に、位置を動かした")
        XCTAssertLessThan(result.ad.time, 9, "広告を飛ばした")
        XCTAssertEqual(result.ad.rate, 1)
        XCTAssertTrue(result.ad.hidesTime, "広告の位置を、曲の位置として渡している")
        XCTAssertTrue(result.halted.alone.isPlaying, "再生を押したすぐあとに、iPhone がひとりでに止めると、鳴らないままになる")
        XCTAssertTrue((2...4).contains(result.halted.alone.plays), "止まるたびに頼み直すのは、3 回まで(\(result.halted.alone.plays) 回)")
        XCTAssertFalse(result.halted.byPage.isPlaying, "ページが自分で止めたのに、また鳴らした")
        XCTAssertEqual(result.halted.byPage.plays, 1, "ページが自分で止めたのに、また鳴らした")
        for (when, seen) in [("頼む前", result.revived.before), ("鳴り始めたすぐあと", result.revived.after), ("もう一度頼んだあと", result.revived.late), ("印が出ないまま", result.cutForSure)] {
            XCTAssertEqual(seen.time, 6, accuracy: 0.05, "\(when)に読み込みを切られた動画の位置を、0 と取り違えている")
            XCTAssertEqual(seen.loads, 1, "\(when)に読み込みを切られた動画を、1 回だけ読み直すはず")
            XCTAssertTrue(seen.isPlaying, "\(when)に読み込みを切られた動画が、鳴らない")
            XCTAssertGreaterThan(seen.at, 6, "\(when)に読み込みを切られた動画が、続きからではなく、頭から鳴った")
        }

        XCTAssertEqual(result.afterAd, 0.7, "広告のあと、選んだ速さに戻らない")
        XCTAssertEqual(result.end.ended, 1, "曲の終わりまで来たのに、終わらない")
        XCTAssertTrue(result.end.isStopped, "曲の終わりで、止まらない")
        XCTAssertEqual(page.playings.last?.isPlaying, false)
        XCTAssertTrue(page.playings.contains { $0.isPlaying && $0.song > 0 }, "音の出る再生が始まったのに、曲として数えていない")
    }
}
