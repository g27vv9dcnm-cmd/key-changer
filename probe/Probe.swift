import SwiftUI
import WebKit

/// 実験用。サイトを順に開き、ページから届いた結果を文字で出す。
@main
struct ProbeApp: App {
    var body: some Scene { WindowGroup { Page() } }
}

private struct Page: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let script = (try? String(contentsOf: Bundle.main.url(forResource: "strict", withExtension: "js")!, encoding: .utf8)) ?? ""
        for (name, world) in [("ページと同じ場所", WKContentWorld.page), ("切り離した場所", .world(name: "app"))] {
            config.userContentController.addUserScript(WKUserScript(source: "{ const PLACE = '\(name)';\n\(script)\n}", injectionTime: .atDocumentEnd,
                                                                    forMainFrameOnly: true, in: world))
            config.userContentController.add(context.coordinator, contentWorld: world, name: "probe")
        }
        config.setURLSchemeHandler(Fetcher(), forURLScheme: "kc")
        config.userContentController.addScriptMessageHandler(Loader(), contentWorld: .page, name: "load")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        context.coordinator.view = view
        view.load(URLRequest(url: URL(string: "https://page.test/probe.html")!))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var view: WKWebView?
        private var strictResults = 0

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let text = message.body as? String ?? "?"
            say("PROBE \(text)")
            if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let next = object["next"] as? String {
                view?.load(URLRequest(url: URL(string: "https://page.test" + next)!))
            }
            if text.contains("厳しいページ") {
                strictResults += 1
                if strictResults == 2 { say("PROBE END"); exit(0) }
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            say("PROBE 開けない: \(error)")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { say("PROBE ページが落ちた") }

        private func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
    }
}

/// 許可のない場所のファイルを、アプリが取りに行き、文字(base64)にしてページへ返す
private final class Loader: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let url = (message.body as? String).flatMap(URL.init(string:)) else { return (nil, "bad url") }
        do { return (try await URLSession.shared.data(from: url).0.base64EncodedString(), nil) } catch { return (nil, "\(error)") }
    }
}

/// ページに許可のない場所のファイルを、アプリが代わりに取りに行き、「加工してよい」と書き足してページへ渡す
private final class Fetcher: NSObject, WKURLSchemeHandler {
    private var running: [ObjectIdentifier: URLSessionDataTask] = [:]

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url,
              let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
              let target = URL(string: text) else { return task.didFailWithError(URLError(.badURL)) }
        var request = URLRequest(url: target)
        if let range = task.request.value(forHTTPHeaderField: "Range") { request.setValue(range, forHTTPHeaderField: "Range") }
        FileHandle.standardError.write(Data("PROBE kc \(target.path) \(task.request.value(forHTTPHeaderField: "Range") ?? "-")\n".utf8))
        let id = ObjectIdentifier(task)
        let work = URLSession.shared.dataTask(with: request) { data, response, error in
            DispatchQueue.main.async {
                guard self.running.removeValue(forKey: id) != nil else { return }
                guard let data, let http = response as? HTTPURLResponse else { return task.didFailWithError(error ?? URLError(.unknown)) }
                var headers = http.allHeaderFields as? [String: String] ?? [:]
                headers["Access-Control-Allow-Origin"] = "*"
                task.didReceive(HTTPURLResponse(url: url, statusCode: http.statusCode, httpVersion: "HTTP/1.1", headerFields: headers)!)
                task.didReceive(data)
                task.didFinish()
            }
        }
        running[id] = work
        work.resume()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}
