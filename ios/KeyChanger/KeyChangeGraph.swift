import AVFoundation

/// 「曲を鳴らす部品 → キーと速さを変える部品 → 出口」のつなぎ方。再生とテストで同じものを使う。
@MainActor
final class KeyChangeGraph {
    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()

    init() {
        engine.attach(player)
        engine.attach(pitch)
    }

    /// 曲の形式(サンプリング周波数とチャンネル数)に合わせてつなぐ。モノラル(1 チャンネル)の曲は、出口の部品が左右へ分ける
    func connect(format: AVAudioFormat) {
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
    }

    // どちらも、再生中でも変えられる
    var key = KeyChange(0) { didSet { pitch.pitch = key.cents } }
    var speed = Speed(percent: 100) {
        willSet { _ = position }  // 前の速さで進んだ分を、書き留めておく
        didSet { pitch.rate = Float(speed.rate) }
    }

    /// いまの再生
    private struct Playing {
        let start: AVAudioFramePosition
        let sampleRate: Double
    }
    private var playing: Playing?
    /// 最後に分かった、進んだコマ数と、その時刻
    private var seen = (played: 0.0, at: ContinuousClock.now)
    /// 止めたあとに届く知らせを見分けるための番号
    private var playID = 0

    /// start から、終わりまで鳴らす
    func play(_ file: AVAudioFile, from start: AVAudioFramePosition, onEnd: @escaping @MainActor () -> Void) {
        stop()
        let id = playID, rate = file.processingFormat.sampleRate
        playing = Playing(start: start, sampleRate: rate)
        seen = (0, .now)
        player.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil,
                               completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in if self?.playID == id { onEnd() } }
        }
        player.play()
    }

    func stop() {
        playID += 1
        playing = nil
        player.stop()
    }

    /// いま鳴らしている、曲の中の位置(コマ数)。鳴らしていなければ nil。
    /// キーと速さを変える部品は、いつも決まった長さだけ先まで読み込んでいるので、その分を引く
    /// (iOS 18・26・27 で、どの速さでも、下の式と同じ長さだった。2026-12-26 に測った)
    var position: AVAudioFramePosition? {
        guard let playing else { return nil }
        if let nodeTime = player.lastRenderTime, nodeTime.isSampleTimeValid, let time = player.playerTime(forNodeTime: nodeTime) {
            // 曲と再生装置でサンプリング周波数が違うことがあるので、秒を経由して直す
            seen = (Double(time.sampleTime) / time.sampleRate * playing.sampleRate, .now)
        } else {
            // 音の部品が自分で止まると(イヤホンをつないだときなど)、位置を聞けない。最後に分かった位置と、そこからたった時間で計算する。
            // そうしないと、鳴らし始めた位置まで戻ってしまう
            let passed = (ContinuousClock.now - seen.at) / .seconds(1)
            seen = (seen.played + passed * playing.sampleRate * Double(pitch.rate), .now)
        }
        let ahead = 2048 + 1536 * Double(pitch.rate)
        return Self.frame(start: playing.start, played: AVAudioFramePosition(seen.played - ahead))
    }

    /// start から played コマ進んだときの、曲の中の位置
    static func frame(start: AVAudioFramePosition, played: AVAudioFramePosition) -> AVAudioFramePosition { start + max(played, 0) }
}
