import Foundation

/// 上の欄に入れた文字から、開くページを決める
enum Address {
    /// YouTube の動画、URL、「example.com」のような名前なら、そのページ。そのほかの言葉は Google で探す。空なら nil。
    static func url(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : link(in: text) ?? search(text)
    }

    /// 文の中の、YouTube の動画か URL。言葉だけなら nil。
    static func link(in text: String) -> URL? {
        if let video = YouTubeLink.page(from: text) { return video }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return words.lazy.compactMap(webURL).first ?? (words.count == 1 ? named(words[0]) : nil)
    }

    /// 曲の名前から、歌詞を探すページを決める
    static func lyrics(for title: String) -> URL? { search(title + " 歌詞") }

    /// ページの場所を、上の欄に出す形にする
    static func label(of url: URL?) -> String {
        guard let url, url.scheme != "about" else { return "" }
        return url.absoluteString.removingPercentEncoding ?? url.absoluteString
    }

    /// 覚えてもよい形にする。URL に混ざった、ログインの印や合言葉を取り除く
    static func withoutSecrets(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if parts.user != nil || parts.password != nil {
            parts.password = nil
            parts.user = nil
        }
        if let items = parts.percentEncodedQueryItems {
            let names = items.map { plain($0.name) }
            // code は商品の番号などにも使うので、ログインから戻ってきたとき(state と一緒のとき)だけ取り除く
            let isReturning = names.contains("code") && names.contains("state")
            let kept = zip(items, names).filter { !isSecret($1) && !(isReturning && ["code", "state"].contains($1)) }.map { $0.0 }
            if kept.count < items.count { parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept }
        }
        let marks = (parts.fragment ?? "").split(separator: "&").compactMap { $0.split(separator: "=").first }
        if marks.contains(where: { isSecret(plain(String($0))) }) { parts.fragment = nil }
        return parts.url ?? url
    }

    /// 「X-Amz-Signature」も「api_key」も、文字だけの小文字にして比べる
    private static func plain(_ name: String) -> String {
        (name.removingPercentEncoding ?? name).lowercased().filter(\.isLetter)
    }

    private static func isSecret(_ name: String) -> Bool {
        secretNames.contains(name) || secretWords.contains { name.contains($0) }
    }

    private static let secretNames: Set = ["auth", "oauth", "key", "sig", "sid", "jwt", "otp", "pwd", "pass"]
    private static let secretWords = ["token", "session", "sessid", "password", "passwd", "secret", "signature", "credential",
                                      "apikey", "accesskey", "authorization"]

    /// 文の中に混ざった URL も見つける
    private static func webURL(in word: String) -> URL? {
        guard let start = word.range(of: "https?://", options: [.regularExpression, .caseInsensitive])?.lowerBound else { return nil }
        var text = word[start...].trimmingCharacters(in: CharacterSet(charactersIn: "」』。、"))
        if text.hasSuffix(")"), !text.contains("(") { text.removeLast() }  // 「(https://…)」のように、かっこで囲んだもの
        guard let url = URL(string: text), url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// 「example.com/abc」のような書き方。「Mr.Children」のような名前は、サイトの名前ではないので探すほうに回す。
    private static func named(_ word: String) -> URL? {
        guard let found = word.wholeMatch(of: /(?:[A-Za-z0-9-]+\.)+([A-Za-z]{2,})(?::\d+)?(?:[\/?#].*)?/) else { return nil }
        let ending = found.1.lowercased()
        return ending.count == 2 || endings.contains(ending) ? URL(string: "https://" + word) : nil
    }

    private static let endings: Set = ["com", "net", "org", "info", "biz", "app", "dev", "xyz", "site", "online", "club", "shop", "blog",
                                       "link", "live", "music", "page", "news", "audio", "video", "tokyo", "test"]

    private static func search(_ text: String) -> URL? {
        var parts = URLComponents(string: "https://www.google.com/search")
        parts?.queryItems = [URLQueryItem(name: "q", value: text)]
        let query = parts?.percentEncodedQuery
        parts?.percentEncodedQuery = query?.replacingOccurrences(of: "+", with: "%2B")  // そのままだと、空白と受け取られる
        return parts?.url
    }
}
