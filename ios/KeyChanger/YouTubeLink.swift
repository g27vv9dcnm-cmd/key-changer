import Foundation

/// 貼られた文字から YouTube の動画を見つけ、開くページの URL を作る
enum YouTubeLink {
    static let home = URL(string: "https://m.youtube.com/")!

    /// 共有でコピーした文に URL が混ざっていても見つける。YouTube の動画でなければ nil。
    static func page(from text: String) -> URL? {
        text.split(whereSeparator: \.isWhitespace).lazy.compactMap { videoID(in: String($0)) }.first
            .flatMap { URL(string: "https://m.youtube.com/watch?v=\($0)") }
    }

    /// 動画のページなら、その動画の番号
    static func videoID(of url: URL) -> String? { videoID(in: url.absoluteString) }

    /// アプリの中で開いてよいページか(YouTube と、同意・ログインに使う Google のページだけ)
    static func isAllowed(_ url: URL) -> Bool {
        if url.scheme == "about" { return true }
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return isYouTube(host) || host == "consent.google.com" || host == "accounts.google.com"
    }

    private static func isYouTube(_ host: String) -> Bool {
        host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    private static func videoID(in word: String) -> String? {
        let text = word.contains("://") ? word : "https://" + word
        guard let parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased()),
              let host = parts.host?.lowercased() else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        var id: String?
        if host == "youtu.be" {
            id = path.first
        } else if isYouTube(host) {
            if path.first == "watch" {
                id = parts.queryItems?.first { $0.name == "v" }?.value
            } else if path.count >= 2, ["shorts", "live", "embed"].contains(path[0]) {
                id = path[1]
            }
        }
        guard let id, id.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil else { return nil }
        return id
    }
}
