import XCTest

/// でたらめ操作: 画面にあるボタンやスライダーを、決まりのない順番で使い続けて、アプリが落ちないことを確かめる。
/// 使えるものは毎回画面から読み取るので、あとから増えたボタンも、何も書き足さずに検査される。
/// 落ちたときは、順番を決める数(種)と直前の操作を出す。同じ種を SEED に入れると、同じ決め方でやり直せる。
/// つなぐ先は Mac の中の「にせのサイト」(ci/fake-site.py)だけ。
final class RandomTapsTests: XCTestCase {
    private let app = XCUIApplication()
    private var dice = Dice(seed: 0)
    private var history: [String] = []
    private var unreadable = 0
    /// 前の操作が終わった時刻
    private var lastStepAt = Date.distantPast

    override func setUp() {
        continueAfterFailure = false
        TimeLimit.start(name)
    }

    /// 落ちたときの画面を残して、あとで原因を調べられるようにする
    override func record(_ issue: XCTIssue) {
        savePicture(of: issue)
        super.record(issue)
    }

    override func tearDown() {
        TimeLimit.stop()
        guard let testRun, testRun.totalFailureCount > 0 else { return }
        for line in history.suffix(20) { print("でたらめ操作 直前: \(line)") }
    }

    /// いつも同じ種。前に通った順番が、また通ること。
    func testUsualOrder() {
        play(seed: 1)
    }

    /// 毎回違う種。まだ知らない不具合を探す。
    func testNewOrderEveryTime() {
        play(seed: ProcessInfo.processInfo.environment["SEED"].flatMap(UInt64.init) ?? .random(in: 2...9999))
    }

    private func play(seed: UInt64) {
        print("でたらめ操作 種 \(seed) で始める")
        dice = Dice(seed: seed)
        app.launch()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 10) {
            print("** 上の欄を押しても、何も起きなかった。もう一度だけ押す")  // 遅い Mac の仮想の iPhone では、押したことが届かないことがある
            field.tap()
        }
        field.typeText("https://youtu.be/AAAAAAAAAAA\n")
        XCTAssertTrue(app.webViews.staticTexts["再生できます"].waitForExistence(timeout: 60), app.oneLine)

        let end = Date.now.addingTimeInterval(150)
        while Date.now < end { step() }
        print("でたらめ操作 種 \(seed): \(history.count) 回の操作で落ちなかった")
        XCTAssertGreaterThan(history.count, 15, "操作がほとんどできていない")
    }

    // MARK: - 1 回の操作

    private func step() {
        defer { lastStepAt = .now }
        guard let screen = readScreen() else { return }
        switch Int.random(in: 0..<100, using: &dice) {
        case 0..<4:
            note("ホームに戻って、開き直す")
            XCUIDevice.shared.press(.home)
            _ = app.wait(for: .runningBackground, timeout: 5)
            checkAlive()
            app.activate()
        case 4..<10:
            let from = anywhere(), to = anywhere()
            note("なぞる \(from) → \(to)")
            point(from).press(forDuration: 0.05, thenDragTo: point(to))
        case 10..<16:
            let place = anywhere()
            note("押す \(place)")
            point(place).tap()
        default:
            if let part = screen.randomElement(using: &dice) { use(part) }
        }
        checkAlive()
    }

    private func use(_ part: Part) {
        let frame = part.frame.intersection(app.frame), center = CGPoint(x: frame.midX, y: frame.midY)
        switch part.kind {
        case .slider, .other:
            let from = CGFloat.random(in: frame.minX...frame.maxX, using: &dice)
            let to = CGFloat.random(in: frame.minX...frame.maxX, using: &dice)
            note("動かす「\(part.name)」 \(Int(from)) → \(Int(to))")
            point(CGPoint(x: from, y: center.y)).press(forDuration: 0.05, thenDragTo: point(CGPoint(x: to, y: center.y)))
        case .cell where Bool.random(using: &dice):
            note("左へなぞる「\(part.name)」")
            point(center).press(forDuration: 0.05, thenDragTo: point(CGPoint(x: frame.minX + 5, y: center.y)))
        case .textField, .searchField:
            let text = Self.texts.randomElement(using: &dice)!
            note("文字を入れる「\(part.name)」 \(text)")
            guard let field = settled(part) else { return }
            point(field).tap()
            if keyboardStays() { app.typeText(text + "\n") }
        default:
            note("押す「\(part.name)」")
            point(center).tap()
        }
    }

    /// 前の操作(アドレスを入れる、リンクを押すなど)でページの移動が始まっていると、文字を入れる直前に、ページごと欄がなくなり、文字を入れられずに
    /// 落ちる(16 回目の検査の iOS 18)。前の操作から 6 秒たって、ページが替わり終わってから、欄をもう一度探す。なくなっていたら nil
    private func settled(_ part: Part) -> CGPoint? {
        let rest = lastStepAt.addingTimeInterval(6).timeIntervalSinceNow
        if rest > 0 { Thread.sleep(forTimeInterval: rest) }
        guard let found = readScreen()?.first(where: { $0.kind == part.kind && $0.name == part.name }) else {
            print("でたらめ操作 \(history.count) 回目: 文字を入れる前に、ページが替わって、欄がなくなった")
            return nil
        }
        let frame = found.frame.intersection(app.frame)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// キーボードが出て、そのまま残るか。欄を押したすぐあとにページが切り替わると、欄から外れて、キーボードが閉じていく。
    /// 閉じていく途中でも「ある」と見えるので、少し間をあけてもう一度見る。閉じていたら、文字は入れずに次の操作へ進む
    /// (欄に文字を入れられることは、OpenPageTests が確かめている)
    private func keyboardStays() -> Bool {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 3) else { return false }
        usleep(700_000)
        if keyboard.exists { return true }
        print("でたらめ操作 \(history.count) 回目: 文字を入れる前に、キーボードが閉じた")
        return false
    }

    private static let texts = ["https://youtu.be/BBBBBBBBBBB", "https://m.youtube.com/watch?v=AAAAAAAAAAA&list=x",
                                "https://blog.test/", "https://blog.test/embed", "https://nowhere.test/", "abc"]

    /// ホームやほかのアプリへ移っていたら戻す。動いていなければ失敗。
    private func checkAlive() {
        switch app.state {
        case .runningForeground: break
        case .runningBackground, .runningBackgroundSuspended: app.activate()
        default: XCTFail("アプリが落ちた: \(history.last ?? "")")
        }
    }

    // MARK: - 画面を読み取る

    private struct Part {
        let name: String, kind: XCUIElement.ElementType, frame: CGRect
    }

    /// いま画面にある、押したり動かしたりできるもの
    private func readScreen() -> [Part]? {
        guard let top = try? app.snapshot() else {
            // 画面の切り替わりの途中では読み取れないことがある。続くようなら、固まっている。
            checkAlive()
            unreadable += 1
            XCTAssertLessThan(unreadable, 5, "画面を読み取れない。アプリが固まっているかもしれない")
            sleep(1)
            return nil
        }
        unreadable = 0
        var parts: [Part] = []
        func look(_ element: XCUIElementSnapshot) {
            let frame = element.frame, center = CGPoint(x: frame.midX, y: frame.midY)
            if element.isEnabled, top.frame.contains(center), Self.isUsable(element) {
                parts.append(Part(name: element.label, kind: element.elementType, frame: frame))
            }
            element.children.forEach(look)
        }
        look(top)
        return parts
    }

    private static func isUsable(_ element: XCUIElementSnapshot) -> Bool {
        switch element.elementType {
        case .button, .cell, .link, .slider, .switch, .textField, .searchField: true
        case .other: !element.label.isEmpty  // 自分で作った部品(キーのスライダーなど)
        default: false
        }
    }

    // MARK: - 場所

    /// 画面のどこか。上下の端をなぞると iPhone の「アプリの一覧」などが開くので、そこは避ける。
    private func anywhere() -> CGPoint {
        let screen = app.frame
        return CGPoint(x: CGFloat(Int.random(in: 20...Int(screen.width) - 20, using: &dice)),
                       y: CGFloat(Int.random(in: Int(screen.height * 0.12)...Int(screen.height * 0.88), using: &dice)))
    }

    private func point(_ place: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.x, dy: place.y))
    }

    private func note(_ text: String) {
        history.append(text)
        print("STEP \(history.count) \(text)")
    }
}

/// 種が同じなら同じ目が出るサイコロ(SplitMix64)
private struct Dice: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var bits = state
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        return bits ^ (bits >> 31)
    }
}
