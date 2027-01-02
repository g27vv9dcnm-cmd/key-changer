import Observation
import UIKit
import WebKit

/// アプリの中でページを開き、再生中の音のキーを変える。YouTube でも、ほかのサイトでも使う。
/// ページの見た目や広告には手を加えず、音をファイルに保存することもしない。
@MainActor
@Observable
final class BrowserPage: NSObject, Playback {
    private(set) var isOpen = false
    private(set) var isPlaying = false { didSet { if isPlaying != oldValue { whenPlayingChanges?() } } }
    @ObservationIgnored var whenPlayingChanges: (() -> Void)?
    /// 封じている間に、本人がページの中の再生ボタンを押したとき
    @ObservationIgnored var whenPressed: (() -> Void)?
    /// いまのページに、動画か音声があるか
    private var hasFoundMedia = false
    /// いまの曲がどこのものか。YouTube の動画のページか、音の出る再生が始まったページ
    private(set) var source: SavedSong.Source?
    /// いまの曲の名前。まだ分からなければ nil
    private(set) var songTitle: String?
    private(set) var errorMessage: String?
    /// 表示したあとで、だめになったか。開き直さないと聴けない
    private var isBroken = false
    /// いま開いているページ。読み込み中は、これから表示するページ
    private(set) var url: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// 音を変えられなかったときの案内か(「情報をコピー」を出す)
    private(set) var isSoundProblem = false

    var key = KeyChange(0) {
        didSet {
            if !isSlidingKey, isSoundProblem { clearError() }  // だめだったときは、選び直したキーでもう一度試す
            sendKey()
            remember()
        }
    }

    var isSlidingKey = false {
        didSet { remember() }
    }

    var speed = Speed(percent: 100) {
        didSet {
            sendSpeed()
            remember()
        }
    }

    let canReshapeSound = true
    var effects = SoundEffects() {
        didSet {
            sendKey()
            remember()
        }
    }

    var repeatMode = Repeat.off {
        didSet {
            sendRepeat()
            remember()
        }
    }

    /// 映像と音のずれの直し。曲ごとではなく、つないでいるイヤホンなどによるので、1 つだけ覚える
    var lead = SoundLead.saved {
        didSet {
            lead.save()
            sendKey()
        }
    }

    @ObservationIgnored private let book: SongBook?
    @ObservationIgnored private let history: History?
    /// 覚えておいた設定を当てている間は、覚え直さない
    @ObservationIgnored private var isApplying = false
    @ObservationIgnored private var titleCheck: Task<Void, Never>?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private let keySender = LatestOnly()
    @ObservationIgnored private let speedSender = LatestOnly()
    /// いま操作している相手がいる、ページの中のページ(埋め込みの動画など)。ページそのものなら nil
    @ObservationIgnored private var frame: WKFrameInfo?
    /// そこで最後に始まった曲の番号
    @ObservationIgnored private var songNumber = 0
    /// アプリから開こうとしているページ
    @ObservationIgnored private var opening: Opening?
    /// 次のページへ移り始めたか
    @ObservationIgnored private var isLeaving = false
    /// ページを表示する部品(webView)を、もう作ったか
    @ObservationIgnored private var isMade = false
    @ObservationIgnored private var isBlocked = false
    /// 再生を頼まれたが、ページにまだ伝わっていないか
    @ObservationIgnored private var isAsking = false
    /// 次のページを開こうとして、やめたか失敗した。そのとき iPhone は、いまのページの動画の読み込みをやめているので、次に鳴らすときは読み直す
    @ObservationIgnored private var isCut = false

    init(book: SongBook? = nil, history: History? = nil) {
        self.book = book
        self.history = history
        super.init()
        book?.whenReady.append { [weak self] in self?.bookBecameReady() }
    }

    /// ページを表示する部品。動画を開くときに初めて作る。
    /// アプリの窓ができる前に作ると、ページに最初に触れたときに iOS の中で落ちる。
    @ObservationIgnored private(set) lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // キーのボタンはページの外にあるので、ページに触れていなくても音を鳴らせるようにする
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        PageScript.install(in: config.userContentController, loader: MediaLoader()) { [weak self] sound, frame in
            self?.received(sound, from: frame)
        } onPlaying: { [weak self] playing, frame in
            self?.received(playing, from: frame)
        }
        // 動画の切り替えは、ページを読み直さずに行われることがある。場所と題名の変化を見て気づく。
        observations = [
            webView.observe(\.url) { [weak self] view, _ in MainActor.assumeIsolated { self?.addressChanged(to: view.url) } },
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.checkTitleSoon() } },
            webView.observe(\.canGoBack) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoBack = view.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoForward = view.canGoForward } },
            Self.keepPageVisibleBehindPanel(webView.scrollView.layer),
        ]
        isMade = true
        if isBlocked { webView.setAllMediaPlaybackSuspended(true) }
        return webView
    }()

    /// 半透明の操作の後ろに、ページが透けて見えるようにする。
    /// ページの下に「次の動画」などの札が固定されていると、iOS は、操作に覆われた所へ札の色の板を敷いて塗りつぶす(iOS 26 から)。
    /// やめさせる正式な方法がないので、その板が足されたら、何も写さない覆いをかけて見えなくする。
    private static func keepPageVisibleBehindPanel(_ page: CALayer) -> NSKeyValueObservation {
        page.observe(\.sublayers, options: .initial) { page, _ in
            for part in page.sublayers ?? [] where part.mask == nil {
                guard let owner = part.delegate, String(describing: type(of: owner)) == "WKColorExtensionView" else { continue }
                part.mask = CALayer()
            }
        }
    }

    func open(_ url: URL) { open(url, isChosen: false) }

    private func open(_ url: URL, isChosen: Bool) {
        clearError()
        isOpen = true
        let navigation = go(to: URLRequest(url: url))
        self.url = url
        opening?.end(CancellationError())
        opening = Opening(navigation, isChosen: isChosen)
    }

    @discardableResult
    private func go(to request: URLRequest) -> WKNavigation? {
        isLeaving = true
        return webView.load(request)
    }

    /// 開こうとしているページの結果。表示されるまでは、うまくいくか分からないので、いまの曲を替えない
    private final class Opening {
        let navigation: WKNavigation?
        /// マイキー帳や共有から選んだ曲か。開けなかったわけは、再生の管理役が出す
        let isChosen: Bool
        private(set) var isDone = false
        private(set) var problem: (any Error)?

        init(_ navigation: WKNavigation?, isChosen: Bool) {
            self.navigation = navigation
            self.isChosen = isChosen
        }

        func end(_ problem: (any Error)? = nil) {
            guard !isDone else { return }
            isDone = true
            self.problem = problem
        }
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reload() {
        clearError()
        if webView.url == nil, let url { go(to: URLRequest(url: url)) } else { webView.reload() }
    }

    /// 開いたサイトが iPhone に残したもの(クッキーなど)をすべて消し、いまのページを読み直す
    func clearSiteData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        LyricsPage.clearData()
        if isOpen { reload() }
    }

    // MARK: - 曲ごとに覚える

    var songID: String? { source?.id }

    /// 場所が変わった。ページを読み込んでいる途中なら、表示されるまで(entered)、曲は替えない。開けないこともあるため
    private func addressChanged(to url: URL?) {
        self.url = url ?? self.url  // 開けなかったときも、もう一度開けるように残しておく
        if !(isLeaving && webView.isLoading) { moved(to: url) }
    }

    /// 別の場所になった。YouTube は、動画の番号が変われば別の曲。
    /// ほかのサイトは、聴いたままページだけが変わることがあるので、読み直すか(entered)、次の曲が始まるまでは同じ曲とみなす。
    private func moved(to url: URL?) {
        if let id = url.flatMap(YouTubeLink.videoID(of:)) {
            show(.youTube(id: id))
        } else if case .youTube = source {
            show(nil)
        }
        checkTitleSoon()
    }

    /// 新しいページに入った
    private func entered() {
        clearError()
        isLeaving = false
        isAsking = false
        isCut = false
        frame = nil
        songNumber = 0
        hasFoundMedia = false
        isPlaying = false
        url = webView.url ?? url
        moved(to: url)
        if case .youTube = source { return }
        show(nil)
    }

    /// 音の出る再生が始まった
    private func startedSong() {
        clearError()
        guard let url, YouTubeLink.videoID(of: url) == nil, !YouTubeLink.isYouTube(url) else { return }
        show(Self.source(of: url))
    }

    /// 覚えるときの、ページの場所
    private static func source(of url: URL) -> SavedSong.Source { .page(url: Address.withoutSecrets(url)) }

    /// 別の曲へ移ったら、その曲で覚えた設定(初めての曲なら元のまま)に変える
    func show(_ source: SavedSong.Source?) {
        guard source?.id != songID else { return }
        self.source = source
        let saved = songID.flatMap { book?.song($0) }
        songTitle = saved?.title ?? currentTitle
        isApplying = true
        apply(saved)
        isApplying = false
        remember()
    }

    var currentSong: SavedSong? {
        source.map { SavedSong(id: $0.id, title: songTitle ?? $0.fallbackTitle, source: $0,
                               key: key, speed: speed, effects: effects, repeatMode: repeatMode, lastUsed: .now) }
    }

    /// マイキー帳をあとから読めた
    private func bookBecameReady() {
        if let saved = songID.flatMap({ book?.song($0) }) {
            songTitle = songTitle ?? saved.title
            isApplying = true
            applyLate(saved)
            isApplying = false
        }
        remember()
    }

    /// いまの曲の設定をマイキー帳に残す
    private func remember() {
        guard !isApplying, !isSlidingKey, let currentSong else { return }
        book?.remember(currentSong)
    }

    /// 音が鳴っている間だけ、いまの曲を履歴に残す
    private func noteHeard() {
        if isPlaying, let currentSong { history?.heard(currentSong) }
    }

    /// いまのページの題名。いまの曲のページでなければ nil(聴いたまま別のページへ移ったとき、曲の名前が変わらないように)
    private var currentTitle: String? {
        switch source {
        case .page where songID != url.map({ Self.source(of: $0).id }): nil
        case .page: Self.songTitle(isOpen ? webView.title : nil)
        default: nil  // YouTube は、場所のほうが先に変わるので、少し待ってから読む(checkTitleSoon)
        }
    }

    /// 場所と題名は別々に変わるので、両方が落ち着いてから題名を読む
    private func checkTitleSoon() {
        titleCheck?.cancel()
        titleCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.isOpen, let source = self.source else { return }
            var title = self.currentTitle
            if case .youTube = source { title = Self.songTitle(self.webView.title) }
            guard let title else { return }
            self.songTitle = title
            self.remember()
            self.noteHeard()
        }
    }

    /// ページの題名から「 - YouTube」を除く。まだ曲の名前になっていなければ nil。
    static func songTitle(_ pageTitle: String?) -> String? {
        var title = pageTitle ?? ""
        if title.hasSuffix(" - YouTube") { title.removeLast(" - YouTube".count) }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title == "YouTube" ? nil : title
    }

    // MARK: - ページの中の動画を操作する

    func skip(_ seconds: TimeInterval) { control("skip(\(seconds))") }

    func now() async -> TimeInterval? {
        guard isOpen else { return nil }
        return try? await call("return globalThis.pageControls?.time ?? null", in: PageScript.apart) as? TimeInterval
    }

    private func call(_ script: String, in world: WKContentWorld) async throws -> Any? {
        try await webView.callAsyncJavaScript(script, arguments: [:], in: frame, contentWorld: world)
    }

    private func control(_ call: String) {
        guard isOpen else { return }
        webView.evaluateJavaScript("globalThis.pageControls?.\(call); null", in: frame, in: PageScript.apart)
    }

    private func sendSpeed() {
        speedSender.run { [weak self] in
            guard let self, self.isOpen else { return }
            _ = try? await self.call("globalThis.pageControls?.speed(\(self.speed.rate))", in: PageScript.apart)
        }
    }

    private func sendRepeat() { control("repeat(\(repeatMode.script))") }

    private func sendKey() {
        keySender.run { [weak self] in
            guard let self, self.isOpen else { return }
            let script = """
                globalThis.keyShift?.lead(\(self.lead.seconds));
                globalThis.keyShift?.effects(\(self.effects.script));
                globalThis.keyShift?.\(self.isSlidingKey ? "slide" : "set")(\(self.key.semitones))
                """
            // 音の届き方によって、受け持つ場所が違う。どちらにも伝える。
            _ = try? await self.call(script, in: PageScript.page)
            _ = try? await self.call(script, in: PageScript.apart)
        }
    }

    /// うまく動かないときに、原因を探すための情報。曲の名前や URL は入れない。
    func details() async -> String {
        let script = "return JSON.stringify(globalThis.keyShift?.status ?? null)"
        let page = try? await call(script, in: PageScript.page) as? String
        let apart = try? await call(script, in: PageScript.apart) as? String
        let video = try? await call("return JSON.stringify(globalThis.pageControls?.state ?? null)", in: PageScript.apart) as? String
        var logs: [[String]] = []
        for world in [PageScript.page, PageScript.apart] {
            logs.append((try? await call("return globalThis.keyShift?.log(40) ?? []", in: world) as? [String]) ?? [])
        }
        let info = Bundle.main.infoDictionary ?? [:]
        return """
            キー変更 \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))
            iOS \(UIDevice.current.systemVersion)
            ページ \(webView.url?.host() ?? "なし")\(frame == nil ? "" : " の中の \(frame?.securityOrigin.host ?? "?")")
            キー \(key.semitones)、速さ \(speed.label)、音を早める秒 \(lead.seconds)、効果 \(effects.script)
            \(page ?? "音の情報なし")
            \(apart ?? "音の情報なし")
            動画 \(video ?? "なし")
            起きたこと(ページを開いてからの秒数)
            \(PageScript.merged(logs, last: 40).joined(separator: "\n"))
            """
    }

    private func clearError() {
        errorMessage = nil
        isSoundProblem = false
        isBroken = false
    }

    #if DEBUG
    fileprivate func showSample() {
        isOpen = true
        isPlaying = true
        isApplying = true  // 見本は、マイキー帳に残さない
        defer { isApplying = false }
        source = .youTube(id: "AAAAAAAAAAA")
        url = YouTubeLink.page(from: "https://youtu.be/AAAAAAAAAAA")
        speed = Speed(percent: 85)
        repeatMode = .part(from: 42, to: 65)
        key = KeyChange(-2)
        webView.loadHTMLString("""
            <meta name="viewport" content="width=device-width"><body style="margin:0;font:18px sans-serif">
            <div style="background:#888;aspect-ratio:16/9"></div><p style="padding:0 16px">見本のページ</p>
            """, baseURL: YouTubeLink.page(from: "https://youtu.be/AAAAAAAAAAA"))
    }
    #endif

    // MARK: - 再生の管理役から頼まれること

    var hasMedia: Bool { songID != nil || hasFoundMedia }
    /// 曲が始まったあとも、絵などの読み込みが続くことがあるので、始まったら読み込み中とはみなさない
    var isLoading: Bool { opening?.isDone == false || (isOpen && webView.isLoading && songNumber == 0) }
    var hasFailed: Bool { isBroken || isSoundProblem }

    /// 選んだページを開き、表示されるまで待つ
    func load(_ song: SongRequest) async throws {
        guard case .page(let url) = song else { return }
        open(url, isChosen: true)
        guard let opening else { return }
        var idle = 0
        while !opening.isDone {
            try await Task.sleep(for: .milliseconds(50))
            idle = webView.isLoading ? 0 : idle + 1
            if idle > 40 { opening.end(NotOpened()) }  // 読み込みが、何も知らせずに終わった
        }
        if let problem = opening.problem { throw problem }
    }

    struct NotOpened: LocalizedError {
        var errorDescription: String? = "ページを開けませんでした。URLが合っているかと、インターネットにつながっているかを確かめて、もう一度開いてください。"
    }

    func cancelLoading() {
        guard let opening, !opening.isDone else { return }
        opening.end(CancellationError())
        webView.stopLoading()
    }

    func start() -> Bool {
        guard isOpen else { return false }
        isAsking = true
        askToPlay()
        return true
    }

    /// 表示されたばかりのページには、操作するプログラムがまだ入っていないことがある。そのときは、次の知らせ(received)が来た時に頼み直す
    private func askToPlay() {
        webView.evaluateJavaScript("globalThis.pageControls ? (pageControls.play(\(isCut)), true) : false", in: frame, in: PageScript.apart) { [weak self] answer in
            if case .success(let isAsked) = answer, isAsked as? Bool == true {
                self?.isAsking = false
                self?.isCut = false
            }
        }
    }

    func stop() {
        isAsking = false
        guard isOpen else { return }
        webView.pauseAllMediaPlayback()
        control("stop()")
        isPlaying = false
    }

    /// iPhone に聞く。封じているか、まだ曲が始まっていないページには、聞かない(読み込みで忙しいと、返事が遅れるため)。
    /// iPhone は、まだ一度も鳴っていない動画が残っているだけでも「再生中」と答えるので、そのときは、ページの動画も見る
    func isStopped() async -> Bool {
        guard isOpen, !isBlocked, songNumber > 0, await webView.requestMediaPlaybackState() == .playing else { return true }
        let isRunning = try? await call("return globalThis.pageControls?.isRunning", in: PageScript.apart) as? Bool
        return isRunning == false  // 返事がなければ、まだ鳴っているとみなす
    }

    func block(_ isBlocked: Bool) {
        self.isBlocked = isBlocked
        if isMade { webView.setAllMediaPlaybackSuspended(isBlocked) }  // まだなら、作る時に封じる
    }

    // MARK: - ページからの知らせ

    private func isCurrent(_ other: WKFrameInfo) -> Bool {
        guard let frame else { return other.isMainFrame }
        return !other.isMainFrame && other.request.url == frame.request.url
    }

    private func received(_ playing: PageScript.Playing, from other: WKFrameInfo) {
        let isHeard = playing.isPlaying && playing.song > 0
        if isHeard, !isCurrent(other) || playing.song != songNumber {
            frame = other.isMainFrame ? nil : other
            songNumber = playing.song
            startedSong()
        }
        guard isCurrent(other) else { return }
        isPlaying = isHeard
        hasFoundMedia = playing.hasMedia
        if isAsking { askToPlay() }
        noteHeard()
        // ページが読み直されても、選んだ設定を保つ
        sendKey()
        sendSpeed()
        sendRepeat()
    }

    private func received(_ sound: PageScript.Sound, from other: WKFrameInfo) {
        if sound == .pressed {
            frame = other.isMainFrame ? nil : other
            whenPressed?()
        }
        guard isCurrent(other) else { return }
        switch sound {
        case .pressed: break
        case .ready: sendKey()  // ページが読み直されても、選んだキーを保つ
        case .active: clearError()
        case .failed, .protected, .live, .stream:
            errorMessage = sound.reason
            isSoundProblem = true
        }
    }
}

private extension PageScript.Sound {
    /// キーを変えられない理由
    var reason: String? {
        switch self {
        case .ready, .active, .pressed: nil
        case .failed: "この音のキーは変えられませんでした。キーをもう一度選ぶか、別の動画やページで試してください。"
        case .protected: "コピー防止が付いた音なので、キーを変えられません。"
        case .live: "生放送の音は、キーを変えられません。終わったあとの録画なら、変えられることがあります。"
        case .stream: "通話などの音は、キーを変えられません。"
        }
    }
}

extension BrowserPage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        guard let target = action.targetFrame, target.isMainFrame else { return .allow }
        let isWeb = scheme == "http" || scheme == "https"
        guard action.navigationType == .linkActivated else {
            guard isWeb || ["about", "blob", "data"].contains(scheme) else { return .cancel }  // ほかのアプリを開こうとする合図は、受けない
            leave(for: url)
            return .allow
        }
        if ["mailto", "tel", "sms"].contains(scheme) { await UIApplication.shared.open(url) }
        guard isWeb else { return .cancel }
        if url.host() == webView.url?.host() {
            leave(for: url)
            return .allow
        }
        // よそのサイトへのリンクをそのまま通すと、YouTube などのアプリが代わりに開くことがある。ここで開き直して、このアプリの中に留める。
        go(to: action.request)
        return .cancel
    }

    /// 次のページへ移り始めた。同じページの中の、別の場所(「#」より後)へ動くだけのときは、数えない
    private func leave(for next: URL) {
        func page(_ url: URL?) -> String? { url?.absoluteString.components(separatedBy: "#").first }
        if next.fragment() == nil || page(next) != page(webView.url) { isLeaving = true }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType { return .allow }
        if response.isForMainFrame {
            let reason = "このファイルは、アプリの中では開けません。"
            if let opening, !opening.isDone, opening.isChosen { opening.end(NotOpened(errorDescription: reason)) } else { errorMessage = reason }
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLeaving = true }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        entered()
        if opening?.navigation === navigation { opening?.end() }
    }

    /// 新しい窓で開こうとしたページは、同じ画面で開く
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let scheme = action.request.url?.scheme?.lowercased(), ["http", "https"].contains(scheme) { go(to: action.request) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let isInTheWay = Self.isInTheWay(error), mine = opening?.navigation === navigation ? opening : nil
        if !isInTheWay { isLeaving = false }
        isCut = true
        url = webView.url ?? url
        if let mine, mine.isChosen || mine.isDone {
            mine.end(isInTheWay ? CancellationError() : NotOpened())
        } else {
            mine?.end(error)
            if !isInTheWay { errorMessage = NotOpened().errorDescription }
        }
    }

    /// 表示したあとで、残りを読み込めなかったとき。前のページは、もう残っていない
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !Self.isInTheWay(error) else { return }
        errorMessage = "ページを最後まで読み込めませんでした。読み直すか、マイキー帳から開き直してください。"
        isBroken = true
    }

    /// 読み込みの途中で、別のページへ移ったか、やめただけか。失敗として扱わない
    private static func isInTheWay(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" && error.code == 102
    }

    /// ページが重すぎて落ちたとき
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isPlaying = false
        webView.reload()
    }

    // MARK: - ページが出す確認の窓

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(message, from: frame, buttons: [("OK", .default)])
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(message, from: frame, buttons: [("キャンセル", .cancel), ("OK", .default)])?.button == 1
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        let answer = await ask(prompt, from: frame, buttons: [("キャンセル", .cancel), ("OK", .default)], text: defaultText ?? "")
        return answer?.button == 1 ? answer?.text : nil
    }

    /// 押されたボタンの番号と、打たれた文字を返す。窓を出せないときは nil。
    private func ask(_ message: String, from frame: WKFrameInfo, buttons: [(name: String, style: UIAlertAction.Style)],
                     text: String? = nil) async -> (button: Int, text: String?)? {
        guard var top = webView.window?.rootViewController else { return nil }
        while let next = top.presentedViewController { top = next }
        guard !(top is UIAlertController), !top.isBeingDismissed else { return nil }
        return await withCheckedContinuation { done in
            let alert = UIAlertController(title: "\(frame.securityOrigin.host) からのお知らせ", message: message, preferredStyle: .alert)
            if let text { alert.addTextField { $0.text = text } }
            for (i, button) in buttons.enumerated() {
                alert.addAction(UIAlertAction(title: button.name, style: button.style) { [weak alert] _ in
                    done.resume(returning: (i, alert?.textFields?.first?.text))
                })
            }
            top.present(alert, animated: true)
        }
    }

    /// カメラとマイクは、ページに使わせない
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
}

#if DEBUG
extension BrowserPage {
    /// 起動時に「-samplePage」が付いていたら、どこにもつながずに画面の並びだけを見せる
    func openSampleIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-samplePage") else { return }
        showSample()
    }
}
#endif
