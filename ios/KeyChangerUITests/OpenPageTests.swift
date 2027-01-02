import XCTest

/// 配る形のアプリを指で操作するのと同じように動かし、動画を再生し、キーを変えても落ちないことを確かめる。
/// つなぐ先は Mac の中の「にせのサイト」(ci/fake-site.py)。
/// アプリは曲ごとに設定を覚えるので、テストごとに違う動画を開く。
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
        clean()
        TimeLimit.stop()
    }

    /// アプリの保存場所のうち、テストが使った所。次のテストのために消す(消す前に、アプリを終わらせる)
    private var placesToClean: [URL] = []

    private func clean() {
        guard !placesToClean.isEmpty else { return }
        app.terminate()
        for place in placesToClean { try? FileManager.default.removeItem(at: place) }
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

    /// スライダー・速さ・くり返しを使い、アプリを開き直しても、マイキー帳から前のキーと速さで開けること
    func testSlideSpeedRepeatAndReopenFromBook() throws {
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
        let key = label(startingWith: "今のキー")
        XCTAssertEqual(key, "今のキー −3.1")

        // 速さ
        for _ in 0..<5 { app.buttons["少し遅くする"].tap() }
        XCTAssertEqual(label(startingWith: "今の速さ"), "今の速さ 95%")

        // 再生と一時停止、5 秒
        app.buttons["5秒進む"].tap()
        app.buttons["一時停止"].tap()
        XCTAssertTrue(app.webViews.staticTexts["停止中"].waitForExistence(timeout: 10), app.oneLine)
        app.buttons["再生"].tap()
        XCTAssertTrue(app.webViews.staticTexts["再生中"].waitForExistence(timeout: 10), app.oneLine)

        // くり返し
        for _ in 0..<3 { app.buttons["5秒戻る"].tap() }
        app.buttons["ここから"].tap()
        sleep(2)
        app.buttons["ここまで"].tap()
        let stop = app.buttons["区間のくり返しをやめる"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5), app.oneLine)
        sleep(4)
        shoot("repeating")
        XCTAssertTrue(app.webViews.staticTexts["再生中"].exists, app.oneLine)

        // 別の動画へ移ったら、元のまま。
        press(app.webViews.buttons["次の動画"], toShow: app.staticTexts["今のキー 原曲"], within: 10, orSay: "別の動画へ移っても、キーが原曲に戻らない")
        XCTAssertEqual(label(startingWith: "今の速さ"), "今の速さ 100%")
        XCTAssertFalse(stop.exists)
        sleep(2)

        // 開き直して、マイキー帳から
        app.terminate()
        app.launch()
        app.buttons["マイキー帳"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'テストの曲'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10), app.oneLine)
        shoot("book")
        saved.tap()
        XCTAssertTrue(app.staticTexts[key].waitForExistence(timeout: 30), app.oneLine)
        XCTAssertEqual(label(startingWith: "今の速さ"), "今の速さ 95%")
        XCTAssertTrue(app.buttons["ここから"].exists)  // 広げた操作は、広がったまま
        XCTAssertFalse(stop.exists, "くり返しは、アプリを終えたら元に戻る")
        // 押さなくても、選んだ曲が、覚えたキーで鳴り始める
        XCTAssertTrue(app.buttons["一時停止"].waitForExistence(timeout: 60), "マイキー帳で選んでも、鳴り始めない: \(app.oneLine)")
        checkHeard("マイキー帳から開いた曲から、変えた音が出ない")
        shoot("reopened")
        checkNoError()
    }

    /// ページを見るじゃまにならないこと: ふだんは 1 行だけで、押すと広がる。動画のないページでは出ない
    func testPanelStaysOutOfTheWay() {
        openVideo("GGGGGGGGGGG")
        let page = app.webViews.firstMatch, all = app.buttons["ここから"]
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

    /// 操作が 1 行だけのときも、くり返し中だと分かり、その場で止められること。
    /// 気づかないと、動画が勝手に最初へ戻るように見える
    func testSmallPanelShowsAndStopsRepeat() {
        openVideo("HHHHHHHHHHH")
        play(app.webViews.buttons["再生する"], until: "再生中")
        app.buttons["操作を大きくする"].tap()
        XCTAssertTrue(app.buttons["ここまで"].waitForExistence(timeout: 5), app.oneLine)
        sleep(2)
        app.buttons["ここまで"].tap()  // これだけを押すと、曲の頭からここまでをくり返す
        let stopInLarge = app.buttons["区間のくり返しをやめる"]
        XCTAssertTrue(stopInLarge.waitForExistence(timeout: 5), app.oneLine)

        app.buttons["操作を小さくする"].tap()
        let status = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'をくり返し中'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5), "1 行のときに、くり返し中だと分からない")
        XCTAssertTrue(status.label.hasPrefix("0:00〜"), status.label)
        sleep(1)
        shoot("small-repeating")
        XCTAssertLessThan((app.frame.maxY - panelTop) / app.frame.height, 0.25, "操作が画面をふさぎすぎている")
        app.buttons["くり返しをやめる"].tap()
        XCTAssertTrue(isGone(status), "やめても、くり返し中と出ている")
        app.buttons["操作を大きくする"].tap()
        XCTAssertTrue(app.buttons["ここまで"].waitForExistence(timeout: 5), app.oneLine)
        XCTAssertFalse(stopInLarge.exists, "くり返しが止まっていない")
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
            // 戻っただけでは鳴らない。再生を押すと、続きから、変えた音で鳴る
            let play = app.buttons["再生"]
            XCTAssertTrue(play.waitForExistence(timeout: 5), "戻っただけで、ひとりでに鳴っている: \(app.oneLine)")
            XCTAssertFalse(isGone(play, within: 3), "戻って少したつと、ひとりでに鳴り始めた: \(app.oneLine)")
            play.tap()
            XCTAssertTrue(page.staticTexts["再生中"].waitForExistence(timeout: 15), app.oneLine)
            checkHeard("\(times) 回目に戻ったあと、変えた音が出ない")
            XCTAssertEqual(label(startingWith: "今のキー"), "今のキー +3")
            checkNoError()
        }
        shoot("came-back")
    }

    /// ブラウザで鳴らしたまま、ファイルとマイキー帳へ移り、星を付けても、変えた音が止まらずに続くこと
    func testSoundContinuesAcrossScreens() {
        openVideo("LLLLLLLLLLL")
        let page = app.webViews.firstMatch
        play(page.buttons["再生する"], until: "再生中")
        for _ in 0..<3 { app.buttons["半音上げる"].tap() }
        checkHeard("キーを変えても、変えた音が出ていない")

        app.buttons["ファイル"].tap()
        XCTAssertTrue(app.buttons["曲のファイルを選ぶ"].waitForExistence(timeout: 10), app.oneLine)
        XCTAssertTrue(isGone(page.buttons["再生する"]), "後ろに残したページが、読み上げられる: \(app.oneLine)")
        XCTAssertFalse(app.buttons["一時停止"].exists, "ファイルを開いていないのに、ページの操作が出ている")
        app.buttons["マイキー帳"].tap()
        let star = app.buttons["お気に入りに入れる"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 10), app.oneLine)
        star.tap()
        XCTAssertTrue(app.buttons["お気に入りから外す"].firstMatch.waitForExistence(timeout: 5), app.oneLine)
        shoot("other-screens")
        app.buttons["ブラウザ"].tap()
        XCTAssertTrue(page.staticTexts["止まった回数 0"].waitForExistence(timeout: 10), "画面を替えたら、動画が止まった: \(app.oneLine)")
        XCTAssertTrue(app.buttons["一時停止"].exists, app.oneLine)
        checkHeard("ほかの画面から戻ると、変えた音が出ていない", within: 5)
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー +3")
        checkNoError()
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

    /// 画面が狭くても、操作の下に出る案内の文が「…」で切れないこと
    func testNoticeIsNotCutOff() throws {
        openVideo("EEEEEEEEEEE")
        app.buttons["操作を大きくする"].tap()
        XCTAssertTrue(app.buttons["ここまで"].waitForExistence(timeout: 5), app.oneLine)
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '「ここまで」は'")).firstMatch
        var found: XCUIElementSnapshot?
        for turn in 1...3 where found == nil {  // 案内は 4 秒で消える。遅い Mac では、読む前に消えることがあるので、もう一度押して出す
            if turn > 1 { print("** 「ここまで」の案内を読めなかった。もう一度押す") }
            app.buttons["ここまで"].tap()  // 曲の頭なので、「あとで押してください」と案内が出る
            let limit = Date.now + 5
            while found == nil, Date.now < limit {
                found = try? notice.snapshot()  // 文と大きさを、一度に読む
                usleep(200_000)
            }
        }
        let seen = try XCTUnwrap(found, "3 回押しても、案内が出ない: \(app.oneLine)")
        shoot("notice")
        let needed = (seen.label as NSString).boundingRect(
            with: CGSize(width: app.frame.width - 32, height: 1000), options: .usesLineFragmentOrigin,
            attributes: [.font: UIFont.preferredFont(forTextStyle: .footnote)], context: nil).height
        XCTAssertGreaterThan(seen.frame.height, needed * 0.8, "案内の文が途中で切れている")
    }

    /// YouTube 以外のページ: 音声も、埋め込みの動画もキーを変えられる。よそへのリンクもアプリの中で開き、戻れる
    func testChangesKeyOnOtherSites() {
        open("blog.test", showing: "テストのブログ")
        let page = app.webViews.firstMatch
        XCTAssertFalse(keySlider.exists, "音が鳴る前から操作が出ている")
        play(page.buttons["音声を再生する"], until: "音声を再生中")
        XCTAssertTrue(keySlider.waitForExistence(timeout: 10), "音が鳴っているのに操作が出ない")
        for _ in 0..<3 { app.buttons["半音上げる"].tap() }
        sleep(6)
        shoot("blog-sound")
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー +3")
        checkNoError()

        // ページが出す確認の窓
        let alert = app.alerts.firstMatch
        press(page.buttons["確認の窓を出す"], toShow: alert, within: 10, orSay: "確認の窓が出ない")
        shoot("blog-confirm")
        alert.buttons["OK"].tap()
        XCTAssertTrue(page.staticTexts["はい、と答えた"].waitForExistence(timeout: 10), app.oneLine)

        // 埋め込みの動画。同じページなので、選んだキーのまま
        page.swipeUp()
        play(page.buttons["再生する"], until: "再生中")
        sleep(6)
        shoot("blog-embedded")
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー +3")
        checkNoError()
        app.buttons["一時停止"].tap()
        XCTAssertTrue(page.staticTexts["停止中"].waitForExistence(timeout: 10), "埋め込みの動画が、アプリのボタンで止まらない")

        // ほかのアプリを開こうとするリンクは受けず、YouTube へのリンクは、このアプリの中で開く
        page.swipeDown()
        press(page.links["ほかのアプリで開く"])
        press(page.links["動画のページへ"], toShow: page.staticTexts["再生できます"], within: 60, orSay: "リンク先の動画のページが開かない")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(label(startingWith: "今のキー"), "今のキー 原曲", "前のページのキーが残っている")
        app.buttons["戻る"].tap()
        XCTAssertTrue(page.staticTexts["テストのブログ"].waitForExistence(timeout: 30), app.oneLine)
        XCTAssertTrue(isGone(keySlider), "音の鳴っていないページに、前の操作が残っている")
        app.buttons["進む"].tap()
        XCTAssertTrue(page.staticTexts["再生できます"].waitForExistence(timeout: 60), app.oneLine)
    }

    /// 言葉を入れると検索でき、サイトが残したデータを消しても、開いているページを使い続けられること
    func testSearchesAndClearsSiteData() {
        open("abc def", showing: "「abc def」の検索結果")
        shoot("search")
        let page = app.webViews.firstMatch, field = app.textFields.firstMatch
        press(page.links["テストのブログへ"])
        XCTAssertTrue(page.staticTexts["テストのブログ"].waitForExistence(timeout: 30), app.oneLine)
        XCTAssertEqual(field.value as? String, "https://blog.test/", "上の欄に、いまの場所が出ていない")
        press(app.buttons["ページのメニュー"])
        shoot("menu")
        press(app.buttons["サイトのデータを消す"])
        let clear = app.buttons["消す"]
        XCTAssertTrue(clear.waitForExistence(timeout: 10), "確かめずに消そうとしている")
        shoot("clear-data")
        clear.tap()
        XCTAssertTrue(isGone(clear), app.oneLine)
        XCTAssertTrue(page.staticTexts["テストのブログ"].waitForExistence(timeout: 30), app.oneLine)

        // 触れると全部が選ばれ、そのまま打てば入れ替わる
        open("blog.test/second", showing: "次の記事")
    }

    /// ページのメニュー: 音を止めずに、歌詞を探し、映像と音のずれを直し、お気に入りに入れられること。
    /// 聴いた曲は履歴に残り、そこから開けること
    func testPageMenuAndHistory() {
        openVideo("JJJJJJJJJJJ")
        let page = app.webViews.firstMatch
        play(page.buttons["再生する"], until: "再生中")
        app.buttons["半音上げる"].tap()
        checkHeard("キーを変えても、変えた音が出ていない")

        press(app.buttons["ページのメニュー"])
        press(app.buttons["歌詞を探す"])
        let found = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'テストの曲 歌詞'")).firstMatch
        XCTAssertTrue(sees("テストの曲 歌詞", within: 60) || found.waitForExistence(timeout: 10), "歌詞を探すページが開かない: \(app.oneLine)")
        shoot("lyrics")
        let close = app.buttons.matching(NSPredicate(format: "label IN %@", ["閉じる", "完了", "Close", "Done"])).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10), app.oneLine)
        close.tap()
        XCTAssertTrue(page.staticTexts["再生中"].waitForExistence(timeout: 5), "歌詞を見ている間に、動画が止まった")
        checkHeard("歌詞を見たあと、変えた音が出ない", within: 5)

        press(app.buttons["ページのメニュー"])
        press(app.buttons["映像と音のずれを直す"])
        XCTAssertTrue(app.buttons["音を早く"].waitForExistence(timeout: 10), app.oneLine)
        for _ in 0..<2 { app.buttons["音を早く"].tap() }
        XCTAssertTrue(app.staticTexts["音を0.10秒早くしています"].waitForExistence(timeout: 5), app.oneLine)
        shoot("sync")
        app.buttons["直す前に戻す"].tap()
        XCTAssertTrue(app.staticTexts["直していません"].waitForExistence(timeout: 5), app.oneLine)
        app.buttons["完了"].tap()
        checkHeard("ずれを直したあと、変えた音が出ない", within: 10)

        press(app.buttons["ページのメニュー"])
        press(app.buttons["お気に入りに入れる"])
        sleep(1)

        app.buttons["マイキー帳"].tap()
        app.buttons["お気に入り"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'テストの曲'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "お気に入りに入れた曲が、一覧にない")
        shoot("favorites")
        app.buttons["お気に入りから外す"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["お気に入りはまだありません"].waitForExistence(timeout: 5), "星を押しても、お気に入りから外れない")

        app.buttons["履歴"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "聴いた曲が、履歴にない")
        shoot("history")
        row.tap()
        // 聴いている曲を選び直しただけなので、読み込み直さず、頭にも戻らない
        XCTAssertTrue(page.staticTexts["再生中"].waitForExistence(timeout: 10), "聴いている曲を選び直したら、読み込み直した: \(app.oneLine)")

        app.buttons["マイキー帳"].tap()
        app.buttons["履歴を全部消す"].tap()
        let clear = app.buttons["消す"]
        XCTAssertTrue(clear.waitForExistence(timeout: 10), "確かめずに消そうとしている")
        clear.tap()
        XCTAssertTrue(app.staticTexts["聴いた曲はまだありません"].waitForExistence(timeout: 5), "履歴が消えない")
    }

    /// 下から出した画面(映像と音のずれ)の中を、ボタンの上から指で送っても、送っただけではボタンが押されないこと(iOS 18 の癖)。
    /// 閉じれば、ちゃんと消えること
    func testSwipingOverButtonDoesNotPressIt() {
        openVideo("MMMMMMMMMMM")
        press(app.buttons["ページのメニュー"])
        press(app.buttons["映像と音のずれを直す"])
        let changed = app.staticTexts["音を0.05秒早くしています"], back = app.buttons["直す前に戻す"]
        press(app.buttons["音を早く"])
        XCTAssertTrue(changed.waitForExistence(timeout: 5), app.oneLine)
        for turn in 1...3 {  // 1 回目は、送った分だけ画面が上へ伸びる。2 回目からは、伸びた画面の中を送る
            let place = back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            place.press(forDuration: 0.05, thenDragTo: place.withOffset(CGVector(dx: 0, dy: -80)))
            sleep(1)
            shoot("swiped-\(turn)")
            XCTAssertTrue(changed.exists, "\(turn) 回目: ボタンの上から画面を送っただけで、ボタンが押された: \(app.oneLine)")
        }
        press(back)
        XCTAssertTrue(app.staticTexts["直していません"].waitForExistence(timeout: 5), "ふつうに押しても、効かない")
        press(app.buttons["完了"])
        XCTAssertTrue(isGone(back), "画面が閉じない。\(pageNotes)")
    }

    /// 音の効果: 1 つの点でキーと速さを同時に動かし、いっしょにも変えられること。その間も、変えた音が出ていること
    func testSoundEffects() {
        openVideo("KKKKKKKKKKK")
        let page = app.webViews.firstMatch
        play(page.buttons["再生する"], until: "再生中")
        app.buttons["操作を大きくする"].tap()
        app.buttons["音の効果"].tap()

        let pad = app.descendants(matching: .any)["キーと速さの点"].firstMatch
        XCTAssertTrue(pad.waitForExistence(timeout: 10), app.oneLine)
        XCTAssertEqual(pad.value as? String, "キー 原曲、速さ 100%")
        let center = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 40, dy: -40)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let moved = pad.value as? String ?? ""
        XCTAssertTrue(moved.hasPrefix("キー +") && !moved.hasSuffix("速さ 100%"), "右上へ動かしても、高く・速くならない: \(moved)")
        checkHeard("点を動かしても、変えた音が出ていない")
        XCTAssertTrue(app.staticTexts["音の荒れやすさ: 低い"].exists, app.oneLine)
        shoot("sound-pad")

        let voice = app.switches["声の感じを変えない"].firstMatch
        scroll(to: voice)
        turn("声の感じを変えない")
        checkHeard("声の感じを変えないようにすると、変えた音が出ない")
        turn("速さとキーをいっしょに変える")
        XCTAssertFalse(voice.isEnabled, "いっしょに変えるときは効かないのに、選べる")
        let linked = pad.value as? String ?? ""
        XCTAssertTrue(linked.hasPrefix("キー +") && linked != moved, "速さに合わせた高さにならない: \(linked)")
        checkHeard("いっしょに変えると、変えた音が出ない")
        shoot("sound-effects")

        // 残りは下にある
        let quiet = app.buttons["声を小さくする 中"]
        scroll(to: quiet)
        quiet.tap()
        XCTAssertTrue(quiet.isSelected, "声を小さくする強さを選べない")
        let bass = app.buttons["低音を強くする 強"]
        scroll(to: bass)
        bass.tap()
        XCTAssertTrue(bass.isSelected, "低音の強さを選べない")
        // となりのボタンの上から指で送っても、送っただけでは、選んだ強さが変わらないこと
        let off = app.buttons["低音を強くする 切"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        off.press(forDuration: 0.05, thenDragTo: off.withOffset(CGVector(dx: 0, dy: -80)))
        XCTAssertTrue(bass.isSelected, "ボタンの上から画面を送っただけで、選んだ強さが変わった")
        let echo = app.buttons["ライブのような響き 中"]
        scroll(to: echo)
        echo.tap()
        XCTAssertTrue(echo.isSelected, "響きの強さを選べない")
        let add = app.buttons["いまの位置からキーを変える"]
        scroll(to: add)
        add.tap()
        let higher = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'のキーを半音上げる'")).firstMatch
        XCTAssertTrue(higher.waitForExistence(timeout: 5), "曲の途中で変える所を作れない: \(app.oneLine)")
        scroll(to: higher)
        higher.tap()
        let raised = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'から +2'")).firstMatch
        XCTAssertTrue(raised.waitForExistence(timeout: 5), app.oneLine)
        shoot("sound-more")
        app.buttons["完了"].tap()
        XCTAssertTrue(isGone(pad), "音の効果の画面が閉じない。\(pageNotes)")
        checkHeard("効果を重ねると、変えた音が出ない")
        XCTAssertTrue(app.buttons["速さとキーを少し上げる"].exists, app.oneLine)
    }

    /// 前の版(0.2)のデータが壊れていたら、勝手に空にせず、どうするかを聞くこと。「空から始める」を選んだら、次からは聞かないこと
    func testAsksWhenOldBookIsBroken() throws {
        let folder = try savedFolder()
        let old = folder.appendingPathComponent("songbook.json"), new = folder.appendingPathComponent("KeyChanger")
        placesToClean = [old, new]
        clean()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("こわれた中身".utf8).write(to: old)

        app.launch()
        let question = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '前の版で覚えた曲を、読めませんでした'")).firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 30), "知らせが出ない: \(app.oneLine)")
        shoot("old-book-broken")
        XCTAssertTrue(app.buttons["もう一度"].exists, app.oneLine)
        press(app.buttons["空から始める"])
        XCTAssertTrue(isGone(question), "選んだのに、知らせが消えない")
        XCTAssertEqual(try String(contentsOf: old, encoding: .utf8), "こわれた中身", "前の版のデータが変わった")

        app.terminate()
        app.launch()
        app.buttons["マイキー帳"].tap()
        XCTAssertTrue(app.staticTexts["まだ曲がありません"].waitForExistence(timeout: 30), app.oneLine)
        XCTAssertFalse(question.exists, "選んだのに、開き直すと、また聞いている")
    }

    /// 仮想の iPhone の中で、アプリがデータを保存する場所。アプリの入れ物とテストの入れ物は、同じフォルダに並んでいる
    private func savedFolder() throws -> URL {
        let all = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        let homes = try FileManager.default.contentsOfDirectory(at: all, includingPropertiesForKeys: nil)
        let home = homes.first {
            let label = NSDictionary(contentsOf: $0.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"))
            return label?["MCMMetadataIdentifier"] as? String == "io.github.g27vv9dcnm-cmd.keychanger"
        }
        return try XCTUnwrap(home, "アプリの入れ物が見つからない: \(all.path) に \(homes.count) 個").appendingPathComponent("Library/Application Support")
    }

    /// 音の効果の画面を、その部品が押せる所に来るまで上へ送る。部品のない左の端をなぞる
    private func scroll(to part: XCUIElement) {
        for _ in 0..<10 {
            if part.isHittable { return }
            let place = { (y: CGFloat) in self.app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: y)) }
            place(0.85).press(forDuration: 0.05, thenDragTo: place(0.65))
        }
        XCTAssertTrue(part.isHittable, "押せる所に出てこない: \(app.oneLine)")
    }

    /// 切り替えのつまみを押す(名前のところを押しても、切り替わらないため)
    private func turn(_ name: String) {
        let row = app.switches[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.oneLine)
        let before = row.value as? String
        row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -25, dy: 0)).tap()
        sleep(1)
        XCTAssertNotEqual(row.value as? String, before, "「\(name)」が切り替わらない")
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
    /// 指を数えないページ(検索結果)では使わない。届いたかどうかが分からないので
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

    /// その言葉が画面に出るのを待つ。
    /// Safari の画面が開く途中は、遅い Mac では、画面を 1 回読むだけで 1 分かかり、読めずに終わることがある。
    /// waitForExistence は、1 回読めないだけでテストを落とすので、ここでは、読めなかったら、間をあけて読み直す
    private func sees(_ text: String, within seconds: TimeInterval) -> Bool {
        func has(_ part: XCUIElementSnapshot) -> Bool { part.label.contains(text) || part.children.contains(where: has) }
        let limit = Date.now + seconds
        var looks = 0
        while looks < 3 || Date.now < limit {
            sleep(2)
            if let now = try? app.snapshot(), has(now) { return true }
            looks += 1
        }
        return false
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
