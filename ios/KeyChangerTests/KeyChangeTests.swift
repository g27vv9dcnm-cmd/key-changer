import AVFoundation
import XCTest
@testable import KeyChanger

@MainActor
final class KeyChangeTests: XCTestCase {
    func testKeyStaysWithinTwelveSemitones() {
        XCTAssertEqual(KeyChange(13).semitones, 12)
        XCTAssertEqual(KeyChange(-99).semitones, -12)
        XCTAssertEqual(KeyChange(3).cents, 300)
        XCTAssertEqual(KeyChange(-2.4).cents, -240)
        XCTAssertEqual(KeyChange(.nan).semitones, 0)
    }

    /// 指を離した高さのまま止まること。画面に出る値(0.1 刻み)と、鳴る高さは同じにする
    func testStopsBetweenSemitones() {
        for (released, stopped) in [(2.44, 2.4), (2.5, 2.5), (-2.46, -2.5), (-0.04, 0), (11.97, 12)] {
            XCTAssertEqual(KeyChange(released).rounded, KeyChange(stopped), "\(released)")
        }
    }

    /// 半音のボタンは、半音の間からでも、次の半音ぴったりに合うこと
    func testSemitoneButtonsLandOnSemitones() {
        for (now, up, down) in [(2.0, 3.0, 1.0), (2.4, 3, 2), (2.6, 3, 2), (-2.4, -2, -3), (0.1, 1, 0), (12, 12, 11), (-12, -11, -12)] {
            XCTAssertEqual(KeyChange(now).nextSemitone(1), KeyChange(up), "\(now) から上")
            XCTAssertEqual(KeyChange(now).nextSemitone(-1), KeyChange(down), "\(now) から下")
        }
    }

    /// 微調整は 0.1 ずつ。何度押しても、端数がたまらないこと
    func testFineTuning() {
        var key = KeyChange(0)
        for _ in 0..<3 { key = key.fineTuned(1) }
        XCTAssertEqual(key, KeyChange(0.3))
        for _ in 0..<7 { key = key.fineTuned(1) }
        XCTAssertEqual(key, KeyChange(1))
        XCTAssertEqual(KeyChange(-2).fineTuned(-1).label, "−2.1")
        XCTAssertEqual(KeyChange(12).fineTuned(1), KeyChange(12))
    }

    /// こわれた値を読んでも、範囲の外へ出ない
    func testReadsBackWithinRange() throws {
        XCTAssertEqual(try JSONDecoder().decode([KeyChange].self, from: Data("[-2.4, 99]".utf8)), [KeyChange(-2.4), KeyChange(12)])
        XCTAssertEqual(String(decoding: try JSONEncoder().encode([KeyChange(-2)]), as: UTF8.self), "[-2]")
    }

    func testLabels() {
        XCTAssertEqual(KeyChange(0).label, "原曲")
        XCTAssertEqual(KeyChange(3).label, "+3")
        XCTAssertEqual(KeyChange(-2).label, "−2")
        XCTAssertEqual(KeyChange(-2.4).label, "−2.4")
        XCTAssertEqual(KeyChange(10.96).label, "+11")
        XCTAssertEqual(KeyChange(-0.04).label, "原曲")
    }

    /// 高さは半音の数どおりに変わり、音が切り替わる時刻(=速さ)は変わらないこと
    func testPitchChangesButTempoDoesNot() async throws {
        for sampleRate in [44_100.0, 48_000.0] {
            for semitones in [-12, -5, 0, 1, 7, 12, 2.5] {
                let output = try await render([(440, 1.5), (660, 1.5)], seconds: 2.5, sampleRate: sampleRate) {
                    $0.key = KeyChange(semitones)
                }
                let ratio = pow(2, semitones / 12)
                // 前半 1.5 秒は 440Hz、後半は 660Hz。切り替わりの直前と直後を測る。
                assertPitch(output, from: 1.0, to: 1.35, near: 440 * ratio, sampleRate: sampleRate, "\(semitones) 半音")
                assertPitch(output, from: 1.75, to: 2.1, near: 660 * ratio, sampleRate: sampleRate, "\(semitones) 半音")
            }
        }
    }

    /// 速さを変えると、音が切り替わる間隔だけが変わり、高さは変わらないこと
    func testSpeedChangesTempoButNotPitch() async throws {
        for percent in [50, 70, 85, 137, 200] {
            for semitones in [0.0, 3] {
                let speed = Speed(percent: percent), name = "\(percent)%、\(semitones) 半音"
                let output = try await render([(440, 1), (660, 1), (440, 1)], seconds: 2.7 * 100 / Double(percent)) {
                    $0.key = KeyChange(semitones)
                    $0.speed = speed
                }
                let ratio = pow(2, semitones / 12), changes = pitchChanges(in: output, between: 440 * ratio, and: 660 * ratio)
                print("MEASURE \(name): \(changes)")
                guard changes.count == 2 else { XCTFail("\(name): 切り替わりが 2 回のはずが \(changes)"); continue }
                XCTAssertEqual(changes[1] - changes[0], 100 / Double(percent), accuracy: 0.05, name)
                let middle = (changes[0] + changes[1]) / 2
                assertPitch(output, from: middle - 0.1, to: middle + 0.1, near: 660 * ratio, sampleRate: 44_100, name)
            }
        }
    }

    /// 速さとキーをいっしょに変えると、テープを速く回したときのように、速さのとおりに高さも変わること
    func testLinkedSpeedChangesPitchToo() async throws {
        for percent in [50, 85, 137, 200] {
            let rate = Double(percent) / 100, name = "\(percent)%"
            let output = try await render([(440, 1), (660, 1), (440, 1)], seconds: 2.7 / rate) {
                $0.effects.isLinked = true
                $0.speed = Speed(percent: percent)
                $0.key = KeyChange(5)  // いっしょに変えるときは、使わない
            }
            let changes = pitchChanges(in: output, between: 440 * rate, and: 660 * rate)
            print("MEASURE いっしょに \(name): \(changes)")
            guard changes.count == 2 else { XCTFail("\(name): 切り替わりが 2 回のはずが \(changes)"); continue }
            XCTAssertEqual(changes[1] - changes[0], 1 / rate, accuracy: 0.03, name)
            let middle = (changes[0] + changes[1]) / 2
            assertPitch(output, from: middle - 0.1, to: middle + 0.1, near: 660 * rate, sampleRate: 44_100, name)
        }
    }

    /// 低音を強くすると、高い音に比べて低い音だけが大きくなり、大きい曲でも音が割れないこと
    func testBassGetsStronger() async throws {
        let usual = try await render([(60, 1), (880, 1)], seconds: 2.2) { _ in }
        let levels: [(EffectLevel, Double)] = [(.low, 2.4), (.middle, 4.5), (.high, 6.5)]
        for (bass, wanted) in levels {
            let output = try await render([(60, 1), (880, 1)], seconds: 2.2) { $0.effects.bass = bass }
            let change = { (from: Double) in 20 * log10(self.loudness(output, from: from) / self.loudness(usual, from: from)) }
            print("MEASURE 低音 \(bass): 低い音 \(change(0.4))dB、高い音 \(change(1.5))dB、最大 \(output.map(abs).max() ?? 0)")
            XCTAssertGreaterThan(change(0.4) - change(1.5), wanted, "\(bass)")
            XCTAssertGreaterThan(change(1.5), -6, "\(bass): 曲が小さくなりすぎる")
        }
        // 天井いっぱいまで大きくした曲でも、割れない(押さえる部品の誤差として、5% まではよいことにする)
        let loud = try await render([(60, 2)], seconds: 2, size: 0.95) { $0.effects.bass = .high }
        print("MEASURE 低音 大きい曲の最大 \(loud.map(abs).max() ?? 0)")
        XCTAssertLessThan(loud.map(abs).max() ?? 9, 1.05, "音が割れる")
    }

    /// 曲の途中で、決めた時刻にキーが変わること。くり返しで戻れば、前のキーに戻ること
    func testChangesKeyInTheMiddleOfSong() async throws {
        let wanted = try await render([(440, 1.5), (880, 1.5)], seconds: 2.8) { _ in }
        let turned = try await render([(440, 3)], seconds: 2.8) { $0.effects.turns = [KeyTurn(time: 1.5, semitones: 12)] }
        let right = pitchChanges(in: wanted, between: 440, and: 880), changes = pitchChanges(in: turned, between: 440, and: 880)
        print("MEASURE 途中で変える: \(changes)、曲そのものが変わるとき \(right)")
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(try XCTUnwrap(changes.first), try XCTUnwrap(right.first), accuracy: 0.25)

        let looped = try await render([(440, 3)], seconds: 5, loop: 44_100..<88_200) { $0.effects.turns = [KeyTurn(time: 1.5, semitones: 12)] }
        XCTAssertGreaterThanOrEqual(pitchChanges(in: looped, between: 440, and: 880).count, 6, "くり返すたびに、キーが戻って、また変わる")
    }

    /// モノラル(音が 1 本)の曲でも、キーと速さが正しく、左右の両方から同じ大きさで聞こえること(つなぎ方が合わないと、アプリが落ちる)
    func testKeyAndSpeedWorkForMonoSong() async throws {
        let ratio = pow(2, 3 / 12.0)
        for side in [0, 1] {
            let name = "モノラルの曲の\(side == 0 ? "左" : "右")"
            let output = try await render([(440, 1), (660, 1), (440, 1)], seconds: 2.7 / 0.85, channels: 1, side: side) {
                $0.key = KeyChange(3)
                $0.speed = Speed(percent: 85)
            }
            let changes = pitchChanges(in: output, between: 440 * ratio, and: 660 * ratio)
            print("MEASURE \(name): \(changes)、大きさ \(loudness(output, from: 0.6))")
            XCTAssertGreaterThan(loudness(output, from: 0.6), 0.1, "\(name)から、音が出ていない")
            guard changes.count == 2 else { XCTFail("\(name): 切り替わりが 2 回のはずが \(changes)"); continue }
            XCTAssertEqual(changes[1] - changes[0], 1 / 0.85, accuracy: 0.05, name)
            let middle = (changes[0] + changes[1]) / 2
            assertPitch(output, from: middle - 0.1, to: middle + 0.1, near: 660 * ratio, sampleRate: 44_100, name)
        }
    }

    /// モノラルの曲でも、全部の効果を使えること(つなぎ方が合わないと、アプリが落ちる)
    func testEffectsWorkForMonoSong() async throws {
        let output = try await render([(440, 2)], seconds: 1.5, channels: 1) {
            $0.key = KeyChange(2)
            $0.effects.bass = .high
            $0.effects.echo = .high
        }
        assertPitch(output, from: 0.8, to: 1.3, near: 440 * pow(2, 2 / 12.0), sampleRate: 44_100, "モノラル")
    }

    /// 響きを付けると、音が止んだあとにも残り、だんだん消えること。切れば、残らないこと
    func testEchoRemainsAfterSound() async throws {
        for echo in EffectLevel.allCases {
            let output = try await render([(440, 1), (0, 4)], seconds: 4.8) { $0.effects.echo = echo }
            let sound = loudness(output, from: 0.6), after = loudness(output, from: 1.4), end = loudness(output, from: 4.3)
            print("MEASURE 響き \(echo): 鳴っている間 \(sound)、直後 \(after)、3 秒後 \(end)")
            if echo == .off { XCTAssertLessThan(after, 0.001, "切っても響きが残る"); continue }
            XCTAssertGreaterThan(after / sound, 0.01, "\(echo): 響きがほとんど聞こえない")
            XCTAssertLessThan(after / sound, 0.6, "\(echo): 響きが大きすぎる")
            XCTAssertLessThan(end, after / 4, "\(echo): 響きが消えない")
            XCTAssertLessThanOrEqual(output.map(abs).max() ?? 9, 1, "\(echo): 音が割れる")
        }
    }

    /// 0.3 秒間の音の大きさ
    private func loudness(_ output: [Float], from: Double, sampleRate: Double = 44_100) -> Double {
        let part = output[Int(from * sampleRate)..<Int((from + 0.3) * sampleRate)]
        return sqrt(part.reduce(0) { $0 + Double($1) * Double($1) } / Double(part.count))
    }

    /// 位置は、鳴らした時間 × 速さで進むこと
    func testPositionFollowsSpeed() async throws {
        for (percent, isLinked) in [(50, false), (100, false), (200, false), (50, true), (200, true)] {
            _ = try await render([(440, 4)], seconds: 1.5) {
                $0.effects.isLinked = isLinked
                $0.speed = Speed(percent: percent)
            } atEnd: { graph, seconds in
                let position = Double(try XCTUnwrap(graph.position, "位置が分からない")) / 44_100
                print("MEASURE 位置 \(percent)% \(isLinked): \(position)、鳴らした時間 \(seconds)")
                XCTAssertEqual(position, seconds * Double(percent) / 100, accuracy: 0.03, "\(percent)%\(isLinked ? "(いっしょに変える)" : "")")
            }
        }
    }

    /// 区間のくり返しで、つなぎ目に無音が入らず、何周もすること
    func testLoopsWithoutGap() async throws {
        let rate = 44_100.0
        // 1.0〜1.5 秒の区間。まん中の 1.25 秒で 440Hz から 660Hz に変わる。
        let output = try await render([(440, 1.25), (660, 2)], seconds: 2.4, start: Int64(rate),
                                      loop: Int64(rate)..<Int64(rate * 1.5)) { _ in }
        let changes = pitchChanges(in: output, between: 440, and: 660)
        print("MEASURE くり返し: \(changes)")
        XCTAssertGreaterThanOrEqual(changes.count, 7, "3 周以上していない")
        for (a, b) in zip(changes, changes.dropFirst()) { XCTAssertEqual(b - a, 0.25, accuracy: 0.04) }
        let sounding = output.drop { abs($0) < 0.1 }
        var quiet = 0, longest = 0
        for sample in sounding { quiet = abs(sample) < 0.02 ? quiet + 1 : 0; longest = max(longest, quiet) }
        XCTAssertLessThan(Double(longest) / rate, 0.005, "つなぎ目に無音がある")
    }

    func testFrameAfterLooping() {
        let frame = KeyChangeGraph.frame
        XCTAssertEqual(frame(100, 50, nil), 150)
        XCTAssertEqual(frame(100, -3, nil), 100)
        XCTAssertEqual(frame(0, 250, 100..<300), 250)
        XCTAssertEqual(frame(0, 300, 100..<300), 100)
        XCTAssertEqual(frame(150, 150 + 200 * 3 + 7, 100..<300), 107)
    }

    private func assertPitch(_ samples: [Float], from: Double, to: Double, near expected: Double,
                             sampleRate: Double, _ name: String) {
        let part = samples[Int(from * sampleRate)..<Int(to * sampleRate)]
        let crossings = zeroCrossings(Array(part))
        guard crossings.count > 1 else { return XCTFail("\(name): 音が出ていない") }
        let measured = Double(crossings.count - 1) / (crossings.last! - crossings.first!) * sampleRate
        XCTAssertLessThan(abs(1200 * log2(measured / expected)), 10, "\(name): \(expected)Hz のはずが \(measured)Hz")
    }

    /// 波が 0 を下から上へ横切る場所
    private func zeroCrossings(_ samples: [Float]) -> [Double] {
        var found: [Double] = []
        for i in 1..<max(samples.count, 1) where samples[i - 1] < 0 && samples[i] >= 0 {
            found.append(Double(i) - Double(samples[i] / (samples[i] - samples[i - 1])))
        }
        return found
    }

    /// 低い音と高い音が切り替わった時刻(秒)
    private func pitchChanges(in samples: [Float], between low: Double, and high: Double, sampleRate: Double = 44_100) -> [Double] {
        // 鳴り始める前のごく小さなゆれ(テープのように速く回す部品が、0.0001 ほどの大きさで先に出す)は、音の高さではないので数えない
        let start = Double(samples.firstIndex { abs($0) >= 0.02 } ?? samples.count)
        let crossings = zeroCrossings(samples).filter { $0 >= start }, width = 6
        var isHigh: Bool?, times: [Double] = []
        for i in stride(from: width, to: crossings.count, by: 1) {
            let hz = Double(width) / (crossings[i] - crossings[i - width]) * sampleRate
            let now: Bool? = abs(hz - low) < (high - low) * 0.2 ? false : abs(hz - high) < (high - low) * 0.2 ? true : isHigh
            if let isHigh, let now, now != isHigh { times.append(crossings[i - width / 2] / sampleRate) }
            isHigh = now
        }
        return times
    }

    /// スピーカーから音を出さずに、結果だけを計算する。iPhone と同じように左右の 2 つで受け、side の側(0 が左、1 が右)を返す
    private func render(_ parts: [(Double, Double)], seconds: Double, sampleRate: Double = 44_100, size: Double = 0.4, channels: Int = 2, side: Int = 0,
                        start: AVAudioFramePosition = 0,
                        loop: Range<AVAudioFramePosition>? = nil, prepare: (KeyChangeGraph) -> Void,
                        atEnd: (KeyChangeGraph, _ seconds: Double) throws -> Void = { _, _ in }) async throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try SampleSong.writeTone(parts.map { (hz: $0.0, seconds: $0.1) }, to: url, sampleRate: sampleRate, size: size, channels: channels)
        let file = try AVAudioFile(forReading: url)

        let graph = KeyChangeGraph()
        let both = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        try graph.engine.enableManualRenderingMode(.offline, format: both, maximumFrameCount: 4096)
        graph.connect(format: file.processingFormat)
        prepare(graph)
        try graph.engine.start()
        graph.play(file, from: start, loop: loop) {}

        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: graph.engine.manualRenderingFormat, frameCapacity: 4096))
        var output: [Float] = []
        while output.count < Int(seconds * sampleRate) {
            let status = try graph.engine.renderOffline(4096, to: buffer)
            guard status == .success, let data = buffer.floatChannelData else {
                XCTFail("計算が途中で止まりました")
                return output
            }
            output.append(contentsOf: UnsafeBufferPointer(start: data[side], count: Int(buffer.frameLength)))
            graph.follow()  // 本当の再生では、時計が呼ぶ
            if loop != nil { try await Task.sleep(for: .milliseconds(10)) }  // 次の周を予約する時間をあげる
        }
        try atEnd(graph, Double(output.count) / sampleRate)  // まとめて計算するので、頼んだ秒数より少し長い
        graph.stop()
        graph.engine.stop()
        return output
    }
}
