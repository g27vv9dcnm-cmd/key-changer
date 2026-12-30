import Foundation

/// マイキー帳のことで、画面に出す知らせ
enum BookNotice: Equatable {
    /// 前の版の曲のうち、一部だけ移せた
    case movedSome(moved: Int, unread: Int)
    /// 前の版のデータを読めない
    case oldUnreadable
    /// 壊れていたので、控えに戻した
    case wentBack
    /// 壊れていて、控えも読めない
    case unreadable(hasOld: Bool)
    case notSaved
    /// いまだけ読めない(iPhone を起動した直後など)
    case notReadableYet
    /// 新しい版のアプリが書いたデータ
    case newer

    /// 知らせのボタン
    enum Choice: String {
        case close = "閉じる", retry = "もう一度", startEmpty = "空から始める", startFromOld = "前の版の曲から作り直す"
    }

    var message: String { "" }
    var choices: [Choice] { [] }
}
