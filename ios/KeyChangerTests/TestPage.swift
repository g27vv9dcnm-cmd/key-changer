import WebKit
import XCTest
@testable import KeyChanger

/// アプリと同じプログラムを組み込んだ、テスト用のページ。ページからの知らせを記録する
@MainActor
final class TestPage {
    private(set) var view: WKWebView!
    let loader = LateLoader()
    private(set) var sounds: [PageScript.Sound] = []
    private(set) var playings: [PageScript.Playing] = []

    /// 外からのプログラムを厳しく禁じたページ。YouTube と同じように、これでも動かなければならない
    static let strict = """
        <!doctype html><meta http-equiv="Content-Security-Policy"
          content="script-src 'self'; worker-src 'self'; require-trusted-types-for 'script'"><body><video playsinline></video>
        """

    /// 動画の様子を 1 行にしたもの(届いているデータの範囲も入れる。iPhone は、メモリが足りないと、届いたデータを捨てることがある)
    private static let videoState = """
        const describe = v => `${v.currentTime.toFixed(2)} 秒 / 長さ ${v.duration} / paused ${v.paused} / ended ${v.ended} / seeking ${v.seeking} / 準備 ${v.readyState} / 通信 ${v.networkState} / エラー ${v.error?.message ?? "なし"} / 画面 ${document.visibilityState} / 届いた所 ${Array.from({ length: v.buffered.length }, (_, i) => `${v.buffered.start(i).toFixed(2)}〜${v.buffered.end(i).toFixed(2)}`).join("、") || "なし"}`;
        """

    /// 誰も pause() を呼んでいないのに動画が止まったら、その所を <html data-paused-alone> に残す。落ちたときに原因を探すための記録で、合否には使わない。
    /// まだ止まったままの間は data-alone-now も付ける。common.js の見張りが、これを見て、10 秒続いたら測り直しを頼む
    private static let notesPauseCalls = """
        {
          const { pause } = HTMLMediaElement.prototype;
          HTMLMediaElement.prototype.pause = function () {
            if (!this.paused) document.documentElement.dataset.pauseCalled = 1;
            return pause.call(this);
          };
        }
        """
    private static let notesPauses = """
        {
          \(videoState)
          document.addEventListener("pause", ({ target }) => {
            const notes = document.documentElement.dataset;
            if (!notes.pauseCalled && !target.ended && target.readyState) { notes.pausedAlone = describe(target); notes.aloneNow = 1; }
            delete notes.pauseCalled;
          }, true);
          document.addEventListener("play", () => { delete document.documentElement.dataset.aloneNow; }, true);
        }
        """

    init() throws {
        LogWriter.start()
        try renew()
    }

    /// 画面を作って、いままでのものと置き換える。
    /// 音を波に戻す部品が止まったあとは、同じ画面では、次のページがいつまでも開き終わらないことがある(前のページの片付けが終わらないためとみている)
    private func renew() throws {
        view?.removeFromSuperview()
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(WKUserScript(source: """
            globalThis.scriptErrors = [];
            addEventListener("error", e => scriptErrors.push(`${e.message} (${e.lineno})`));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        // 速さは、アプリと同じように page-controls.js に頼んで変える。ページと同じ場所で測るプログラムの分は、ここで取り次ぐ
        config.userContentController.addUserScript(WKUserScript(source: """
            document.addEventListener("keychanger-test-speed", e => globalThis.pageControls?.speed(e.detail));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: PageScript.apart))
        for (script, world) in [(Self.notesPauseCalls, WKContentWorld.page), (Self.notesPauseCalls, PageScript.apart), (Self.notesPauses, PageScript.apart)] {
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        }
        let made = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: config)
        view = made
        // 置き換える前の画面から、遅れて届いた知らせは数えない
        PageScript.install(in: config.userContentController, loader: loader) { [weak self, weak made] sound, frame in
            if frame.isMainFrame, let self, self.view === made { self.sounds.append(sound) }
        } onPlaying: { [weak self, weak made] playing, frame in
            if frame.isMainFrame, let self, self.view === made { self.playings.append(playing) }
        }
        try show(made)
    }

    func load(_ html: String, at url: URL = YouTubeLink.home) async throws {
        try await openPage { $0.view.loadHTMLString(html, baseURL: url) }
    }

    func open(_ url: String) async throws {
        let request = URLRequest(url: try XCTUnwrap(URL(string: url)))
        try await openPage {
            $0.loader.startOver()
            $0.view.load(request)
        }
    }

    /// 同じテストの中で測り直すときに、前の回の知らせを数えないように、忘れる
    func forgetSounds() { sounds = [] }

    typealias Opening = @MainActor (TestPage) -> Void
    /// 開いたばかりのページを、もう一度開く方法。1 回測ったあとは nil
    private var reopen: Opening?

    /// ページを開いて、読み込みを待つ。待つ間に、仮想の iPhone の部品が止まって開けなかったときは(DecoderWatch)、新しい画面で開き直す
    private func openPage(_ opening: @escaping Opening) async throws {
        var triesLeft = DecoderWatch.tries, canReopen = true
        while true {
            await DecoderWatch.shared.waitUntilAnswers()
            DecoderWatch.shared.start()
            var problem: Error?
            opening(self)
            do {
                try await waitUntilInstalled()
            } catch {
                problem = error
            }
            let wasStuck = await DecoderWatch.shared.stop()
            guard let reason = problem else { break }
            // 仮のページが届ききらないことがある(iOS 26 で 1 回)。ページのプログラムが返事をするなら、アプリのプログラムが固めたのではないので、
            // 1 回だけ開き直す。返事がないとき、開き直しても同じときは、そのまま落ちる
            if !wasStuck, canReopen, reason is TookTooLong, let state = await pageState() {
                print("MEASURE ページが届ききらないので、1 回だけ開き直す: \(reason)、様子 \(state)")
                canReopen = false
                try renew()
                continue
            }
            guard wasStuck, triesLeft > 0 else { throw reason }
            print("MEASURE 音を波に戻す部品が止まっていて、ページを開けなかったので、開き直す(残り \(triesLeft) 回): \(reason)")
            triesLeft -= 1
            try renew()
        }
        reopen = opening
    }

    /// ページのプログラムが動いていれば、いまの様子(住所、どこまで読めたか、届いたもの)。返事がなければ nil
    private func pageState() async -> String? {
        try? await answer("""
            const got = performance.getEntriesByType("resource").map(r => `${r.name.split("/").at(-1)} ${Math.round(r.duration)}`);
            return `${location.href} ${document.readyState} [${got.join(", ")}]`;
            """, [:], in: .page, within: 5)
    }

    /// 読み込みを待つ。組み込めていなければ、原因の分かる形で失敗させる
    private func waitUntilInstalled() async throws {
        let limit = Date.now + 60
        while view.isLoading {
            guard Date.now < limit else { throw TookTooLong(what: "ページを開き終わらない: \(view.url?.absoluteString ?? "")") }
            try await Task.sleep(for: .milliseconds(100))
        }
        for world in [PageScript.page, PageScript.apart] {
            let problem = try await view.callAsyncJavaScript("""
                return globalThis.keyShift ? "" : globalThis.scriptErrors?.join(" / ") || "組み込まれていない: " + location.href;
                """, contentWorld: world) as? String
            XCTAssertEqual(problem, "")
        }
    }

    /// いつまでも終わらないときに、様子を書いて、そのテストだけを落とすための理由。
    /// 上限がないと、残りのテストが 1 つも動かないまま、検査の仕事が時間切れになる
    struct TookTooLong: Error, CustomStringConvertible {
        let what: String
        var description: String { what }
    }
    /// 返事は 1 回だけ受け取る。間に合わなかった返事は捨てる(使うのは、いつも画面を動かす係の中だけ)
    private final class Reply: @unchecked Sendable {
        private var done: CheckedContinuation<String?, Error>?
        init(_ done: CheckedContinuation<String?, Error>) { self.done = done }
        func finish(_ result: Result<String?, Error>) {
            done?.resume(with: result)
            done = nil
        }
    }

    /// ページの中でプログラムを動かし、文の返事を待つ。決めた秒数で終わらなければ、待つのをやめて、動画の様子を書いて落とす。
    /// 様子を尋ねても返事がなければ、ページそのものが固まっている(プログラムの、終わらないくり返しなど)
    func run(_ source: String, _ arguments: [String: Any] = [:], in world: WKContentWorld, within seconds: Double) async throws -> String? {
        do {
            return try await answer(source, arguments, in: world, within: seconds)
        } catch let problem as TookTooLong {
            let state = try? await answer("""
                \(Self.videoState)
                return [...document.querySelectorAll("video, audio")].map(describe).join(" | ") + " " + JSON.stringify(globalThis.keyShift?.status ?? null);
                """, [:], in: world, within: 5)
            throw TookTooLong(what: "\(problem)。\(state ?? "ページが、何を尋ねても返事をしない")")
        }
    }
    private func answer(_ source: String, _ arguments: [String: Any], in world: WKContentWorld, within seconds: Double) async throws -> String? {
        try await withCheckedThrowingContinuation { done in
            let reply = Reply(done)
            view.callAsyncJavaScript(source, arguments: arguments, in: nil, in: world) { result in
                reply.finish(result.map { $0 as? String })
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                reply.finish(.failure(TookTooLong(what: "\(Int(seconds)) 秒たっても、測り終わらない")))
            }
        }
    }

    /// アプリの記録(play-log.js)の、新しいほうから count 件。2 つの場所の分を、起きた順に並べる
    func log(_ count: Int) async -> [String] {
        var logs: [[String]] = []
        for world in [PageScript.page, PageScript.apart] {
            let text = try? await answer("return JSON.stringify(globalThis.keyShift?.log(\(count)) ?? [])", [:], in: world, within: 5)
            logs.append(text.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? [])
        }
        return PageScript.merged(logs, last: count)
    }

    /// 測るプログラム(Fixtures の .js)をページの中で動かし、結果を読む。
    /// 測っている間に、仮想の iPhone のほうが止まっていたら(DecoderWatch、動画の情報が 1 つも読み込まれない、common.js の見張り)、
    /// 新しい画面でページを開き直して、初めから測り直す
    func measure<Result: Decodable>(_ check: String, after library: String = "", arguments: [String: Any] = [:],
                                    in world: WKContentWorld) async throws -> Result {
        let source = try [library, Self.script("common"), Self.script(check)].joined(separator: "\n")
        var triesLeft = DecoderWatch.tries
        while true {
            DecoderWatch.shared.start()
            var text: String?, problem: Error?
            do {
                text = try await run(source, arguments, in: world, within: 180)
            } catch {
                problem = error
            }
            let wasStuck = await DecoderWatch.shared.stop()
            LogWriter.lines = await log(150)  // テストが落ちたら、この記録を書き出す
            // アプリが何もしないうちに、動画の情報が 1 つも読み込まれなかった(common.js)。これも、仮想の iPhone の部品が止まったのと同じに扱う
            let neverBegan = problem.map { "\($0)".contains("始めの再生が始まらない") } ?? false
            let pausedAlone = try? await answer("return document.documentElement.dataset.pausedAlone ?? ''", [:], in: world, within: 5)
            print("MEASURE", text ?? "\(String(describing: problem))", sounds, playings.map { "\($0.isPlaying) \($0.song)" },
                  pausedAlone.map { $0.isEmpty ? "" : "誰も止めていないのに、動画が止まった: \($0)" } ?? "")
            if wasStuck { print("MEASURE 測っている間に、音を波に戻す部品が止まっていたので、測り直す(残り \(triesLeft) 回)") }
            if neverBegan { print("MEASURE 動画の情報が読み込まれなかったので、測り直す(残り \(triesLeft) 回)") }
            // ページが固まったか、動画が止まったか(common.js の見張り)。アプリのせいなら、測り直しても同じになるので、そのまま落ちる
            let trouble = (try? await answer("return document.documentElement.dataset.trouble ?? ''", [:], in: world, within: 5)) ?? ""
            if !trouble.isEmpty { print("MEASURE \(trouble)ので、測り直す(残り \(triesLeft) 回)") }
            if wasStuck || neverBegan || !trouble.isEmpty, triesLeft > 0, let again = reopen {
                triesLeft -= 1
                try renew()
                sounds = []
                playings = []
                try await openPage(again)
                continue
            }
            reopen = nil
            if let problem { throw problem }
            return try JSONDecoder().decode(Result.self, from: Data(try XCTUnwrap(text).utf8))
        }
    }

    private static func script(_ name: String) throws -> String { try String(contentsOf: fixture(name, "js"), encoding: .utf8) }

    static func fixture(_ name: String, _ kind: String) throws -> URL {
        try XCTUnwrap(Bundle(for: TestPage.self).url(forResource: name, withExtension: kind), "\(name).\(kind)")
    }

    /// 細切れで届く音の見本
    static func tone() throws -> String {
        try Data(contentsOf: fixture("tone-fragmented", "mp4")).base64EncodedString()
    }
}

/// アプリと同じようにデータを取りに行き、ページを開くたびに 1 回だけ、決めた分の返事を遅らせる(通信のゆらぎをまねる)
@MainActor
final class LateLoader: NSObject, WKScriptMessageHandlerWithReply {
    /// どのファイルの、何バイト目から後ろを頼まれたら、何秒遅らせるか
    var late: (file: String, from: Int, seconds: Double)?
    private(set) var wasLate = false
    private let loader = MediaLoader()

    func startOver() { wasLate = false }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let body = message.body as? [String: Any], url = body?["url"] as? String ?? "", from = body?["from"] as? Int ?? 0
        var wait = 0.0
        if let late, !wasLate, url.hasSuffix(late.file), from >= late.from {
            wasLate = true
            wait = late.seconds
        }
        let reply = await loader.userContentController(controller, didReceive: message)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        return reply
    }
}

/// テストが落ちたら、最後に測ったときのアプリの記録(play-log.js)を、1 回だけ書き出す。合否は変えない。
/// 落ちたのが、アプリのせいか、仮想の iPhone のせいか(ページの固まり、時計の乱れ)を、あとから見分けるために使う
final class LogWriter: NSObject, XCTestObservation {
    static var lines: [String] = []
    private static var writer: LogWriter?

    static func start() {
        guard writer == nil else { return }
        let made = LogWriter()
        writer = made
        XCTestObservationCenter.shared.addTestObserver(made)
    }

    func testCaseWillStart(_ testCase: XCTestCase) { Self.lines = [] }

    func testCase(_ testCase: XCTestCase, didRecord issue: XCTIssue) {
        guard !Self.lines.isEmpty else { return }
        print("MEASURE 落ちたときの記録(\(testCase.name)、ページを開いてからの秒数)")
        for line in Self.lines { print("MEASURE   \(line)") }
        Self.lines = []
    }
}

/// 画面に置かないと動かないものがあるので、テストの間だけ、アプリの画面に重ねる
@MainActor
func show(_ view: UIView) throws {
    let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
    window.addSubview(view)
}

extension BrowserPage {
    /// 上の欄に打つのと同じ
    func open(_ text: String) {
        if let url = Address.url(from: text) { open(url) }
    }
}

extension SongPlayer {
    /// 管理役を通さずに、開くだけ。開けなかったら、わけを出す
    func open(_ url: URL) async {
        do { try await load(.file(url)) } catch { show(error) }
    }

    func open(bookmark: Data) async {
        do { try await load(.savedFile(bookmark, id: "")) } catch { show(error) }
    }
}

/// 音を波に戻す部品(decodeAudioData)が返事をするかを、別のページで見張る。
///
/// iOS 27 のシミュレーターでは、この部品が何分も返事をしなくなることがある(2026-12-26 の検査では 3 分半)。
/// その間も、音の出口とページの時計は動いていて、どのページから頼んでも返事がない。アプリの外で起きることで、何も測れないので、
/// 返事をするようになるのを待ってから測る。測っている間に止まったら、測り直す。合格の条件は変えない。
/// 止まるときは、1〜2 分の間に何度も止まる(8 回目の検査では、初めの 10 分間に 17 回)。止まったあとは、落ち着くのも待つ。
@MainActor
final class DecoderWatch {
    static let shared = DecoderWatch()
    /// 止まったせいで測れなかったとき、何回まで測り直すか
    static let tries = 4
    private var view: WKWebView?
    private var watch: Task<Bool, Never>?
    private var hasGivenUp = false
    private var hasJustStopped = false

    /// 返事をするようになるまで待つ(長くて約 7 分)。少し前に止まっていたら、続けて 6 回(10 秒あまり)すぐに返事をするまで待つ
    func waitUntilAnswers() async {
        guard #available(iOS 27, *), !hasGivenUp else { return }
        let from = Date.now
        var quick = 0
        while Date.now.timeIntervalSince(from) < 420 {
            if let seconds = await ask(), seconds < 1 {
                quick += 1
                if !hasJustStopped || quick >= 6 {
                    if hasJustStopped { print("MEASURE 音を波に戻す部品が止まっていたので、落ち着くまで \(Int(Date.now.timeIntervalSince(from))) 秒待った") }
                    hasJustStopped = false
                    return
                }
            } else {
                quick = 0
                hasJustStopped = true
            }
            try? await Task.sleep(for: .seconds(2))
        }
        hasGivenUp = true  // いつまでも待たない。あとのテストは、そのまま測って、落ちる
    }

    func start() {
        guard #available(iOS 27, *), !hasGivenUp else { return }
        watch = Task {
            var isStuck = false
            while !Task.isCancelled {
                if (await ask() ?? 9) > 2 { isStuck = true }
                try? await Task.sleep(for: .seconds(2))
            }
            return isStuck
        }
    }

    /// 見張りをやめる。始めてからの間に、返事が 2 秒より遅いことがあったら true
    func stop() async -> Bool {
        guard let watch else { return false }
        watch.cancel()
        var wasStuck = await watch.value
        if (await ask() ?? 9) > 2 { wasStuck = true }  // 測り終わる間ぎわに止まることもあるので、最後にもう 1 回、確かめる
        self.watch = nil
        if wasStuck { hasJustStopped = true }
        return wasStuck
    }

    /// 短い音を波に戻させて、かかった秒数を返す。5 秒待っても返事がなければ nil
    private func ask() async -> Double? {
        do {
            if view == nil { view = try await open() }
            let took = try await view?.callAsyncJavaScript("""
                const from = performance.now();
                const reply = new OfflineAudioContext(2, 1, 44100).decodeAudioData(sound.slice().buffer).then(() => (performance.now() - from) / 1000);
                return await Promise.race([reply, new Promise(done => setTimeout(() => done(null), 5000))]);
                """, arguments: [:], contentWorld: .page)
            return took as? Double
        } catch {
            print("MEASURE 部品の見張りが動かない: \(error)")
            view?.removeFromSuperview()
            view = nil
            return nil
        }
    }

    private func open() async throws -> WKWebView {
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        try show(page)
        page.loadHTMLString("<!doctype html>", baseURL: nil)
        while page.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        // 見本の、初めの細切れ(約 2 秒)だけを覚えさせておく。頼むたびに全部を渡して戻させると、見張ること自体が重くなる
        _ = try await page.callAsyncJavaScript("""
            const file = Uint8Array.from(atob(tone), c => c.charCodeAt(0)), view = new DataView(file.buffer), parts = [];
            for (let at = 0; at < file.length; at += view.getUint32(at)) if (view.getUint32(at + 4) === 0x6d6f6f66) parts.push(at); // moof
            globalThis.sound = file.slice(0, parts[1]);
            return parts.length;
            """, arguments: ["tone": TestPage.tone()], contentWorld: .page)
        return page
    }
}
