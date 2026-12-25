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

    /// 名前が違っても中身が同じなら同じ曲。元の場所の控えから、もう一度開ける。
    func testKnowsSameSongByContentAndReopens() throws {
        let first = folder.appendingPathComponent("a.wav"), same = folder.appendingPathComponent("b.wav")
        let other = folder.appendingPathComponent("c.wav")
        try SampleSong.writeTone([(440, 1)], to: first)
        try FileManager.default.copyItem(at: first, to: same)
        try SampleSong.writeTone([(441, 1)], to: other)
        let songs = try [first, same, other].map { try SongImporter.importSong(from: $0, into: importedFolder) }
        XCTAssertEqual(try XCTUnwrap(songs[0].contentID).count, 64)
        XCTAssertEqual(songs[0].contentID, songs[1].contentID)
        XCTAssertNotEqual(songs[0].contentID, songs[2].contentID)

        let bookmark = try XCTUnwrap(songs[0].bookmark)
        XCTAssertEqual(try SongImporter.importSong(from: bookmark, into: importedFolder).title, "a")
        try FileManager.default.removeItem(at: first)
        XCTAssertThrowsError(try SongImporter.importSong(from: bookmark, into: importedFolder)) {
            XCTAssertEqual($0 as? SongError, .missing)
        }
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
