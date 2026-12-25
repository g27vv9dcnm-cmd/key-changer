import XCTest
@testable import KeyChanger

@MainActor
final class SongPlayerTests: XCTestCase {
    private func makePlayer(seconds: Double) throws -> SongPlayer {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        try SampleSong.writeTone([(440, seconds)], to: url)
        let player = SongPlayer()
        try player.load(Song(title: "テスト", url: url, duration: seconds))
        return player
    }

    func testSeekStaysInsideSong() throws {
        let player = try makePlayer(seconds: 2)
        player.seek(to: 1)
        XCTAssertEqual(player.currentTime, 1, accuracy: 0.01)
        player.seek(to: 99)
        XCTAssertEqual(player.currentTime, 2, accuracy: 0.01)
        player.seek(to: -5)
        XCTAssertEqual(player.currentTime, 0)
    }

    func testPlayAndPauseKeepPosition() async throws {
        let player = try makePlayer(seconds: 5)
        player.play()
        XCTAssertTrue(player.isPlaying, player.errorMessage ?? "")
        try await Task.sleep(for: .seconds(1))
        player.key = KeyChange(2)
        XCTAssertTrue(player.isPlaying, "再生中にキーを変えても止まらない")
        player.pause()
        let time = player.currentTime
        XCTAssertGreaterThan(time, 0.3)
        XCTAssertLessThan(time, 3)
        try await Task.sleep(for: .seconds(0.3))
        XCTAssertEqual(player.currentTime, time)
    }

    func testStopsAtEndAndReplaysFromStart() async throws {
        let player = try makePlayer(seconds: 0.5)
        player.play()
        for _ in 0..<50 where player.isPlaying { try await Task.sleep(for: .seconds(0.1)) }
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentTime, 0.5, accuracy: 0.01)
        player.play()
        XCTAssertTrue(player.isPlaying)
        XCTAssertLessThan(player.currentTime, 0.4)
        player.pause()
    }

    func testOpeningBrokenFileKeepsCurrentSong() async throws {
        let player = try makePlayer(seconds: 1)
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("broken.mp3")
        try Data("x".utf8).write(to: broken)
        await player.open(broken)
        XCTAssertEqual(player.song?.title, "テスト")
        XCTAssertNotNil(player.errorMessage)
        XCTAssertFalse(player.isLoading)
    }

    func testSkipStaysInsideSong() throws {
        let player = try makePlayer(seconds: 12)
        player.skip(5)
        XCTAssertEqual(player.currentTime, 5, accuracy: 0.01)
        player.skip(5)
        player.skip(5)
        XCTAssertEqual(player.currentTime, 12, accuracy: 0.01)
        player.seek(to: 3)
        player.skip(-5)
        XCTAssertEqual(player.currentTime, 0)
    }

    func testRepeatsWholeSongUntilTurnedOff() async throws {
        let player = try makePlayer(seconds: 0.6)
        player.repeatMode = .song
        player.play()
        try await Task.sleep(for: .seconds(2))
        XCTAssertTrue(player.isPlaying, "1 曲のリピートなのに止まった")
        player.repeatMode = .off
        XCTAssertTrue(player.isPlaying, "リピートをやめても、曲の終わりまでは続く")
        for _ in 0..<50 where player.isPlaying { try await Task.sleep(for: .seconds(0.1)) }
        XCTAssertFalse(player.isPlaying)
    }

    func testRepeatsPart() async throws {
        let player = try makePlayer(seconds: 8)
        player.seek(to: 5)
        player.play()
        player.repeatMode = .part(from: 1, to: 1.8)
        var times: [TimeInterval] = []
        for _ in 0..<60 {
            try await Task.sleep(for: .seconds(0.05))
            times.append(player.currentTime)
        }
        XCTAssertTrue(player.isPlaying)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(times.min()), 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(times.max()), 1.8)
        XCTAssertGreaterThanOrEqual(zip(times, times.dropFirst()).filter { $0 > $1 }.count, 2, "2 回以上戻るはず: \(times)")
    }

    func testNewSongStartsWithOriginalSettings() throws {
        let player = try makePlayer(seconds: 2)
        player.key = KeyChange(2)
        player.speed = Speed(percent: 70)
        player.repeatMode = .song
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        try SampleSong.writeTone([(440, 1)], to: url)
        try player.load(Song(title: "次の曲", url: url, duration: 1))
        XCTAssertEqual(player.key, KeyChange(0))
        XCTAssertEqual(player.speed, Speed(percent: 100))
        XCTAssertEqual(player.repeatMode, .off)
    }
}
