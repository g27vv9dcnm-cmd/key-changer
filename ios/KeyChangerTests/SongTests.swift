import XCTest
@testable import KeyChanger

final class SongImporterTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private var importedFolder: URL { folder.appendingPathComponent("imported") }

    func testImportsReadableFile() throws {
        let source = folder.appendingPathComponent("わたしの曲.wav")
        try SampleSong.writeTone([(440, 2)], to: source)
        let song = try SongImporter.importSong(from: source, into: importedFolder)
        XCTAssertEqual(song.title, "わたしの曲")
        XCTAssertEqual(song.duration, 2, accuracy: 0.01)
        XCTAssertTrue(FileManager.default.fileExists(atPath: song.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "元のファイルは残す")
    }

    func testRejectsFileThatIsNotAudio() throws {
        let source = folder.appendingPathComponent("memo.mp3")
        try Data("これは音ではない".utf8).write(to: source)
        assertRejected(source, .unreadable)
    }

    func testRejectsEmptyAudio() throws {
        let source = folder.appendingPathComponent("empty.wav")
        try SampleSong.writeTone([], to: source)
        XCTAssertThrowsError(try SongImporter.importSong(from: source, into: importedFolder))
    }

    func testRejectsAudioOverTwentyMinutes() throws {
        let source = folder.appendingPathComponent("long.wav")
        try SampleSong.writeTone([(440, 1205)], to: source, sampleRate: 8000)
        assertRejected(source, .tooLong(1205))
        XCTAssertEqual(SongError.tooLong(1205).errorDescription, "長すぎます(20分05秒)。20分以内の音声にしてください。")
    }

    private func assertRejected(_ source: URL, _ expected: SongError, line: UInt = #line) {
        XCTAssertThrowsError(try SongImporter.importSong(from: source, into: importedFolder), line: line) {
            XCTAssertEqual($0 as? SongError, expected, line: line)
        }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: importedFolder.path)) ?? []
        XCTAssertEqual(left, [], "失敗したコピーが残っている", line: line)
    }
}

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
}
