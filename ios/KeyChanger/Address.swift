import Foundation

/// 上の欄に入れた文字から、開くページを決める
enum Address {
    /// YouTube の動画、URL、「example.com」のような名前なら、そのページ。そのほかの言葉は YouTube で探す。空なら nil。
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

    /// ページの場所を、上の欄に出す形にする
    static func label(of url: URL?) -> String {
        guard let url, url.scheme != "about" else { return "" }
        return url.absoluteString.removingPercentEncoding ?? url.absoluteString
    }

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
        var parts = URLComponents(string: "https://m.youtube.com/results")
        parts?.queryItems = [URLQueryItem(name: "search_query", value: text)]
        let query = parts?.percentEncodedQuery
        parts?.percentEncodedQuery = query?.replacingOccurrences(of: "+", with: "%2B")  // そのままだと、空白と受け取られる
        return parts?.url
    }
}
