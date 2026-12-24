import Observation
import UIKit
import WebKit

/// アプリの中で YouTube のページを開き、再生中の音のキーを変える。
/// ページの見た目や広告には手を加えず、音も保存しない。
@MainActor
@Observable
final class YouTubePage: NSObject {
    private(set) var isOpen = false
    var errorMessage: String?

    var key = KeyChange(0) {
        didSet { sendKey() }
    }

    @ObservationIgnored let webView: WKWebView
    /// ページ側のプログラムと混ざらないよう、アプリのプログラムは別の部屋で動かす
    @ObservationIgnored private let world = WKContentWorld.world(name: "KeyShift")

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        KeyShiftScript.install(in: config.userContentController, world: world) { [weak self] state in
            self?.received(state)
        }
    }

    /// 貼られた文字から動画を見つけて開く
    func open(_ text: String) {
        guard let url = YouTubeLink.page(from: text) else {
            errorMessage = "YouTubeの動画のURLが見つかりませんでした。YouTubeの「共有」からコピーしたURLを貼ってください。"
            return
        }
        errorMessage = nil
        isOpen = true
        key = KeyChange(0)
        webView.load(URLRequest(url: url))
    }

    #if DEBUG
    fileprivate func showSample() {
        isOpen = true
        key = KeyChange(-2)
        webView.loadHTMLString("""
            <meta name="viewport" content="width=device-width"><body style="margin:0;font:18px sans-serif">
            <div style="background:#888;aspect-ratio:16/9"></div><p style="padding:0 16px">見本のページ</p>
            """, baseURL: nil)
    }
    #endif

    func pause() {
        webView.pauseAllMediaPlayback()
    }

    private func sendKey() {
        guard isOpen else { return }
        webView.evaluateJavaScript("globalThis.keyShift?.set(\(key.semitones))", in: nil, in: world)
    }

    private func received(_ state: KeyShiftScript.State) {
        switch state {
        case .ready: sendKey()  // ページが読み直されても、選んだキーを保つ
        case .active: errorMessage = nil
        case .failed: errorMessage = "この動画の音は変えられませんでした。原曲キーに戻すか、別の動画で試してください。"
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
