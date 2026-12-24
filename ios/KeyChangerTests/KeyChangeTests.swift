import AVFoundation
import XCTest
@testable import KeyChanger

final class KeyChangeTests: XCTestCase {
    func testKeyStaysWithinTwelveSemitones() {
        XCTAssertEqual(KeyChange(13).semitones, 12)
        XCTAssertEqual(KeyChange(-99).semitones, -12)
        XCTAssertEqual(KeyChange(3).cents, 300)
    }

    func testLabels() {
        XCTAssertEqual(KeyChange(0).label, "原曲キー")
        XCTAssertEqual(KeyChange(3).label, "+3")
        XCTAssertEqual(KeyChange(-2).label, "−2")
    }

    /// 高さは半音の数どおりに変わり、音が切り替わる時刻(=速さ)は変わらないこと
    func testPitchChangesButTempoDoesNot() throws {
        for sampleRate in [44_100.0, 48_000.0] {
            for semitones in [-12, -5, 0, 1, 7, 12] {
                let output = try render(semitones: semitones, sampleRate: sampleRate)
                let ratio = pow(2, Double(semitones) / 12)
                // 前半 1.5 秒は 440Hz、後半は 660Hz。切り替わりの直前と直後を測る。
                assertPitch(output, from: 1.0, to: 1.35, near: 440 * ratio, sampleRate: sampleRate, "\(semitones)")
                assertPitch(output, from: 1.75, to: 2.1, near: 660 * ratio, sampleRate: sampleRate, "\(semitones)")
            }
        }
    }

    private func assertPitch(_ samples: [Float], from: Double, to: Double, near expected: Double,
                             sampleRate: Double, _ name: String) {
        let part = samples[Int(from * sampleRate)..<Int(to * sampleRate)]
        let measured = frequency(Array(part), sampleRate: sampleRate)
        let cents = 1200 * log2(measured / expected)
        XCTAssertLessThan(abs(cents), 10, "\(name) 半音: \(expected)Hz のはずが \(measured)Hz")
    }

    /// 波が 0 を下から上へ横切る間隔の平均から、高さを求める
    private func frequency(_ samples: [Float], sampleRate: Double) -> Double {
        var crossings: [Double] = []
        for i in 1..<samples.count where samples[i - 1] < 0 && samples[i] >= 0 {
            crossings.append(Double(i) - Double(samples[i] / (samples[i] - samples[i - 1])))
        }
        guard crossings.count > 1 else { return 1 }
        return Double(crossings.count - 1) / (crossings.last! - crossings.first!) * sampleRate
    }

    /// 音を鳴らさずに、キーを変えた結果だけを計算する
    private func render(semitones: Int, sampleRate: Double) throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try SampleSong.writeTone([(440, 1.5), (660, 1.5)], to: url, sampleRate: sampleRate)
        let file = try AVAudioFile(forReading: url)

        let graph = KeyChangeGraph()
        try graph.engine.enableManualRenderingMode(.offline, format: file.processingFormat, maximumFrameCount: 4096)
        graph.connect(format: file.processingFormat)
        graph.key = KeyChange(semitones)
        try graph.engine.start()
        graph.player.scheduleFile(file, at: nil)
        graph.player.play()

        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: graph.engine.manualRenderingFormat, frameCapacity: 4096))
        var output: [Float] = []
        while output.count < Int(file.length) {
            let status = try graph.engine.renderOffline(4096, to: buffer)
            guard status == .success, let data = buffer.floatChannelData else {
                XCTFail("計算が途中で止まりました")
                return output
            }
            output.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
        }
        graph.engine.stop()
        return output
    }
}
