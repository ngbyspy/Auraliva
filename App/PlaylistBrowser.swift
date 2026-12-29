import SwiftUI
import FrontAMCore

struct PlaylistHome: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerStore
    var imports: ImportCommands
    var onRename: (Playlist) -> Void
    var onCreate: () -> Void
    var onAddSongs: (Playlist) -> Void
    var onAddToPlaylist: ([Track]) -> Void
    @AppStorage("playlistLayout") private var layoutRaw = PlaylistLayout.grid.rawValue
    @State private var coverTarget: Playlist?
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var layout: PlaylistLayout { PlaylistLayout(rawValue: layoutRaw) ?? .grid }
    private var matchingPlaylists: [Playlist] {
        let search = LibrarySearchQuery(query)
        return library.displayedPlaylists.filter { $0.matchesSearch(search) }
    }

    var body: some View {
        Group {
            if matchingPlaylists.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if layout == .grid {
                grid
            } else {
                list
            }
        }
        .modifier(LibrarySearchBar(query: $query, prompt: "搜索歌单", page: .index))
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.28), value: layout)
        .safeAreaInset(edge: .top) {
            if library.importing {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: library.progress)
                    Text(library.progressText).font(.caption).foregroundStyle(.secondary)
                    Button("取消") { library.cancelScan() }.font(.caption)
                }.padding(.horizontal, 22)
            }
        }
        .softTopScrollEdge()
        .sheet(item: $coverTarget) { PlaylistArtworkEditor(library: library, playlist: $0) }
        .navigationTitle("歌单")
        .navigationBarTitleDisplayMode(.large)
        .trailingGlass {
            Button {
                layoutRaw = layout.toggled.rawValue
            } label: {
                Image(systemName: layout == .grid ? "list.bullet" : "square.grid.2x2")
            }
            .accessibilityLabel(layout == .grid ? appText("切换为列表") : appText("切换为网格"))
            .modifier(ToolbarChrome())
        } more: {
            SectionsMenu(sections: [
                MenuGroup(id: "create", entries: [
                    MenuAction(id: "new", title: appText("新建歌单"), symbol: "music.note.list", action: onCreate)
                ]),
                importMenuGroup(imports)
            ]) {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("更多")
            .modifier(ToolbarChrome())
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 16)], spacing: 22) {
                ForEach(matchingPlaylists) { playlist in
                    let preview = library.playlistPreview(for: playlist)
                    let count = songCount(preview.count)
                    DetailZoomLink(route: .playlist(playlist.id), grid: .playlists) {
                        PlaylistCover(playlist: playlist, library: library, members: preview.tiles)
                    } label: { artwork in
                        VStack(alignment: .leading, spacing: 8) {
                            artwork
                            Text(playlist.name).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                            Text(count).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier(playlist.isFavoriteSongs ? "playlist-favorite-songs" : "playlist-\(playlist.name)")
                    .modifier(ActionsContext(
                        sections: playlistGroups(playlist),
                        preview: MediaPreview(title: playlist.name, subtitle: count, artwork: preview.cover, root: library.root, isFavoriteSongs: playlist.isFavoriteSongs)
                    ))
                }
            }
            .padding(22)
        }
        .background(Color(uiColor: .systemBackground))
    }

    private var list: some View {
        List {
            ForEach(matchingPlaylists) { playlist in
                let preview = library.playlistPreview(for: playlist)
                let count = songCount(preview.count)
                let groups = playlistGroups(playlist)
                HStack(spacing: 0) {
                    DetailZoomLink(route: .playlist(playlist.id), grid: .playlists) {
                        PlaylistCover(playlist: playlist, library: library, members: preview.tiles)
                            .frame(width: 56, height: 56)
                    } label: { artwork in
                        HStack(spacing: 12) {
                            artwork
                            VStack(alignment: .leading, spacing: 4) {
                                Text(playlist.name).lineLimit(1).foregroundStyle(.primary)
                                Text(count).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                        }
                        .padding(.vertical, 8)
                        .padding(.leading, RowMetrics.leadingInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityIdentifier(playlist.isFavoriteSongs ? "playlist-favorite-songs" : "playlist-\(playlist.name)")
                    SectionsMenu(sections: groups) { EllipsisLabel() }
                        .buttonStyle(.borderless)
                        .tint(.primary)
                        .accessibilityLabel("更多操作")
                }
                .swipeActions(allowsFullSwipe: false) {
                    if !playlist.isFavoriteSongs {
                        Button("重命名") { onRename(playlist) }.tint(MusicTheme.accent)
                        Button("删除歌单", role: .destructive) { library.removePlaylist(playlist) }
                    }
                }
                .modifier(ActionsContext(
                    sections: groups,
                    preview: MediaPreview(title: playlist.name, subtitle: count, artwork: preview.cover, root: library.root, isFavoriteSongs: playlist.isFavoriteSongs)
                ))
                .alignmentGuide(.listRowSeparatorLeading) { dimensions in dimensions[.leading] + RowMetrics.leadingInset + 56 + 12 }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
    }

    private func playlistGroups(_ playlist: Playlist) -> [MenuGroup] {
        func tracks() -> [Track] { library.tracks(for: playlist.trackIDs) }
        let addSongs = MenuAction(id: "add-songs", title: appText("添加歌曲"), symbol: "plus") { onAddSongs(playlist) }
        if playlist.isFavoriteSongs && playlist.trackIDs.isEmpty {
            return [MenuGroup(id: "edit", entries: [addSongs])]
        }
        var edit = [
            MenuAction(id: "add-playlist", title: appText("添加到歌单"), symbol: "text.badge.plus") { onAddToPlaylist(tracks()) },
            addSongs
        ]
        if !playlist.isFavoriteSongs {
            edit.append(MenuAction(id: "rename", title: appText("重命名"), symbol: "pencil") { onRename(playlist) })
            edit.append(MenuAction(id: "cover", title: appText("修改封面"), symbol: "photo") { coverTarget = playlist })
        }
        var groups = [
            MenuGroup(id: "play", entries: [
                MenuAction(id: "play", title: appText("播放"), symbol: "play.fill") { player.play(tracks(), shuffled: false) },
                MenuAction(id: "shuffle", title: appText("随机播放"), symbol: "shuffle") { player.play(tracks(), shuffled: true) }
            ]),
            MenuGroup(id: "queue", entries: [
                MenuAction(id: "next", title: appText("下一首播放"), symbol: "text.insert") { player.enqueue(tracks(), next: true) },
                MenuAction(id: "later", title: appText("稍后播放"), symbol: "text.append") { player.enqueue(tracks(), next: false) }
            ]),
            MenuGroup(id: "edit", entries: edit)
        ]
        if !playlist.isFavoriteSongs {
            groups.append(MenuGroup(id: "delete", entries: [
                MenuAction(id: "delete", title: appText("删除歌单"), symbol: "trash", role: .destructive) { library.removePlaylist(playlist) }
            ]))
        }
        return groups
    }

}

private enum PlaylistLayout: String {
    case grid, list
    var toggled: Self { self == .grid ? .list : .grid }
}

struct PlaylistCover: View {
    let playlist: Playlist
    @ObservedObject var library: LibraryStore
    let members: [Track]

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { artwork.clipped() }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
            .compositingGroup()
            .accessibilityHidden(true)
    }

    @ViewBuilder private var artwork: some View {
        if playlist.isFavoriteSongs {
            FrontAMCore.ArtworkView(artwork: .favorites, cornerRadius: 0, showsBorder: false)
        } else if let name = playlist.customArtworkFilename {
            GeometryReader { geo in
                FileArtwork(
                    url: library.root.appendingPathComponent(name),
                    pointSize: geo.size.width,
                    placeholder: .neutral,
                    shaped: false
                )
            }
        } else {
            automaticArtwork
        }
    }

    @ViewBuilder private var automaticArtwork: some View {
        let choice = Self.choice(for: playlist, members: members, in: library)
        GeometryReader { geo in
            if choice.single {
                ArtworkView(track: choice.tracks.compactMap { $0 }.first, root: library.root, size: geo.size.width)
            } else {
                let cell = max(0, (geo.size.width - 2) / 2)
                VStack(spacing: 2) {
                    HStack(spacing: 2) { tile(choice.tracks, 0, cell); tile(choice.tracks, 1, cell) }
                    HStack(spacing: 2) { tile(choice.tracks, 2, cell); tile(choice.tracks, 3, cell) }
                }
            }
        }
    }

    private func tile(_ tracks: [Track?], _ index: Int, _ side: CGFloat) -> some View {
        ArtworkView(track: tracks.indices.contains(index) ? tracks[index] : nil, root: library.root, size: side)
    }

    static func choice(for playlist: Playlist, members: [Track], in library: LibraryStore) -> (tracks: [Track?], single: Bool) {
        if let coverID = playlist.coverTrackID,
           !members.contains(where: { $0.id == coverID }),
           let cover = library.track(coverID) {
            return ([cover], true)
        }
        return choice(coverTrackID: playlist.coverTrackID, members: members)
    }

    static func choice(coverTrackID: UUID?, members: [Track]) -> (tracks: [Track?], single: Bool) {
        if let coverID = coverTrackID, let cover = members.first(where: { $0.id == coverID }) {
            return ([cover], true)
        }
        if members.count < 2 { return ([members.first], true) }
        var cells: [Track?] = Array(members.prefix(4))
        while cells.count < 4 { cells.append(nil) }
        return (cells, false)
    }
}

struct AddToPlaylistSheet: View {
    @ObservedObject var library: LibraryStore
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("新建歌单") {
                    TextField("歌单名称", text: $newName)
                    Button("创建并加入") { createAndAdd() }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tracks.isEmpty)
                }
                Section("现有歌单") {
                    ForEach(library.displayedPlaylists) { playlist in
                        let preview = library.playlistPreview(for: playlist)
                        Button {
                            library.add(tracks, to: playlist)
                            dismiss()
                        } label: {
                            HStack {
                                PlaylistCover(playlist: playlist, library: library, members: preview.tiles).frame(width: 44, height: 44)
                                VStack(alignment: .leading) {
                                    Text(playlist.name).foregroundStyle(.primary)
                                    Text(songCount(preview.count)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("添加到歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
        .tint(MusicTheme.accent)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func createAndAdd() {
        guard let playlist = library.createPlaylist(newName) else { return }
        library.add(tracks, to: playlist)
        dismiss()
    }
}

struct SongPickerSheet: View {
    @ObservedObject var library: LibraryStore
    let playlist: Playlist
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: Set<UUID> = []

    private var candidates: [Track] {
        let existing = Set(library.visibleTrackIDs(from: playlist.trackIDs))
        let search = LibrarySearchQuery(query)
        return library.tracks
            .filter { !existing.contains($0.id) && $0.matchesSearch(search) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text(appText("已选 %@ 首", "\(selected.count)")).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("全选") { selected = VisibleSongSelection.selectVisible(visibleIDs, in: selected) }
                        .disabled(visibleIDs.isEmpty || VisibleSongSelection.allVisibleSelected(visibleIDs, in: selected))
                    Button("取消全选") { selected = VisibleSongSelection.deselectVisible(visibleIDs, in: selected) }
                        .disabled(!VisibleSongSelection.anyVisibleSelected(visibleIDs, in: selected))
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
                List(candidates) { track in
                    Button { toggle(track) } label: {
                        HStack(spacing: 12) {
                            SongRow(track: track, root: library.root)
                            Image(systemName: selected.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(track.id) ? MusicTheme.accent : Color.secondary)
                                .font(.title3)
                                .frame(width: RowMetrics.menuWidth)
                        }
                        .padding(.trailing, 4)
                        .padding(.leading, RowMetrics.leadingInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
            }
            .navigationTitle("添加歌曲")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(SongPickerSearch(query: $query))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appText("添加 (%@)", "\(selected.count)")) { commit() }
                        .disabled(selected.isEmpty)
                }
            }
        }
        .tint(MusicTheme.accent)
    }

    private var visibleIDs: [UUID] { candidates.map(\.id) }

    private func toggle(_ track: Track) {
        if selected.contains(track.id) { selected.remove(track.id) } else { selected.insert(track.id) }
    }

    private func commit() {
        guard let live = library.playlist(id: playlist.id) else { dismiss(); return }
        let chosen = library.tracks.filter { selected.contains($0.id) }
        library.add(chosen, to: live)
        dismiss()
    }

}
