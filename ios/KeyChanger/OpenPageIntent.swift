import AppIntents
import Observation

/// iPhone の「ショートカット」アプリから使える、「キー変更で開く」。
/// ショートカットを 1 つ作っておくと、YouTube などの「共有」から、このアプリでページを開ける。
struct OpenPageIntent: AppIntent {
    static let title: LocalizedStringResource = "キー変更で開く"
    static let description = IntentDescription("YouTubeなどのページを、キー変更のアプリの中で開きます。")
    static let openAppWhenRun = true

    @Parameter(title: "ページのURL")
    var address: String

    static var parameterSummary: some ParameterSummary { Summary("\(\.$address)をキー変更で開く") }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let url = Address.link(in: address) else { throw OpenPageError.noLink }
        Inbox.shared.url = url
        return .result()
    }
}

enum OpenPageError: Error, CustomLocalizedStringResourceConvertible {
    case noLink

    var localizedStringResource: LocalizedStringResource { "URLが見つかりませんでした。YouTubeなどの「共有」から使ってください。" }
}

/// アプリの外から届いた、これから開くページ。画面(ContentView)が見つけて開く
@MainActor
@Observable
final class Inbox {
    static let shared = Inbox()
    var url: URL?

    /// 受け取って、空に戻す
    func take() -> URL? {
        defer { url = nil }
        return url
    }
}
