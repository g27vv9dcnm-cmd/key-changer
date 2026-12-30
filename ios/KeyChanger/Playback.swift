import Foundation
import Observation

/// 操作部分(ControlPanel)から動かせるもの。開いたページ(BrowserPage)と、音声ファイルの再生(SongPlayer)が当てはまる。
@MainActor
protocol Playback: AnyObject, Observable {
    /// いまの曲を見分ける番号。曲を開いていなければ nil。
    var songID: String? { get }
    /// いまの曲と、いまの設定。覚えておけない曲(曲を開いていないときなど)は nil。
    var currentSong: SavedSong? { get }
    var isPlaying: Bool { get }
    var key: KeyChange { get set }
    /// キーのスライダーに指が触れているか
    var isSlidingKey: Bool { get set }
    var speed: Speed { get set }
    var effects: SoundEffects { get set }
    /// 音を高さごとに分けて作り直す効果(声の感じを変えない、声を小さくする)を使えるか
    var canReshapeSound: Bool { get }
    var repeatMode: Repeat { get set }

    func togglePlay()
    func skip(_ seconds: TimeInterval)
    /// いまの位置(秒)。広告の間など、分からないときは nil。
    func now() async -> TimeInterval?
}

extension Playback {
    /// 覚えておいた設定に変える。初めての曲なら、元のまま(原曲・100%・効果なし・くり返しなし)にする。
    func apply(_ saved: SavedSong?) {
        effects = saved?.effects ?? SoundEffects()
        key = saved?.key ?? KeyChange(0)
        speed = saved?.speed ?? Speed(percent: 100)
        repeatMode = saved?.repeatMode ?? .off
    }

    /// マイキー帳をあとから読めたとき。キーも速さも元のままなら、覚えてあった値に変える。もう自分で変えていたら、そのままにする
    func applyLate(_ saved: SavedSong) {
        guard key == KeyChange(0), speed == Speed(percent: 100) else { return }
        key = saved.key
        speed = saved.speed
    }
}

extension TimeInterval {
    /// 「1:05」の形
    var clock: String {
        let seconds = isFinite ? max(Int(self), 0) : 0
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}
