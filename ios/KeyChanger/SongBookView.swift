import SwiftUI

/// マイキー帳: 設定を変えた曲と、お気に入りの一覧。押すと、前の設定で開く。
struct SongBookView: View {
    enum Kind: String, CaseIterable {
        case all = "すべて", favorite = "お気に入り"
    }

    let book: SongBook
    @Binding var kind: Kind
    let open: (SavedSong) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Picker("一覧", selection: $kind) {
                ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)
            if songs.isEmpty { emptyNote } else { list }
        }
    }

    private var songs: [SavedSong] { kind == .all ? book.songs : book.favorites }

    private var list: some View {
        List {
            Section {
                ForEach(songs) { song in
                    HStack(spacing: 8) {
                        Button { open(song) } label: { label(song) }
                        FavoriteButton(book: book, song: song)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { places in
                    for id in places.map({ songs[$0].id }) { remove(id) }
                }
            } footer: {
                Text(guide)
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
    }

    private func label(_ song: SavedSong) -> some View {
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

    private func remove(_ id: String) {
        switch kind {
        case .all: book.remove(id)
        case .favorite: if let song = book.song(id) { book.setFavorite(false, for: song) }
        }
    }

    private var guide: String {
        switch kind {
        case .all: "押すと、前の設定で開きます。左へなぞると消せます。この一覧は、このiPhoneの中だけに保存します。"
        case .favorite: "押すと、前の設定で開きます。左へなぞると、お気に入りから外れます。設定は「すべて」に残ります。"
        }
    }

    @ViewBuilder private var emptyNote: some View {
        switch kind {
        case .all:
            ContentUnavailableView("まだ曲がありません", systemImage: "music.note.list",
                                   description: Text("キー・速さ・リピートを変えた曲が、ここに自動で残ります。"))
        case .favorite:
            ContentUnavailableView("お気に入りはまだありません", systemImage: "star",
                                   description: Text("星のボタンか、ページのメニューの「お気に入りに入れる」を押した曲が、ここに並びます。"))
        }
    }
}

/// お気に入りに入れたり、外したりする星
struct FavoriteButton: View {
    let book: SongBook
    let song: SavedSong

    var body: some View {
        let isFavorite = book.isFavorite(song.id)
        Button { book.setFavorite(!isFavorite, for: song) } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.title3)
                .foregroundStyle(isFavorite ? Theme.accent : Theme.muted)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(FavoriteButton.name(isFavorite))
        .accessibilityHint(song.title)
    }

    static func name(_ isFavorite: Bool) -> String { isFavorite ? "お気に入りから外す" : "お気に入りに入れる" }
}

extension SavedSong {
    /// どこの曲か
    var place: String {
        switch source {
        case .youTube: "YouTube"
        case .file: "ファイル"
        case .page(let url): url.host() ?? "ページ"
        }
    }

    /// 「YouTube・キー −3・速さ 85%・0:42〜1:05」の形
    var summary: String {
        var parts = [place, "キー \(key.label)", "速さ \(speed.label)"]
        switch repeatMode {
        case .off: break
        case .song: parts.append("1曲リピート")
        case .part(let from, let to): parts.append("\(from.clock)〜\(to.clock)")
        }
        return parts.joined(separator: "・")
    }
}
