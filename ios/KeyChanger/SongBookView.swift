import SwiftUI

/// マイキー帳: 設定を変えた曲・お気に入り・聴いた曲の一覧。押すと、前の設定で開く。
struct SongBookView: View {
    enum Kind: String, CaseIterable {
        case all = "すべて", favorite = "お気に入り", history = "履歴"
    }

    let book: SongBook
    let history: History
    @Binding var kind: Kind
    let open: (SavedSong) -> Void
    @State private var isAskingToClear = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("一覧", selection: $kind) {
                ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)
            if rows.isEmpty { emptyNote } else { list }
        }
        .confirmationDialog("履歴を全部消しますか?", isPresented: $isAskingToClear, titleVisibility: .visible) {
            Button("消す", role: .destructive) { history.removeAll() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("聴いた曲の記録を、すべて消します。マイキー帳の曲とお気に入りは消えません。")
        }
    }

    private struct Row: Identifiable {
        let song: SavedSong, detail: String
        var id: String { song.id }
    }

    private var rows: [Row] {
        switch kind {
        case .all: book.songs.map { Row(song: $0, detail: $0.summary) }
        case .favorite: book.favorites.map { Row(song: $0, detail: $0.summary) }
        case .history: history.songs.map { heard in
            let song = SavedSong(id: heard.id, title: heard.title, source: heard.source, lastUsed: heard.heardAt)
            return Row(song: song, detail: "\(song.place)・\(heard.time)")
        }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    ForEach(rows) { row in
                        HStack(spacing: 8) {
                            Button { open(row.song) } label: { label(row) }
                            FavoriteButton(book: book, song: row.song)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { places in
                        for id in places.map({ rows[$0].id }) { remove(id) }
                    }
                } footer: {
                    Text(guide)
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            if kind == .history {
                Button("履歴を全部消す", role: .destructive) { isAskingToClear = true }
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
        }
    }

    private func label(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.song.title)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            Text(row.detail)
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
        case .history: history.remove(id)
        }
    }

    private var guide: String {
        switch kind {
        case .all: "押すと、前の設定で開きます。左へなぞると消せます。この一覧は、このiPhoneの中だけに保存します。"
        case .favorite: "押すと、前の設定で開きます。左へなぞると、お気に入りから外れます。設定は「すべて」に残ります。"
        case .history: "音が鳴った曲を、新しい順に\(History.limit)曲まで残します。左へなぞると消せます。履歴は、このiPhoneの中だけに保存します。"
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
        case .history:
            ContentUnavailableView("聴いた曲はまだありません", systemImage: "clock",
                                   description: Text("音が鳴った曲が、ここに自動で残ります。"))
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

extension HeardSong {
    /// 「12月26日 12:05」の形
    var time: String {
        heardAt.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "ja_JP")))
    }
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
