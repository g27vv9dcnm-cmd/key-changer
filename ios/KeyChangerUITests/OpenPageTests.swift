import XCTest

/// 配る形のアプリを指で操作するのと同じように動かし、動画を再生し、キーを変えても落ちないことを確かめる。
/// つなぐ先は Mac の中の「にせの YouTube」(ci/fake-site.py)。
final class OpenPageTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launch()
    }

    func testTypeAddressAndChangeKey() {
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        field.typeText("https://youtu.be/AAAAAAAAAAA")
        app.buttons["開く"].tap()
        checkPagePlaysAndKeyChanges("typed")
        app.webViews.buttons["全画面"].tap()
        sleep(5)
        shoot("full-screen")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testPasteAddressAndChangeKey() {
        UIPasteboard.general.string = "https://www.youtube.com/watch?v=AAAAAAAAAAA&feature=share"
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 30))
        let paste = app.buttons.matching(NSPredicate(format: "label IN %@", ["Paste", "ペースト"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10), app.debugDescription)
        paste.tap()
        checkPagePlaysAndKeyChanges("pasted")
    }

    private func checkPagePlaysAndKeyChanges(_ name: String) {
        XCTAssertTrue(app.webViews.staticTexts["再生できます"].waitForExistence(timeout: 60), app.debugDescription)
        shoot("\(name)-opened")
        app.webViews.buttons["再生する"].tap()
        let playing = app.webViews.staticTexts["再生中"]
        let isPlaying = playing.waitForExistence(timeout: 30)
        shoot("\(name)-playing")
        XCTAssertTrue(isPlaying, app.debugDescription)
        for _ in 0..<3 { app.buttons["半音上げる"].tap() }
        sleep(6)
        shoot("\(name)-key-changed")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(app.staticTexts["今のキー +3"].exists, app.debugDescription)
        XCTAssertTrue(playing.exists, app.debugDescription)
    }

    /// 画面の画像を、Mac 側のフォルダに残す(シミュレーターからは Mac のフォルダに書ける)
    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
