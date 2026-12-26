import AVFoundation

/// 「曲を鳴らす部品 → テープのように速く回す部品 → キーと速さを変える部品 → 出口」のつなぎ方。再生とテストで同じものを使う。
@MainActor
final class KeyChangeGraph {
    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let tape = AVAudioUnitVarispeed()
    private let pitch = AVAudioUnitTimePitch()

    init() {
        for part: AVAudioNode in [player, tape, pitch] { engine.attach(part) }
        update()
    }

    /// 曲の形式(サンプリング周波数とチャンネル数)に合わせてつなぐ
    func connect(format: AVAudioFormat) {
        engine.connect(player, to: tape, format: format)
        engine.connect(tape, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
    }

    // どれも、再生中でも変えられる
    var key = KeyChange(0) { didSet { update() } }
    var speed = Speed(percent: 100) { didSet { update() } }
    var effects = SoundEffects() { didSet { update() } }

    private func update() {
        // いっしょに変えるときは、テープのように回すだけにする。高さを作り直さないので、音が悪くならない。
        tape.rate = effects.isLinked ? Float(speed.rate) : 1
        tape.bypass = !effects.isLinked
        // ふだんは、高さと速さを別々に変える
        pitch.rate = effects.isLinked ? 1 : Float(speed.rate)
        pitch.pitch = effects.isLinked ? 0 : key.cents
    }

    /// いまの再生。始めた位置と、くり返す範囲。
    private struct Playing {
        let start: AVAudioFramePosition
        let loop: Range<AVAudioFramePosition>?
        let sampleRate: Double
    }
    private var playing: Playing?
    /// 止めたあとに届く知らせを見分けるための番号
    private var playID = 0

    /// start から鳴らす。loop があれば、その終わりまで来るたびに頭へ戻る。
    func play(_ file: AVAudioFile, from start: AVAudioFramePosition, loop: Range<AVAudioFramePosition>?,
              onEnd: @escaping @MainActor () -> Void) {
        stop()
        let id = playID, rate = file.processingFormat.sampleRate
        let start = loop.map { start < $0.upperBound ? start : $0.lowerBound } ?? start
        playing = Playing(start: start, loop: loop, sampleRate: rate)
        if let loop {
            // 継ぎ目が空かないよう、2 秒先(速さ 2 倍なら 4 秒ぶん)までの周を予約しておき、1 周終わるたびに 1 つ足す
            let ahead = max(2, Int((4 * rate / Double(loop.count)).rounded(.up)))
            schedule(file, start..<loop.upperBound, loop: loop, id: id)
            for _ in 0..<ahead { schedule(file, loop, loop: loop, id: id) }
        } else {
            player.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil,
                                   completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in if self?.playID == id { onEnd() } }
            }
        }
        player.play()
    }

    private func schedule(_ file: AVAudioFile, _ part: Range<AVAudioFramePosition>, loop: Range<AVAudioFramePosition>, id: Int) {
        player.scheduleSegment(file, startingFrame: part.lowerBound, frameCount: AVAudioFrameCount(part.count), at: nil,
                               completionCallbackType: .dataConsumed) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playID == id else { return }
                self.schedule(file, loop, loop: loop, id: id)
            }
        }
    }

    func stop() {
        playID += 1
        playing = nil
        player.stop()
    }

    /// いま鳴らしている、曲の中の位置(コマ数)。鳴らしていなければ nil。
    var position: AVAudioFramePosition? {
        guard let playing else { return nil }
        guard let nodeTime = player.lastRenderTime, nodeTime.isSampleTimeValid,
              let time = player.playerTime(forNodeTime: nodeTime) else { return playing.start }
        // 曲と再生装置でサンプリング周波数が違うことがあるので、秒を経由して直す
        let played = AVAudioFramePosition(Double(time.sampleTime) / time.sampleRate * playing.sampleRate)
        return Self.frame(start: playing.start, played: played, loop: playing.loop)
    }

    /// start から played コマ進んだときの、曲の中の位置
    static func frame(start: AVAudioFramePosition, played: AVAudioFramePosition,
                      loop: Range<AVAudioFramePosition>?) -> AVAudioFramePosition {
        let frame = start + max(played, 0)
        guard let loop, frame >= loop.upperBound else { return frame }
        return loop.lowerBound + (frame - loop.upperBound) % AVAudioFramePosition(loop.count)
    }
}
