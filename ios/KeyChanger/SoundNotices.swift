import AVFoundation
import UIKit

/// 電話・イヤホンなど、音の出口についての iPhone の知らせを受け取り、再生の管理役に伝える。自分では何も決めない
@MainActor
final class SoundNotices {
    private var observers: [NSObjectProtocol] = []

    init(player: SongPlayer, manager: PlaybackManager) {
        // 電話などで音が止められた。ページの音のときは、ブラウザの部品が自分で止めるので、知らせは来ない
        listen(AVAudioSession.interruptionNotification) { [weak player, weak manager] note in
            guard let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) else { return }
            if type == .ended { manager?.interruptionEnded() } else if player?.isUsingOutput == true { manager?.interruptionBegan() }
        }
        // イヤホンが外れた
        listen(AVAudioSession.routeChangeNotification) { [weak manager] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            if reason == .oldDeviceUnavailable { Task { await manager?.outputChanged(lostDevice: true) } }
        }
        // 音の出口が変わり、ファイルを鳴らす部品が自動で止まった(イヤホンをつないだときなど)
        listen(.AVAudioEngineConfigurationChange, from: player.engine) { [weak player, weak manager] _ in
            player?.outputHasChanged()
            Task { await manager?.outputChanged(lostDevice: false) }
        }
    }

    private func listen(_ name: Notification.Name, from object: AnyObject? = nil, _ work: @escaping @MainActor (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { note in
            MainActor.assumeIsolated { work(note) }
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}

extension PlaybackManager {
    /// アプリで使う形。本物のファイルとページに、iPhone からの知らせをつなぐ
    convenience init(player: SongPlayer, page: BrowserPage) {
        // 鳴っている間は、画面が自動で暗くならないようにする
        self.init(file: player, page: page) { UIApplication.shared.isIdleTimerDisabled = $0 }
        player.mayPlayNext = { [weak self] in await self?.mayPlayNext() ?? false }
        page.whenPressed = { [weak self, weak page] in
            if let self, let page { Task { await self.play(page) } }
        }
        notices = SoundNotices(player: player, manager: self)
    }
}
