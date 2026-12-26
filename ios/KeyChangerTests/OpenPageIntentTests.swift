import WebKit
import XCTest
@testable import KeyChanger

/// 「共有」から「キー変更で開く」を選んだとき、アプリがそのページを開くか
@MainActor
final class OpenPageIntentTests: XCTestCase {
    /// ショートカットから渡された文の中の URL を、動いているアプリの画面で開く
    func testOpensPageInApp() async throws {
        var intent = OpenPageIntent()
        intent.address = "この曲いいよ https://media.test/empty?from=share"
        _ = try await intent.perform()
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        for _ in 0..<100 {
            if Self.pages(in: window).contains("https://media.test/empty?from=share") {
                XCTAssertNil(Inbox.shared.url, "開いたあとも残っていて、もう一度開いてしまう")
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTFail("アプリの画面で、ページが開かない: \(Self.pages(in: window))")
    }

    /// URL のない文は、勝手に検索せずに断る
    func testRefusesTextWithoutLink() async {
        var intent = OpenPageIntent()
        for text in ["いい曲", "", "javascript:alert(1)", "file:///etc/hosts"] {
            intent.address = text
            do {
                _ = try await intent.perform()
                XCTFail("開いてしまった: \(text)")
            } catch {
                XCTAssertTrue(error is OpenPageError, "\(text): \(error)")
            }
        }
        XCTAssertNil(Inbox.shared.url)
    }

    private static func pages(in view: UIView) -> [String] {
        ((view as? WKWebView)?.url.map { [$0.absoluteString] } ?? []) + view.subviews.flatMap { pages(in: $0) }
    }
}
