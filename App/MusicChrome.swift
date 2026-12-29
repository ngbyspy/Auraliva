import SwiftUI
import FrontAMCore

/// Explicit color also keeps native glass tabs consistent when presented in dark mode.
enum MusicTheme {
    static let accent = Color(red: 1, green: 45.0 / 255, blue: 85.0 / 255)
}

/// List pages only offer these two actions. Neither one reads pause, shuffle, or repeat.
enum CollectionTransport: String, CaseIterable, Hashable {
    case playFromStart
    case shufflePlay

    var title: String {
        switch self {
        case .playFromStart: return appText("播放")
        case .shufflePlay: return appText("随机播放")
        }
    }

    var symbol: String {
        switch self {
        case .playFromStart: return "play.fill"
        case .shufflePlay: return "shuffle"
        }
    }

    /// Collection capsules never change appearance while audio is playing.
    var reflectsPlaybackState: Bool { false }
}

struct SongMenuModel: Equatable {
    var isPinned: Bool
    var hasLyrics: Bool
    var inPlaylist = false

    var pinTitle: String { isPinned ? appText("取消置顶") : appText("置顶") }
    var pinSymbol: String { isPinned ? "pin.slash" : "pin" }
    var includesLyrics: Bool { hasLyrics }
    var includesPlaylistExtras: Bool { inPlaylist }

    static var baseTitles: [String] { [
        appText("设为收藏"), appText("置顶"), appText("添加到歌单"), appText("下一首播放"), appText("稍后播放"),
        appText("前往专辑"), appText("前往艺术家"), appText("查看完整歌词"), appText("从资料库中删除")
    ] }
}

struct MenuAction: Identifiable {
    var id: String
    var title: String
    var symbol: String
    var role: ButtonRole? = nil
    var action: () -> Void
}

struct MenuGroup: Identifiable {
    var id: String
    var entries: [MenuAction]
}

extension SongHandlers {
    static var ignore: SongHandlers {
        SongHandlers(
            play: { _ in }, favorite: { _ in }, pin: { _ in }, playlist: { _ in }, playNext: { _ in }, addToQueue: { _ in },
            album: { _ in }, artist: { _ in }, lyrics: { _ in }, delete: { _ in }
        )
    }
}

enum SongMenuCatalog {
    static func groups(for track: Track, handlers: SongHandlers) -> [MenuGroup] {
        let model = SongMenuModel(
            isPinned: track.isPinned,
            hasLyrics: track.hasLyrics,
            inPlaylist: handlers.removeFromPlaylist != nil || handlers.setCover != nil
        )
        var navigation = [
            MenuAction(id: "album", title: appText("前往专辑"), symbol: "music.note") { handlers.album(track) },
            MenuAction(id: "artist", title: appText("前往艺术家"), symbol: "music.mic") { handlers.artist(track) }
        ]
        if let identify = handlers.identify {
            navigation.append(MenuAction(id: "identify", title: appText("识别专辑信息"), symbol: "magnifyingglass") { identify(track) })
        }
        // Only a song still showing the placeholder, so a right cover is never replaced.
        if let updateCover = handlers.updateCover, track.artworkFilename == nil {
            navigation.append(MenuAction(id: "update-cover", title: appText("更新封面"), symbol: "photo.badge.arrow.down") { updateCover(track) })
        }
        if model.includesLyrics {
            navigation.append(MenuAction(id: "lyrics", title: appText("查看完整歌词"), symbol: "quote.bubble") { handlers.lyrics(track) })
        }
        var groups = [
            MenuGroup(id: "songActions", entries: [
                MenuAction(id: "favorite", title: track.isFavorite ? appText("取消收藏") : appText("设为收藏"),
                           symbol: track.isFavorite ? "star.slash.fill" : "star.fill") { handlers.favorite(track) },
                MenuAction(id: "pin", title: model.pinTitle, symbol: model.pinSymbol) { handlers.pin(track) }
            ]),
            MenuGroup(id: "playlist", entries: [
                MenuAction(id: "add-playlist", title: appText("添加到歌单"), symbol: "text.badge.plus") { handlers.playlist(track) }
            ]),
            MenuGroup(id: "queue", entries: [
                MenuAction(id: "next", title: appText("下一首播放"), symbol: "text.insert") { handlers.playNext(track) },
                MenuAction(id: "later", title: appText("稍后播放"), symbol: "text.append") { handlers.addToQueue(track) }
            ]),
            MenuGroup(id: "go", entries: navigation)
        ]
        if model.includesPlaylistExtras {
            var extras: [MenuAction] = []
            if let setCover = handlers.setCover {
                extras.append(MenuAction(id: "cover", title: appText("设为歌单封面"), symbol: "photo") { setCover(track) })
            }
            if let remove = handlers.removeFromPlaylist {
                extras.append(MenuAction(id: "remove", title: appText("从歌单中移除"), symbol: "minus.circle") { remove(track) })
            }
            groups.append(MenuGroup(id: "membership", entries: extras))
        }
        groups.append(MenuGroup(id: "delete", entries: [
            MenuAction(id: "delete", title: appText("从资料库中删除"), symbol: "trash", role: .destructive) { handlers.delete(track) }
        ]))
        return groups
    }
}

private struct GroupedMenuContents: View {
    let sections: [MenuGroup]

    var body: some View {
        if sections.first?.id == "songActions" {
            LibraryMenuContents(sections: sections.map { group in
                group.entries.map { item in
                    LibraryMenuItem(identity: item.id, title: item.title, systemImage: item.symbol,
                                    isDestructive: item.role == .destructive, perform: item.action)
                }
            })
        } else {
            ForEach(sections) { group in
                Section {
                    ForEach(group.entries) { entry in
                        Button(role: entry.role, action: entry.action) {
                            Label(entry.title, systemImage: entry.symbol)
                        }
                    }
                }
            }
        }
    }
}

struct SectionsMenu<Trigger: View>: View {
    var sections: [MenuGroup]
    @ViewBuilder var label: () -> Trigger

    var body: some View {
        Menu { GroupedMenuContents(sections: sections) } label: { label() }
    }
}

struct ActionsContext<Preview: View>: ViewModifier {
    var sections: [MenuGroup]
    var preview: Preview

    func body(content: Content) -> some View {
        content.contextMenu { GroupedMenuContents(sections: sections) } preview: { preview }
    }
}

struct TrackBatch: Identifiable {
    let id = UUID()
    var tracks: [Track]
}

struct ImportCommands {
    var addFolder: () -> Void
    var addFiles: () -> Void
    var newPlaylist: () -> Void
    var importPlaylist: () -> Void
    var showFolders: () -> Void
    var showSettings: () -> Void
    var folderPlaylists: (() -> Void)? = nil
}

struct SongHandlers {
    var play: (Track) -> Void
    var favorite: (Track) -> Void
    var pin: (Track) -> Void
    var playlist: (Track) -> Void
    var playNext: (Track) -> Void
    var addToQueue: (Track) -> Void
    var album: (Track) -> Void
    var artist: (Track) -> Void
    var lyrics: (Track) -> Void
    var delete: (Track) -> Void
    var removeFromPlaylist: ((Track) -> Void)? = nil
    var setCover: ((Track) -> Void)? = nil
    var identify: ((Track) -> Void)? = nil
    var updateCover: ((Track) -> Void)? = nil
}

struct ToolbarChrome: ViewModifier {
    func body(content: Content) -> some View {
        content.tint(.primary)
    }
}

extension View {
    func trailingGlass<M: View>(@ViewBuilder more: () -> M) -> some View {
        modifier(TrailingGlassModifier<EmptyView, M>(sort: nil, more: more()))
    }

    func trailingGlass<S: View, M: View>(@ViewBuilder sort: () -> S, @ViewBuilder more: () -> M) -> some View {
        modifier(TrailingGlassModifier<S, M>(sort: sort(), more: more()))
    }
}

private struct TrailingGlassModifier<Sort: View, More: View>: ViewModifier {
    var sort: Sort?
    var more: More

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let sort { sort }
                more
            }
        }
    }
}

extension View {
    @ViewBuilder func softTopScrollEdge() -> some View {
        if #available(iOS 26, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

struct PlayShuffleBar: View {
    var enabled = true
    var play: () -> Void
    var shuffle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ForEach(CollectionTransport.allCases, id: \.self) { item in
                Button {
                    if item == .playFromStart { play() } else { shuffle() }
                } label: {
                    Label(item.title, systemImage: item.symbol)
                        .font(.body.weight(.medium))
                        .foregroundStyle(MusicTheme.accent)
                        .frame(maxWidth: .infinity)
                }
                .modifier(CollectionGlassButton())
                .accessibilityLabel(item.title)
            }
        }
        .disabled(!enabled)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 14, trailing: 16))
        .listRowBackground(Color.clear)
    }
}

/// The play control fills every point that is not the trailing menu.
/// A tap at 70% of a normal row is still play, including padding and the gap before the ellipsis.
enum RowMetrics {
    static let menuWidth: CGFloat = 44
    static let leadingInset: CGFloat = 16
}

enum RowHitZone: Equatable {
    case play, menu
}

enum RowHitMap {
    static func zone(x: CGFloat, width: CGFloat, menuWidth: CGFloat) -> RowHitZone {
        guard width > 0 else { return .play }
        if menuWidth > 0, x >= width - menuWidth { return .menu }
        return .play
    }
}

struct RowPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(configuration.isPressed ? Color.primary.opacity(0.08) : Color.clear)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

func trackContextID(_ tracks: [Track]) -> Int {
    var hasher = Hasher()
    for track in tracks { hasher.combine(track.id) }
    return hasher.finalize()
}

struct EllipsisLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: RowMetrics.menuWidth, height: 44)
            .contentShape(Rectangle())
    }
}

private struct CollectionGlassButton: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large).tint(.primary)
        } else {
            content.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).tint(.primary)
        }
    }
}

struct SongRow: View, Equatable {
    let track: Track
    let root: URL
    var current = false
    var playing = false
    var indexLabel: String? = nil
    var emphasis: Color = MusicTheme.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (lhs: SongRow, rhs: SongRow) -> Bool {
        lhs.track == rhs.track && lhs.root == rhs.root && lhs.current == rhs.current
            && lhs.playing == rhs.playing && lhs.indexLabel == rhs.indexLabel
    }

    var body: some View {
        HStack(spacing: 12) {
            if let indexLabel {
                Text(indexLabel)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
            ArtworkView(track: track, root: root, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(current ? emphasis : Color.primary)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: current)
                Text(track.available ? displayedArtist(track.artist) : appText("文件已失效 · 请重新扫描"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if track.hasLyrics {
                Image(systemName: "quote.bubble")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if current && playing {
                Image(systemName: "waveform")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(emphasis)
                    .symbolEffect(.variableColor.iterative.reversing, options: .repeating, isActive: playing && !reduceMotion)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: current && playing)
        // 48 pt artwork + 4 pt on each side = 56 pt at the default text size.
        // Keep height intrinsic so larger Dynamic Type can grow the row.
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            FavoriteMark(isFavorite: track.isFavorite, color: emphasis)
        }
        .opacity(track.available ? 1 : 0.5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(current ? appText("%@，%@，正在播放", track.title, displayedArtist(track.artist))
                            : appText("%@，%@", track.title, displayedArtist(track.artist)))
        .accessibilityValue([track.isFavorite ? appText("已收藏") : nil, track.hasLyrics ? appText("有歌词") : nil]
            .compactMap { $0 }.joined(separator: ", "))
    }

    static func separatorInset(showsIndex: Bool) -> CGFloat {
        (showsIndex ? 36 + 12 : 0) + 48 + 12
    }
}

struct SongMenuPreview: View {
    let track: Track
    let root: URL

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: track, root: root, size: 72)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                Text(displayedArtist(track.artist)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 2) {
                    Text(track.albumTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(minWidth: 260, maxWidth: 320, alignment: .leading)
    }
}

struct SongContextRow: View, Equatable {
    let track: Track
    let root: URL
    var current = false
    var playing = false
    var indexLabel: String? = nil
    var showsMenu = true
    var emphasis: Color = MusicTheme.accent
    var showsLocalStatus = false
    /// Changes when the play-context order changes, so an equatable skip
    /// cannot keep a closure that still captures the previous list.
    var contextID = 0
    var handlers: SongHandlers

    static func starSwipeButton(_ track: Track, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(track.isFavorite ? appText("取消收藏") : appText("设为收藏"),
                  systemImage: track.isFavorite ? "star.slash" : "star")
                .symbolVariant(.none)
        }
        .tint(MusicTheme.accent)
    }

    static func == (lhs: SongContextRow, rhs: SongContextRow) -> Bool {
        lhs.track == rhs.track && lhs.root == rhs.root && lhs.current == rhs.current
            && lhs.playing == rhs.playing && lhs.indexLabel == rhs.indexLabel
            && lhs.showsMenu == rhs.showsMenu && lhs.showsLocalStatus == rhs.showsLocalStatus
            && lhs.contextID == rhs.contextID
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { handlers.play(track) } label: {
                SongRow(track: track, root: root, current: current, playing: playing, indexLabel: indexLabel, emphasis: emphasis)
                    .padding(.leading, RowMetrics.leadingInset)
            }
            .buttonStyle(RowPressStyle())
            if showsLocalStatus && track.available {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(width: 20)
                    .accessibilityLabel("已在本地")
            }
            if showsMenu {
                SectionsMenu(sections: sections) { EllipsisLabel() }
                    .buttonStyle(.borderless)
                    .tint(.primary)
                    .accessibilityLabel("更多操作")
            }
        }
        .modifier(ActionsContext(sections: sections, preview: SongMenuPreview(track: track, root: root)))
        .alignmentGuide(.listRowSeparatorLeading) { dimensions in
            dimensions[.leading] + RowMetrics.leadingInset + SongRow.separatorInset(showsIndex: indexLabel != nil)
        }
        .sensoryFeedback(.selection, trigger: track.isPinned)
        .sensoryFeedback(.selection, trigger: track.isFavorite)
    }

    private var sections: [MenuGroup] { SongMenuCatalog.groups(for: track, handlers: handlers) }
}

struct MediaPreview: View {
    var title: String
    var subtitle: String
    var artwork: Track?
    var root: URL
    var isFavoriteSongs = false

    var body: some View {
        HStack(spacing: 12) {
            if isFavoriteSongs {
                FrontAMCore.ArtworkView(artwork: .favorites).frame(width: 72, height: 72)
            } else {
                ArtworkView(track: artwork, root: root, size: 72)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                HStack(spacing: 2) {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(minWidth: 260, maxWidth: 320, alignment: .leading)
    }
}

func importMenuGroup(_ commands: ImportCommands) -> MenuGroup {
    var entries = [
        MenuAction(id: "folder", title: appText("添加音乐文件夹"), symbol: "folder.badge.plus", action: commands.addFolder),
        MenuAction(id: "files", title: appText("导入音乐文件"), symbol: "square.and.arrow.down", action: commands.addFiles),
        MenuAction(id: "new", title: appText("新建歌单"), symbol: "music.note.list", action: commands.newPlaylist),
        MenuAction(id: "playlist", title: appText("导入播放列表"), symbol: "list.bullet.rectangle", action: commands.importPlaylist),
        MenuAction(id: "manage", title: appText("管理文件夹"), symbol: "folder", action: commands.showFolders),
        MenuAction(id: "settings", title: appText("设置"), symbol: "gearshape", action: commands.showSettings)
    ]
    if let action = commands.folderPlaylists {
        entries.insert(MenuAction(id: "folder-playlists", title: appText("从文件夹创建歌单"), symbol: "folder.badge.plus", action: action), at: 1)
    }
    return MenuGroup(id: "import", entries: entries)
}
