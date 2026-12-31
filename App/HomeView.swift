import SwiftUI
import UIKit

struct HomeView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var player: PlayerStore
    let dock: HomeDock
    let imports: ImportCommands

    @Environment(\.scenePhase) private var phase
    @Environment(\.presentHomePlayer) private var present
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HomeBubbleMotion.key) private var motionPercent = HomeBubbleMotion.defaultPercent
    @ScaledMetric(relativeTo: .title) private var nameSize: CGFloat = 31
    @State private var voiceOver = UIAccessibility.isVoiceOverRunning
    @State private var profile = HomeProfile()
    @State private var accent: Color?
    @State private var editing = false
    @State private var loadingProfile = true
    @State private var pending: UUID?

    private struct Selection: Equatable {
        let revision: UInt64
        let id: UUID?
        let limit: Int
    }
    private struct Request: Equatable {
        let requested: UUID?
        let loading: UUID?
    }

    private var song: Track? {
        guard let track = player.presentedSong, let visible = library.visibleTrack(for: track.id),
              visible.available else { return nil }
        return visible
    }
    private var active: Bool { dock.atHome && !dock.expanded && !editing && phase == .active }
    private var moving: Bool { active && !reduceMotion && !voiceOver }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let font = min(nameSize, size.height < 350 ? 30 : 48)
            let layout = HomeLayout(size: size, nameHeight: ceil(font * 1.4),
                                    motionPercent: reduceMotion || voiceOver ? 0 : motionPercent)
            let current = song
            let ids = dock.deck.visible(limit: layout.spots.count, current: current?.id)
            let tracks = ids.compactMap { library.track($0) }.filter(\.available)
            ZStack(alignment: .topLeading) {
                HomeLight(artwork: current?.artworkFilename.map { library.root.appendingPathComponent($0) },
                          moving: moving, active: active, tint: $accent)
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                HomeSongs(layout: layout, size: size, tracks: tracks, root: library.root, current: current?.id,
                          playing: player.pendingQueueSelection?.autoplay ?? player.playing,
                          atHome: dock.atHome, expanded: dock.expanded, accent: accent ?? .indigo,
                          moving: moving, dock: dock, choose: choose)
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(!dock.expanded)
                Button {
                    editing = true
                } label: {
                    VStack(spacing: 12) {
                        HomeAvatar(data: profile.avatar, side: layout.avatar)
                        Text(verbatim: profile.displayName)
                            .font(.system(size: font, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.58)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(width: layout.profile.width, height: layout.profile.height)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(loadingProfile)
                .accessibilityIdentifier("home.profile")
                .accessibilityLabel(profile.displayName)
                .accessibilityHint("编辑主页")
                .accessibilitySortPriority(2)
                .position(x: layout.profile.midX, y: layout.profile.midY)

                if tracks.isEmpty && (library.tracks.isEmpty || dock.deck.ids.isEmpty) {
                    emptyLibrary
                        .position(x: size.width / 2,
                                  y: min(size.height - 26, layout.profile.maxY + 48))
                }
            }
            .frame(width: size.width, height: size.height)
            .onChange(of: Selection(revision: library.versionRevision, id: current?.id,
                                    limit: layout.spots.count), initial: true) { _, state in
                var rng = SystemRandomNumberGenerator()
                dock.deck.reconcile(tracks: library.tracks, revision: state.revision,
                                    current: current, limit: state.limit, recording: { track in
                    library.versionIndex.groupID(containing: track.id) ?? track.id.uuidString
                }, lookup: { library.visibleTrack(for: $0) }, using: &rng)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard loadingProfile else { return }
            let saved = await Task.detached(priority: .utility) {
                try? HomeProfile.read(from: HomeProfile.file)
            }.value
            guard !Task.isCancelled else { return }
            if let saved { profile = saved }
            loadingProfile = false
        }
        .sheet(isPresented: $editing) {
            HomeProfileEditor(draft: profile) { profile = $0 }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            voiceOver = UIAccessibility.isVoiceOverRunning
        }
        .onChange(of: Request(requested: pending, loading: player.pendingQueueSelection?.track.id)) { _, state in
            guard let requested = state.requested, state.loading != requested else { return }
            pending = nil
            if state.loading == nil, player.current?.id != requested, player.errorMessage != nil {
                present(false)
            }
        }
        .onChange(of: dock.expanded) { _, expanded in
            if !expanded { dock.focusAfterClose() }
        }
    }

    @ViewBuilder private var emptyLibrary: some View {
        if library.importing {
            ProgressView()
        } else if library.tracks.isEmpty {
            Menu {
                Button("添加音乐文件夹", systemImage: "folder.badge.plus", action: imports.addFolder)
                Button("导入音乐文件", systemImage: "music.note", action: imports.addFiles)
            } label: {
                Label("添加音乐", systemImage: "plus")
                    .font(.headline).padding(.horizontal, 18).frame(minHeight: 48)
                    .background(.regularMaterial, in: Capsule())
            }
            .tint(.primary)
            .accessibilityIdentifier("home.import")
        } else {
            Button("管理文件夹", action: imports.showFolders).buttonStyle(.bordered)
        }
    }

    private func choose(_ id: UUID, artwork: UIImageView) {
        guard dock.atHome, !dock.expanded, let track = library.visibleTrack(for: id), track.available else { return }
        dock.finish()
        guard player.selectFromHome(track) else { return }
        pending = player.pendingQueueSelection?.track.id
        dock.updateCircle(artwork)
        dock.expanded = true
        present(true)
    }
}

/// Keep the lights independent of both the player clock and the song controls.
private struct HomeLight: View {
    private struct PaletteRequest: Equatable {
        let active: Bool
        let artwork: URL?
    }

    let artwork: URL?
    let moving: Bool
    let active: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var tint: Color?
    @State private var elapsed: TimeInterval = 0
    @State private var started: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moving)) { timeline in
            let time = elapsed + (started.map { timeline.date.timeIntervalSince($0) } ?? 0)
            MeshGradient(width: 4, height: 4, points: points(time), colors: palette)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: tint)
        }
        .onChange(of: moving, initial: true) { _, enabled in
            if let started { elapsed += Date().timeIntervalSince(started) }
            started = enabled ? Date() : nil
        }
        .task(id: PaletteRequest(active: active, artwork: artwork)) {
            guard active else { return }
            guard let artwork else { tint = nil; return }
            let key = artwork.absoluteString
            let result = await Task.detached(priority: .utility) { () -> ArtworkAnalysis? in
                if let cached = ArtworkAnalysisCache.shared.analysis(for: key) { return cached }
                guard let image = ArtworkCache.shared.image(at: artwork, maxPixel: 160) else { return nil }
                let result = ArtworkAnalysis.make(from: image)
                ArtworkAnalysisCache.shared.store(result, for: key)
                return result
            }.value
            guard !Task.isCancelled else { return }
            tint = result.map { Color(uiColor: $0.tint) }
        }
    }

    private func points(_ t: Double) -> [SIMD2<Float>] {
        let x = Float(sin(t * 0.22)) * 0.115
        let y = Float(cos(t * 0.27)) * 0.105
        return [
            [0, 0], [0.31 + x, 0], [0.71 - y, 0], [1, 0],
            [0, 0.30 + y], [0.32 + x, 0.28 - y], [0.65 + y, 0.31 + x], [1, 0.33 - x],
            [0, 0.70 - x], [0.32 - y, 0.70 + x], [0.66 - x, 0.64 + y], [1, 0.69 + y],
            [0, 1], [0.26 - y, 1], [0.68 + x, 1], [1, 1]
        ]
    }

    private var palette: [Color] {
        let dark = scheme == .dark
        let calm: Color = dark ? Color(red: 0.12, green: 0.12, blue: 0.29)
                               : Color(red: 0.98, green: 0.96, blue: 1)
        let center = contrast == .increased ? (dark ? Color.black : Color.white) : calm
        let sea = Color(red: 0.06, green: 0.67, blue: 0.64)
        let violet = Color(red: 0.48, green: 0.39, blue: 0.98)
        let rose = Color(red: 0.92, green: 0.35, blue: 0.56)
        let peach = Color(red: 1, green: 0.66, blue: 0.42)
        let accent = (tint ?? violet).mix(with: violet, by: 0.24)
        let colors: [Color] = [
            sea, .indigo, accent, violet,
            .cyan, center, center, accent,
            accent, center, center, rose,
            violet, .indigo, rose, peach
        ]
        return dark ? colors : colors.map { $0.mix(with: .white, by: 0.62) }
    }
}
