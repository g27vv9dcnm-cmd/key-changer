import Foundation

/// 変えた音を、映像より何秒早く出すか。負の値なら遅く出す。0.05 秒ずつ、0.5 秒まで。
struct SoundLead: Equatable {
    static let range = -0.5...0.5

    let seconds: Double

    init(_ seconds: Double = 0) {
        let seconds = seconds.isNaN ? 0 : min(max(seconds, Self.range.lowerBound), Self.range.upperBound)
        self.seconds = (seconds * 20).rounded() / 20
    }

    /// 1 段だけ動かす(direction は、早くするなら +1、遅くするなら -1)
    func moved(_ direction: Double) -> SoundLead { SoundLead(seconds + direction * 0.05) }

    // MARK: - iPhone の中に覚える

    static let savedName = "soundLead"
    static var saved: SoundLead { SoundLead(UserDefaults.standard.double(forKey: savedName)) }
    func save() { UserDefaults.standard.set(seconds, forKey: Self.savedName) }

    var label: String {
        if seconds == 0 { return "直していません" }
        return "音を\(String(format: "%.2f", abs(seconds)))秒\(seconds > 0 ? "早く" : "遅く")しています"
    }
}
