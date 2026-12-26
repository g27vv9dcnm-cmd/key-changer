import XCTest
@testable import KeyChanger

final class YouTubeLinkTests: XCTestCase {
    private let expected = "https://m.youtube.com/watch?v=abcDEF_-123"

    func testAcceptsEveryKindOfVideoLink() {
        for text in [
            "https://www.youtube.com/watch?v=abcDEF_-123", "https://youtu.be/abcDEF_-123?si=xyz",
            "https://m.youtube.com/watch?app=desktop&v=abcDEF_-123&t=30s", "https://music.youtube.com/watch?v=abcDEF_-123",
            "https://youtube.com/shorts/abcDEF_-123?feature=share", "https://www.youtube.com/live/abcDEF_-123",
            "youtu.be/abcDEF_-123", "  https://youtu.be/abcDEF_-123\n", "この曲いいよ https://youtu.be/abcDEF_-123 聴いて",
        ] {
            XCTAssertEqual(YouTubeLink.page(from: text)?.absoluteString, expected, text)
        }
    }

    func testFindsVideoOfPage() {
        XCTAssertEqual(YouTubeLink.videoID(of: URL(string: "https://m.youtube.com/watch?v=abcDEF_-123&pp=xyz")!), "abcDEF_-123")
        XCTAssertNil(YouTubeLink.videoID(of: YouTubeLink.home))
        XCTAssertNil(YouTubeLink.videoID(of: URL(string: "https://consent.youtube.com/m?continue=https://m.youtube.com/watch?v=abcDEF_-123")!))
    }

    func testRejectsOtherText() {
        for text in ["", "こんにちは", "https://example.com/watch?v=abcDEF_-123", "https://youtube.com.example.com/watch?v=abcDEF_-123",
                     "https://www.youtube.com/", "https://youtu.be/short", "javascript:alert(1)", "https://www.youtube.com/watch?v=abc\"DEF_123"] {
            XCTAssertNil(YouTubeLink.page(from: text), text)
        }
    }

    func testOnlyYouTubeOpensInsideTheApp() {
        XCTAssertTrue(YouTubeLink.isAllowed(YouTubeLink.home))
        XCTAssertTrue(YouTubeLink.isAllowed(URL(string: "https://consent.youtube.com/m?x=1")!))
        for text in ["http://m.youtube.com/", "https://example.com/", "https://evilyoutube.com/", "youtube://watch"] {
            XCTAssertFalse(YouTubeLink.isAllowed(URL(string: text)!), text)
        }
    }
}
