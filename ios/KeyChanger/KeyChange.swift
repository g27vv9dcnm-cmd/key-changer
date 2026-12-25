/// キーの上げ下げ(半音の数)。スライダーで動かす間は小数にもなる。-12〜+12 の外には出ない。
struct KeyChange: Equatable, Codable {
    static let range = -12.0...12.0

    let semitones: Double

    init(_ semitones: Double) {
        self.semitones = min(max(semitones, Self.range.lowerBound), Self.range.upperBound)
    }

    /// いちばん近い半音
    var snapped: KeyChange { self }

    /// Apple の音程変更部品が使う単位。半音 1 つが 100 セント。
    var cents: Float { Float(semitones * 100) }

    /// 画面に出す文字
    var label: String { "" }
}
