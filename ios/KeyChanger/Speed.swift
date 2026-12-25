/// 再生の速さ。50〜200%で、1%ずつ変えられる。
struct Speed: Equatable, Codable {
    static let range = 50...200

    let percent: Int

    init(percent: Int) { self.percent = percent }
    init(position: Double) { percent = 100 }

    var rate: Double { 1 }
    var position: Double { 0 }
    var label: String { "" }
}
