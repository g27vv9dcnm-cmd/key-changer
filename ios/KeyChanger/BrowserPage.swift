import AVFoundation
import Observation
import UIKit
import WebKit

/// アプリの中で YouTube を開き、再生中の動画の音のキーを変える。再生と停止は、YouTube のボタンに任せる。
/// ページの見た目や広告には手を加えず、音をファイルに保存することもしない。
@MainActor
@Observable
final class BrowserPage: NSObject {
    /// いま開いているページ。読み込み中は、これから表示するページ
    private(set) var url: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// いま開いている YouTube の動画の番号。動画のページでなければ nil
    private(set) var videoID: String?
    /// ページを表示する部品(webView)を、もう作ったか
    private(set) var isReady = false

    /// 画面に出す案内。ページを開けなかったわけか、キーを変えられないわけ
    var notice: String? { pageProblem ?? soundProblem?.reason }
    /// 音を変えられないときの案内か(「情報をコピー」を出す)
    var isSoundNotice: Bool { pageProblem == nil && soundProblem != nil }
    private var pageProblem: String?
    /// キーを変えようとしたが、だめだったわけ。key-engine.js が知らせる
    private var failure: PageScript.Sound?
    /// 原曲のままなら、変えられなくても困らないので、何も言わない
    private var soundProblem: PageScript.Sound? { key == KeyChange(0) ? nil : state.cannot ?? failure }

    private var state = PageScript.State(isPlaying: false, cannot: nil) {
        didSet {
            // 元の音を消して鳴らすと、iPhone は「音のない動画」とみなして、再生中でも画面を暗くする。鳴っている間は、暗くしない
            if isPlaying != UIApplication.shared.isIdleTimerDisabled { UIApplication.shared.isIdleTimerDisabled = isPlaying }
        }
    }
    var isPlaying: Bool { state.isPlaying && !isAway }

    var key = KeyChange(0) {
        didSet {
            if !isSlidingKey { failure = nil }  // だめだったときは、選び直したキーでもう一度試す
            sendKey()
        }
    }
    /// キーのスライダーに指が触れているか
    private(set) var isSlidingKey = false

    @ObservationIgnored private let keySender = LatestOnly()
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var outputObserver: (any NSObjectProtocol)?
    /// 次のページへ移り始めたか
    @ObservationIgnored private var isLeaving = false
    /// ほかのアプリへ移っているか
    private var isAway = false

    /// ページを表示する部品。アプリの窓ができてから、初めて作る。
    /// 窓ができる前に作ると、ページに最初に触れたときに iOS の中で落ちる。
    @ObservationIgnored private(set) lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // キーのボタンはページの外にあるので、ページに触れていなくても音を鳴らせるようにする
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        PageScript.install(in: config.userContentController) { [weak self] in self?.received($0) } onState: { [weak self] in self?.received($0) }
        // 動画の切り替えは、ページを読み直さずに行われることがある。場所の変化を見て気づく。
        observations = [
            webView.observe(\.url) { [weak self] view, _ in MainActor.assumeIsolated { self?.addressChanged(to: view.url) } },
            webView.observe(\.canGoBack) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoBack = view.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoForward = view.canGoForward } },
            Self.keepPageVisibleBehindPanel(webView.scrollView.layer),
        ]
        stopWhenEarphonesAreUnplugged()
        isReady = true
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

    // MARK: - ページを開く

    /// アプリの窓ができたとき。初めてなら、YouTube を開く
    func start() {
        guard !isReady else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-samplePage") { return showSample() }
        #endif
        open(YouTubeLink.home)
    }

    func open(_ url: URL) {
        pageProblem = nil
        go(to: URLRequest(url: url))
        self.url = url
    }

    private func go(to request: URLRequest) {
        isLeaving = true
        webView.load(request)
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reload() {
        pageProblem = nil
        if webView.url == nil, let url { go(to: URLRequest(url: url)) } else { webView.reload() }
    }

    /// 場所が変わった。ページを読み込んでいる途中なら、表示されるまで(entered)、動画は替えない。開けないこともあるため
    private func addressChanged(to url: URL?) {
        self.url = url ?? self.url  // 開けなかったときも、もう一度開けるように残しておく
        if !(isLeaving && webView.isLoading) { moved(to: url) }
    }

    /// 動画の番号が変われば、別の動画。キーは原曲に戻す
    private func moved(to url: URL?) {
        let next = url.flatMap(YouTubeLink.videoID(of:))
        guard next != videoID else { return }
        videoID = next
        returnToOriginal()
    }

    /// 新しいページに入った。前のページは、もう残っていない
    private func entered() {
        isLeaving = false
        pageProblem = nil
        failure = nil
        state = PageScript.State(isPlaying: false, cannot: nil)
        url = webView.url ?? url
        moved(to: url)
    }

    /// 次のページを開けなかった。いまのページは、そのまま残っている
    private func couldNotOpen() {
        isLeaving = false
        url = webView.url ?? url
        pageProblem = "ページを開けませんでした。URLが合っているかと、インターネットにつながっているかを確かめて、もう一度開いてください。"
    }

    // MARK: - キーを選ぶ

    func returnToOriginal() { key = KeyChange(0) }

    /// 次の半音(direction は +1 か -1)
    func stepKey(_ direction: Double) { key = key.nextSemitone(direction) }

    /// 細かく合わせる。半音の 0.1 ずつ
    func fineTune(_ direction: Double) { key = key.fineTuned(direction) }

    /// キーのつまみに、指が触れたか離れたか。触れたら、いまの高さのまま用意を始める。離したら、画面に出ている高さで止める
    func slide(_ isTouching: Bool) {
        isSlidingKey = isTouching
        key = isTouching ? key : key.rounded
    }

    private func sendKey() {
        guard isReady else { return }
        keySender.run { [weak self] in
            guard let self else { return }
            _ = try? await self.run(PageScript.setKey(self.key, isSliding: self.isSlidingKey))
        }
    }

    private func run(_ script: String) async throws -> Any? {
        try await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
    }

    // MARK: - ページからの知らせ

    private func received(_ sound: PageScript.Sound) {
        switch sound {
        case .ready: sendKey()  // ページが読み直されても、選んだキーを保つ
        case .active: failure = nil
        case .failed, .protected, .stream, .live, .file: failure = sound
        }
    }

    private func received(_ state: PageScript.State) {
        self.state = state
        if isAway, state.isPlaying { stop() }
    }

    // MARK: - 止める

    func stop() {
        guard isReady else { return }
        webView.evaluateJavaScript(PageScript.stop + "; null", in: nil, in: .page)
        webView.pauseAllMediaPlayback()
    }

    /// ほかのアプリへ移ったら止め、移っている間は、ページが鳴れないように封じる
    func appWentToBackground() { block(true) }

    /// 戻ってきたら、封じるのをやめる。再生は、本人がページのボタンを押すまで始めない
    func appCameBack() { block(false) }

    private func block(_ isBlocked: Bool) {
        guard isReady, isBlocked != isAway else { return }
        isAway = isBlocked
        stop()  // やめるときも止める。封じている間にページが再生を頼むと、iPhone は覚えていて、やめたとたんに鳴らすため
        webView.setAllMediaPlaybackSuspended(isBlocked)
    }

    /// イヤホンが外れたら、まわりに音が漏れないように止める。電話が来たときは、ページを表示する部品が自分で止める
    private func stopWhenEarphonesAreUnplugged() {
        outputObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                                object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            if reason == .oldDeviceUnavailable { MainActor.assumeIsolated { self?.stop() } }
        }
    }

    // MARK: - うまく動かないとき

    /// 原因を探すための情報。曲の名前や、ページの場所は入れない。
    func details() async -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let sound = try? await run("return JSON.stringify(globalThis.keyShift?.status ?? null)") as? String
        let log = try? await run("return globalThis.keyShift?.log(40) ?? []") as? [String]
        return """
            キー変更 \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))
            iOS \(UIDevice.current.systemVersion)
            ページ \(webView.url?.host() ?? "なし")
            キー \(key.semitones)
            \(sound ?? "音の情報なし")
            起きたこと(ページを開いてからの秒数)
            \((log ?? []).joined(separator: "\n"))
            """
    }

    #if DEBUG
    /// 起動時に「-samplePage」が付いていたら、どこにもつながずに、画面の並びだけを見せる
    private func showSample() {
        let address = YouTubeLink.page(from: "https://youtu.be/AAAAAAAAAAA")
        webView.loadHTMLString("""
            <meta name="viewport" content="width=device-width"><body style="margin:0;font:18px sans-serif">
            <div style="background:#888;aspect-ratio:16/9"></div><p style="padding:0 16px">見本のページ</p>
            """, baseURL: address)
        url = address
        moved(to: address)
        key = KeyChange(-2)
    }
    #endif
}

private extension PageScript.Sound {
    /// キーを変えられない理由
    var reason: String? {
        switch self {
        case .ready, .active: nil
        case .failed: "この音のキーは変えられませんでした。キーをもう一度選ぶか、別の動画で試してください。"
        case .protected: "コピー防止が付いた音なので、キーを変えられません。"
        case .stream: "通話などの音は、キーを変えられません。"
        case .live: "生放送の音は、キーを変えられません。終わったあとの録画なら、変えられることがあります。"
        case .file: "この届き方の音は、この版ではまだ、キーを変えられません。"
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
        if response.isForMainFrame { pageProblem = "このファイルは、アプリの中では開けません。" }
        return .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLeaving = true }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { entered() }

    /// 新しい窓で開こうとしたページは、同じ画面で開く
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let scheme = action.request.url?.scheme?.lowercased(), ["http", "https"].contains(scheme) { go(to: action.request) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if Self.isInTheWay(error) { url = webView.url ?? url } else { couldNotOpen() }
    }

    /// 表示したあとで、残りを読み込めなかったとき。前のページは、もう残っていない
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if !Self.isInTheWay(error) { pageProblem = "ページを最後まで読み込めませんでした。もう一度開いてください。" }
    }

    /// 読み込みの途中で、別のページへ移ったか、やめただけか。失敗として扱わない
    private static func isInTheWay(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" && error.code == 102
    }

    /// ページが重すぎて落ちたとき
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        state = PageScript.State(isPlaying: false, cannot: nil)
        webView.reload()
    }

    /// カメラとマイクは、ページに使わせない
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
}
