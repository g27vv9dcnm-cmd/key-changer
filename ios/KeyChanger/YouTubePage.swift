import Observation
import UIKit
import WebKit

/// アプリの中で YouTube のページを開き、再生中の音のキーを変える。
/// ページの見た目や広告には手を加えず、音をファイルに保存することもしない。
@MainActor
@Observable
final class YouTubePage: NSObject {
    private(set) var isOpen = false
    var errorMessage: String?

    var key = KeyChange(0) {
        didSet { sendKey() }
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
        return webView
    }()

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
        guard isOpen else { return }
        webView.pauseAllMediaPlayback()
    }

    private func sendKey() {
        guard isOpen else { return }
        webView.evaluateJavaScript("globalThis.keyShift?.set(\(key.semitones))", in: nil, in: KeyShiftScript.world)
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
