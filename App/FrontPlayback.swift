#if AURALIVA_DIAGNOSTICS && (!canImport(FrontAMPlayer) || !canImport(FrontAMPopup))
#error("Dev and simulator builds require project.frontam.yml with FrontAMPlayer and FrontAMPopup")
#endif
#if canImport(FrontAMPlayer)
import Combine
import FrontAMPlayer
import FrontAMPopup
import Observation
import SwiftUI
import UIKit

/// A window-scoped read model shared by the mini and expanded player. Only PlayerStore owns playback, files and the queue.
@MainActor @Observable final class FrontPlayback: PlayerPlaybackSource {
    private let store: PlayerStore
    private let library: LibraryStore
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var scheduled = false
    @ObservationIgnored private var queueDirty = true
    @ObservationIgnored private var queueIDs = [UUID]()
    @ObservationIgnored private var rowIDs = [UUID]()
    @ObservationIgnored private var hasUniqueQueueIDs = true
    @ObservationIgnored private var activeLyrics: String?
    private var revision: UInt64 = 0
    private(set) var lyricsRevision = 0
    private(set) var favorites = Set<UUID>()
    private(set) var pins = Set<UUID>()
    private(set) var tracks = [PlayerTrack]()
    private var unqueuedTrack: PlayerTrack?
    private(set) var currentQueueIndex = -1
    // Like NeoMusic's ReferencePlayerState, all three swipe slots use one index.
    var currentTrack: PlayerTrack? { item(at: currentQueueIndex)?.track ?? unqueuedTrack }
    // The queue keeps the same song when its audio file changes. Publish the
    // loaded file and its output description together for SwiftUI Observation.
    struct LoadedAudio: Equatable {
        let songID: UUID
        let file: Track
        let pathDetail: String?
    }
    private(set) var loadedAudio: LoadedAudio?
    private(set) var playbackGeneration: UInt64 = 0
    private var playing = false
    private(set) var isLoading = false
    private(set) var issue: String?
    private(set) var duration: Double = 0
    private(set) var timelineAnchor = PlayerTimelineAnchor.zero
    private(set) var isShuffled = false
    private(set) var repeatMode = PlayerRepeatMode.off
    @ObservationIgnored private var queuePresentation: (version: PlayerQueueVersion, entries: [PlayerQueueEntry])?
    var upcomingQueueEntries: [PlayerQueueEntry] {
        let version = upcomingQueueVersion
        if let queuePresentation, queuePresentation.version == version { return queuePresentation.entries }
        let entries = tracks.indices.dropFirst(currentQueueIndex + 1).map {
            PlayerQueueEntry(id: rowIDs[$0], queueIndex: $0, song: tracks[$0])
        }
        queuePresentation = (version, entries)
        return entries
    }
    var upcoming: [PlayerAdjacentTrack] {
        tracks.indices.dropFirst(currentQueueIndex + 1).compactMap(item(at:))
    }
    let isCrossfadeEnabled = false
    let canAutomaticallyContinue = false
    let isAutomaticContinuationEnabled = false
    let automaticContinuationDescription = ""

    init(store: PlayerStore, library: LibraryStore) {
        self.store = store
        self.library = library
        refresh()
        // Combine emits before assignment. Coalesce mutations on the main actor, including
        // the changes to queue, current track and position made in a single load.
        store.objectWillChange.sink { [weak self] _ in self?.schedule() }.store(in: &subscriptions)
        store.$queueIDs.dropFirst().sink { [weak self] _ in self?.schedule(queue: true) }.store(in: &subscriptions)
        library.$catalogRevision.dropFirst().sink { [weak self] _ in self?.schedule(queue: true) }.store(in: &subscriptions)
        store.clock.$position.dropFirst().sink { [weak self] position in
            guard let self else { return }
            self.anchor(at: position)
        }.store(in: &subscriptions)
    }

    private func schedule(queue: Bool = false) {
        queueDirty = queueDirty || queue
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in self?.refresh() }
    }

    private func convert(_ track: Track) -> PlayerTrack {
        let url = track.artworkFilename.map { library.root.appendingPathComponent($0) }
        return PlayerTrack(id: track.id.uuidString, title: track.title, artists: displayedArtist(track.artist),
                           albumTitle: track.albumTitle, coverURL: url,
                           duration: track.duration.isFinite ? max(0, track.duration) : 0,
                           artworkLoadID: track.artworkFilename)
    }

    func refresh() {
        scheduled = false
        if queueDirty {
            queueDirty = false
            favorites = Set(library.favoriteSongIDs)
            pins = Set(library.pinnedTracks.lazy.map(\.id))
            let playable = store.queuedTracks
            let mapped = playable.map(convert)
            if mapped != tracks {
                queueIDs = playable.map(\.id)
                var seen = Set<UUID>()
                rowIDs = queueIDs.map { seen.insert($0).inserted ? $0 : UUID() }
                hasUniqueQueueIDs = seen.count == queueIDs.count
                tracks = mapped
                revision &+= 1
            }
        }
        syncSelection()
        isShuffled = store.shuffle
        switch store.repeatMode {
        case .off: repeatMode = .off
        case .one: repeatMode = .one
        case .all: repeatMode = .all
        }
    }

    /// Update only the selected item and its clock. Queue projection is lazy,
    /// and an unrelated Combine update during fade-out keeps the chosen item.
    private func syncSelection() {
        let pending = store.pendingQueueSelection
        let current = pending?.track ?? store.current
        let previousGeneration = playbackGeneration
        let previousLoading = isLoading
        let previousPlaying = playing
        let previousDuration = duration
        if !queueIDs.indices.contains(currentQueueIndex) || queueIDs[currentQueueIndex] != current?.id {
            currentQueueIndex = current.flatMap { queueIDs.firstIndex(of: $0.id) } ?? -1
        }
        unqueuedTrack = currentQueueIndex < 0 ? current.map(convert) : nil
        loadedAudio = store.current.map {
            LoadedAudio(songID: $0.id, file: store.currentAudio ?? $0, pathDetail: store.pathAssessment?.detail)
        }
        if activeLyrics != current?.lyrics {
            activeLyrics = current?.lyrics
            lyricsRevision &+= 1
        }
        playbackGeneration = pending == nil ? store.playbackGeneration : store.playbackGeneration &+ 1
        playing = pending?.autoplay ?? store.playing
        isLoading = store.isLoading
        issue = store.errorMessage
        duration = pending == nil && current != nil && store.loadedDuration > 0
            ? store.loadedDuration : (currentTrack?.duration ?? 0)
        if pending != nil || previousLoading != isLoading || previousGeneration != playbackGeneration
            || previousPlaying != playing || previousDuration != duration {
            anchor(at: store.position)
        }
    }

    private func anchor(at position: Double) {
        if store.pendingQueueSelection != nil {
            timelineAnchor = PlayerTimelineAnchor(baseElapsed: 0, rate: 0, duration: duration)
            return
        }
        timelineAnchor = PlayerTimelineAnchor(baseElapsed: position, rate: store.playing ? 1 : 0, duration: duration)
    }

    var progress: Double { timelineAnchor.elapsed() }
    var isPlaying: Bool {
        get { playing }
        set {
            guard currentIsValid, store.playing != newValue else { return }
            if newValue { store.resume() } else { store.pause() }
        }
    }
    private var currentIsValid: Bool {
        guard store.pendingQueueSelection == nil, let current = store.current, current.available else { return false }
        return current.id.uuidString == currentTrack?.id && playbackGeneration == store.playbackGeneration
    }
    private var queueIsValid: Bool {
        // Queue edits and catalog changes synchronously mark queueDirty.
        // Do not rebuild the playable queue and a Set inside panEnded.
        currentIsValid && !queueDirty && hasUniqueQueueIDs
    }
    var canPlayNext: Bool { currentTrack != nil }
    var canPlayPrevious: Bool { currentTrack != nil }

    private func item(at index: Int) -> PlayerAdjacentTrack? {
        guard tracks.indices.contains(index) else { return nil }
        return PlayerAdjacentTrack(index: index, track: tracks[index])
    }

    private func adjacent(_ delta: Int) -> PlayerAdjacentTrack? {
        guard tracks.indices.contains(currentQueueIndex), tracks.count > 1 else { return nil }
        var index = currentQueueIndex + delta
        if !tracks.indices.contains(index) {
            guard repeatMode != .off else { return nil }
            index = delta < 0 ? tracks.count - 1 : 0
        }
        return item(at: index)
    }
    var previousInOrder: PlayerAdjacentTrack? { adjacent(-1) }
    var nextInOrder: PlayerAdjacentTrack? { adjacent(1) }
    var upcomingQueueVersion: PlayerQueueVersion {
        PlayerQueueVersion(revision: revision, index: currentQueueIndex, repeatMode: repeatMode)
    }

    func togglePlayback() { if currentIsValid { store.toggle() } }
    func next() { if currentIsValid { store.skip() } }
    func previous() { if currentIsValid { store.skip(backwards: true) } }
    func toggleShuffle() { if currentIsValid { store.toggleShuffle() } }
    func cycleRepeatMode() { if currentIsValid { store.cycleRepeat() } }
    func seek(to value: Double) {
        guard currentIsValid, value.isFinite, duration > 0 else { return }
        store.seek(value)
    }
    func playLyric(trackID: String, generation: UInt64, at seconds: Double) {
        guard currentIsValid, trackID == currentTrack?.id, generation == playbackGeneration,
              let current = store.current else { return }
        store.playLyric(in: current, at: seconds)
    }
    func skip(toQueueIndex index: Int) {
        guard !queueDirty, hasUniqueQueueIDs, queueIDs.indices.contains(index),
              let track = library.track(queueIDs[index]), track.available else { return }
        if let pending = store.pendingQueueSelection {
            guard pending.track.id.uuidString == currentTrack?.id,
                  playbackGeneration == store.playbackGeneration &+ 1 else { return }
        } else if !currentIsValid { return }

        // panEnded has already assigned the outgoing slot. Commit the index
        // first, then reconcile a synchronous failure or deferred audio load.
        currentQueueIndex = index
        store.selectQueueTrack(track)
        syncSelection()
    }
    func playFromQueue(at index: Int) {
        guard queueIsValid, index > currentQueueIndex, queueIDs.indices.contains(index),
              let track = library.track(queueIDs[index]) else { return }
        store.load(track)
    }
    func enqueue(_ track: PlayerTrack, next: Bool) {
        guard let item = library.track(UUID(uuidString: track.id)), item.available else { return }
        store.enqueue(item, next: next)
    }
    func moveUpcomingQueueItems(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard queueIsValid, !source.isEmpty, source.allSatisfy({ upcoming.indices.contains($0) }),
              (0...upcoming.count).contains(destination) else { return }
        store.moveUpcoming(from: source, to: destination)
    }
    func removeFromQueue(at index: Int) {
        guard queueIsValid, index > currentQueueIndex, queueIDs.indices.contains(index) else { return }
        store.removeQueue(at: IndexSet(integer: index))
    }
    // These controls are removed from both queue layouts in the pinned player patch.
    func toggleCrossfade() {}
    func toggleAutomaticContinuation() {}
}

@MainActor final class FrontPlayerSession: ObservableObject {
    let source: FrontPlayback
    let player: PlayerState
    private let library: LibraryStore
    private let store: PlayerStore
    @Published private(set) var destination: Destination?

    enum Destination: Identifiable {
        case page(LibraryRoute)
        case playlist(TrackBatch)
        var id: String {
            switch self {
            case .page: return "page"
            case .playlist(let batch): return batch.id.uuidString
            }
        }
    }

    func takeDestination() -> Destination? {
        guard let pending = destination else { return nil }
        destination = nil
        return pending
    }

    /// Home can open the popup in the same turn as the very first load.
    /// Publish the requested track before LNPopup reads its presentation binding.
    func presentFromHome(_ setPresented: () -> Void) {
        source.refresh()
        guard player.presentedTrack != nil else { return }
        setPresented()
    }

    init(library: LibraryStore, store: PlayerStore) {
        self.library = library
        self.store = store
        let source = FrontPlayback(store: store, library: library)
        self.source = source
        player = PlayerState(source: source)
    }

    private func track(_ id: String) -> Track? { library.track(UUID(uuidString: id)) }

    private struct VersionLabel {
        let fileID: UUID
        let key: String
        let title: String
        let detail: String
        let badge: String
        let specification: String?
    }

    // The badge and open dialog ask separately. Cache only the last song's
    // file descriptions, never its selection or its route assessment.
    private var cachedLabels: (song: UUID, revision: UInt64, language: AppLanguage, labels: [VersionLabel])?

    private func versionLabels(for anchor: Track) -> [VersionLabel] {
        guard library.versionIndex.hasAlternatives(for: anchor.id) else { return [] }
        let language = AppLanguage.current.resolved
        if let cache = cachedLabels, cache.song == anchor.id,
           cache.revision == library.versionRevision, cache.language == language { return cache.labels }
        let labels = library.versionChoices(for: anchor).map { choice in
            let file = choice.track
            return VersionLabel(fileID: file.id, key: choice.quality.key, title: file.versionDisplayTitle,
                                detail: file.versionDisplayDetail, badge: file.qualityBadge,
                                specification: file.dolbySpecification ?? (choice.quality.isLossless ? file.losslessSpecification : nil))
        }
        cachedLabels = (anchor.id, library.versionRevision, language, labels)
        return labels
    }

    private lazy var actions = PlayerActions(
        isFavorite: { [weak self] id in
            guard let uuid = UUID(uuidString: id) else { return false }
            return self?.source.favorites.contains(uuid) == true
        },
        toggleFavorite: { [weak self] id in
            if let item = self?.track(id) { self?.library.toggleFavorite(item) }
        },
        isPinned: { [weak self] id in
            guard let uuid = UUID(uuidString: id) else { return false }
            return self?.source.pins.contains(uuid) == true
        },
        togglePin: { [weak self] id in
            if let item = self?.track(id) { self?.library.togglePin(item) }
        },
        addToPlaylist: { [weak self] id in
            if let item = self?.track(id) { self?.destination = .playlist(TrackBatch(tracks: [item])) }
        },
        openAlbum: { [weak self] id in
            if let item = self?.track(id) { self?.destination = .page(.album(item.albumID)) }
        },
        openArtist: { [weak self] id in
            if let item = self?.track(id) { self?.destination = .page(.artist(item.primaryArtist)) }
        },
        artistNames: { [weak self] id in self?.track(id)?.artistNames ?? [] },
        openNamedArtist: { [weak self] id, name in
            if self?.track(id)?.artistNames.contains(name) == true { self?.destination = .page(.artist(name)) }
        },
        audioQuality: { [weak self] id in
            guard let self, let item = self.track(id) else { return nil }
            let anchor = self.library.visibleTrack(for: item.id) ?? item
            let loaded = self.source.loadedAudio.flatMap { $0.songID == anchor.id ? $0 : nil }
            let active = loaded?.file ?? anchor
            let dolby = active.dolbySpecification
            let lossless = active.isLosslessSource
            let spec = dolby ?? (lossless ? active.losslessSpecification : nil)
            let detail = Self.qualityDetail(spec, path: loaded?.pathDetail)
            let versions = self.versionLabels(for: anchor).compactMap { label -> PlayerAudioQuality.Version? in
                guard let file = self.library.track(label.fileID) else { return nil }
                // Measure all descriptions on this route so a longer explanation
                // doesn't move the buttons. Only the loaded file drives selection.
                let summary = file.id != active.id
                    ? Self.qualityDetail(label.specification, path: self.store.outputAssessment(for: file).detail)
                    : detail
                return PlayerAudioQuality.Version(id: label.key, title: label.title, detail: label.detail,
                                                  badgeTitle: label.badge, summary: summary)
            }
            if dolby != nil {
                return PlayerAudioQuality(title: active.qualityBadge, detail: detail, kind: .dolby,
                                          versions: versions, currentVersionID: active.versionQuality.key)
            }
            if lossless {
                return PlayerAudioQuality(title: active.qualityBadge, detail: detail, kind: .lossless,
                                          versions: versions, currentVersionID: active.versionQuality.key)
            }
            let format = (active.filename as NSString).pathExtension
            return PlayerAudioQuality(title: format.isEmpty ? appText("本地文件") : active.formatName,
                                      detail: detail, kind: .localFile,
                                      versions: versions, currentVersionID: active.versionQuality.key)
        },
        selectAudioQualityVersion: { [weak self] id, versionID in
            guard let self, let uuid = UUID(uuidString: id), self.store.current?.id == uuid else { return }
            self.store.switchVersion(to: versionID)
        }
    )

    private static func qualityDetail(_ spec: String?, path: String?) -> String? {
        guard let path, !path.isEmpty else { return spec }
        guard let spec, !spec.isEmpty else { return path }
        return spec + "\n" + path
    }

    static func lyrics(_ text: String?) async throws -> PlayerLyrics {
#if canImport(MelismaFormats)
        let result = await Task.detached(priority: .utility) { FrontLyrics.parse(text) }.value
        try Task.checkCancellation()
        return result
#else
        let parsed = await ParsedLyrics.load(text)
        try Task.checkCancellation()
        let rows = parsed.lines(matching: text)
        let lines = rows.enumerated().compactMap { index, line -> PlayerLyricLine? in
            guard let time = line.time else { return nil }
            return PlayerLyricLine(id: index, time: time, text: line.text)
        }
        // The text reader retains untimed lines. Never invent word timings.
        let plain = rows.map(\.text).joined(separator: "\n")
        return PlayerLyrics(lines: lines, plainText: plain, source: "Local")
#endif
    }

    private lazy var lyricSource = PlayerLyricsSource(
        revision: { [weak self] in self?.source.lyricsRevision ?? 0 },
        load: { [weak self] id in
            guard let track = self?.track(id) else { return PlayerLyrics() }
            return try await Self.lyrics(track.lyrics)
        }
    )

    static func artwork() -> PlayerArtworkProvider {
        let cache = ArtworkCache.shared
        func tier(_ request: PlayerArtworkRequest) -> CGFloat {
            ArtworkCache.displayTier(points: CGFloat(max(request.pixelWidth, request.pixelHeight)), scale: 1)
        }
        return PlayerArtworkProvider(
            cached: { $0.url.isFileURL ? cache.cachedImage(at: $0.url, maxPixel: tier($0)) : nil },
            displayFallback: { $0.url.isFileURL ? cache.bestCachedImage(at: $0.url, maxPixel: tier($0)) : nil },
            load: { request in
                guard request.url.isFileURL, let image = await cache.load(at: request.url, maxPixel: tier(request))
                    else { throw CocoaError(.fileReadNoSuchFile) }
                try Task.checkCancellation()
                return image
            }
        )
    }

    lazy var services = PlayerServices(actions: actions, lyrics: lyricSource, artwork: Self.artwork())
}

/// Keep a single session under the window's TabView. FrontAM owns the bar,
/// the interactive presentation, the matched image and the playback spring.
struct FrontPlayerHost: ViewModifier {
    @StateObject private var session: FrontPlayerSession
    @State private var isPresented = false
    @State private var playlist: TrackBatch?
    @Environment(\.scenePhase) private var phase
    private let library: LibraryStore
    private let home: HomeDock
    private let open: @MainActor (LibraryRoute) -> Void

    init(library: LibraryStore, store: PlayerStore, home: HomeDock, open: @escaping @MainActor (LibraryRoute) -> Void) {
        self.library = library
        self.home = home
        self.open = open
        _session = StateObject(wrappedValue: FrontPlayerSession(library: library, store: store))
    }

    func body(content: Content) -> some View {
        content
            .modifier(FrontAMPlayerPopup(
                isPresented: $isPresented,
                homeVisible: home.atHome,
                configureBar: home.attach,
                observeHomeClose: HomeLanding.observe,
                artwork: session.services.artwork,
                onClose: finishNavigation
            ) {
                Image(systemName: "music.note")
                    .resizable().scaledToFit().padding(6)
                    .foregroundStyle(.secondary)
                    .background(.quaternary)
            } expandedContent: { active, dismiss in
                FullScreenPlayerView(
                    player: session.player,
                    services: session.services,
                    isActive: active,
                    onDismiss: dismiss,
                    artworkTransition: FrontAMPopupArtworkTransition()
                )
                .environment(\.scenePhase, phase)
                .environment(\.locale, AppLanguage.current.locale)
            })
            .environment(session.player)
            .environment(session.services.actions)
            .environment(\.presentHomePlayer, { show in
                if show { session.presentFromHome { isPresented = true } }
                else { isPresented = false }
            })
            .onChange(of: isPresented) { _, shown in
                if shown { home.finish(); home.expanded = true }
            }
            #if AURALIVA_DIAGNOSTICS
            .onChange(of: isPresented) { _, presented in
                AnimationDiagnostics.shared.frontPresentationChanged(isPresented: presented)
            }
            #endif
            .onChange(of: session.destination?.id) { _, id in
                guard id != nil else { return }
                if isPresented {
                    isPresented = false
                } else {
                    finishNavigation()
                }
            }
            .sheet(item: $playlist) { AddToPlaylistSheet(library: library, tracks: $0.tracks) }
    }

    private func finishNavigation() {
        home.expanded = false
        switch session.takeDestination() {
        case .page(let route): open(route)
        case .playlist(let batch): playlist = batch
        case nil: break
        }
    }
}
#endif
