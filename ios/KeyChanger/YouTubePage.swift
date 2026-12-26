import Observation
import UIKit
import WebKit

/// アプリの中で YouTube のページを開き、再生中の音のキーを変える。
/// ページの見た目や広告には手を加えず、音をファイルに保存することもしない。
@MainActor
@Observable
final class YouTubePage: NSObject, Playback {
    private(set) var isOpen = false
    private(set) var isPlaying = false
    private(set) var videoID: String?
    private(set) var errorMessage: String?
    /// 音を変えられなかったときの案内か(「情報をコピー」を出す)
    private(set) var isSoundProblem = false

    var key = KeyChange(0) {
        didSet {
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

    var repeatMode = Repeat.off {
        didSet {
            sendRepeat()
            remember()
        }
    }

    @ObservationIgnored private let book: SongBook?
    /// 覚えておいた設定を当てている間は、覚え直さない
    @ObservationIgnored private var isApplying = false
    @ObservationIgnored private var title: String?
    @ObservationIgnored private var titleCheck: Task<Void, Never>?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private let keySender = LatestOnly()
    @ObservationIgnored private let speedSender = LatestOnly()

    init(book: SongBook? = nil) {
        self.book = book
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
        KeyShiftScript.install(in: config.userContentController) { [weak self] state in
            self?.received(state)
        }
        PageControlsScript.install(in: config.userContentController) { [weak self] isPlaying in
            self?.isPlaying = isPlaying
            // ページが読み直されても、選んだ速さとくり返しを保つ
            self?.sendSpeed()
            self?.sendRepeat()
        }
        // 動画の切り替えは、ページを読み直さずに行われることがある。場所と題名の変化を見て気づく。
        observations = [
            webView.observe(\.url) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    self?.show(videoID: view.url.flatMap(YouTubeLink.videoID(of:)))
                    self?.checkTitleSoon()
                }
            },
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.checkTitleSoon() } },
            Self.keepPageVisibleBehindPanel(webView.scrollView.layer),
        ]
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

    /// 貼られた文字から動画を見つけて開く
    func open(_ text: String) {
        guard let url = YouTubeLink.page(from: text) else {
            errorMessage = "YouTubeの動画のURLが見つかりませんでした。YouTubeの「共有」からコピーしたURLを貼ってください。"
            return
        }
        clearError()
        isOpen = true
        show(videoID: YouTubeLink.videoID(of: url))
        webView.load(URLRequest(url: url))
    }

    // MARK: - 曲ごとに覚える

    var songID: String? { videoID.map { "youtube:" + $0 } }

    /// 別の動画へ移ったら、その曲で覚えた設定(初めての曲なら元のまま)に変える
    func show(videoID: String?) {
        guard videoID != self.videoID else { return }
        self.videoID = videoID
        let saved = songID.flatMap { book?.song($0) }
        title = saved?.title
        isApplying = true
        apply(saved)
        isApplying = false
        remember()
    }

    /// いまの曲の設定をマイキー帳に残す
    private func remember() {
        guard !isApplying, !isSlidingKey, let videoID, let songID else { return }
        book?.remember(SavedSong(id: songID, title: title ?? "YouTubeの動画", source: .youTube(id: videoID),
                                 key: key, speed: speed, repeatMode: repeatMode, lastUsed: .now))
    }

    /// 場所と題名は別々に変わるので、両方が落ち着いてから題名を読む
    private func checkTitleSoon() {
        titleCheck?.cancel()
        titleCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.videoID != nil, let title = Self.songTitle(self.webView.title) else { return }
            self.title = title
            self.remember()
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

    func togglePlay() { control("toggle()") }
    func skip(_ seconds: TimeInterval) { control("skip(\(seconds))") }

    func now() async -> TimeInterval? {
        guard isOpen else { return nil }
        return try? await webView.callAsyncJavaScript("return globalThis.pageControls?.time ?? null",
                                                      contentWorld: PageControlsScript.world) as? TimeInterval
    }

    private func control(_ call: String) {
        guard isOpen else { return }
        webView.evaluateJavaScript("globalThis.pageControls?.\(call); null", in: nil, in: PageControlsScript.world)
    }

    private func sendSpeed() {
        speedSender.run { [weak self] in
            guard let self, self.isOpen else { return }
            _ = try? await self.webView.callAsyncJavaScript("globalThis.pageControls?.speed(\(self.speed.rate))",
                                                            contentWorld: PageControlsScript.world)
        }
    }

    private func sendRepeat() { control("repeat(\(repeatMode.script))") }

    private func sendKey() {
        if !isSlidingKey, isSoundProblem { clearError() }
        keySender.run { [weak self] in
            guard let self, self.isOpen else { return }
            let call = self.isSlidingKey ? "slide" : "set"
            _ = try? await self.webView.callAsyncJavaScript("globalThis.keyShift?.\(call)(\(self.key.semitones))",
                                                            contentWorld: KeyShiftScript.world)
        }
    }

    /// うまく動かないときに、原因を探すための情報。曲の名前や URL は入れない。
    func details() async -> String {
        let status = try? await webView.callAsyncJavaScript("return JSON.stringify(globalThis.keyShift?.status ?? null)",
                                                            contentWorld: KeyShiftScript.world) as? String
        let info = Bundle.main.infoDictionary ?? [:]
        return """
            キー変更 \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))
            iOS \(UIDevice.current.systemVersion)
            ページ \(webView.url?.host() ?? "なし")
            キー \(key.semitones)、速さ \(speed.label)
            \(status ?? "音の情報なし")
            """
    }

    private func clearError() {
        errorMessage = nil
        isSoundProblem = false
    }

    #if DEBUG
    fileprivate func showSample() {
        isOpen = true
        isPlaying = true
        isApplying = true  // 見本は、マイキー帳に残さない
        defer { isApplying = false }
        videoID = "AAAAAAAAAAA"
        speed = Speed(percent: 85)
        repeatMode = .part(from: 42, to: 65)
        key = KeyChange(-2)
        webView.loadHTMLString("""
            <meta name="viewport" content="width=device-width"><body style="margin:0;font:18px sans-serif">
            <div style="background:#888;aspect-ratio:16/9"></div><p style="padding:0 16px">見本のページ</p>
            """, baseURL: YouTubeLink.page(from: "https://youtu.be/AAAAAAAAAAA"))
    }
    #endif

    func pause() {
        guard isOpen else { return }
        webView.pauseAllMediaPlayback()
        isPlaying = false
    }

    private func received(_ state: KeyShiftScript.State) {
        switch state {
        case .ready: sendKey()  // ページが読み直されても、選んだキーを保つ
        case .active: clearError()
        case .failed:
            errorMessage = "この動画の音は変えられませんでした。原曲キーに戻すか、別の動画で試してください。"
            isSoundProblem = true
        }
    }
}

extension YouTubePage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame == false || YouTubeLink.isAllowed(url) { return .allow }
        // YouTube の外へのリンクは Safari に任せる
        if action.navigationType == .linkActivated, ["http", "https"].contains(url.scheme) {
            await UIApplication.shared.open(url)
        }
        return .cancel
    }

    /// 新しい窓で開こうとしたページは、同じ画面で開く
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if YouTubeLink.isAllowed(url) { webView.load(action.request) } else { UIApplication.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        // 読み込みの途中で別のページへ移っただけのときは、失敗として扱わない
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain", error.code == 102 { return }
        errorMessage = "ページを開けませんでした。インターネットにつながっているか確かめて、もう一度開いてください。"
    }

    /// ページが重すぎて落ちたとき
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

#if DEBUG
extension YouTubePage {
    /// 起動時に「-samplePage」が付いていたら、YouTube につながずに画面の並びだけを見せる
    func openSampleIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-samplePage") else { return }
        showSample()
    }
}
#endif
