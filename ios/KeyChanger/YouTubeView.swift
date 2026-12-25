import SwiftUI
import WebKit

struct YouTubeView: View {
    let page: YouTubePage
    @State private var text = ""
    @State private var isCopied = false
    @State private var panelHeight: CGFloat = 0
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("YouTubeのURLを貼る", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($isTyping)
                    .onSubmit(open)
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    Task { @MainActor in
                        text = pasted
                        open()
                    }
                }
                .labelStyle(.iconOnly)
                Button("開く", action: open)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(text.isEmpty)
            }
            .padding(.horizontal)
            if let message = page.errorMessage {
                VStack(spacing: 4) {
                    ErrorCard(message: message)
                    if page.isSoundProblem {
                        Button(isCopied ? "コピーしました" : "情報をコピー", action: copyDetails)
                            .frame(minHeight: 44)
                    }
                }
                .padding([.horizontal, .bottom])
            }
            if page.isOpen {
                pageAndPanel
            } else {
                Text("YouTubeの動画を開き、再生しながらキー(音の高さ)と速さを変えられます。音は保存しません。")
                    .foregroundStyle(Theme.muted)
                    .padding()
                Spacer()
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onChange(of: page.isSoundProblem) { isCopied = false }
    }

    /// 操作は、ページの上に半透明で重ねる。検索や一覧など、動画のないページでは出さない。
    private var pageAndPanel: some View {
        let height = page.songID == nil ? 0 : panelHeight, canOverlap = WebPage.canTellCovered
        return ZStack(alignment: .bottom) {
            WebPage(webView: page.webView, covered: canOverlap ? height : 0)
                .padding(.bottom, canOverlap ? 0 : height)
            if page.songID != nil {
                ControlPanel(playback: page, place: .overPage)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
            }
        }
    }

    /// 音を変えられなかったときに、原因を探すための情報をコピーする
    private func copyDetails() {
        Task {
            UIPasteboard.general.string = await page.details()
            isCopied = true
        }
    }

    private func open() {
        isTyping = false
        page.open(text)
    }
}

/// 実験: 覆われている高さを、端末の「安全な範囲」として伝える
final class CoveredWebView: WKWebView {
    var covered: CGFloat = 0 {
        didSet { if covered != oldValue { safeAreaInsetsDidChange(); setNeedsLayout() } }
    }
    override var safeAreaInsets: UIEdgeInsets {
        var insets = super.safeAreaInsets
        insets.bottom += covered
        return insets
    }
}

/// 実験: ページの部品の中身を書き出し、色の板を隠す
@MainActor
enum Probe {
    private static var timer: Timer?
    static func watch(_ view: WKWebView, way: String) {
        guard timer == nil else { return }
        timer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                var lines: [String] = []
                func look(_ part: UIView, _ depth: Int) {
                    let name = String(describing: type(of: part))
                    if way == "hide", name.contains("ColorExtension") { part.isHidden = true }
                    if depth < 5 {
                        lines.append(String(repeating: " ", count: depth) + "\(name) \(part.frame) hidden=\(part.isHidden) alpha=\(part.alpha) color=\(part.backgroundColor.map(String.init(describing:)) ?? "-")")
                        part.subviews.forEach { look($0, depth + 1) }
                    }
                }
                look(view, 0)
                if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
                    try? lines.joined(separator: "\n").write(toFile: "\(folder)/tree-\(way).txt", atomically: true, encoding: .utf8)
                }
            }
        }
    }
}

/// WKWebView(アプリの中にページを表示する Apple の部品)を SwiftUI の画面に置く
private struct WebPage: UIViewRepresentable {
    let webView: WKWebView
    /// 下の端のうち、操作が重なっている高さ。ページの終わりまで見え、下に固定された部品も隠れないようにする。
    let covered: CGFloat

    /// 重なっている高さをページに伝えられるか(iOS 26 から)。できないときは、重ねずに並べる。
    static var canTellCovered: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { return true }
        #endif
        return false
    }

    func makeUIView(context: Context) -> WKWebView { webView }

    func updateUIView(_ view: WKWebView, context: Context) {
        let way = UserDefaults.standard.string(forKey: "overlapWay") ?? "inset"
        view.scrollView.verticalScrollIndicatorInsets.bottom = covered
        if way == "safe" {
            (view as? CoveredWebView)?.covered = covered
        } else {
            view.scrollView.contentInset.bottom = covered
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                view.obscuredContentInsets.bottom = covered
                if way == "edge" { view.scrollView.bottomEdgeEffect.isHidden = true }
            }
            #endif
        }
        Probe.watch(view, way: way)
    }
}
