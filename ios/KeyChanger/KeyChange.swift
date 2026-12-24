/// キーの上げ下げ(半音の数)。-12〜+12 の外には出ない。
struct KeyChange: Equatable {
    static let range = -12...12

    let semitones: Int

    init(_ semitones: Int) {
        self.semitones = min(max(semitones, Self.range.lowerBound), Self.range.upperBound)
    }

    /// Apple の音程変更部品が使う単位。半音 1 つが 100 セント。
    var cents: Float { Float(semitones * 100) }

    /// 画面に出す文字
    var label: String {
        if semitones == 0 { return "原曲キー" }
        return semitones > 0 ? "+\(semitones)" : "−\(-semitones)"
    }
}
