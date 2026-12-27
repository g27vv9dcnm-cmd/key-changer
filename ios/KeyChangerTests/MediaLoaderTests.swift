import XCTest
@testable import KeyChanger

/// ページの代わりに音のデータを取りに行く部品が、頼まれた所だけを、行ってよい所からだけ取ってくるか
@MainActor
final class MediaLoaderTests: XCTestCase {
    private var loader: MediaLoader!
    private let url = URL(string: "https://media.example.com/song.mp3")!

    override func setUp() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeServer.self]
        loader = MediaLoader(configuration: config)
        FakeServer.asked = nil
    }

    private func load(_ status: Int, _ body: Data, _ headers: [String: String]) async throws -> MediaLoader.Piece {
        FakeServer.answer = (status, body, headers.merging(["Content-Length": "\(body.count)"]) { old, _ in old })
        return try await loader.load(url, 10..<14, page: URL(string: "https://blog.example.com/a?b=1"), agent: "Sample/1")
    }

    private func refusal(_ status: Int, _ body: Data, _ headers: [String: String]) async -> String? {
        do {
            _ = try await load(status, body, headers)
            return nil
        } catch {
            return (error as? MediaLoader.Refused)?.reason ?? "\(error)"
        }
    }

    func testAsksOnlyForThePartItNeeds() async throws {
        let piece = try await load(206, Data("abcd".utf8), ["Content-Type": "audio/mpeg", "Content-Range": "bytes 10-13/90"])
        XCTAssertEqual(piece, .init(data: Data("abcd".utf8), from: 10, total: 90))
        let asked = try XCTUnwrap(FakeServer.asked)
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Range"), "bytes=10-13")
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Referer"), "https://blog.example.com/")
        XCTAssertEqual(asked.value(forHTTPHeaderField: "User-Agent"), "Sample/1")
    }

    /// 一部だけを返せない相手からは、丸ごと受け取る
    func testAcceptsWholeFile() async throws {
        let piece = try await load(200, Data("abcdefgh".utf8), ["Content-Type": "audio/mpeg"])
        XCTAssertEqual(piece, .init(data: Data("abcdefgh".utf8), from: 0, total: 8))
    }

    func testRefusesWhatIsNotSound() async {
        for kind in ["text/html; charset=utf-8", "application/json", "text/javascript", "text/css"] {
            let reason = await refusal(200, Data("{}".utf8), ["Content-Type": kind])
            XCTAssertEqual(reason?.hasPrefix("音のデータではありません"), true, "\(kind): \(reason ?? "受け取った")")
        }
        let missing = await refusal(404, Data(), [:])
        XCTAssertEqual(missing, "相手の返事: 404")
        let noLength = await refusal(206, Data("abcd".utf8), ["Content-Range": "bytes 10-13/*"])
        XCTAssertEqual(noLength, "全体の長さが分かりません")
    }

    /// 頼んだ量よりずっと多く送ってくる相手は、途中で断る
    func testRefusesTooMuch() async {
        let reason = await refusal(206, Data(count: MediaLoader.most + 1), ["Content-Range": "bytes 10-13/90"])
        XCTAssertEqual(reason?.hasPrefix("大きすぎます"), true, reason ?? "受け取った")
    }

    func testGoesOnlyToPublicPlaces() async {
        for text in ["https://example.com/a.mp3", "https://8.8.8.8/a", "https://172.32.0.1/a", "https://media.test/a"] {
            XCTAssertTrue(MediaLoader.isAllowed(URL(string: text)!), text)
        }
        for text in ["http://example.com/a.mp3", "file:///etc/hosts", "https://localhost/a", "https://localhost./a", "https://router/a",
                     "https://nas.local/a", "https://127.0.0.1/a", "https://10.1.2.3/a", "https://192.168.0.1/a", "https://172.16.0.1/a",
                     "https://169.254.169.254/a", "https://100.64.0.1/a", "https://[::1]/a", "https://2130706433/a", "https://0x7f.1/a",
                     "https://127.1/a", "https://0.0.0.0/a", "https://224.0.0.1/a"] {
            XCTAssertFalse(MediaLoader.isAllowed(URL(string: text)!), text)
        }
        do {
            _ = try await loader.load(URL(string: "https://192.168.0.1/a.mp3")!, 0..<4, page: nil, agent: nil)
            XCTFail("家の中の機器からデータを取ろうとした")
        } catch {
            XCTAssertNil(FakeServer.asked)
        }
    }

    /// 黙ったままの通信でつながりが埋まっていても、頼み直すと、別のつながりで受け取れること
    func testAsksAgainOverAnotherConnection() async throws {
        let loader = MediaLoader(), silent = URL(string: "https://media.test/silent")!, song = URL(string: "https://media.test/media/song.m4a")!
        let stuck = (0..<4).map { _ in Task { try? await loader.load(silent, 0..<4, page: nil, agent: nil) } }  // 1 つの相手とのつながりは、4 本まで
        defer { stuck.forEach { $0.cancel() } }
        try await Task.sleep(for: .seconds(1))
        for again in [true, false] {  // 返事が来たら、次からは、頼み直さなくても、そちらを使う
            let from = Date.now
            let piece = try await loader.load(song, 0..<4, page: nil, agent: nil, again: again)
            XCTAssertEqual(piece.data.count, 4)
            XCTAssertLessThan(Date.now.timeIntervalSince(from), 10, "黙っている通信が終わるまで、待たされている")
        }
    }

    /// 遅いだけで、もう届き始めているものは、頼み直されても、二重に受け取らないこと
    func testDoesNotAskAgainForWhatIsArriving() async throws {
        let loader = MediaLoader(), radio = URL(string: "https://media.test/media/radio.mp3")!  // 2 分近く、少しずつ送り続ける相手
        let first = Task { try? await loader.load(radio, 0..<4, page: nil, agent: nil) }
        defer { first.cancel() }
        try await Task.sleep(for: .seconds(2))
        do {
            _ = try await loader.load(radio, 0..<4, page: nil, agent: nil, again: true)
            XCTFail("届いている途中なのに、もう一度受け取った")
        } catch {
            XCTAssertEqual((error as? MediaLoader.Refused)?.reason, "もう届き始めています")
        }
    }

    func testTellsWhereItCameFrom() {
        let page = URL(string: "https://user:pass@example.com:8443/a/b?c=d#e")!
        XCTAssertEqual(MediaLoader.referer(from: page, to: URL(string: "https://example.com:8443/x.mp3")!), "https://example.com:8443/a/b?c=d")
        XCTAssertEqual(MediaLoader.referer(from: page, to: url), "https://example.com:8443/", "よその場所には、サイトの名前だけを伝える")
        XCTAssertNil(MediaLoader.referer(from: URL(string: "about:blank"), to: url))
        XCTAssertNil(MediaLoader.referer(from: nil, to: url))
    }
}

/// 通信をせずに、決めた返事をする相手
private final class FakeServer: URLProtocol {
    static var answer = (status: 200, body: Data(), headers: [String: String]())
    static var asked: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.asked = request
        let (status, body, headers) = Self.answer
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
