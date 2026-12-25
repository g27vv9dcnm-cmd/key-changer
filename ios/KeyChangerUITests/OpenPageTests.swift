import XCTest

/// 配る形のアプリを指で操作するのと同じように動かし、動画を再生し、キーを変えても落ちないことを確かめる。
/// つなぐ先は Mac の中の「にせの YouTube」(ci/fake-site.py)。
/// アプリは曲ごとに設定を覚えるので、テストごとに違う動画を開く。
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
        field.typeText("https://youtu.be/CCCCCCCCCCC")
        app.buttons["開く"].tap()
        checkPagePlaysAndKeyChanges("typed")
        app.webViews.buttons["全画面"].tap()
        sleep(5)
        shoot("full-screen")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testPasteAddressAndChangeKey() {
        UIPasteboard.general.string = "https://www.youtube.com/watch?v=DDDDDDDDDDD&feature=share"
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 30))
        let paste = app.buttons.matching(NSPredicate(format: "label IN %@", ["Paste", "ペースト"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10), app.debugDescription)
        paste.tap()
        checkPagePlaysAndKeyChanges("pasted")
    }

    /// スライダー・速さ・くり返しを使い、アプリを開き直しても、マイキー帳から前の設定で開けること
    func testSlideSpeedRepeatAndReopenFromBook() {
        openVideo("AAAAAAAAAAA")
        app.webViews.buttons["再生する"].tap()
        XCTAssertTrue(app.webViews.staticTexts["再生中"].waitForExistence(timeout: 30), app.debugDescription)

        // キー: 指を動かした分だけ動き、離すと、いちばん近い半音で止まる
        slideKey(to: -5)
        slideKey(to: 4)
        slideKey(to: -2)
        shoot("slid")
        let key = label(startingWith: "今のキー")

        // 速さ
        for _ in 0..<5 { app.buttons["少し遅くする"].tap() }
        XCTAssertEqual(label(startingWith: "今の速さ"), "今の速さ 95%")

        // 再生と一時停止、5 秒
        app.buttons["5秒進む"].tap()
        app.buttons["一時停止"].tap()
        XCTAssertTrue(app.webViews.staticTexts["停止中"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["再生"].tap()
        XCTAssertTrue(app.webViews.staticTexts["再生中"].waitForExistence(timeout: 10), app.debugDescription)

        // くり返し
        for _ in 0..<3 { app.buttons["5秒戻る"].tap() }  // 曲の頭まで戻す(見本の曲は 12 秒で頭に戻るため)
        app.buttons["ここから"].tap()
        sleep(2)
        app.buttons["ここまで"].tap()
        let stop = app.buttons["区間のくり返しをやめる"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5), app.debugDescription)
        sleep(4)
        shoot("repeating")
        XCTAssertTrue(app.webViews.staticTexts["再生中"].exists, app.debugDescription)

        // 別の動画へ移ったら、元のまま。
        app.webViews.buttons["次の動画"].tap()
        XCTAssertTrue(app.staticTexts["今のキー 原曲"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(label(startingWith: "今の速さ"), "今の速さ 100%")
        XCTAssertFalse(stop.exists)
        sleep(2)

        // 開き直して、マイキー帳から
        app.terminate()
        app.launch()
        app.buttons["マイキー帳"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'テストの曲'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10), app.debugDescription)
        shoot("book")
        saved.tap()
        XCTAssertTrue(app.staticTexts[key].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(label(startingWith: "今の速さ"), "今の速さ 95%")
        XCTAssertTrue(stop.exists)
        XCTAssertTrue(app.webViews.staticTexts["再生できます"].waitForExistence(timeout: 60), app.debugDescription)
        sleep(1)
        shoot("reopened")
        checkNoError()  // 再生する前からキーが決まっていても、失敗と出さない
    }

    /// ページの検索の欄に文字を打つとき、キーの操作がキーボードの上へせり上がって、ページを隠さないこと
    func testPageStaysVisibleWhileTyping() {
        openVideo("FFFFFFFFFFF")
        let page = app.webViews.firstMatch
        let search = page.descendants(matching: .any).matching(NSPredicate(format: "label == 'ページの検索'")).firstMatch
        XCTAssertTrue(search.exists, app.debugDescription)
        search.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "キーボードが出ない: \(app.debugDescription)")
        app.typeText("abc")
        sleep(1)
        shoot("typing-in-page")
        let visible = min(page.frame.maxY, keyboard.frame.minY) - page.frame.minY
        XCTAssertGreaterThan(visible, 100, "ページがほとんど見えない(高さ \(visible))")
        XCTAssertGreaterThan(search.frame.minY, page.frame.minY - 1, "打っている欄が見えない")
        XCTAssertLessThan(search.frame.maxY, keyboard.frame.minY, "打っている欄がキーボードに隠れている")
        XCTAssertEqual(search.value as? String, "abc")
    }

    /// 画面が狭くても、操作の下に出る案内の文が「…」で切れないこと
    func testNoticeIsNotCutOff() {
        openVideo("EEEEEEEEEEE")
        app.buttons["ここまで"].tap()  // 曲の頭なので、「あとで押してください」と案内が出る
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '「ここまで」は'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5), app.debugDescription)
        let height = notice.frame.height
        shoot("notice")
        let needed = (notice.label as NSString).boundingRect(
            with: CGSize(width: app.frame.width - 32, height: 1000), options: .usesLineFragmentOrigin,
            attributes: [.font: UIFont.preferredFont(forTextStyle: .footnote)], context: nil).height
        XCTAssertGreaterThan(height, needed * 0.8, "案内の文が途中で切れている")
    }

    private func openVideo(_ id: String) {
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        field.typeText("https://youtu.be/\(id)")
        app.buttons["開く"].tap()
        XCTAssertTrue(app.webViews.staticTexts["再生できます"].waitForExistence(timeout: 60), app.debugDescription)
    }

    /// キーのスライダーのつまみを持って、その半音の所まで動かす
    private func slideKey(to target: Int) {
        let slider = app.descendants(matching: .any)["キー"].firstMatch
        XCTAssertTrue(slider.exists, app.debugDescription)
        let half = (slider.frame.width - 28) / 2  // つまみの幅(28)の分だけ、動ける範囲は狭い
        let place = { (semitones: Int) in
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: half * CGFloat(semitones) / 12, dy: 0))
        }
        place(currentKey ?? 0).press(forDuration: 0.3, thenDragTo: place(target), withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(1)
        XCTAssertEqual(currentKey, target, "指を動かした分だけ動いていない: \(label(startingWith: "今のキー"))")
    }

    /// 画面に出ているキー。半音ぴったりで止まっていなければ nil。
    private var currentKey: Int? {
        let text = label(startingWith: "今のキー").dropFirst("今のキー ".count)
        return text == "原曲" ? 0 : Int(text.replacingOccurrences(of: "−", with: "-"))
    }

    private func checkNoError() {
        let error = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'この動画の音は'")).firstMatch
        XCTAssertFalse(error.exists, "音を変えられる動画なのに、変えられないと出ている")
    }

    private func label(startingWith text: String) -> String {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch.label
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
        checkNoError()
    }

    /// 画面の画像を、Mac 側のフォルダに残す(シミュレーターからは Mac のフォルダに書ける)
    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }
}
