import XCTest
@testable import KeyChanger

/// 再生の管理役が、正しい順番で止めて、鳴らすか。にせの「音を出す係」を使い、音は鳴らさない
@MainActor
final class PlaybackManagerTests: XCTestCase {
    private var file: FakeSource!
    private var page: FakeSource!
    private var manager: PlaybackManager!
    /// 2 つの係が頼まれたこと(起きた順)
    private var diary: Diary!
    private var screenStaysOn: [Bool] = []

    override func setUp() async throws {
        diary = Diary()
        file = FakeSource("ファイル", diary)
        page = FakeSource("ページ", diary)
        file.other = page
        page.other = file
        screenStaysOn = []
        manager = PlaybackManager(file: file, page: page, limits: .init(stop: 0.2, start: 0.2, settle: 0.05, every: 0.005)) { [weak self] in
            self?.screenStaysOn.append($0)
        }
    }

    private let fileA = SongRequest.savedFile(Data(), id: "file:A"), fileB = SongRequest.savedFile(Data(), id: "file:B")
    private let pageP = SongRequest.page(URL(string: "https://www.youtube.com/watch?v=PPPPPPPPPPP")!)
    private let pageQ = SongRequest.page(URL(string: "https://www.youtube.com/watch?v=QQQQQQQQQQQ")!)

    private func wait(_ what: String, line: UInt = #line, until isDone: () -> Bool) async throws {
        for _ in 0..<400 {
            if isDone() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("\(what)のを待ったが、そうならない。頼まれたこと: \(diary.lines)", line: line)
        throw CancellationError()
    }

    /// 何も起きないことを確かめる前に、遅れて起きることを待つ
    private func letTimePass() async throws { try await Task.sleep(for: .milliseconds(300)) }

    private func check(_ expected: [String], _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(diary.lines, expected, message, line: line)
        diary.lines = []
    }

    // MARK: - 曲を選ぶ

    /// ファイルからページへ、ページからファイルへ。前の曲が止まったのを確かめてから、次が鳴る
    func testStopsOneBeforeStartingOther() async throws {
        await manager.choose(fileA)
        XCTAssertTrue(file.isPlaying)
        XCTAssertTrue(page.isBlocked, "ファイルを聴いている間に、ページが自分で鳴り始められる")
        for name in ["ファイル", "ページ"] {  // どちらも、止めるのに少しかかる
            (name == "ファイル" ? file : page).stopsAfter = 4
        }
        diary.lines = []

        await manager.choose(pageP)
        check(["ファイル 止める", "ページ 止める", "ファイル 止まった", "ページ 止める", "ページ 封じるのをやめる", "ページ 読む", "ページ 鳴らす"])
        XCTAssertEqual([file.isPlaying, page.isPlaying], [false, true])

        await manager.choose(fileB)
        check(["ファイル 止める", "ページ 止める", "ページ 止まった", "ページ 止める", "ページ 封じる", "ファイル 読む", "ファイル 鳴らす"])
        XCTAssertEqual([file.isPlaying, page.isPlaying], [true, false])

        // 再生ボタンで替えるときも同じ。開いてある曲は、読み込み直さない
        await manager.togglePlay(page)
        check(["ファイル 止める", "ファイル 止まった", "ページ 止める", "ページ 封じるのをやめる", "ページ 鳴らす"])

        // ファイルが最後まで鳴り終わったら、ページの中の再生ボタンも、また使えるようにする
        await manager.togglePlay(file)
        XCTAssertTrue(page.isBlocked)
        diary.lines = []
        file.isPlaying = false
        check(["ページ 止める", "ページ 封じるのをやめる"])
    }

    /// 続けて 2 曲を選び、先に選んだほうが後で読めても、鳴るのは後に選んだ曲だけ
    func testIgnoresOlderRequest() async throws {
        for (older, newer) in [(fileA, fileB), (pageP, fileA), (fileB, pageQ), (pageP, pageQ)] {
            try await setUp()
            file.isSlow = true
            page.isSlow = true
            let sources = (older.isFile ? file! : page!, newer.isFile ? file! : page!)
            let first = Task { await manager.choose(older) }
            try await wait("先の曲を読み始める") { sources.0.loading == older }
            let second = Task { await manager.choose(newer) }
            try await wait("後の曲を読み始める") { sources.1.loading == newer }
            sources.1.finishLoading(newer)
            await second.value
            sources.0.finishLoading(older)  // 取り消しが間に合わず、あとから読めた
            await first.value
            try await letTimePass()
            XCTAssertEqual(diary.lines.filter { $0.hasSuffix("鳴らす") }, ["\(sources.1.name) 鳴らす"], "\(older) → \(newer)")
            XCTAssertTrue(sources.1.isPlaying, "\(older) → \(newer): 後に選んだ曲が鳴っていない")
            XCTAssertFalse(sources.0 !== sources.1 && sources.0.isPlaying, "\(older) → \(newer): 先に選んだ曲が鳴った")
        }
    }

    /// 決めた時間で止まらなければ、次を鳴らさずに案内を出す
    func testGivesUpWhenPreviousDoesNotStop() async throws {
        for answers in [true, false] {  // 「まだ鳴っている」と答え続けるときと、ページが固まって、答えないとき
            try await setUp()
            await manager.choose(pageP)
            page.stopsAfter = answers ? .max : nil
            diary.lines = []
            await manager.choose(fileA)
            XCTAssertFalse(diary.lines.contains { $0.hasPrefix("ファイル 読む") || $0.hasPrefix("ファイル 鳴らす") }, "前の曲が止まっていないのに、次へ進んだ")
            XCTAssertEqual(manager.errorMessage(for: file), "前の曲を止められませんでした。もう一度押してください。")
            XCTAssertNil(manager.errorMessage(for: page))
            XCTAssertFalse(manager.showsPause(file), "あきらめたのに、用意している途中のように見える")

            page.stopsAfter = 0
            await manager.choose(fileA)
            XCTAssertTrue(file.isPlaying, "もう一度押しても鳴らない")
            XCTAssertNil(manager.errorMessage(for: file), "鳴っているのに、案内が残っている")
        }
    }

    /// 読み込み中に止めたら、読めた後も鳴らない。ページは、再生を押すまで封じたまま
    func testStopWhileLoadingStaysQuiet() async throws {
        for song in [fileA, pageP] {
            try await setUp()
            let source = song.isFile ? file! : page!
            source.isSlow = true
            let choosing = Task { await manager.choose(song) }
            try await wait("読み始める") { source.loading == song }
            XCTAssertTrue(manager.showsPause(source), "読み込み中は、止めるボタンを出す")
            await manager.togglePlay(source)
            XCTAssertFalse(manager.showsPause(source))
            source.finishLoading(song)
            await choosing.value
            try await letTimePass()
            XCTAssertFalse(diary.lines.contains("\(source.name) 鳴らす"), "止めたのに、読めたら鳴らした")
            XCTAssertEqual(source.songID, song.id, "止めただけなのに、選んだ曲が開いていない")
            if source === page {
                XCTAssertTrue(page.isBlocked, "ページが、自分で鳴り始められる")
                XCTAssertEqual(manager.pageNotice, "止めてあります。聴くには、下の再生ボタンを押してください。")
                page.hasMedia = false
                XCTAssertNil(manager.pageNotice, "鳴らせるもののないページなのに、案内を出した")
                page.hasMedia = true
            }
            await manager.togglePlay(source)
            XCTAssertTrue(source.isPlaying, "再生を押しても鳴らない")
            XCTAssertEqual(page.isBlocked, source === file)
            XCTAssertEqual(manager.pageNotice, source === file ? "ファイルの曲が鳴っています。ページの曲を聴くには、下の再生ボタンを押してください。" : nil)
        }

        // 止めたあと、読み終わる前にまた再生を押したら、読めたら鳴らす
        try await setUp()
        page.isSlow = true
        let choosing = Task { await manager.choose(pageP) }
        try await wait("読み始める") { page.loading == pageP }
        await manager.togglePlay(page)
        await manager.togglePlay(page)
        XCTAssertFalse(page.isBlocked)
        page.finishLoading(pageP)
        await choosing.value
        XCTAssertEqual(diary.lines.filter { $0 == "ページ 鳴らす" || $0 == "ページ 読む" }, ["ページ 読む", "ページ 鳴らす"])
    }

    // MARK: - アプリを離れる・電話・イヤホン

    /// 離れると「止める」「封じる」の順。戻ると「止める」「封じるのをやめる」の順。鳴らない
    func testLeavingAppStaysStopped() async throws {
        await manager.choose(pageP)
        diary.lines = []
        manager.appWentToBackground()
        check(["ファイル 止める", "ページ 止める", "ページ 封じる"])
        manager.appCameBack()
        check(["ページ 止める", "ページ 封じるのをやめる"], "封じている間に頼まれた再生を取り消さないと、やめたとたんに鳴る")
        try await letTimePass()
        check([], "戻っただけで、何かが動いた")
        XCTAssertNil(manager.pageNotice)
        await manager.togglePlay(page)
        XCTAssertTrue(page.isPlaying)

        await manager.choose(fileA)
        manager.appWentToBackground()
        XCTAssertFalse(file.isPlaying)
        manager.appCameBack()
        try await letTimePass()
        XCTAssertFalse(file.isPlaying, "戻っただけで、ファイルが鳴った")
        await manager.togglePlay(file)
        XCTAssertTrue(file.isPlaying)
    }

    /// 読み込み中にアプリを離れたら、読めた後も、戻った後も鳴らない。ページは、再生を押すまで封じたまま
    func testLeavingWhileLoadingStaysQuiet() async throws {
        for readsBeforeReturn in [true, false] {
            for song in [fileA, pageP] {
                try await setUp()
                let source = song.isFile ? file! : page!
                source.isSlow = true
                let choosing = Task { await manager.choose(song) }
                try await wait("読み始める") { source.loading == song }
                manager.appWentToBackground()
                XCTAssertTrue(page.isBlocked)
                if readsBeforeReturn { source.finishLoading(song) } else { manager.appCameBack() }
                try await letTimePass()
                if readsBeforeReturn { manager.appCameBack() } else { source.finishLoading(song) }
                await choosing.value
                try await letTimePass()
                XCTAssertFalse(diary.lines.contains("\(source.name) 鳴らす"), "離れたのに、あとから鳴った")
                XCTAssertEqual(page.isBlocked, source === page, "ページは封じたまま、ファイルなら元に戻す")
                await manager.togglePlay(source)
                XCTAssertTrue(source.isPlaying, "再生を押しても鳴らない")
            }
        }
        // 住所の欄から開いたページも、読み込みの途中で離れたら、戻っても鳴り始めない
        try await setUp()
        manager.pageIsOpening()
        page.isLoading = true
        manager.appWentToBackground()
        manager.appCameBack()
        XCTAssertTrue(page.isBlocked)
        XCTAssertNotNil(manager.pageNotice)
        // 別のページを開いたら、そのページは、ふつうに使える
        manager.pageIsOpening()
        XCTAssertFalse(page.isBlocked)
        XCTAssertNil(manager.pageNotice)
    }

    /// 電話で止まり、終わっても鳴らない。終わりの知らせが来なくても、再生を押せば鳴る
    func testCallStaysStopped() async throws {
        for song in [fileA, pageP] {
            for tellsEnd in [true, false] {
                try await setUp()
                let source = song.isFile ? file! : page!
                await manager.choose(song)
                diary.lines = []
                manager.interruptionBegan()
                XCTAssertFalse(source.isPlaying)
                XCTAssertTrue(page.isBlocked, "電話の間に、ページが自分で鳴り始められる")
                if tellsEnd {
                    manager.interruptionEnded()
                    XCTAssertFalse(page.isBlocked)
                }
                try await letTimePass()
                XCTAssertFalse(diary.lines.contains { $0.hasSuffix("鳴らす") }, "電話が終わっただけで鳴った")
                await manager.togglePlay(source)
                XCTAssertTrue(source.isPlaying, "再生を押しても鳴らない")
                XCTAssertEqual(page.isBlocked, source === file)
            }
        }
        // 何も鳴らしていないときの知らせでは、ページを封じない
        try await setUp()
        manager.interruptionBegan()
        XCTAssertFalse(page.isBlocked)
    }

    /// イヤホンが外れたら止まる
    func testUnpluggingStops() async throws {
        for song in [fileA, pageP] {
            try await setUp()
            await manager.choose(song)
            await manager.outputChanged(lostDevice: true)
            try await letTimePass()
            XCTAssertEqual([file.isPlaying, page.isPlaying], [false, false], "外したのに、まわりに音が漏れる")
        }
        // 「音の出口が変わった」が先に、「外れた」が少し遅れて届いても、鳴らし直さない
        try await setUp()
        await manager.choose(fileA)
        diary.lines = []
        let changing = Task { await manager.outputChanged(lostDevice: false) }
        try await wait("止まる") { !file.isPlaying }
        await manager.outputChanged(lostDevice: true)
        await changing.value
        try await letTimePass()
        XCTAssertFalse(diary.lines.contains("ファイル 鳴らす"))
    }

    /// つないだら、同じ位置から 1 回だけ続ける。だめなら止まる
    func testPluggingInContinuesOnce() async throws {
        await manager.choose(fileA)
        diary.lines = []
        let changes = (0..<3).map { _ in Task { await manager.outputChanged(lostDevice: false) } }  // 1 回つないだだけで、知らせが続けて来ることがある
        for change in changes { await change.value }
        try await letTimePass()
        XCTAssertTrue(file.isPlaying, "つないだだけで、止まったまま")
        XCTAssertEqual(diary.lines.filter { $0 == "ファイル 鳴らす" || $0 == "ファイル 読む" }, ["ファイル 鳴らす"])

        file.cannotStart = true
        diary.lines = []
        await manager.outputChanged(lostDevice: false)
        try await letTimePass()
        XCTAssertFalse(file.isPlaying)
        XCTAssertEqual(diary.lines.filter { $0 == "ファイル 鳴らす" }, ["ファイル 鳴らす"], "だめだったのに、くり返している")
        XCTAssertFalse(manager.showsPause(file))

        // 止まっているときと、ページを聴いているときは、何もしない
        diary.lines = []
        await manager.outputChanged(lostDevice: false)
        check([])
        await manager.choose(pageP)
        diary.lines = []
        await manager.outputChanged(lostDevice: false)
        check([])
        XCTAssertTrue(page.isPlaying)
    }

    // MARK: - 同じ曲・開けない曲

    /// 同じ曲を選び直しても、読み込み直さない。止まっていれば続きから鳴る
    func testSameSongKeepsPosition() async throws {
        for (song, other) in [(fileA, pageP), (pageP, fileA)] {
            try await setUp()
            let source = song.isFile ? file! : page!
            await manager.choose(song)
            diary.lines = []
            await manager.choose(song)
            check([], "聴いている曲を選び直しただけで、何かが動いた")

            await manager.togglePlay(source)
            XCTAssertFalse(source.isPlaying)
            diary.lines = []
            await manager.choose(song)
            XCTAssertTrue(source.isPlaying, "止めてある曲を選んでも鳴らない")
            XCTAssertFalse(diary.lines.contains("\(source.name) 読む"), "読み込み直したので、頭に戻る")

            await manager.choose(other)
            diary.lines = []
            await manager.choose(song)
            XCTAssertEqual([file.isPlaying, page.isPlaying], [song.isFile, !song.isFile])
            XCTAssertFalse(diary.lines.contains("\(source.name) 読む"), "ほかの曲から戻っただけで、読み込み直した")
        }
    }

    /// 前に失敗した曲を選んだら、開き直す
    func testFailedSongOpensAgain() async throws {
        await manager.choose(pageP)
        page.hasFailed = true  // 表示されたあとで、だめになった
        diary.lines = []
        await manager.choose(pageP)
        XCTAssertEqual(diary.lines.filter { $0 == "ページ 読む" || $0 == "ページ 鳴らす" }, ["ページ 読む", "ページ 鳴らす"])

        try await setUp()
        page.cannotStart = true  // 頼んでも、鳴り始めなかった
        await manager.choose(pageP)
        page.cannotStart = false
        diary.lines = []
        await manager.choose(pageP)
        XCTAssertEqual(diary.lines.filter { $0 == "ページ 読む" || $0 == "ページ 鳴らす" }, ["ページ 読む", "ページ 鳴らす"])
        XCTAssertTrue(page.isPlaying)
    }

    /// 読めなければ、前の曲を止めたまま残し、理由を出す
    func testFailureKeepsPreviousSong() async throws {
        for (song, broken) in [(fileA, fileB), (fileA, pageP), (pageP, fileA), (pageP, pageQ)] {
            try await setUp()
            let source = song.isFile ? file! : page!, next = broken.isFile ? file! : page!
            await manager.choose(song)
            next.failure = Broken()
            await manager.choose(broken)
            XCTAssertEqual(source.songID, song.id)
            XCTAssertEqual([file.isPlaying, page.isPlaying], [false, false])
            XCTAssertEqual(manager.errorMessage(for: next), "壊れています。")
            XCTAssertFalse(page.isBlocked, "何も鳴っていないのに、ページの再生ボタンが使えない")
            await manager.togglePlay(source)
            XCTAssertTrue(source.isPlaying, "前の曲を、続きから聴けない")
            XCTAssertNil(manager.errorMessage(for: next))
        }
    }

    /// ページに再生を頼むのは 1 回だけ。始まらなければ案内を出す
    func testAsksPageOnlyOnce() async throws {
        page.cannotStart = true
        await manager.choose(pageP)
        try await letTimePass()
        XCTAssertEqual(diary.lines.filter { $0 == "ページ 鳴らす" }.count, 1)
        XCTAssertEqual(manager.pageNotice, "ページの再生ボタンを押してください。")
        XCTAssertFalse(page.isBlocked, "案内のとおりに押しても、鳴らない")
        XCTAssertFalse(manager.showsPause(page))
        page.isPlaying = true  // 本人が、ページの中の再生ボタンを押した
        XCTAssertNil(manager.pageNotice)
        page.isPlaying = false
        XCTAssertNil(manager.pageNotice, "1 度鳴ったのに、止めたら、前の案内がまた出た")
    }

    /// 鳴っている間だけ、画面を暗くしない
    func testScreenStaysOnOnlyWhilePlaying() async throws {
        await manager.choose(pageP)
        XCTAssertEqual(screenStaysOn.last, true)
        await manager.choose(fileA)
        XCTAssertEqual(screenStaysOn.last, true, "ファイルに替えたら、聴いている間に画面が暗くなる")
        await manager.togglePlay(file)
        XCTAssertEqual(screenStaysOn.last, false, "止めたのに、画面がついたままになる")
        page.isPlaying = true  // ページの中の再生ボタンで鳴らした
        XCTAssertEqual(screenStaysOn.last, true)
        page.isPlaying = false
        XCTAssertEqual(screenStaysOn.last, false)
    }
}

private struct Broken: LocalizedError { let errorDescription: String? = "壊れています。" }

@MainActor
private final class Diary {
    var lines: [String] = []
}

/// にせの「音を出す係」。頼まれたことを、2 つの係で共通の記録に、起きた順に書き留める
@MainActor
private final class FakeSource: SoundSource {
    let name: String
    private let diary: Diary
    weak var other: FakeSource?

    init(_ name: String, _ diary: Diary) {
        self.name = name
        self.diary = diary
    }

    private(set) var songID: String?
    var isPlaying = false { didSet { if isPlaying != oldValue { whenPlayingChanges?() } } }
    var whenPlayingChanges: (() -> Void)?
    var isLoading = false
    var hasFailed = false
    var hasMedia = true
    private(set) var isBlocked = false

    // まねたいこと
    /// 読み込みを、finishLoading まで待たせる
    var isSlow = false
    var failure: (any Error)?
    /// 鳴らすように頼んでも、鳴らない
    var cannotStart = false
    /// 「止まったか」を何回聞かれたら、止まったと答えるか。nil なら、答えない
    var stopsAfter: Int? = 0
    private var asked: Int?

    private(set) var loading: SongRequest?
    private var waiting: [(song: SongRequest, done: CheckedContinuation<Void, Never>)] = []
    func finishLoading(_ song: SongRequest) {
        guard let i = waiting.firstIndex(where: { $0.song == song }) else { return XCTFail("\(song) は読み込んでいない") }
        waiting.remove(at: i).done.resume()
    }

    func load(_ song: SongRequest) async throws {
        diary.lines.append("\(name) 読む")
        loading = song
        if isSlow { await withCheckedContinuation { waiting.append((song, $0)) } }
        if loading == song { loading = nil }
        if let failure { throw failure }
        hasFailed = false
        songID = song.id
    }

    func cancelLoading() {}  // 取り消しが間に合わなかった、いちばん悪い場合をまねる

    func start() -> Bool {
        diary.lines.append("\(name) 鳴らす")
        XCTAssertFalse(other?.isPlaying == true, "2 つの音が重なった")
        XCTAssertFalse(isBlocked, "封じたまま鳴らした")
        if cannotStart { return name == "ページ" }  // ページは、頼めたかどうかしか分からない
        isPlaying = true
        return true
    }

    func stop() {
        diary.lines.append("\(name) 止める")
        if isPlaying { asked = 0 }
        isPlaying = false
    }

    func isStopped() async -> Bool {
        guard let count = asked else { return true }
        guard let stopsAfter else {
            try? await Task.sleep(for: .seconds(3))  // 固まっていて、答えない(待つ側が取り消すと、すぐ終わる)
            return false
        }
        asked = count + 1
        guard count >= stopsAfter else { return false }
        asked = nil
        if stopsAfter > 0 { diary.lines.append("\(name) 止まった") }
        return true
    }

    func block(_ isBlocked: Bool) {
        diary.lines.append("\(name) \(isBlocked ? "封じる" : "封じるのをやめる")")
        self.isBlocked = isBlocked
    }
}
