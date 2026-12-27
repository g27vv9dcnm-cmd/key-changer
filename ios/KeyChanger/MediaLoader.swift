import Network
import WebKit

/// 鳴っている動画や音声のデータを、ページの中のプログラム(Web/remote-file.js)の代わりに取りに行く。
/// ページのプログラムは、よそのサイトのデータを読めないため。頼めるのは、ページから切り離した場所だけ。ファイルには保存しない。
@MainActor
final class MediaLoader: NSObject, WKScriptMessageHandlerWithReply {
    /// from は、全体(total)の中のどこからのデータか
    struct Piece: Equatable, Sendable {
        let data: Data
        let from: Int
        let total: Int
    }

    struct Refused: LocalizedError, Equatable {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// 1 回に頼める大きさ
    nonisolated static let most = 1 << 20
    /// 一部だけを頼めない相手から、丸ごと受け取るときの上限。長さが分からないときは、放送のように終わらないことがあるので短くする
    nonisolated static let mostWhole = 50 << 20, mostUnknown = 4 << 20

    private let cookies: HTTPCookieStorage?
    /// ふだん使うつながりと、その返事が来ないときに使う、別のつながり
    private var session: URLSession, spare: URLSession
    /// 返事が届き始めている頼みごと
    private var arriving: Set<String> = []

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 120
        configuration.urlCache = nil  // 受け取ったデータは、使う側(remote-file.js)が少しの間だけ覚えておく
        cookies = configuration.httpCookieStorage
        session = URLSession(configuration: configuration)
        spare = URLSession(configuration: configuration)
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let url = (body["url"] as? String).flatMap(URL.init(string:)),
              let from = body["from"] as? Int, let to = body["to"] as? Int,
              from >= 0, to > from, to - from <= Self.most else { return (nil, "頼み方が正しくありません") }
        if let store = message.webView?.configuration.websiteDataStore.httpCookieStore { keep(await store.allCookies()) }
        do {
            let piece = try await load(url, from..<to, page: message.frameInfo.request.url, agent: body["agent"] as? String,
                                       again: body["again"] as? Bool ?? false)
            return (["data": piece.data.base64EncodedString(), "from": piece.from, "total": piece.total] as [String: Any], nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// ブラウザ部品と同じクッキーにする。どの相手にどれを送るかは、iOS が決まりどおりに選ぶ。
    private func keep(_ fresh: [HTTPCookie]) {
        for old in cookies?.cookies ?? [] where !fresh.contains(old) { cookies?.deleteCookie(old) }
        for cookie in fresh { cookies?.setCookie(cookie) }
    }

    /// again は、同じことを頼んだのに返事が来ないとき。つながりが切れているのかもしれないので、別のつながりで頼み、受け取れたら、これからはそちらを使う。
    /// 遅いだけで届き始めているなら、同じものを二重に受け取らないように断る
    func load(_ url: URL, _ range: Range<Int>, page: URL?, agent: String?, again: Bool = false) async throws -> Piece {
        guard Self.isAllowed(url) else { throw Refused(reason: "この場所からは取れません") }
        let name = "\(range) \(url)"
        if again, arriving.contains(name) { throw Refused(reason: "もう届き始めています") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")  // 圧縮されると、場所がずれる
        if let agent { request.setValue(agent, forHTTPHeaderField: "User-Agent") }
        if let referer = Self.referer(from: page, to: url) { request.setValue(referer, forHTTPHeaderField: "Referer") }
        let used = again ? spare : session
        defer { arriving.remove(name) }
        let piece = try await Self.receive(request, by: used) { self.arriving.insert(name) }
        if again, used !== session { (session, spare) = (used, session) }
        return piece
    }

    private nonisolated static func receive(_ request: URLRequest, by session: URLSession,
                                            started: @MainActor @Sendable () -> Void) async throws -> Piece {
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 || http.statusCode == 206 else {
            throw Refused(reason: "相手の返事: \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        // ページやプログラムの中身は、音ではないので渡さない
        if let kind = http.mimeType?.lowercased(),
           kind.hasSuffix("html") || kind.hasSuffix("json") || kind.hasSuffix("javascript") || kind == "text/css" {
            throw Refused(reason: "音のデータではありません(\(kind))")
        }
        await started()
        var from = 0, total: Int?
        if http.statusCode == 206 {
            guard let found = http.value(forHTTPHeaderField: "Content-Range")?.wholeMatch(of: /bytes (\d+)-\d+\/(\d+)/),
                  let first = Int(found.1), let whole = Int(found.2) else { throw Refused(reason: "全体の長さが分かりません") }
            (from, total) = (first, whole)
        }
        let length = http.expectedContentLength
        let limit = total != nil ? most : length >= 0 ? mostWhole : mostUnknown
        guard length <= limit else { throw Refused(reason: "大きすぎます(\(length) バイト)") }
        var data = Data()
        data.reserveCapacity(Int(max(length, 0)))
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw Refused(reason: "大きすぎます") }
        }
        return Piece(data: data, from: from, total: total ?? data.count)
    }

    /// 転送された先も、行ってよい所か確かめる
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, MediaLoader.isAllowed(url) else { return nil }
            return request
        }
    }

    // MARK: - 決まり

    /// 行ってよいのは https で、家や会社の中の機器ではない所だけ
    nonisolated static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", var host = url.host()?.lowercased() else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.contains(":"), let last = host.split(separator: ".").last, host.contains(".") else { return false }
        if last.allSatisfy(\.isNumber) || last.hasPrefix("0x") { // 番号で書かれた場所
            guard host.wholeMatch(of: /\d+\.\d+\.\d+\.\d+/) != nil, let address = IPv4Address(host) else { return false }
            let numbers = [UInt8](address.rawValue)
            switch (numbers[0], numbers[1]) {
            case (0, _), (10, _), (127, _), (224..., _), (100, 64..<128), (169, 254), (172, 16..<32), (192, 168): return false
            default: return true
            }
        }
        return !["localhost", "local", "internal", "lan", "home", "arpa"].contains(String(last))
    }

    /// どのページから来たかを、ブラウザと同じ決まりで伝える(よその場所には、サイトの名前だけ)
    nonisolated static func referer(from page: URL?, to target: URL) -> String? {
        guard let page, let scheme = page.scheme?.lowercased(), ["http", "https"].contains(scheme),
              var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return nil }
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        if scheme != target.scheme?.lowercased() || page.host() != target.host() || page.port != target.port {
            parts.path = "/"
            parts.query = nil
        }
        return parts.string
    }
}
