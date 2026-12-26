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

    /// 位置は、鳴らした時間 × 速さで進むこと
    func testPositionFollowsSpeed() async throws {
        for (percent, isLinked) in [(50, false), (100, false), (200, false), (50, true), (200, true)] {
            _ = try await render([(440, 4)], seconds: 1.5) {
                $0.effects.isLinked = isLinked
                $0.speed = Speed(percent: percent)
            } atEnd: { graph, seconds in
                let position = Double(try XCTUnwrap(graph.position, "位置が分からない")) / 44_100
                print("MEASURE 位置 \(percent)% \(isLinked): \(position)、鳴らした時間 \(seconds)")
                // 速さを変える部品が少し先まで読み込むので、そのぶん(約 0.1 秒)だけ先の位置になる
                XCTAssertEqual(position, seconds * Double(percent) / 100, accuracy: 0.15, "\(percent)%")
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
        let crossings = zeroCrossings(samples), width = 6
        var isHigh: Bool?, times: [Double] = []
        for i in stride(from: width, to: crossings.count, by: 1) {
            let hz = Double(width) / (crossings[i] - crossings[i - width]) * sampleRate
            let now: Bool? = abs(hz - low) < (high - low) * 0.2 ? false : abs(hz - high) < (high - low) * 0.2 ? true : isHigh
            if let isHigh, let now, now != isHigh { times.append(crossings[i - width / 2] / sampleRate) }
            isHigh = now
        }
        return times
    }

    /// スピーカーから音を出さずに、結果だけを計算する
    private func render(_ parts: [(Double, Double)], seconds: Double, sampleRate: Double = 44_100, start: AVAudioFramePosition = 0,
                        loop: Range<AVAudioFramePosition>? = nil, prepare: (KeyChangeGraph) -> Void,
                        atEnd: (KeyChangeGraph, _ seconds: Double) throws -> Void = { _, _ in }) async throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try SampleSong.writeTone(parts.map { (hz: $0.0, seconds: $0.1) }, to: url, sampleRate: sampleRate)
        let file = try AVAudioFile(forReading: url)

        let graph = KeyChangeGraph()
        try graph.engine.enableManualRenderingMode(.offline, format: file.processingFormat, maximumFrameCount: 4096)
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
            output.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
            if loop != nil { try await Task.sleep(for: .milliseconds(10)) }  // 次の周を予約する時間をあげる
        }
        try atEnd(graph, Double(output.count) / sampleRate)  // まとめて計算するので、頼んだ秒数より少し長い
        graph.stop()
        graph.engine.stop()
        return output
    }
}
