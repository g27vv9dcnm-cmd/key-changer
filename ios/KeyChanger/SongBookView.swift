import SwiftUI

/// マイキー帳: 設定を変えた曲の一覧。押すと、前の設定で開く。
struct SongBookView: View {
    let book: SongBook
    let open: (SavedSong) -> Void

    var body: some View {
        if book.songs.isEmpty {
            ContentUnavailableView("まだ曲がありません", systemImage: "music.note.list",
                                   description: Text("キー・速さ・リピートを変えた曲が、ここに自動で残ります。"))
        } else {
            List {
                Section {
                    ForEach(book.songs) { song in
                        Button { open(song) } label: { row(song) }
                    }
                    .onDelete { places in
                        for id in places.map({ book.songs[$0].id }) { book.remove(id) }
                    }
                } footer: {
                    Text("押すと、前の設定で開きます。左へなぞると消せます。この一覧は、このiPhoneの中だけに保存します。")
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ song: SavedSong) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(song.title)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            Text(song.summary)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }
}

extension SavedSong {
    /// 「YouTube・キー −3・速さ 85%・0:42〜1:05」の形
    var summary: String {
        var parts = ["キー \(key.label)", "速さ \(speed.label)"]
        switch source {
        case .youTube: parts.insert("YouTube", at: 0)
        case .file: parts.insert("ファイル", at: 0)
        case .page(let url): parts.insert(url.host() ?? "ページ", at: 0)
        }
        switch repeatMode {
        case .off: break
        case .song: parts.append("1曲リピート")
        case .part(let from, let to): parts.append("\(from.clock)〜\(to.clock)")
        }
        return parts.joined(separator: "・")
    }
}
