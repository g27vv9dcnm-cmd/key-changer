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

        // イヤホンをつなぐと、iPhone が音の部品を止める。同じ位置から、ひとりでに続ける
        let longer = try makePlayer(seconds: 60), manager = PlaybackManager(player: longer, page: BrowserPage())
        longer.seek(to: 20)
        await manager.togglePlay(longer)
        try await Task.sleep(for: .seconds(1))
        longer.engine.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: longer.engine)
        try await Task.sleep(for: .seconds(2))
        XCTAssertTrue(longer.isPlaying, "イヤホンをつないだだけで止まった")
        XCTAssertGreaterThan(longer.currentTime, 20.5, "つないだら、前の位置へ戻った")
        XCTAssertLessThan(longer.currentTime, 40)
        longer.pause()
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

    /// 開けないファイルを選んだら、前の曲を、止めたまま、同じ位置・キー・速さで残す
    func testOpeningBrokenFileKeepsCurrentSong() async throws {
        let player = try makePlayer(seconds: 20), manager = PlaybackManager(player: player, page: BrowserPage())
        player.key = KeyChange(2)
        player.speed = Speed(percent: 90)
        player.seek(to: 5)
        await manager.togglePlay(player)
        XCTAssertTrue(player.isPlaying)
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("broken.mp3")
        try Data("x".utf8).write(to: broken)
        await manager.choose(.file(broken))
        XCTAssertEqual(player.song?.title, "テスト")
        XCTAssertNotNil(manager.errorMessage(for: player))
        XCTAssertFalse(player.isLoading)
        XCTAssertFalse(player.isPlaying, "前の曲が、鳴ったまま")
        XCTAssertGreaterThanOrEqual(player.currentTime, 5)
        XCTAssertLessThan(player.currentTime, 15)
        XCTAssertEqual(player.key, KeyChange(2))
        XCTAssertEqual(player.speed, Speed(percent: 90))
    }

    /// 曲を用意している間に止めたら、用意ができても鳴らさない。別の曲を選んだら、後に選んだ曲だけを開く
    func testDoesNotStartAfterPause() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // 中身が同じファイルは、名前が違っても同じ曲として扱うので、1 曲ずつ音の高さを変える
        let songs = try [("1", 440.0), ("2", 550), ("3", 660)].map { name, tone in
            let url = folder.appendingPathComponent(name + ".wav")
            try SampleSong.writeTone([(tone, 5)], to: url)
            return url
        }
        let player = SongPlayer(), manager = PlaybackManager(player: player, page: BrowserPage())
        func waitUntilLoading() async {
            for _ in 0..<1000 where !player.isLoading { await Task.yield() }
            XCTAssertTrue(player.isLoading)
        }
        let choosing = Task { await manager.choose(.file(songs[0])) }
        await waitUntilLoading()
        await manager.togglePlay(player)
        await choosing.value
        XCTAssertEqual(player.song?.title, "1")
        XCTAssertFalse(player.isPlaying, "止めたのに、読めたら鳴り始めた")

        let older = Task { await manager.choose(.file(songs[1])) }
        await waitUntilLoading()
        await manager.choose(.file(songs[2]))
        await older.value
        XCTAssertEqual(player.song?.title, "3", "読み込み中に選んだ曲が、無視された")
        XCTAssertTrue(player.isPlaying)
        XCTAssertFalse(player.isLoading)

        // 続けて流すときも同じ
        player.pause()
        await player.open([songs[0], songs[1]])
        player.play()
        let changing = Task { await player.next() }
        await waitUntilLoading()
        player.pause()
        await changing.value
        XCTAssertEqual(player.place, 1)
        XCTAssertFalse(player.isPlaying, "止めたのに、次の曲が鳴り始めた")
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

    /// 鳴らしている途中で、5 秒進むなどで曲の終わりを越えたら、終わりで止まる。もう一度押せば、頭から鳴る
    func testStopsWhenSkippingPastEnd() async throws {
        let player = try makePlayer(seconds: 4)
        player.play()
        XCTAssertTrue(player.isPlaying, player.errorMessage ?? "")
        player.skip(5)
        for _ in 0..<20 where player.isPlaying { try await Task.sleep(for: .seconds(0.1)) }
        XCTAssertFalse(player.isPlaying, "曲の終わりを越えたのに、止まらない")
        XCTAssertEqual(player.currentTime, 4, accuracy: 0.01)
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(player.isPlaying, "終わりで止まったあと、ひとりでに鳴り始めた")
        player.play()
        XCTAssertTrue(player.isPlaying)
        XCTAssertLessThan(player.currentTime, 2, "頭から鳴らない")
        player.pause()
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
