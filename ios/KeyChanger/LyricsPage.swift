import SafariServices
import UIKit

/// 歌詞を探すページを、アプリの上に重ねて開く。
/// ページは Safari の部品が受け持ち、中身はアプリから見えない。歌詞を取り出したり、保存したりはしない。
@MainActor
enum LyricsPage {
    static func open(for title: String) {
        guard let url = Address.lyrics(for: title), let top = UIViewController.top, !(top is SFSafariViewController) else { return }
        let safari = SFSafariViewController(url: url)
        safari.dismissButtonStyle = .close
        // 後ろのページを画面から外さずに、上へ重ねる。外すと、鳴っている動画が止まることがある
        safari.modalPresentationStyle = .overFullScreen
        top.present(safari, animated: true)
    }

    /// 開いた歌詞のサイトが残した記録(クッキーなど)を消す
    static func clearData() {
        SFSafariViewController.DataStore.default.clearWebsiteData(completionHandler: nil)
    }
}

private extension UIViewController {
    /// いま、いちばん手前に出ている画面
    static var top: UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        var top = windows.first?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
