import Foundation

/// キーと速さのほかの、音の変え方。曲ごとに覚える。初めは、どれも使わない。
struct SoundEffects: Codable, Equatable {
    /// 速さとキーをいっしょに変える。テープを速く回したときのように、速さのとおりに高さも変わる
    var isLinked = false
    /// キーを変えても、声の感じ(子どもや巨人のような声にならないか)は変えない。開いたページの音だけで使える
    var keepsVoice = false
    /// 声を小さくする。開いたページの音だけで使える
    var quietVoice = EffectLevel.off
    /// 低音を強くする
    var bass = EffectLevel.off
    /// ライブ会場のような響きを付ける
    var echo = EffectLevel.off
    /// 曲の途中でキーを変える所。時刻の順に並ぶ
    var turns: [KeyTurn] = []

    var isOff: Bool { self == SoundEffects() }

    fileprivate enum CodingKeys: String, CodingKey {
        case isLinked, keepsVoice, quietVoice, bass, echo, turns
    }
}

/// 曲の途中で、キーを変える所。その時刻から先は、選んだキーに semitones(半音の数)を足す
struct KeyTurn: Codable, Equatable {
    var time: TimeInterval
    var semitones: Int
}

extension SoundEffects {
    static let mostTurns = 12

    /// その時刻に、選んだキーに足す分
    func turn(at time: TimeInterval) -> Int { turns.last { $0.time <= time }?.semitones ?? 0 }

    /// いまの位置に、変わり目を作る。すぐ近くにもうあるときや、いっぱいのときは作らない
    mutating func addTurn(at time: TimeInterval) {
        guard turns.count < Self.mostTurns, !turns.contains(where: { abs($0.time - time) < 0.5 }) else { return }
        turns.append(KeyTurn(time: time, semitones: 1))
        turns.sort { $0.time < $1.time }
    }

    /// 変わり目の時刻をずらす。前後の変わり目は追い越さない
    mutating func moveTurn(_ index: Int, by seconds: TimeInterval) {
        guard turns.indices.contains(index) else { return }
        let first = index > 0 ? turns[index - 1].time + 0.1 : 0
        let last = index + 1 < turns.count ? turns[index + 1].time - 0.1 : .infinity
        turns[index].time = min(max(turns[index].time + seconds, first), last)
    }

    mutating func raiseTurn(_ index: Int, by semitones: Int) {
        guard turns.indices.contains(index) else { return }
        turns[index].semitones = min(max(turns[index].semitones + semitones, -12), 12)
    }

    mutating func removeTurn(_ index: Int) {
        if turns.indices.contains(index) { turns.remove(at: index) }
    }
}

/// 効果の強さ
enum EffectLevel: Int, Codable, CaseIterable {
    case off, low, middle, high

    var label: String { ["切", "弱", "中", "強"][rawValue] }

    /// 低音を何 dB(デシベル。音の大きさの単位)強くするか
    var decibels: Double { [0, 3, 5.5, 8][rawValue] }

    /// まん中から聞こえる音を、どれだけ引くか(1 で、できるだけ小さく)
    var centerCut: Double { [0, 0.5, 0.75, 1][rawValue] }

    /// 元の音に対する、響きの大きさ
    var echoSize: Double { [0, 0.2, 0.35, 0.5][rawValue] }
}

extension SoundEffects {
    /// 前の版が書いた記録も読めるように、どの項目も、なくても、読めなくてもよいことにする
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        isLinked = (try? saved.decode(Bool.self, forKey: .isLinked)) ?? false
        keepsVoice = (try? saved.decode(Bool.self, forKey: .keepsVoice)) ?? false
        quietVoice = (try? saved.decode(EffectLevel.self, forKey: .quietVoice)) ?? .off
        bass = (try? saved.decode(EffectLevel.self, forKey: .bass)) ?? .off
        echo = (try? saved.decode(EffectLevel.self, forKey: .echo)) ?? .off
        turns = (try? saved.decode([KeyTurn].self, forKey: .turns)) ?? []
    }
}

extension Speed {
    /// テープをこの速さで回したときの、音の高さ
    var tapeKey: KeyChange { KeyChange(position * 12) }

    /// テープを回して、その高さにする速さ
    init(tapeKey key: KeyChange) { self.init(position: key.semitones / 12) }
}

/// 操作部分から、キーと速さを選ぶ。いっしょに変えるときは、もう片方もそろえる。
extension Playback {
    func choose(_ key: KeyChange) {
        if effects.isLinked { choose(Speed(tapeKey: key)) } else { self.key = key }
    }

    func choose(_ speed: Speed) {
        self.speed = speed
        if effects.isLinked { key = speed.tapeKey }
    }

    /// 次の半音(direction は +1 か -1)
    func stepKey(_ direction: Double) {
        let next = key.nextSemitone(direction)
        // 速さは 1% ずつなので、遅いときは、次の半音がいまと同じ速さになることがある。そのときも、少しは動かす。
        if effects.isLinked, Speed(tapeKey: next) == speed { fineTune(direction) } else { choose(next) }
    }

    /// 細かく合わせる。ふだんは半音の 0.1、いっしょに変えるときは速さの 1%
    func fineTune(_ direction: Double) {
        if effects.isLinked { choose(Speed(percent: speed.percent + Int(direction))) } else { key = key.fineTuned(direction) }
    }

    /// キーを動かす部品に、指が触れたか離れたか。触れたら、いまの高さのまま用意を始める。離したら、画面に出ている高さで止める。
    func slide(_ isTouching: Bool) {
        isSlidingKey = isTouching
        if effects.isLinked { choose(speed) } else { key = isTouching ? key : key.rounded }
    }

    /// 速さとキーをいっしょに変えるかを選ぶ。速さを変えてあれば速さに、まだなら、いまのキーに合わせる。
    func link(_ isLinked: Bool) {
        effects.isLinked = isLinked
        if !isLinked { key = key.rounded } else if speed == Speed(percent: 100) { choose(key) } else { choose(speed) }
    }
}
