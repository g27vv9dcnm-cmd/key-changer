import AudioToolbox
import AVFoundation

/// 「曲を鳴らす部品 → テープのように速く回す部品 → キーと速さを変える部品 → 左右の 2 つにそろえる部品 → 低音 → 響き → 天井を超えないように押さえる部品 → 出口」
/// のつなぎ方。使わない部品は素通しにする。再生とテストで同じものを使う。
@MainActor
final class KeyChangeGraph {
    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let tape = AVAudioUnitVarispeed()
    private let pitch = AVAudioUnitTimePitch()
    private let stereo = AVAudioMixerNode()
    private let tone = AVAudioUnitEQ(numberOfBands: 1)
    private let room = AVAudioUnitReverb()
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))

    init() {
        for part: AVAudioNode in [player, tape, pitch, stereo, tone, room, limiter] { engine.attach(part) }
        tone.bands[0].filterType = .lowShelf
        tone.bands[0].frequency = 120
        tone.bands[0].bypass = false
        room.loadFactoryPreset(.largeHall)
        update()
    }

    /// 曲の形式(サンプリング周波数とチャンネル数)に合わせてつなぐ
    func connect(format: AVAudioFormat) {
        if format.channelCount == 1 { return engine.connect(player, to: engine.mainMixerNode, format: format) }
        engine.connect(player, to: tape, format: format)
        engine.connect(tape, to: pitch, format: format)
        engine.connect(pitch, to: stereo, format: format)
        // 響きは左右で違う音なので、ここからは、モノラル(1 チャンネル)の曲も左右の 2 つにして通す
        let both = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)
        engine.connect(stereo, to: tone, format: both)
        engine.connect(tone, to: room, format: both)
        engine.connect(room, to: limiter, format: both)
        engine.connect(limiter, to: engine.mainMixerNode, format: both)
    }

    // どれも、再生中でも変えられる
    var key = KeyChange(0) { didSet { update() } }
    var speed = Speed(percent: 100) {
        willSet { _ = position }  // 前の速さで進んだ分を、書き留めておく
        didSet { update() }
    }
    var effects = SoundEffects() {
        didSet {
            update()
            if effects.turns != oldValue.turns { watchTurns() }
        }
    }

    private func update() {
        // いっしょに変えるときは、テープのように回すだけにする。高さを作り直さないので、音が悪くならない。
        tape.rate = effects.isLinked ? Float(speed.rate) : 1
        tape.bypass = !effects.isLinked
        // ふだんは、高さと速さを別々に変える
        pitch.rate = effects.isLinked ? 1 : Float(speed.rate)
        follow()
        // 低音を強くした分の半分だけ全体を下げ、それでも天井を超える一瞬だけを押さえる(sound-shaper.js と同じ考え方)
        tone.bands[0].gain = Float(effects.bass.decibels)
        tone.globalGain = Float(-effects.bass.decibels / 2)
        tone.bypass = effects.bass == .off
        room.wetDryMix = Float(100 * effects.echo.echoSize / (1 + effects.echo.echoSize))
        room.bypass = effects.echo == .off
        limiter.bypass = tone.bypass && room.bypass
    }

    /// 曲の途中でキーが変わる所を通ったら、高さを変える。
    /// 高さは、部品がこれから読み込む音から変わるので、いま聞こえている位置ではなく、読み込んだ位置で決める
    func follow() {
        let time = Double(place(ahead: 0) ?? 0) / (playing?.sampleRate ?? 1)
        let turn = effects.turns.isEmpty ? 0 : effects.turn(at: time)
        let cents = effects.isLinked ? Float(turn * 100) : KeyChange(key.semitones + Double(turn)).cents
        if pitch.pitch != cents { pitch.pitch = cents }
    }

    /// 曲の途中でキーが変わる曲を鳴らしている間だけ、位置を見続ける
    private func watchTurns() {
        watcher?.cancel()
        watcher = nil
        guard playing != nil, !effects.turns.isEmpty else { return }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                guard let graph = self else { return }
                graph.follow()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }
    private var watcher: Task<Void, Never>?

    /// いまの再生。始めた位置と、くり返す範囲。
    private struct Playing {
        let start: AVAudioFramePosition
        let loop: Range<AVAudioFramePosition>?
        let sampleRate: Double
    }
    private var playing: Playing?
    /// 最後に分かった、進んだコマ数と、その時刻
    private var seen = (played: 0.0, at: ContinuousClock.now)
    /// 止めたあとに届く知らせを見分けるための番号
    private var playID = 0

    /// start から鳴らす。loop があれば、その終わりまで来るたびに頭へ戻る。
    func play(_ file: AVAudioFile, from start: AVAudioFramePosition, loop: Range<AVAudioFramePosition>?,
              onEnd: @escaping @MainActor () -> Void) {
        stop()
        let id = playID, rate = file.processingFormat.sampleRate
        let start = loop.map { start < $0.upperBound ? start : $0.lowerBound } ?? start
        playing = Playing(start: start, loop: loop, sampleRate: rate)
        seen = (0, .now)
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
        follow()
        watchTurns()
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
        watchTurns()
        player.stop()
    }

    /// いま鳴らしている、曲の中の位置(コマ数)。鳴らしていなければ nil。
    /// キーと速さを変える部品は、いつも決まった長さだけ先まで読み込んでいるので、その分を引く
    /// (iOS 18・26・27 で、どの速さでも、下の式と同じ長さだった。2026-12-26 に測った)
    var position: AVAudioFramePosition? {
        place(ahead: (2048 + 1536 * Double(pitch.rate)) * Double(tape.rate))
    }

    /// 部品が読み込んだ所から、ahead コマだけ手前の位置
    private func place(ahead: Double) -> AVAudioFramePosition? {
        guard let playing else { return nil }
        if let nodeTime = player.lastRenderTime, nodeTime.isSampleTimeValid, let time = player.playerTime(forNodeTime: nodeTime) {
            // 曲と再生装置でサンプリング周波数が違うことがあるので、秒を経由して直す
            seen = (Double(time.sampleTime) / time.sampleRate * playing.sampleRate, .now)
        } else {
            // 音の部品が自分で止まると(イヤホンをつないだときなど)、位置を聞けない。最後に分かった位置と、そこからたった時間で計算する。
            // そうしないと、鳴らし始めた位置まで戻ってしまう
            let passed = (ContinuousClock.now - seen.at) / .seconds(1)
            seen = (seen.played + passed * playing.sampleRate * Double(pitch.rate * tape.rate), .now)
        }
        return Self.frame(start: playing.start, played: AVAudioFramePosition(seen.played - ahead), loop: playing.loop)
    }

    /// start から played コマ進んだときの、曲の中の位置
    static func frame(start: AVAudioFramePosition, played: AVAudioFramePosition,
                      loop: Range<AVAudioFramePosition>?) -> AVAudioFramePosition {
        let frame = start + max(played, 0)
        guard let loop, frame >= loop.upperBound else { return frame }
        return loop.lowerBound + (frame - loop.upperBound) % AVAudioFramePosition(loop.count)
    }
}
