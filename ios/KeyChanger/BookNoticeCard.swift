import SwiftUI

/// マイキー帳のことを知らせる文とボタン
struct BookNoticeCard: View {
    let notice: BookNotice
    let choose: (BookNotice.Choice) -> Void

    var body: some View {
        VStack(spacing: 4) {
            ErrorCard(message: notice.message)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { buttons }
                VStack(spacing: 4) { buttons }
            }
        }
    }

    private var buttons: some View {
        ForEach(notice.choices, id: \.self) { choice in
            Button { choose(choice) } label: {
                // 高さを決めておかないと、低い画面では 44 まで縮み、大きな文字がボタンからはみ出す
                WholeText(choice.rawValue).frame(minHeight: 44).fixedSize(horizontal: false, vertical: true).contentShape(.rect)
            }
        }
    }
}
