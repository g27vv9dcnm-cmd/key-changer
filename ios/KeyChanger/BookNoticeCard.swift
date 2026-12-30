import SwiftUI

/// マイキー帳のことを知らせる文とボタン
struct BookNoticeCard: View {
    let notice: BookNotice
    let choose: (BookNotice.Choice) -> Void

    var body: some View { WholeText(notice.message) }
}
