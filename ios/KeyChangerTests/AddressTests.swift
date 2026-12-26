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

    func testSearchesOtherWords() {
        for (text, expected) in [
            "Mr.Children": "Mr.Children", "いい曲 ピアノ": "%E3%81%84%E3%81%84%E6%9B%B2%20%E3%83%94%E3%82%A2%E3%83%8E",
            "C++ & D": "C%2B%2B%20%26%20D", "javascript:alert(1)": "javascript:alert(1)", "3.14": "3.14",
        ] {
            XCTAssertEqual(address(text), "https://www.google.com/search?q=" + expected, text)
        }
    }

    func testSearchesLyricsByTitle() {
        XCTAssertEqual(Address.lyrics(for: "Song & C++")?.absoluteString,
                       "https://www.google.com/search?q=Song%20%26%20C%2B%2B%20%E6%AD%8C%E8%A9%9E")
        XCTAssertEqual(Address.lyrics(for: "https://example.com/曲")?.host(), "www.google.com", "題名の中の URL を開いてしまう")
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

    /// 覚えるページの場所に、ログインの印や合言葉が混ざらないこと。曲を開くのに要る部分は残す
    func testRemovesSecretsBeforeRemembering() throws {
        for (text, expected) in [
            "https://example.com/song?id=1&page=2#part": "https://example.com/song?id=1&page=2#part",
            "https://example.com/song?q=%E6%9B%B2+a%26b": "https://example.com/song?q=%E6%9B%B2+a%26b",
            "https://example.com/song?author=abc": "https://example.com/song?author=abc",
            "https://example.com/item?code=12345": "https://example.com/item?code=12345",
            "https://name:pass@example.com/song": "https://example.com/song",
            "https://example.com/song?id=1&access_token=abc": "https://example.com/song?id=1",
            "https://example.com/song?token=abc": "https://example.com/song",
            "https://example.com/a.mp3?X-Amz-Signature=abc&X-Amz-Credential=me&X-Amz-Date=2026": "https://example.com/a.mp3?X-Amz-Date=2026",
            "https://example.com/?PHPSESSID=abc&id=1": "https://example.com/?id=1",
            "https://example.com/back?code=abc&state=xyz&id=1": "https://example.com/back?id=1",
            "https://example.com/song?id=1&api%5Fkey=abc": "https://example.com/song?id=1",
            "https://example.com/song#access_token=abc&expires_in=1": "https://example.com/song",
            "https://example.com/#/song/1": "https://example.com/#/song/1",
        ] {
            let url = try XCTUnwrap(URL(string: text))
            XCTAssertEqual(Address.withoutSecrets(url).absoluteString, expected, text)
        }
    }
}
