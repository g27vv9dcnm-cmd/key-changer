import XCTest

/// 配る形のアプリを指で操作するのと同じように動かし、動画を再生し、キーを変えても落ちないことを確かめる。
/// つなぐ先は Mac の中の「にせのサイト」(ci/fake-site.py)。
final class OpenPageTests: XCTestCase {
    private let app = XCUIApplication()
    private var started = Date.now
    private lazy var screen = app.frame  // 画面の大きさは変わらないので、読むのは 1 回だけ(遅い Mac では、1 回に数秒かかる)

    override func setUp() {
        continueAfterFailure = false
        started = .now
        TimeLimit.start(name)
        app.launch()
    }

    /// 操作の大きさは覚えられるので、次のテストのために 1 行に戻しておく(全画面の動画や、ほかの画面の下に隠れているときは、押せない)
    override func tearDown() {
        let smaller = app.buttons["操作を小さくする"]
        if app.state == .runningForeground, smaller.exists, smaller.isHittable { smaller.tap() }
        TimeLimit.stop()
    }

    /// 落ちたときの画面を残して、あとで原因を調べられるようにする
    override func record(_ issue: XCTIssue) {
        savePicture(of: issue)
        super.record(issue)
    }

    func testTypeAddressAndChangeKey() {
        openVideo("CCCCCCCCCCC")
        checkPagePlaysAndKeyChanges("typed")
        press(app.webViews.buttons["全画面"])
        sleep(5)
        shoot("full-screen")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testPasteAddressAndChangeKey() {
        UIPasteboard.general.string = "https://www.youtube.com/watch?v=DDDDDDDDDDD&feature=share"
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 30))
        let paste = app.buttons.matching(NSPredicate(format: "label IN %@", ["Paste", "ペースト"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10), app.oneLine)
        paste.tap()
        checkPagePlaysAndKeyChanges("pasted")
    }

    /// ページを見るじゃまにならないこと: ふだんは 1 行だけで、押すと広がる。動画のないページでは出ない
    func testPanelStaysOutOfTheWay() {
        openVideo("GGGGGGGGGGG")
        let page = app.webViews.firstMatch, all = app.buttons["キーを0.1上げる"]
        XCTAssertTrue(keySlider.exists, app.oneLine)
        XCTAssertFalse(all.exists, "初めから全部の操作が出ている")
        XCTAssertLessThan((app.frame.maxY - panelTop) / app.frame.height, 0.2, "操作が画面をふさぎすぎている")

        // ページの下の端に固定された部品と、ページのいちばん下の行が、操作の下に隠れないこと
        XCTAssertLessThan(page.staticTexts["次の動画の案内"].frame.maxY, panelTop + 1, "固定された部品が隠れている")
        checkPageShowsThrough()
        page.swipeUp()
        sleep(1)
        shoot("panel-small")
        checkPageShowsThrough()
        // 操作のすき間を押しても、後ろのページは押されない。操作の上に見えているページは押せる
        let gap = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: keySlider.frame.midX, dy: keySlider.frame.maxY + 4))
        gap.tap()
        let pressed = page.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH 'を押した'")).firstMatch
        sleep(1)
        XCTAssertFalse(pressed.exists, "操作のすき間から、後ろのページが押された")
        page.staticTexts["おすすめ 6"].tap()
        XCTAssertTrue(pressed.waitForExistence(timeout: 5), "操作の上に見えているページが押せない")
        for _ in 0..<4 { page.swipeUp() }
        sleep(1)
        shoot("page-end")
        XCTAssertLessThan(page.staticTexts["おすすめ 20"].frame.maxY, panelTop + 1, "ページの終わりが隠れている")
        for _ in 0..<5 { page.swipeDown() }

        app.buttons["操作を大きくする"].tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5), app.oneLine)
        shoot("panel-large")
        app.buttons["操作を小さくする"].tap()
        XCTAssertTrue(isGone(all), app.oneLine)

        press(page.buttons["検索結果"])
        XCTAssertTrue(isGone(keySlider), "動画のないページにも操作が出ている")
        shoot("panel-hidden")
        press(page.buttons["次の動画"])
        shoot("next-pressed")  // 7・8 回目の検査の iOS 27 では、このあたりで 80 秒ほど固まった。どこで固まるかを残す
        XCTAssertTrue(keySlider.waitForExistence(timeout: 5), app.oneLine)
    }

    /// ほかのアプリへ移って戻っても、変えた音がまた出ること
    func testSoundComesBackAfterLeavingApp() {
        openVideo("IIIIIIIIIII")
        let page = app.webViews.firstMatch
        play(page.buttons["再生する"], until: "再生中")
        for _ in 0..<3 { app.buttons["半音上げる"].tap() }
        checkHeard("キーを変えても、変えた音が出ていない")
        let trips: [(times: Int, away: UInt32)] = [(1, 3), (2, 12)]
        for (times, away) in trips {
            XCUIDevice.shared.press(.home)
            sleep(away)
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
            sleep(1)
            // 戻っただけでは鳴らない。ページの再生ボタンを押すと、続きから、変えた音で鳴る
            let stopped = page.staticTexts["停止中"]
            XCTAssertTrue(stopped.waitForExistence(timeout: 5), "戻っただけで、ひとりでに鳴っている: \(app.oneLine)")
            XCTAssertFalse(isGone(stopped, within: 3), "戻って少したつと、ひとりでに鳴り始めた: \(app.oneLine)")
            play(page.buttons["再生する"], until: "再生中")
            checkHeard("\(times) 回目に戻ったあと、変えた音が出ない")
            XCTAssertEqual(label(startingWith: "今のキー"), "今のキー +3")
            checkNoError()
        }
        shoot("came-back")
    }

    /// 上の欄は、「×」を 1 回押すだけで全部消え、そのまま新しい URL を入れられること
    func testClearsWholeAddressAtOnce() {
        open("https://blog.test/second?a=long-long-long-long-long-long-address", showing: "次の記事")
        let field = app.textFields.firstMatch, clear = app.buttons["入力を全部消す"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "欄を空にするボタンがない")
        shoot("address")
        clear.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "消したあと、続けて打てない")
        XCTAssertEqual(field.value as? String, field.placeholderValue, "全部は消えていない")
        XCTAssertFalse(clear.exists, "空なのに、消すボタンが出ている")
        shoot("address-cleared")
        field.typeText("blog.test")
        app.buttons["開く"].tap()
        XCTAssertTrue(app.webViews.staticTexts["テストのブログ"].waitForExistence(timeout: 60), app.oneLine)
        XCTAssertEqual(field.value as? String, "https://blog.test/")
    }

    /// ページの検索の欄に文字を打つとき、キーの操作がキーボードの上へせり上がって、ページを隠さないこと
    func testPageStaysVisibleWhileTyping() {
        openVideo("FFFFFFFFFFF")
        let page = app.webViews.firstMatch
        let search = page.descendants(matching: .any).matching(NSPredicate(format: "label == 'ページの検索'")).firstMatch
        XCTAssertTrue(search.exists, app.oneLine)
        search.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "キーボードが出ない: \(app.oneLine)")
        app.typeText("abc")
        sleep(1)
        shoot("typing-in-page")
        // 遅い Mac では、場所を 1 つ読むのに 6 秒ほどかかるので、1 回ずつだけ読む
        let panel = panelTop, keys = keyboard.frame.minY, whole = page.frame, typed = search.frame
        XCTAssertGreaterThan(panel, keys, "操作がキーボードの上へせり上がっている")
        let visible = min(whole.maxY, panel, keys) - whole.minY
        XCTAssertGreaterThan(visible, 100, "ページがほとんど見えない(高さ \(visible))")
        XCTAssertGreaterThan(typed.minY, whole.minY - 1, "打っている欄が見えない")
        XCTAssertLessThan(typed.maxY, keys, "打っている欄がキーボードに隠れている")
        XCTAssertEqual(search.value as? String, "abc")
    }

    /// 初めに YouTube が開き、言葉を入れると YouTube の中で探せること。動画へ移ると操作が出て、戻ると消えること
    func testOpensYouTubeAndSearches() {
        let page = app.webViews.firstMatch, field = app.textFields.firstMatch
        XCTAssertTrue(page.staticTexts["YouTube のホーム"].waitForExistence(timeout: 60), "開いても、YouTube が出ない: \(app.oneLine)")
        XCTAssertEqual(field.value as? String, "https://m.youtube.com/", "上の欄に、いまの場所が出ていない")
        XCTAssertFalse(keySlider.exists, "動画のないページに、操作が出ている")
        shoot("home")

        open("abc def", showing: "「abc def」の検索結果")
        XCTAssertFalse(keySlider.exists, "検索結果のページに、操作が出ている")
        shoot("search")
        press(page.links["見つけた動画へ"], toShow: page.staticTexts["再生できます"], within: 60, orSay: "リンク先の動画のページが開かない")
        XCTAssertTrue(keySlider.waitForExistence(timeout: 10), "動画のページなのに、操作が出ない: \(app.oneLine)")
        press(app.buttons["戻る"])
        XCTAssertTrue(page.staticTexts["「abc def」の検索結果"].waitForExistence(timeout: 30), app.oneLine)
        XCTAssertTrue(isGone(keySlider), "動画のないページに、前の操作が残っている")
        press(app.buttons["進む"])
        XCTAssertTrue(page.staticTexts["再生できます"].waitForExistence(timeout: 60), app.oneLine)
    }

    /// つまみ・半音・0.1 のボタンで決めた高さになり、1 回押すと原曲に戻ること。別の動画へ移っても、原曲に戻ること
    func testSlideFineTuneAndReturnToOriginal() throws {
        openVideo("AAAAAAAAAAA")
        play(app.webViews.buttons["再生する"], until: "再生中")

        // キー(1 行だけのまま): 指を動かした分だけ動き、離すと、半音の間でもそこで止まる
        var stopped = slideKey(from: 0, to: -5.5)
        stopped = slideKey(from: stopped, to: 3.5)
        stopped = slideKey(from: stopped, to: -2.5)
        shoot("slid")

        // 微調整は 0.1 ずつ。半音のボタンは、次の半音ぴったりに合わせる
        app.buttons["操作を大きくする"].tap()
        XCTAssertTrue(app.buttons["キーを0.1上げる"].waitForExistence(timeout: 5), app.oneLine)
        for _ in 0..<2 { app.buttons["キーを0.1上げる"].tap() }
        XCTAssertEqual(try XCTUnwrap(currentKey), stopped + 0.2, accuracy: 0.01)
        app.buttons["半音下げる"].tap()
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー −3")
        app.buttons["キーを0.1下げる"].tap()
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー −3.1")
        checkHeard("細かく合わせたあと、変えた音が出ていない")

        let original = app.buttons["原曲に戻す"]
        press(original)
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー 原曲")
        XCTAssertFalse(original.isEnabled, "原曲なのに、「原曲に戻す」を押せる")
        XCTAssertTrue(app.webViews.staticTexts["再生中"].exists, "原曲に戻したら、動画が止まった: \(app.oneLine)")

        // 別の動画へ移ったら、原曲のまま
        app.buttons["半音上げる"].tap()
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー +1")
        press(app.webViews.buttons["次の動画"], toShow: app.staticTexts["今のキー 原曲"], within: 10, orSay: "別の動画へ移っても、キーが原曲に戻らない")
        checkNoError()
    }

    /// 変えられない動画では、キーを選んだときに、わけが出ること。調べるための情報をコピーでき、原曲に戻すと、わけが消えること
    func testTellsWhyKeyCannotChange() {
        openVideo("KKKKKKKKKKK")  // 仮のサイトでは、この番号だけ、細切れでなく 1 つのファイルで届く
        play(app.webViews.buttons["再生する"], until: "再生中")
        let reason = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'この版ではまだ'")).firstMatch
        XCTAssertFalse(reason.exists, "原曲のままなのに、案内が出ている")
        app.buttons["半音上げる"].tap()
        XCTAssertTrue(reason.waitForExistence(timeout: 10), "変えられない動画なのに、わけが出ない: \(app.oneLine)")
        shoot("cannot-change")
        press(app.buttons["情報をコピー"])
        XCTAssertTrue(app.buttons["コピーしました"].waitForExistence(timeout: 10), app.oneLine)
        app.buttons["半音下げる"].tap()
        XCTAssertTrue(isGone(reason), "原曲に戻したのに、案内が残っている")
    }

    /// ボタンの上から指をずらして離したら、ボタンが押されないこと。ふつうに押せば、効くこと
    func testDraggingOffButtonDoesNotPressIt() {
        openVideo("MMMMMMMMMMM")
        let up = app.buttons["半音上げる"]
        for turn in 1...3 {
            let place = up.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            place.press(forDuration: 0.05, thenDragTo: place.withOffset(CGVector(dx: 0, dy: -200)))
            sleep(1)
            XCTAssertEqual(label(startingWith: "今のキー"), "今のキー 原曲", "\(turn) 回目: 指をずらしただけで、ボタンが押された")
        }
        press(up)
        XCTAssertTrue(app.staticTexts["今のキー +1"].waitForExistence(timeout: 5), "ふつうに押しても、効かない")
    }

    /// 押せるようになるのを待ってから押す。ページの中の部品は、開いた直後や送っている途中だと、見えていてもまだ押せない。
    /// 灰色のボタン(まだ使えない)を押しても、何も起きないまま次へ進んでしまうので、使えるようになるのも待つ。
    /// 画面の形が変わっている途中は、部品の場所が決まらず、iOS 27 では、押せるかを尋ねるだけで落ちる。先に、場所が画面の中にあるかを見る
    private func press(_ element: XCUIElement, line: UInt = #line) {
        let limit = Date.now + 30
        var isReady = false
        while !isReady, Date.now < limit {
            if let now = try? element.snapshot(), now.isEnabled, !now.frame.isEmpty,
               screen.contains(CGPoint(x: now.frame.midX, y: now.frame.midY)), element.isHittable {
                isReady = true
            } else {
                usleep(300_000)
            }
        }
        if !isReady {
            shoot("cannot-press-\(line)")  // 原因を調べるための写真
            XCTAssertTrue(element.isEnabled, "灰色のまま、使えるようにならない: \(app.oneLine)", line: line)
        }
        element.tap()  // 押せないままなら、ここで落ちる
    }

    /// ページの中の部品を押し、出てくるはずのもの(shown)を待つ。
    /// 仮のページ(ci/fake-decoder.js)は、届いた指の数を書く。押す前から増えていないときだけ、もう一度押す。届いたのに出てこないときは、ここで落ちる。
    private func press(_ part: XCUIElement, toShow shown: XCUIElement, within seconds: TimeInterval, orSay problem: String, line: UInt = #line) {
        let before = touches
        press(part, line: line)
        if shown.waitForExistence(timeout: seconds) { return }
        if touches == before {
            noteMissedTap("ページのボタン", line: line)
            press(part, line: line)
            if shown.waitForExistence(timeout: seconds) { return }
        }
        XCTFail("\(problem)。\(pageNotes)。\(app.oneLine)", line: line)
    }

    /// ページの中の再生ボタンを押し、再生が始まって、その文が出るのを待つ
    private func play(_ button: XCUIElement, until text: String, line: UInt = #line) {
        press(button, toShow: app.webViews.staticTexts[text], within: 30, orSay: "押しても、再生が始まらない", line: line)
    }

    /// 押したのに、何も起きなかった回数
    private static var missedTaps = 0

    /// 遅い Mac の仮想の iPhone では、押したことが、どこにも届かないことがある。記録に残して、もう一度だけ押す。
    /// たまにしか起きないはずなので、全部のテストで 3 回になったら、アプリの不具合とみて落とす
    private func noteMissedTap(_ place: String, line: UInt) {
        Self.missedTaps += 1
        print("** \(place)を押しても、何も起きなかった(\(Self.missedTaps) 回目)。もう一度だけ押す")
        XCTAssertLessThan(Self.missedTaps, 3, "押しても何も起きないことが、何度もある", line: line)
    }

    /// アプリが変えた音が、本当に出るのを待つ。
    /// 仮想の iPhone の、音を波に戻す部品が止まっていたせいで出ないときは、動き出すのを待って、もう一度だけ確かめる
    private func checkHeard(_ problem: String, within seconds: TimeInterval = 20, line: UInt = #line) {
        let heard = app.webViews.firstMatch.staticTexts["変えた音が出ている"]
        if heard.waitForExistence(timeout: seconds) { return }
        if waitForDecoder(), heard.waitForExistence(timeout: seconds) { return }
        XCTFail("\(problem)。\(pageNotes)", line: line)
    }

    /// 仮のページ(ci/fake-decoder.js)が、音を波に戻す部品を見張って書く文。一度も止まっていなければ、ない
    private var decoderNote: XCUIElement { app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '音の部品が止ま'")).firstMatch }
    /// 仮のページが、届いた指を数えて書く文。一度も触れられていなければ、空。埋め込みの動画は、別に数えて書く
    private var touches: [String] {
        app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '指が届いた'")).allElementsBoundByIndex.map { $0.label }
    }

    /// 落ちたときに記録へ残す、仮のページの様子(音の部品が止まったか・変えた音の詳しい様子・ページが固まった長さ・届いた指の数)
    private var pageNotes: String {
        let isNote = NSPredicate(format: "label BEGINSWITH '音の部品が' OR label BEGINSWITH '詳しい様子' OR label BEGINSWITH 'ページが固まった' OR label BEGINSWITH '指が届いた'")
        let notes = app.webViews.staticTexts.matching(isNote).allElementsBoundByIndex.map { $0.label }
        return "仮のページの様子: \(notes.isEmpty ? "気になることはない" : notes.joined(separator: "。"))"
    }

    /// このページを開いてから、音を波に戻す部品が止まっていたら、動き出すのを待って true。止まっていなければ、すぐに false
    private func waitForDecoder() -> Bool {
        guard decoderNote.exists else { return false }
        let isBack = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '音の部品が止まった回数'")).firstMatch.waitForExistence(timeout: 240)
        print("** 仮想の iPhone の、音を波に戻す部品が止まっていた: \(isBack ? "動き出した" : "止まったまま")")
        return isBack
    }

    private func openVideo(_ id: String) {
        open("https://youtu.be/\(id)", showing: "再生できます")
    }

    /// 上の欄に打って開き、ページにその文が出るのを待つ
    private func open(_ address: String, showing text: String) {
        let field = app.textFields.firstMatch, keyboard = app.keyboards.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        if !keyboard.waitForExistence(timeout: 10) {
            noteMissedTap("上の欄", line: #line)
            field.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "キーボードが出ない: \(app.oneLine)")
        }
        field.typeText(address)
        app.buttons["開く"].tap()
        let found = app.webViews.staticTexts[text]
        if found.waitForExistence(timeout: 60) { return }
        // 仮の iPhone の通信が止まり、仮のページが 1 文字も届かないことがある(iOS 27 で 1 回。わけは未確認)。真っ白なときだけ、もう一度開く。
        // ページが出ているのに文がないとき、アプリが「開けない」と知らせているとき、もう一度でもだめなときは、ここで落ちる
        let isRefused = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'ページを開けませんでした'")).firstMatch.exists
        if app.webViews.staticTexts.count == 0, !isRefused {
            shoot("blank-page")
            print("** ページが真っ白なままだった: \(address)。仮のサイトに届いた頼み: \(Self.siteLog)")
            noteMissedTap("ページを開くボタン", line: #line)
            field.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "キーボードが出ない: \(app.oneLine)")
            app.buttons["入力を全部消す"].tap()
            field.typeText(address)
            app.buttons["開く"].tap()
        }
        XCTAssertTrue(found.waitForExistence(timeout: 60), app.oneLine)
    }

    /// 仮のサイト(ci/fake-site.py)の記録の、新しいほう。頼みが届いていなければ、仮の iPhone から出ていない
    private static var siteLog: String {
        guard let shots = ProcessInfo.processInfo.environment["SHOTS"] else { return "分からない" }
        let file = URL(fileURLWithPath: shots).deletingLastPathComponent().appendingPathComponent("site.log")
        guard let log = try? String(contentsOf: file, encoding: .utf8) else { return "読めない" }
        return log.split(separator: "\n").filter { $0.contains("HTTP/1.1") }.suffix(8).joined(separator: " / ")
    }

    /// キーのスライダーのつまみを、いまの高さ(now)の所で持って、target の所まで動かし、止まった高さを返す。
    /// 指の位置の細かさの分(0.3)だけ、ずれてもよい
    private func slideKey(from now: Double, to target: Double) -> Double {
        let slider = keySlider
        let half = (slider.frame.width - 28) / 2  // つまみの幅(28)の分だけ、動ける範囲は狭い
        let place = { (semitones: Double) in
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: half * CGFloat(semitones) / 12, dy: 0))
        }
        place(now).press(forDuration: 0.3, thenDragTo: place(target), withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(1)
        let stopped = currentKey ?? .nan
        XCTAssertEqual(stopped, target, accuracy: 0.3, "指を離した所で止まっていない: \(label(startingWith: "今のキー"))")
        return stopped
    }

    /// 操作の上の端。出ていなければ、画面の下の端。
    private var panelTop: CGFloat {
        let handle = app.buttons.matching(NSPredicate(format: "label IN %@", ["操作を大きくする", "操作を小さくする"])).firstMatch
        return handle.exists ? handle.frame.minY : app.frame.maxY
    }

    /// 操作の後ろに、ページの色(赤)が透けて見えること。ページの下に固定された部品があっても、その色で塗りつぶされない。
    /// iOS 26 より前は、重ねずに並べる。
    private func checkPageShowsThrough() {
        guard #available(iOS 26, *) else { return }
        let handle = app.buttons["操作を大きくする"].frame
        let place = CGPoint(x: handle.minX + handle.width / 4, y: handle.midY)  // 取っ手の左の、何も描いていない所
        let image = XCUIScreen.main.screenshot().image, scale = image.scale
        let dot = image.cgImage!.cropping(to: CGRect(x: place.x * scale, y: place.y * scale, width: 1, height: 1))!
        var pixel = [UInt8](repeating: 0, count: 4)  // 赤・緑・青・濃さ
        pixel.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        XCTAssertGreaterThan(Int(pixel[0]) - Int(pixel[2]), 25, "後ろのページが透けて見えない: \(pixel)")
    }

    private var keySlider: XCUIElement { app.descendants(matching: .any)["キーのスライダー"].firstMatch }

    /// 画面に出ているキー
    private var currentKey: Double? {
        let text = label(startingWith: "今のキー").dropFirst("今のキー ".count)
        return text == "原曲" ? 0 : Double(text.replacingOccurrences(of: "−", with: "-"))
    }

    /// 決めた秒数のうちに、画面から消えたか(同じ働きの命令は、Xcode の版で書き方が違う)。
    /// 遅い Mac では、1 回見るのに数秒かかる。閉じる動きの途中を 1 回見ただけで決めないように、少なくとも 4 回は見る
    private func isGone(_ element: XCUIElement, within seconds: TimeInterval = 5) -> Bool {
        let limit = Date.now + seconds
        var looks = 0
        while looks < 4 || Date.now < limit {
            if !element.exists { return true }
            looks += 1
            usleep(300_000)
        }
        return false
    }

    /// 「変えられませんでした」と出ていないか。部品が止まっていたせいで出たのなら、動き出したあとに、ひとりでに消えること
    private func checkNoError(line: UInt = #line) {
        let error = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '変えられません'")).firstMatch
        guard error.exists else { return }
        if waitForDecoder(), isGone(error, within: 15) { return }
        XCTFail("変えられる音なのに、変えられないと出ている。\(pageNotes)", line: line)
    }

    private func label(startingWith text: String) -> String {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch.label
    }

    private func checkPagePlaysAndKeyChanges(_ name: String) {
        XCTAssertTrue(app.webViews.staticTexts["再生できます"].waitForExistence(timeout: 60), app.oneLine)
        shoot("\(name)-opened")
        play(app.webViews.buttons["再生する"], until: "再生中")
        let playing = app.webViews.staticTexts["再生中"]
        shoot("\(name)-playing")
        for _ in 0..<3 { app.buttons["半音上げる"].tap() }
        sleep(6)
        shoot("\(name)-key-changed")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(app.staticTexts["今のキー +3"].exists, app.oneLine)
        XCTAssertTrue(playing.exists, app.oneLine)
        checkNoError()
    }

    /// 画面の画像を、Mac 側のフォルダに残す(シミュレーターからは Mac のフォルダに書ける)。
    /// 時間切れになったときに遅い所が分かるように、テストを始めてからの秒数も記録に出す。
    private func shoot(_ name: String) {
        print("** \(name): \(Int(Date.now.timeIntervalSince(started))) 秒")
        savePicture(name)
    }
}

/// 1 本のテストが 10 分たっても終わらなければ、そこで落とし、次のテストへ進ませる(遅い Mac でも、いままでで長くて 8 分)。
/// 上限がないと、どこか 1 か所で止まっただけで仕事ごと時間切れになり、どのテストで止まったのかも分からない(9 回目の検査の iOS 26)
enum TimeLimit {
    private static var alarm: DispatchWorkItem?

    static func start(_ test: String) {
        alarm?.cancel()
        let bell = DispatchWorkItem {
            print("** \(test) が、10 分たっても終わらない")
            fflush(stdout)
            fatalError("\(test) が、10 分たっても終わらない")
        }
        alarm = bell
        DispatchQueue.global().asyncAfter(deadline: .now() + 600, execute: bell)
    }

    static func stop() { alarm?.cancel() }
}

/// 写真を撮れなかったときに、Xcode が出す文
private let noPicture = "Failed to get screenshot"

extension XCTestCase {
    /// いまの画面を写真にする。GitHub では、仕事の記録に「IMAGE 名前 …」として残る。
    /// 写真は、あとで人が見るためのもので、合格の条件ではない。遅い Mac で 1 分待っても撮れないときは、撮らずに先へ進む
    func savePicture(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        options.issueMatcher = { $0.compactDescription.contains(noPicture) }  // ほかの失敗は、これまでどおり落ちる
        let goesOn = continueAfterFailure
        continueAfterFailure = true
        XCTExpectFailure("写真を撮れなかった: \(name)", options: options) {
            _ = try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        }
        continueAfterFailure = goesOn
    }

    /// 落ちたときの画面を、「failed-テストの名前」という写真にする
    func savePicture(of issue: XCTIssue) {
        if issue.compactDescription.contains(noPicture) {
            print("** 写真を撮れなかった: \(issue.compactDescription)")  // ここでまた撮ると、終わらなくなる
            return
        }
        let test = name.split(separator: " ").last.map { String($0.dropLast()) } ?? name  // 「-[部品の名前 テストの名前]」から、テストの名前だけ
        savePicture("failed-\(test)")
    }
}

extension XCUIElement {
    /// 画面にある部品の一覧を 1 行にしたもの(GitHub の記録には、落ちた理由の 1 行目しか残らないため)
    var oneLine: String {
        debugDescription.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " / ")
    }
}
