import UIKit

extension PlaybackManager {
    /// アプリで使う形。鳴っている間は、画面が自動で暗くならないようにする
    convenience init(player: SongPlayer, page: BrowserPage) {
        self.init(file: player, page: page) { UIApplication.shared.isIdleTimerDisabled = $0 }
    }
}
