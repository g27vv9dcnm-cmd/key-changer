import XCTest
@testable import KeyChanger

/// 上の欄に入れた文字から、開くページを正しく決められるか
final class AddressTests: XCTestCase {
    private func address(_ text: String) -> String? { Address.url(from: text)?.absoluteString }

    func testOpensAddresses() {
        for (text, expected) in [
            "https://example.com/song?id=1#a": "https://example.com/song?id=1#a",
            "http://example.com/": "http://example.com/",
            "  example.com/song \n": "https://example.com/song",
            "www.example.co.jp": "https://www.example.co.jp",
            "この曲いいよ https://example.com/a 聴いて": "https://example.com/a",
            "「https://example.com/a」": "https://example.com/a",
            "(https://example.com/a)": "https://example.com/a",
            "https://example.com/Song_(2020)": "https://example.com/Song_(2020)",
            "https://youtu.be/abcDEF_-123?si=xyz": "https://m.youtube.com/watch?v=abcDEF_-123",
            "youtube.com": "https://youtube.com",
        ] {
            XCTAssertEqual(address(text), expected, text)
        }
    }

    /// URL でない言葉は、YouTube の中で探す
    func testSearchesOtherWords() {
        for (text, expected) in [
            "Mr.Children": "Mr.Children", "いい曲 ピアノ": "%E3%81%84%E3%81%84%E6%9B%B2%20%E3%83%94%E3%82%A2%E3%83%8E",
            "C++ & D": "C%2B%2B%20%26%20D", "javascript:alert(1)": "javascript:alert(1)", "3.14": "3.14",
        ] {
            XCTAssertEqual(address(text), "https://m.youtube.com/results?search_query=" + expected, text)
        }
    }

    func testIgnoresEmptyText() {
        XCTAssertNil(address(""))
        XCTAssertNil(address(" \n"))
    }

    func testShowsReadableAddress() {
        XCTAssertEqual(Address.label(of: nil), "")
        XCTAssertEqual(Address.label(of: URL(string: "about:blank")), "")
        XCTAssertEqual(Address.label(of: URL(string: "https://example.com/%E6%9B%B2")), "https://example.com/曲")
    }
}
