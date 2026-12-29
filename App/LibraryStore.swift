import Foundation
import Combine
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var snapshot = LibrarySnapshot()
    // History updates the library UI without changing the player's queue metadata.
    @Published private(set) var catalogRevision: UInt64 = 0
    // Favorites and artwork update the catalog without changing queue IDs.
    private(set) var versionRevision: UInt64 = 0
    private let catalogWrites = DispatchQueue(label: "auraliva.catalog-writes", qos: .utility)
    private var queuedHistoryWrite: DispatchWorkItem?
    @Published var errorMessage: String?
    @Published private(set) var musicBrainzNotice: String?
    /// 更新封面 while it runs, and its report once it ends.
    @Published private(set) var coverProgress: CoverProgress?
    @Published var coverReport: CoverReport?
    @Published private(set) var importing = false
    @Published private(set) var progressText = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var scanSummary: String?
    let root: URL
    private let scanner: AudioScanner
    private var job: Task<Void, Never>?
    private var attemptedCatalogMigration = false
    private(set) var catalogMigrationJob: Task<Void, Never>?
    private(set) var albumLookupJob: Task<Void, Never>?
    private(set) var coverJob: Task<Void, Never>?
    private var indexURL: URL { root.appendingPathComponent("library.json") }
    private var backupURL: URL { root.appendingPathComponent("library.backup.json") }
    private var playbackURL: URL { root.appendingPathComponent("playback.json") }
    /// Resume point, queue, shuffle, and repeat. Not `@Published`, so playback ticks do not refresh the library UI.
    private(set) var playback = PlaybackState()
    /// Library-visible songs. A strictly lower-quality version of a recording
    /// is only reachable through that song's quality popup.
    var tracks: [Track] { visibleTracks }
    /// Every indexed file, including hidden lower-quality versions. Folder
    /// management and rescanning still need the original rows.
    var allTracks: [Track] { snapshot.tracks }
    private var filteredTracks: [Track]?
    var visibleTracks: [Track] { filteredTracks ?? snapshot.tracks }
    private static let emptyVersionIndex = TrackVersionIndex(tracks: [])
    private(set) var versionIndex = LibraryStore.emptyVersionIndex
    private let makeVersionIndex: ([Track]) -> TrackVersionIndex
    private var versionPreferences: [String: String] = [:]
    private var versionPreferencesURL: URL { root.appendingPathComponent("version-preferences.json") }
    /// ID → track index for render paths. Queues, playlists and pages used to
    /// linear-scan `tracks` for every ID on every view update — O(n²) on a
    /// large library. Edits rebuild the index. History updates replace one entry.
    private(set) var trackByID: [UUID: Track] = [:]
    /// Library-wide groupings the home, album and artist pages render.
    /// These used to be recomputed inside `LibraryView.body` — album
    /// grouping with localized sorts, a full-library filter per artist
    /// row — whenever the player published (play, pause, track change).
    private(set) var albumGroups: [AlbumGroup] = []
    /// `albumGroups` ordered most-recently-added first, for the home page.
    private(set) var recentAlbums: [AlbumGroup] = []
    /// Unique artist names, sorted the way the artist index presents them.
    private(set) var artistNames: [String] = []
    /// Tracks keyed by normalized artist name; see `tracks(forArtist:)`.
    private var artistTracks: [String: [Track]] = [:]
    private(set) var pinnedTracks: [Track] = []
    private(set) var favoriteSongIDs: [UUID] = []
    var favoriteSongsPlaylist: Playlist {
        Playlist(id: Playlist.favoriteSongsID, name: appText("喜爱歌曲"), trackIDs: favoriteSongIDs)
    }
    var displayedPlaylists: [Playlist] { [favoriteSongsPlaylist] + snapshot.playlists }

    func playlist(id: UUID) -> Playlist? {
        id == Playlist.favoriteSongsID ? favoriteSongsPlaylist : snapshot.playlists.first { $0.id == id }
    }
    private(set) var recentlyPlayed: [Track] = []
    /// Invalidated on catalog edits and plays.
    private var cachedSearch: (query: String, language: AppLanguage, results: SearchResults)?
    private let playbackCheckpoint = PlaybackCheckpoint()
    static let extensions = AudioScanner.extensions

    func track(_ id: UUID?) -> Track? {
        guard let id else { return nil }
        return trackByID[id]
    }

    /// The tracks for `ids`, in the order asked for, skipping unknown IDs.
    /// Hidden lower-quality versions resolve to their visible song and
    /// duplicates collapse, so playlists and queues always address the song
    /// the library actually shows.
    func tracks(for ids: [UUID]) -> [Track] {
        var members: [Track] = []
        versionIndex.forEachVisibleID(from: ids) { id in
            if let track = trackByID[id] { members.append(track) }
        }
        return members
    }

    /// Visible ID for a stored track ID, or nil when the ID is unknown.
    func visibleTrackID(for id: UUID) -> UUID? { versionIndex.visibleID(for: id) }

    func visibleTrack(for id: UUID) -> Track? {
        guard let id = visibleTrackID(for: id) else { return nil }
        return trackByID[id]
    }

    /// Maps stored IDs to visible song IDs, preserving order and removing
    /// duplicates produced by hidden versions of the same recording.
    func visibleTrackIDs(from ids: [UUID]) -> [UUID] { versionIndex.visibleIDs(from: ids) }

    private func versionAnchor(for track: Track) -> Track {
        visibleTrack(for: track.id) ?? track
    }

    /// The versions available for this song, highest quality first, with the
    /// visible anchor standing in for its own quality class.
    func versionChoices(for track: Track) -> [TrackVersionChoice] {
        versionIndex.choices(for: versionAnchor(for: track), in: snapshot.tracks)
    }

    /// Resolves one requested quality class. Unknown or unavailable classes
    /// fall back to the visible anchor.
    func versionSelection(for track: Track, qualityKey: String) -> TrackVersionSelection {
        versionIndex.selection(for: versionAnchor(for: track), qualityKey: qualityKey, in: snapshot.tracks)
    }

    /// Applies a remembered manual choice. A song without a stored choice
    /// starts at its visible (highest-quality) version.
    func preferredVersionSelection(for track: Track) -> TrackVersionSelection {
        let anchor = versionAnchor(for: track)
        let key = versionIndex.groupID(containing: anchor.id).flatMap { versionPreferences[$0] }
        return versionIndex.selection(for: anchor, qualityKey: key, in: snapshot.tracks)
    }

    /// Records the popup choice. Selecting the best class clears the override,
    /// so a later better version becomes the default again.
    func rememberVersion(_ qualityKey: String, for track: Track) {
        let anchor = versionAnchor(for: track)
        guard anchor.available, let groupID = versionIndex.groupID(containing: anchor.id) else { return }
        if anchor.versionQuality.key == qualityKey {
            guard versionPreferences.removeValue(forKey: groupID) != nil else { return }
        } else {
            guard versionPreferences[groupID] != qualityKey,
                  versionIndex.selection(for: anchor, qualityKey: qualityKey, in: snapshot.tracks).variantID != nil else { return }
            versionPreferences[groupID] = qualityKey
        }
        saveVersionPreferences()
    }

    func rememberedVersionQualityKey(for track: Track) -> String? {
        let anchor = versionAnchor(for: track)
        return versionIndex.groupID(containing: anchor.id).flatMap { versionPreferences[$0] }
    }

    private func loadVersionPreferences() {
        guard let data = try? Data(contentsOf: versionPreferencesURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        versionPreferences = decoded
    }

    private func saveVersionPreferences() {
        guard let data = try? JSONEncoder().encode(versionPreferences) else { return }
        try? data.write(to: versionPreferencesURL, options: .atomic)
    }

    /// The tracks credited to `artist`, in library order. Matching is by
    /// normalized name, the same comparison the artist pages used to run
    /// as a full-library filter for every row on every render.
    func tracks(forArtist artist: String) -> [Track] {
        artistTracks[AudioTags.normalized(artist)] ?? []
    }

    /// Memoized for the current catalog. `LibraryView` calls this from `body`;
    /// play/pause must not regroup the library on every refresh.
    func searchResults(matching query: String) -> SearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = AppLanguage.current.resolved
        if let cachedSearch, cachedSearch.query == trimmed, cachedSearch.language == language { return cachedSearch.results }
        let results = SearchResults.group(tracks: tracks, playlists: displayedPlaylists, query: trimmed)
        cachedSearch = (trimmed, language, results)
        return results
    }

    /// Use the same relationships that normalized the snapshot's user state.
    private func rebuildDerived(using index: TrackVersionIndex) {
        versionIndex = index
        trackByID = Dictionary(snapshot.tracks.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let all = index.visibleTracks(in: snapshot.tracks)
        filteredTracks = index.hasHiddenTracks ? all : nil
        albumGroups = AlbumGroup.groups(all)
        recentAlbums = albumGroups.sorted { $0.latest > $1.latest }
        artistNames = Array(Set(all.flatMap(\.artistNames)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var byArtist: [String: [Track]] = [:]
        for track in all {
            for name in track.artistNames {
                byArtist[AudioTags.normalized(name), default: []].append(track)
            }
        }
        artistTracks = byArtist
        pinnedTracks = all.filter(\.isPinned)
        favoriteSongIDs = Self.orderedFavorites(all).map(\.id)
        recentlyPlayed = all.filter { $0.lastPlayed != nil }
            .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
    }

    init(root: URL? = nil, defaults: UserDefaults = .standard,
         makeVersionIndex: @escaping ([Track]) -> TrackVersionIndex = { TrackVersionIndex(tracks: $0) }) {
        self.makeVersionIndex = makeVersionIndex
        self.defaults = defaults
        self.root = root ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music", isDirectory: true)
        self.scanner = AudioScanner(root: self.root)
        do {
            try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
            var recoveredBackup = false
            if FileManager.default.fileExists(atPath: indexURL.path) {
                do {
                    snapshot = try JSONDecoder().decode(LibrarySnapshot.self, from: Data(contentsOf: indexURL))
                } catch {
                    // A corrupt main file must not take the whole library
                    // with it: fall back to the last known-good backup and
                    // rewrite the main file from it.
                    guard let data = try? Data(contentsOf: backupURL),
                          let recovered = try? JSONDecoder().decode(LibrarySnapshot.self, from: data) else { throw error }
                    snapshot = recovered
                    errorMessage = appText("资料库主文件损坏，已从备份恢复")
                    recoveredBackup = true
                }
            }
            let index = makeVersionIndex(snapshot.tracks)
            let normalized = index.normalizingUserState(snapshot.tracks)
            if let normalized { snapshot.tracks = normalized }
            rebuildDerived(using: index)
            // Only legacy libraries can supply a seed. Never follow the name again.
            let seed = snapshot.didSeedFavoriteSongs ? nil : snapshot.playlists.first { Self.isFavoriteSongsName($0.name) }
            if recoveredBackup || seed != nil {
                var initial = snapshot
                initial.didSeedFavoriteSongs = true
                if let seed { addFavorites(seed.trackIDs, to: &initial) }
                if persist(initial), normalized != nil { catalogRevision &+= 1 }
            } else if !snapshot.didSeedFavoriteSongs {
                // A new library will store the marker on its first write.
                snapshot.didSeedFavoriteSongs = true
            }
            loadVersionPreferences()
            loadPlayback()
        } catch { errorMessage = appText("资料库读取失败：%@", "\(error.localizedDescription)") }
    }

    private func loadPlayback() {
        if let data = try? Data(contentsOf: playbackURL),
           let state = try? JSONDecoder().decode(PlaybackState.self, from: data) {
            playback = state
            return
        }
        playback = PlaybackState(currentID: snapshot.currentID, position: snapshot.position, queueIDs: snapshot.queueIDs)
        if playback.currentID != nil || playback.position != 0 || !playback.queueIDs.isEmpty {
            writePlaybackFile()
        }
    }

    func url(for track: Track) -> URL {
        if let id = track.folderID, let folder = snapshot.folders.first(where: { $0.id == id }),
           let base = try? resolve(folder), let path = track.relativePath {
            return base.appendingPathComponent(path)
        }
        return root.appendingPathComponent(track.filename)
    }

    func resolve(_ folder: MusicFolder) throws -> URL {
        var stale = false
        let resolved = try URL(resolvingBookmarkData: folder.bookmark, options: .withoutUI,
                               relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale { noteResolvedBookmark(for: folder.id, url: resolved, stale: true) }
        return resolved
    }

    /// Rewrites a security-scoped bookmark after the system reports it stale. A fresh bookmark is left untouched.
    func noteResolvedBookmark(for id: UUID, url: URL, stale: Bool) {
        guard stale else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        var updated = snapshot
        guard let index = updated.folders.firstIndex(where: { $0.id == id }), updated.folders[index].bookmark != data else { return }
        updated.folders[index].bookmark = data
        persist(updated)
    }

    @discardableResult
    private func persist(_ candidate: LibrarySnapshot) -> Bool {
        do {
            var candidate = candidate
            var tracksChanged = snapshot.tracks != candidate.tracks
            var index = versionIndex
            let regroup = tracksChanged && !TrackVersionIndex.canReuse(from: snapshot.tracks, to: candidate.tracks)
            if tracksChanged {
                if regroup { index = makeVersionIndex(candidate.tracks) }
                if let normalized = index.normalizingUserState(candidate.tracks) {
                    candidate.tracks = normalized
                    tracksChanged = snapshot.tracks != normalized
                }
            }
            candidate.version = LibrarySnapshot.currentVersion
            // Order edits after any in-flight play history write to the same file.
            let file = indexURL, backup = backupURL
            try catalogWrites.sync { try Self.writeCatalog(candidate, to: file, backup: backup) }
            queuedHistoryWrite = nil
            snapshot = candidate
            cachedSearch = nil // Playlist-only edits change search results too.
            if tracksChanged {
                rebuildDerived(using: index)
                if regroup { versionRevision &+= 1 }
                catalogRevision &+= 1
            }
            return true
        } catch { errorMessage = appText("资料库保存失败：%@", "\(error.localizedDescription)"); return false }
    }

    /// Keeps the last known-good main file as `library.backup.json` before
    /// it is replaced. A file that no longer decodes never rotates in, so a
    /// corrupt main cannot overwrite a good backup.
    private nonisolated static func writeCatalog(_ candidate: LibrarySnapshot, to file: URL, backup: URL) throws {
        if let data = try? Data(contentsOf: file),
           (try? JSONDecoder().decode(LibrarySnapshot.self, from: data)) != nil {
            try? data.write(to: backup, options: .atomic)
        }
        try JSONEncoder().encode(candidate).write(to: file, options: .atomic)
    }

    private func saveHistoryLater() {
        // A newer snapshot contains all earlier plays. Pending work can be
        // skipped, while an in-flight write always finishes in serial order.
        queuedHistoryWrite?.cancel()
        let item = DispatchWorkItem { @Sendable [weak self, value = snapshot, file = indexURL, backup = backupURL] in
            do {
                try Self.writeCatalog(value, to: file, backup: backup)
            } catch {
                let message = appText("资料库保存失败：%@", error.localizedDescription)
                Task { @MainActor [weak self] in self?.errorMessage = message }
            }
        }
        queuedHistoryWrite = item
        catalogWrites.async(execute: item)
    }

    func flushPlayHistory() {
        queuedHistoryWrite?.wait()
        queuedHistoryWrite = nil
    }

    func remember(id: UUID?, position: Double) {
        playback.currentID = id
        playback.position = position.isFinite ? max(0, position) : 0
        writePlaybackFile()
    }

    func rememberQueue(_ ids: [UUID], contextOrder: [UUID]? = nil, shuffle: Bool? = nil) {
        playback.queueIDs = ids
        if let contextOrder { playback.contextOrder = contextOrder }
        if let shuffle { playback.shuffle = shuffle }
        writePlaybackFile()
    }

    func rememberTransport(shuffle: Bool, repeatMode: RepeatMode) {
        playback.shuffle = shuffle
        playback.repeatMode = repeatMode
        writePlaybackFile()
    }

    private func writePlaybackFile() {
        playbackCheckpoint.writeNow(playback, to: playbackURL)
    }

    /// Switches and ticks update memory immediately. Pause, seek and
    /// backgrounding still wait for the latest position via remember().
    func checkpointPlayback(id: UUID?, position: Double) {
        playback.currentID = id
        playback.position = position.isFinite ? max(0, position) : 0
        playbackCheckpoint.writeLater(playback, to: playbackURL)
    }
    /// Only the app catalog and thumbnail cache are written. Never resolves an audio URL.
    @discardableResult
    func applyMusicBrainz(_ candidate: ReleaseCandidate, reviewed track: Track,
                         client: MusicBrainzClient = .shared) async throws -> Bool {
        guard !importing, trackByID[track.id] == track else {
            throw MusicBrainzApplyError.changed
        }
        var artwork: String?
        var coverNotice: String?
        if track.artworkFilename == nil {
            do {
                if let data = try await client.frontCover(for: candidate) {
                    try Task.checkCancellation()
                    artwork = await scanner.storeThumbnail(data: data)
                    if artwork == nil { coverNotice = appText("信息已保存；封面无法读取，保持无封面。") }
                }
            } catch is CancellationError { throw CancellationError() }
            catch let error as URLError where error.code == .cancelled { throw error }
            catch { coverNotice = appText("信息已保存；封面下载失败，可稍后重试。") }
        }
        // Recheck after network/thumbnail suspension so a scan, deletion or edit cannot be overwritten.
        guard !Task.isCancelled, !importing, trackByID[track.id] == track,
              let index = snapshot.tracks.firstIndex(where: { $0.id == track.id }) else {
            if let artwork { try? FileManager.default.removeItem(at: root.appendingPathComponent(artwork)) }
            throw MusicBrainzApplyError.changed
        }
        var updated = snapshot
        updated.tracks[index] = ReleaseMatching.applying(candidate, to: track)
        if let artwork { updated.tracks[index].artworkFilename = artwork }
        guard persist(updated) else {
            if let artwork { try? FileManager.default.removeItem(at: root.appendingPathComponent(artwork)) }
            return false
        }
        musicBrainzNotice = coverNotice
        return true
    }

    /// Only an explicit preference enables automatic metadata requests.
    private let defaults: UserDefaults
    static let albumLookupKey = "autoAlbumLookup"
    static let defaultAlbumLookup = false
    /// Bumped when matching improves, so songs looked up under older rules are asked once more.
    /// 2: traditional and simplified Chinese match. 3: covers from Apple's catalog.
    static let albumLookupRules = 3
    private var albumLookupEnabled: Bool {
        defaults.object(forKey: Self.albumLookupKey) as? Bool ?? Self.defaultAlbumLookup
    }

    /// Starts the background lookup unless one is already running; a running
    /// one picks up songs added since, as it re-reads the library each step.
    func startAlbumLookup(client: MusicBrainzClient = .shared) {
        guard !ScreenshotFixture.enabled, albumLookupEnabled, albumLookupJob == nil else { return }
        albumLookupJob = Task {
            await lookUpAlbums(client: client)
            albumLookupJob = nil
        }
    }

    /// The next song to ask MusicBrainz about: one with no album tag, or one
    /// whose album has no artwork on any of its songs. Each is asked once per
    /// version of the matching rules. `skipped` holds songs and albums whose
    /// cover failed to download in this pass.
    private func nextAlbumLookup(skipping skipped: Set<String>) -> Track? {
        let covered = Set(tracks.filter { $0.artworkFilename != nil }.map(\.albumID))
        return tracks.first {
            $0.available && !skipped.contains($0.id.uuidString) && !skipped.contains($0.albumID)
                && !($0.albumLookedUp == true && ($0.albumLookupRules ?? 1) >= Self.albumLookupRules)
                && ReleaseMatching.known($0.title)
                && ReleaseMatching.known($0.artist) && (!$0.hasAlbum || !covered.contains($0.albumID))
        }
    }

    /// Fills what tags left blank, one song at a time: see `lookUp`. Nothing
    /// found leaves the song a single named after itself, with the
    /// placeholder cover. A song whose search or cover went unanswered keeps
    /// what was found, stays unmarked for the next launch and is passed
    /// over, so one unreachable service never holds up the rest. When
    /// MusicBrainz and every cover service asked all fail the device is taken
    /// to be offline and the pass stops. Turning the switch off stops it after
    /// the current song. Only the app catalog and thumbnail cache are written.
    func lookUpAlbums(client: MusicBrainzClient = .shared) async {
        var skipped = Set<String>()
        while !Task.isCancelled, albumLookupEnabled {
            while importing {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            // An import can outlast the user's choice to turn lookup off.
            guard !Task.isCancelled, albumLookupEnabled,
                  let track = nextAlbumLookup(skipping: skipped) else { return }
            let lookup = await lookUp(track, client: client, skipping: skipped)
            if lookup.offline { return }
            if !lookup.complete { skipped.formUnion([track.id.uuidString, lookup.updated.albumID]) }
            if save(lookup, for: track) == .failed { return }
        }
    }

    /// One song's lookup, and what each service said, for `CoverUpdate`.
    /// A search or cover request that went unanswered leaves the song unmarked.
    private struct AlbumLookup {
        var updated: Track
        var fillsAlbum: Bool
        var artwork: String?
        var searchFailed = false
        /// The album's cover already failed earlier in this pass.
        var skipped = false
        var asked: [CoverSource] = []
        var failed: [CoverSource] = []
        /// A service lists the album or song, without an image.
        var listedWithoutImage = false
        /// A catalog has the same title by this other artist and nothing by the song's.
        var otherArtist: String?
        var complete: Bool { !searchFailed && !skipped && failed.isEmpty }
        /// MusicBrainz and every cover service asked went unanswered.
        var offline: Bool { searchFailed && (skipped || (!asked.isEmpty && failed.count == asked.count)) }

        /// Found first; a listing by the song's own artist outweighs a title
        /// by someone else; then unanswered services, since they may hold it.
        func result(subject: String, artist: String) -> CoverUpdate {
            if artwork != nil { return .found }
            if !listedWithoutImage, let otherArtist { return .otherArtist(found: otherArtist, local: artist) }
            let down = (searchFailed ? [CoverSource.musicBrainz] : []) + failed
            if !down.isEmpty { return .unreachable(down.map(\.rawValue)) }
            return listedWithoutImage ? .noImage(subject) : .notFound(subject)
        }
    }

    /// Asks MusicBrainz for the song: an untagged song gets the album
    /// `ReleaseMatching.automaticAlbum` picks. A song with no artwork on its
    /// album gets that release's Cover Art Archive front, else the first
    /// cover Apple and then NetEase have for the same artist and album, or
    /// for a song with no album, for an album they list the same song under.
    /// A failed search still asks the catalogs with what the tags say.
    private func lookUp(_ track: Track, client: MusicBrainzClient, skipping skipped: Set<String>) async -> AlbumLookup {
        let fillsAlbum = !track.hasAlbum
        var release: ReleaseCandidate?
        var searchFailed = false
        do {
            let candidates = try await client.candidates(for: track)
            release = fillsAlbum ? ReleaseMatching.automaticAlbum(candidates) : ReleaseMatching.automaticCover(candidates)
        } catch { searchFailed = true }
        let updated = release.map { fillsAlbum ? ReleaseMatching.fillingAlbum($0, to: track) : track } ?? track
        var lookup = AlbumLookup(updated: updated, fillsAlbum: fillsAlbum, searchFailed: searchFailed)
        lookup.skipped = updated.hasAlbum && skipped.contains(updated.albumID)
        guard !lookup.skipped, track.artworkFilename == nil,
              !tracks.contains(where: { $0.albumID == updated.albumID && $0.artworkFilename != nil }) else { return lookup }
        var data: Data?
        if let release {
            lookup.asked.append(.coverArtArchive)
            do {
                data = try await client.frontCover(for: release)
                if data == nil { lookup.listedWithoutImage = true }
            } catch { lookup.failed.append(.coverArtArchive) }
        }
        let artist = updated.hasAlbum ? updated.albumArtistName : track.artist
        let catalogs: [(CoverSource, () async throws -> CatalogAnswer)] = updated.hasAlbum
            ? [(.apple, { try await client.appleCover(artist: artist, album: updated.album) }),
               (.netease, { try await client.neteaseCover(artist: artist, album: updated.album) })]
            : [(.apple, { try await client.appleSongCover(title: track.title, artist: artist) }),
               (.netease, { try await client.neteaseSongCover(title: track.title, artist: artist) })]
        for (source, ask) in catalogs where data == nil {
            lookup.asked.append(source)
            do {
                switch try await ask() {
                case .cover(let image): data = image
                case .noImage: lookup.listedWithoutImage = true
                case .otherArtist(let name): lookup.otherArtist = lookup.otherArtist ?? name
                case .nothing: break
                }
            } catch { lookup.failed.append(source) }
        }
        if let data, let artwork = await scanner.storeThumbnail(data: data) {
            lookup.artwork = artwork
            lookup.failed = []
        }
        return lookup
    }

    private enum LookupSave { case saved, changed, failed }

    /// Writes a lookup to the song and, for a tagged album, the album's other
    /// songs without artwork. A scan or edit during the requests wins; the
    /// song is asked again from its new state.
    private func save(_ lookup: AlbumLookup, for track: Track) -> LookupSave {
        func discard() {
            if let artwork = lookup.artwork { try? FileManager.default.removeItem(at: root.appendingPathComponent(artwork)) }
        }
        guard !Task.isCancelled, !importing, trackByID[track.id] == track else { discard(); return .changed }
        if !lookup.complete, lookup.artwork == nil, lookup.updated == track { return .saved }
        var s = snapshot
        for i in s.tracks.indices where s.tracks[i].id == track.id
            || (!lookup.fillsAlbum && s.tracks[i].albumID == track.albumID) {
            if s.tracks[i].id == track.id { s.tracks[i] = lookup.updated }
            if s.tracks[i].artworkFilename == nil, let artwork = lookup.artwork { s.tracks[i].artworkFilename = artwork }
            if !lookup.complete { continue }
            s.tracks[i].albumLookedUp = true
            s.tracks[i].albumLookupRules = Self.albumLookupRules
        }
        guard persist(s) else { discard(); return .failed }
        if lookup.artwork != nil { ArtworkCache.shared.removeAll() }
        return .saved
    }

    /// Songs that can be checked and looked up together: a missing album name
    /// or a missing cover, with a title and artist to search on.
    var batchFillTargets: [Track] {
        tracks.filter {
            $0.available && ReleaseMatching.known($0.title) && ReleaseMatching.known($0.artist)
                && (!$0.hasAlbum || $0.artworkFilename == nil)
        }
    }

    /// Looks up the checked songs one after another on the shared client.
    /// An offline pass stops; one unanswered song does not.
    func startBatchFill(_ targets: [Track], client: MusicBrainzClient = .shared) {
        guard coverJob == nil, !targets.isEmpty else { return }
        coverProgress = CoverProgress(done: 0, total: targets.count, label: appText("正在补全"))
        coverJob = Task {
            await fillBatch(targets, client: client)
            coverProgress = nil
            coverJob = nil
        }
    }

    func fillBatch(_ targets: [Track], client: MusicBrainzClient = .shared) async {
        var items: [CoverReportItem] = []
        for target in targets {
            if Task.isCancelled { break }
            let track = trackByID[target.id] ?? target
            let lookup = await lookUp(track, client: client, skipping: [])
            let updated = lookup.updated
            items.append(CoverReportItem(id: track.id.uuidString, title: updated.hasAlbum ? updated.album : track.title,
                                         artist: updated.hasAlbum ? updated.albumArtistName : track.artist,
                                         result: lookup.result(subject: updated.hasAlbum ? updated.album : "\(track.title) - \(track.artist)",
                                                               artist: updated.hasAlbum ? updated.albumArtistName : track.artist)))
            if lookup.offline { break }
            if save(lookup, for: track) == .failed { break }
            coverProgress?.done += 1
        }
        if !items.isEmpty { coverReport = CoverReport(title: appText("补全结果"), items: items) }
    }

    /// One song per album, and each song with no album, that still shows the
    /// placeholder: what 更新缺失封面 asks about.
    var coverTargets: [Track] {
        var seen = Set<String>()
        return tracks.filter { $0.available && $0.artworkFilename == nil && seen.insert($0.albumID).inserted }
    }

    /// The song 更新封面 asks about for an album, when none of its songs has a cover.
    static func coverTarget(_ album: [Track]) -> Track? {
        album.contains { $0.artworkFilename != nil } ? nil : album.first
    }

    /// 更新封面 for one song or album, or 更新缺失封面 for `coverTargets`, one
    /// at a time. The report lists every one with its result.
    func startCoverUpdate(_ targets: [Track], client: MusicBrainzClient = .shared) {
        guard coverJob == nil, !targets.isEmpty else { return }
        coverProgress = CoverProgress(done: 0, total: targets.count)
        coverJob = Task {
            var items: [CoverReportItem] = []
            for target in targets {
                guard !Task.isCancelled else { break }
                let track = trackByID[target.id] ?? target
                var result: CoverUpdate? = .found
                if track.artworkFilename == nil { result = await updateCover(track, client: client) }
                guard !Task.isCancelled else { break }
                if let result {
                    items.append(CoverReportItem(id: track.albumID, title: track.albumTitle,
                                                 artist: track.albumArtistName, result: result))
                }
                coverProgress?.done += 1
            }
            coverProgress = nil
            coverJob = nil
            if !items.isEmpty { coverReport = CoverReport(items: items) }
        }
    }

    /// Stops 更新缺失封面 after the current request; what was found is kept.
    func stopCoverUpdate() { coverJob?.cancel() }

    /// The background lookup's steps for one song and its album, asked again
    /// even if it was looked up before and whether or not the switch is on.
    /// Nil when the catalog could not be saved, which `errorMessage` reports.
    func updateCover(_ track: Track, client: MusicBrainzClient = .shared) async -> CoverUpdate? {
        guard ReleaseMatching.known(track.title) else { return .incomplete(appText("歌名")) }
        guard ReleaseMatching.known(track.artist) else { return .incomplete(appText("艺人")) }
        // Another song of the album already has a cover: share it.
        if track.hasAlbum,
           let cover = tracks.first(where: { $0.albumID == track.albumID && $0.artworkFilename != nil })?.artworkFilename {
            var s = snapshot
            for i in s.tracks.indices where s.tracks[i].albumID == track.albumID && s.tracks[i].artworkFilename == nil {
                s.tracks[i].artworkFilename = cover
            }
            return persist(s) ? .found : nil
        }
        let lookup = await lookUp(track, client: client, skipping: [])
        switch save(lookup, for: track) {
        case .failed: return nil
        case .changed: return trackByID[track.id]?.artworkFilename != nil ? .found : .changed
        case .saved:
            let updated = lookup.updated
            return lookup.result(subject: updated.hasAlbum ? updated.album : "\(track.title) - \(track.artist)",
                                 artist: updated.hasAlbum ? updated.albumArtistName : track.artist)
        }
    }

    func togglePin(_ track: Track) {
        var s = snapshot
        guard let id = visibleTrackID(for: track.id), let i = versionIndex.position(for: id) else { return }
        s.tracks[i].isPinned.toggle(); persist(s)
    }

    // Adapted from NeoMusic v0.3.4, SongLibrary.orderedFavorites (GPL-3.0).
    private static func orderedFavorites(_ songs: [Track]) -> [Track] {
        songs.enumerated().filter { $0.element.isFavorite }.sorted { lhs, rhs in
            switch (lhs.element.favoriteAddedAt, rhs.element.favoriteAddedAt) {
            case let (a?, b?) where a != b: return a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    static func isFavoriteSongsName(_ name: String) -> Bool {
        let key = name.filter { !$0.isWhitespace }.lowercased()
        return key == "favoritesongs" || key == "喜爱歌曲"
    }

    /// A batch keeps its visible order, ahead of older favorites. Duplicate
    /// entries and alternate qualities never move an already-favorited song.
    @discardableResult
    private func addFavorites(_ ids: [UUID], to candidate: inout LibrarySnapshot) -> Bool {
        let newest = favoriteSongIDs.first.flatMap { trackByID[$0]?.favoriteAddedAt } ?? .distantPast
        let indices = visibleTrackIDs(from: ids).compactMap { versionIndex.position(for: $0) }
            .filter { !candidate.tracks[$0].isFavorite }
        guard !indices.isEmpty else { return false }
        let first = max(Date(), newest.addingTimeInterval(Double(indices.count) * 0.001))
        for (offset, index) in indices.enumerated() {
            candidate.tracks[index].favoriteAddedAt = first.addingTimeInterval(-Double(offset) * 0.001)
        }
        return true
    }

    func toggleFavorite(_ track: Track) {
        guard let current = visibleTrack(for: track.id) else { return }
        setFavorite(current, !current.isFavorite)
    }

    func setFavorite(_ track: Track, _ value: Bool) {
        guard let id = visibleTrackID(for: track.id), let index = versionIndex.position(for: id),
              snapshot.tracks[index].isFavorite != value else { return }
        var updated = snapshot
        if value { addFavorites([id], to: &updated) }
        else { updated.tracks[index].favoriteAddedAt = nil }
        persist(updated)
    }

    @discardableResult
    func createPlaylist(_ name: String) -> Playlist? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var s = snapshot
        let list = Playlist(name: name); s.playlists.append(list)
        return persist(s) ? list : nil
    }
    func add(_ track: Track, to playlist: Playlist) {
        add([track], to: playlist)
    }

    func add(_ tracks: [Track], to playlist: Playlist) {
        var s = snapshot
        if playlist.isFavoriteSongs {
            if addFavorites(tracks.map(\.id), to: &s) { persist(s) }
            return
        }
        guard let i = s.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        var ids = s.playlists[i].trackIDs
        var existing = Set(ids.lazy.map { self.visibleTrackID(for: $0) ?? $0 })
        let originalCount = ids.count
        for track in tracks {
            let id = visibleTrackID(for: track.id) ?? track.id
            guard existing.insert(id).inserted else { continue }
            ids.append(id)
        }
        guard ids.count != originalCount else { return }
        s.playlists[i].trackIDs = ids
        persist(s)
    }
    func removePlaylist(_ playlist: Playlist) {
        guard !playlist.isFavoriteSongs else { return }
        var s = snapshot
        let cover = s.playlists.first { $0.id == playlist.id }?.customArtworkFilename
        s.playlists.removeAll { $0.id == playlist.id }
        if persist(s), let cover { try? FileManager.default.removeItem(at: root.appendingPathComponent(cover)) }
    }
    func removeFromPlaylist(_ track: Track, playlist: Playlist) {
        if playlist.isFavoriteSongs { setFavorite(track, false); return }
        var s = snapshot
        guard let i = s.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        let removedID = visibleTrackID(for: track.id) ?? track.id
        s.playlists[i].trackIDs.removeAll { (visibleTrackID(for: $0) ?? $0) == removedID }
        if let cover = s.playlists[i].coverTrackID,
           (visibleTrackID(for: cover) ?? cover) == removedID {
            s.playlists[i].coverTrackID = nil
        }
        persist(s)
    }

    func rename(_ playlist: Playlist, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var s = snapshot
        guard let i = s.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        s.playlists[i].name = name
        persist(s)
    }

    func moveTracks(in playlist: Playlist, displayed: [UUID], from offsets: IndexSet, to destination: Int) {
        var ids = displayed
        let moving = offsets.sorted().compactMap { ids.indices.contains($0) ? ids[$0] : nil }
        for index in offsets.sorted(by: >) where ids.indices.contains(index) { ids.remove(at: index) }
        let insertion = min(max(0, destination - offsets.filter { $0 < destination }.count), ids.count)
        ids.insert(contentsOf: moving, at: insertion)
        let shown = Set(displayed)
        let hidden = playlist.trackIDs.filter { !shown.contains($0) }
        var s = snapshot
        guard let i = s.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        s.playlists[i].trackIDs = ids + hidden
        persist(s)
    }

    func setCover(_ track: Track, for playlist: Playlist) {
        var s = snapshot
        guard let i = s.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        let visibleID = visibleTrackID(for: track.id) ?? track.id
        guard s.playlists[i].trackIDs.contains(where: { (visibleTrackID(for: $0) ?? $0) == visibleID }) else { return }
        let previous = s.playlists[i].customArtworkFilename
        s.playlists[i].customArtworkFilename = nil
        s.playlists[i].coverTrackID = visibleID
        if persist(s), let previous { try? FileManager.default.removeItem(at: root.appendingPathComponent(previous)) }
    }

    @discardableResult
    func setPlaylistArtwork(_ data: Data, for playlist: Playlist) -> Bool {
        guard data.count <= 20_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1000,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { errorMessage = appText("无法读取封面图片，请选择 20MB 以内的图片。"); return false }
        var s = snapshot
        guard let i = s.playlists.firstIndex(where: { $0.id == playlist.id }) else { return false }
        let name = "playlist-" + UUID().uuidString + ".jpg"
        let url = root.appendingPathComponent(name)
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { return false }
        let previous = s.playlists[i].customArtworkFilename
        s.playlists[i].customArtworkFilename = name
        guard persist(s) else { try? FileManager.default.removeItem(at: url); return false }
        if let previous { try? FileManager.default.removeItem(at: root.appendingPathComponent(previous)) }
        ArtworkCache.shared.removeAll()
        return true
    }

    func resetPlaylistArtwork(_ playlist: Playlist) {
        var s = snapshot
        guard let i = s.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        let previous = s.playlists[i].customArtworkFilename
        s.playlists[i].customArtworkFilename = nil
        s.playlists[i].coverTrackID = nil
        if persist(s), let previous { try? FileManager.default.removeItem(at: root.appendingPathComponent(previous)) }
        ArtworkCache.shared.removeAll()
    }

    /// Every directory with direct audio children becomes one playlist, preserving
    /// user-defined folders instead of inferring grouping from album tags.
    func createPlaylistsFromFolder(_ folder: MusicFolder) {
        let members = tracks.filter { $0.folderID == folder.id && $0.available }
        let groups = Dictionary(grouping: members) { (($0.relativePath ?? "") as NSString).deletingLastPathComponent }
        var s = snapshot
        for directory in groups.keys.sorted() {
            let songs = (groups[directory] ?? []).sorted { ($0.relativePath ?? "") < ($1.relativePath ?? "") }
            let i: Int
            if let existing = s.playlists.firstIndex(where: { $0.sourceFolderID == folder.id && $0.sourceDirectory == directory }) {
                i = existing
            } else {
                var list = Playlist(name: directory.isEmpty ? folder.name : directory)
                list.sourceFolderID = folder.id
                list.sourceDirectory = directory
                s.playlists.append(list)
                i = s.playlists.count - 1
            }
            let known = Set(s.playlists[i].trackIDs)
            s.playlists[i].trackIDs += songs.map(\.id).filter { !known.contains($0) }
        }
        if persist(s) { scanSummary = appText("已按文件夹整理 %@ 个歌单，共 %@ 首歌曲", "\(groups.count)", "\(members.count)") }
    }

    func startFolderPlaylists(_ urls: [URL]) {
        guard !importing else { return }
        job = Task {
            for url in urls {
                if Task.isCancelled { break }
                await addFolder(url)
                if Task.isCancelled { break }
                if let folder = snapshot.folders.first(where: { (try? resolve($0).standardizedFileURL) == url.standardizedFileURL }), folder.lastScan != nil {
                    createPlaylistsFromFolder(folder)
                }
            }
        }
    }

    /// A row needs a count, at most four mosaic tiles and one menu preview.
    /// Resolve the full track list only when a playlist action is invoked.
    func playlistPreview(for playlist: Playlist) -> (count: Int, tiles: [Track], cover: Track?) {
        if playlist.isFavoriteSongs { return (favoriteSongIDs.count, [], nil) }
        var count = 0
        var tiles: [Track] = []
        var cover = playlist.coverTrackID.flatMap { visibleTrack(for: $0) }
        versionIndex.forEachVisibleID(from: playlist.trackIDs) { id in
            count += 1
            guard tiles.count < 4 || cover == nil, let member = trackByID[id] else { return }
            if tiles.count < 4 { tiles.append(member) }
            if cover == nil, member.artworkFilename != nil { cover = member }
        }
        return (count, tiles, cover ?? tiles.first)
    }

    func coverTrack(for playlist: Playlist, members: [Track]) -> Track? {
        if playlist.isFavoriteSongs { return nil }
        if let id = playlist.coverTrackID, let track = visibleTrack(for: id) { return track }
        return members.first { $0.artworkFilename != nil } ?? members.first
    }

    func recordPlay(id: UUID) {
        guard let id = visibleTrackID(for: id), let index = versionIndex.position(for: id) else { return }
        var played = snapshot.tracks[index]
        let now = Date()
        played.playCount += 1
        played.lastPlayed = now

        // History does not change group membership or album/artist sort keys.
        // Update each cached value, including both orderings of the albums.
        func update(_ tracks: inout [Track]) {
            if let i = tracks.firstIndex(where: { $0.id == id }) { tracks[i] = played }
        }
        let album = played.albumID
        if let i = albumGroups.firstIndex(where: { $0.id == album }) { update(&albumGroups[i].tracks) }
        if let i = recentAlbums.firstIndex(where: { $0.id == album }) { update(&recentAlbums[i].tracks) }
        for name in played.artistNames {
            update(&artistTracks[AudioTags.normalized(name), default: []])
        }
        if let position = versionIndex.visiblePosition(for: id) { filteredTracks?[position] = played }
        if played.isPinned { update(&pinnedTracks) }
        recentlyPlayed.removeAll { $0.id == id }
        let insertion = recentlyPlayed.firstIndex { ($0.lastPlayed ?? .distantPast) <= now } ?? recentlyPlayed.count
        recentlyPlayed.insert(played, at: insertion)
        trackByID[id] = played
        cachedSearch = nil
        var next = snapshot
        next.version = LibrarySnapshot.currentVersion
        next.tracks[index] = played
        snapshot = next
        saveHistoryLater()
    }

    func startImportPlaylists(_ urls: [URL]) {
        guard !importing else { return }
        var notes: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let text = PlaylistExchange.read(url) else {
                notes.append(appText("%@ 无法读取", "\(url.lastPathComponent)"))
                continue
            }
            let entries = PlaylistExchange.parse(text)
            let name = url.deletingPathExtension().lastPathComponent
            guard let list = createPlaylist(name) else { continue }
            var matched = 0
            var added = Set<UUID>()
            for entry in entries {
                if let track = PlaylistExchange.match(entry, in: allTracks) {
                    matched += 1
                    let id = visibleTrackID(for: track.id) ?? track.id
                    guard !added.contains(id), let index = snapshot.playlists.firstIndex(where: { $0.id == list.id }) else { continue }
                    // Preserve per-entry saves. A failed write can be retried by a later duplicate.
                    var candidate = snapshot
                    candidate.playlists[index].trackIDs.append(id)
                    if persist(candidate) { added.insert(id) }
                }
            }
            notes.append(appText("%@：匹配 %@ 首，未匹配 %@ 条", "\(name)", "\(matched)", "\(entries.count - matched)"))
        }
        if !notes.isEmpty { scanSummary = notes.joined(separator: "\n") }
    }

    func remove(_ track: Track) {
        var s = snapshot
        s.tracks.removeAll { $0.id == track.id }
        for i in s.playlists.indices {
            s.playlists[i].trackIDs.removeAll { $0 == track.id }
            if s.playlists[i].coverTrackID == track.id { s.playlists[i].coverTrackID = nil }
        }
        if let folderID = track.folderID, let path = track.relativePath,
           let i = s.folders.firstIndex(where: { $0.id == folderID }) { s.folders[i].excludedPaths.append(path) }
        playback.queueIDs.removeAll { $0 == track.id }
        playback.contextOrder.removeAll { $0 == track.id }
        if playback.currentID == track.id { playback.currentID = nil; playback.position = 0 }
        writePlaybackFile()
        s.currentID = playback.currentID
        s.position = playback.position
        s.queueIDs = playback.queueIDs
        if persist(s), RemovalNotice.deletesAppCopy(track) {
            do { try FileManager.default.removeItem(at: root.appendingPathComponent(track.filename)) }
            catch { errorMessage = appText("条目已移除，副本清理失败：%@", "\(error.localizedDescription)") }
            ArtworkCache.shared.removeAll()
        }
    }

    /// Drops songs whose source file is already gone. Does not delete files,
    /// and does not exclude the path, so a file that returns is scanned again.
    /// Available songs in `tracks` are ignored.
    func removeMissing(_ tracks: [Track]) {
        let requested = Set(tracks.filter { !$0.available }.map(\.id))
        guard !requested.isEmpty else { return }
        var s = snapshot
        let removing = Set(s.tracks.filter { requested.contains($0.id) && !$0.available }.map(\.id))
        guard !removing.isEmpty else { return }
        s.tracks.removeAll { removing.contains($0.id) }
        for i in s.playlists.indices {
            s.playlists[i].trackIDs.removeAll { removing.contains($0) }
            if let cover = s.playlists[i].coverTrackID, removing.contains(cover) {
                s.playlists[i].coverTrackID = nil
            }
        }
        playback.queueIDs.removeAll { removing.contains($0) }
        playback.contextOrder.removeAll { removing.contains($0) }
        if let current = playback.currentID, removing.contains(current) {
            playback.currentID = nil
            playback.position = 0
        }
        writePlaybackFile()
        s.currentID = playback.currentID
        s.position = playback.position
        s.queueIDs = playback.queueIDs
        persist(s)
    }

    func addFolder(_ url: URL) async {
        guard !importing else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            if let old = snapshot.folders.first(where: { (try? resolve($0).standardizedFileURL) == url.standardizedFileURL }) {
                await scanFolder(old.id); return
            }
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            var s = snapshot
            let folder = MusicFolder(id: UUID(), name: url.lastPathComponent, bookmark: bookmark)
            s.folders.append(folder)
            if persist(s) { await scanFolder(folder.id) }
        } catch { errorMessage = appText("文件夹授权失败：%@", "\(error.localizedDescription)") }
    }

    func removeFolder(_ folder: MusicFolder) {
        guard !importing else { return }
        var s = snapshot
        let removed = Set(s.tracks.filter { $0.folderID == folder.id }.map(\.id))
        s.folders.removeAll { $0.id == folder.id }; s.tracks.removeAll { removed.contains($0.id) }
        for i in s.playlists.indices {
            s.playlists[i].trackIDs.removeAll { removed.contains($0) }
            if let cover = s.playlists[i].coverTrackID, removed.contains(cover) { s.playlists[i].coverTrackID = nil }
        }
        playback.queueIDs.removeAll { removed.contains($0) }
        playback.contextOrder.removeAll { removed.contains($0) }
        if let id = playback.currentID, removed.contains(id) { playback.currentID = nil; playback.position = 0 }
        writePlaybackFile()
        s.currentID = playback.currentID
        s.position = playback.position
        s.queueIDs = playback.queueIDs
        persist(s)
    }

    /// Songs re-read by the migration may only now have what the lookup
    /// needs, so the lookup is started again once it finishes.
    func startCatalogMigration(client: MusicBrainzClient = .shared) {
        guard !ScreenshotFixture.enabled, !attemptedCatalogMigration, catalogMigrationJob == nil else { return }
        catalogMigrationJob = Task {
            await migrateCatalogIfNeeded()
            startAlbumLookup(client: client)
        }
    }

    /// Once per launch, wait for imports and upgrade only stale catalog sources.
    /// Failures keep their old version so the next launch can retry.
    func migrateCatalogIfNeeded() async {
        guard !ScreenshotFixture.enabled, !attemptedCatalogMigration else { return }
        while importing {
            do { try await Task.sleep(for: .milliseconds(100)) }
            catch { return }
        }
        guard !Task.isCancelled, !attemptedCatalogMigration else { return }
        attemptedCatalogMigration = true
        func stale(_ track: Track) -> Bool { (track.catalogVersion ?? 0) < AudioTags.catalogVersion }
        let folderIDs = Set(allTracks.filter(stale).compactMap(\.folderID))
        for folder in snapshot.folders where folderIDs.contains(folder.id) {
            if Task.isCancelled { return }
            await scanFolder(folder.id)
        }
        let copies = allTracks.filter { $0.folderID == nil && stale($0) }
        guard !copies.isEmpty, !Task.isCancelled, !importing else { return }
        importing = true
        defer { importing = false }
        var failures: [String] = []
        for (index, old) in copies.enumerated() {
            if Task.isCancelled { break }
            updateProgress(index + 1, total: copies.count, name: old.filename)
            do {
                var track = try await scanner.rereadCopy(old)
                try Task.checkCancellation()
                var s = snapshot
                guard let i = s.tracks.firstIndex(where: { $0.id == old.id }) else { continue }
                track.isPinned = s.tracks[i].isPinned
                track.favoriteAddedAt = s.tracks[i].favoriteAddedAt
                track.playCount = s.tracks[i].playCount
                track.lastPlayed = s.tracks[i].lastPlayed
                s.tracks[i] = track
                persist(s)
            } catch is CancellationError { break }
            catch { failures.append("\(old.filename)：\(error.localizedDescription)") }
        }
        ArtworkCache.shared.removeAll()
        if !failures.isEmpty { errorMessage = failures.prefix(8).joined(separator: "\n") }
    }

    func startScan(_ id: UUID) { guard !importing else { return }; job = Task { await scanFolder(id); startAlbumLookup() } }
    func startImport(_ urls: [URL]) { guard !importing else { return }; job = Task { await importFiles(urls); startAlbumLookup() } }
    func startAddFolders(_ urls: [URL]) {
        guard !importing else { return }
        job = Task { for url in urls { if Task.isCancelled { break }; await addFolder(url) }; startAlbumLookup() }
    }
    func cancelScan() { job?.cancel(); catalogMigrationJob?.cancel() }

    func scanFolder(_ id: UUID) async {
        guard !importing, let folder = snapshot.folders.first(where: { $0.id == id }) else { return }
        importing = true; progress = 0; progressText = appText("正在读取 %@…", "\(folder.name)")
        defer { importing = false }
        do {
            let url = try resolve(folder)
            let result = try await scanner.scan(url: url, folder: folder,
                existing: allTracks.filter { $0.folderID == id }) { [weak self] done, total, name in
                await self?.updateProgress(done, total: total, name: name)
            }
            try Task.checkCancellation()
            var s = snapshot
            let oldIDs = Set(s.tracks.map(\.id))
            let excluded = Set(s.folders.first(where: { $0.id == id })?.excludedPaths ?? [])
            let accepted = result.tracks.filter { !excluded.contains($0.relativePath ?? "") }
            let added = accepted.filter { !oldIDs.contains($0.id) }.count
            // Keep favorites/playlist membership edited while the worker was running.
            for var track in accepted {
                if let i = s.tracks.firstIndex(where: { $0.id == track.id }) {
                    track.isPinned = s.tracks[i].isPinned
                    track.favoriteAddedAt = s.tracks[i].favoriteAddedAt
                    track.playCount = s.tracks[i].playCount
                    track.lastPlayed = s.tracks[i].lastPlayed
                    s.tracks[i] = track
                } else { s.tracks.append(track) }
            }
            for i in s.tracks.indices where s.tracks[i].folderID == id {
                s.tracks[i].missing = !result.seen.contains(s.tracks[i].relativePath ?? "")
            }
            if let i = s.folders.firstIndex(where: { $0.id == id }) {
                s.folders[i].lastScan = Date()
                s.folders[i].scanError = result.failures.isEmpty ? nil : appText("%@ 个文件无法读取", "\(result.failures.count)")
                // Recreate bookmark after resolution to refresh moved/stale provider references.
                let scoped = url.startAccessingSecurityScopedResource()
                if let fresh = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    s.folders[i].bookmark = fresh
                }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            if persist(s) {
                let written = result.writtenArtwork.map { root.appendingPathComponent($0) }
                if !written.isEmpty { ArtworkCache.shared.remove(at: written) }
                let missingCount = s.tracks.filter { $0.folderID == id && $0.missing == true }.count
                var summary = appText("扫描完成：新增 %@ 首，已存在 %@ 首，无法读取 %@ 个", "\(added)", "\(result.skipped)", "\(result.failures.count)")
                if missingCount > 0 { summary += appText("，失效 %@ 首", "\(missingCount)") }
                scanSummary = summary
                progress = 1; progressText = scanSummary ?? ""
            }
        } catch is CancellationError { scanSummary = appText("已取消扫描，资料库保持不变") }
        catch {
            var s = snapshot
            if let i = s.folders.firstIndex(where: { $0.id == id }) { s.folders[i].scanError = error.localizedDescription }
            persist(s)
            errorMessage = appText("无法扫描 %@：%@。请检查文件夹权限或重新添加。", "\(folder.name)", "\(error.localizedDescription)")
        }
    }

    private func updateProgress(_ done: Int, total: Int, name: String) {
        progress = Double(done) / Double(max(1, total)); progressText = "\(done)/\(total) · \(name)"
    }

    func importFiles(_ urls: [URL]) async {
        guard !importing else { return }
        importing = true; progress = 0
        defer { importing = false }
        var failures: [String] = [], added = 0, duplicates = 0
        for (i, source) in urls.enumerated() {
            if Task.isCancelled { break }
            updateProgress(i + 1, total: urls.count, name: source.lastPathComponent)
            do {
                let track = try await scanner.importCopy(source)
                let duplicate = allTracks.contains { existing in
                    guard existing.available else { return false }
                    if let hash = track.contentHash {
                        let legacyHash = (existing.filename as NSString).deletingPathExtension
                        if existing.contentHash == hash || (existing.folderID == nil && legacyHash == hash) { return true }
                    }
                    return existing.folderID == nil && existing.filename == track.filename
                }
                if duplicate {
                    duplicates += 1
                    if !allTracks.contains(where: { $0.folderID == nil && $0.filename == track.filename }) {
                        try? FileManager.default.removeItem(at: root.appendingPathComponent(track.filename))
                    }
                    if let name = track.artworkFilename, !allTracks.contains(where: { $0.artworkFilename == name }) {
                        try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
                    }
                } else {
                    var s = snapshot; s.tracks.append(track)
                    if persist(s) { added += 1 }
                    else { try? FileManager.default.removeItem(at: root.appendingPathComponent(track.filename)) }
                }
            } catch is CancellationError { break }
            catch { failures.append("\(source.lastPathComponent)：\(error.localizedDescription)") }
        }
        ArtworkCache.shared.removeAll()
        scanSummary = appText("导入 %@ 首歌曲，跳过重复 %@ 首，失败 %@ 首", "\(added)", "\(duplicates)", "\(failures.count)")
        if !failures.isEmpty { errorMessage = failures.prefix(8).joined(separator: "\n") }
    }
}

/// Serializes playback.json writes. A newer revision skips an older in-flight
/// checkpoint so a pause cannot be overwritten by a stale 5-second tick.
private final class PlaybackCheckpoint: @unchecked Sendable {
    private let queue = DispatchQueue(label: "auraliva.playback-checkpoint")
    private let lock = NSLock()
    private var revision = 0

    func writeNow(_ state: PlaybackState, to url: URL) {
        enqueue(state, to: url, wait: true)
    }

    func writeLater(_ state: PlaybackState, to url: URL) {
        enqueue(state, to: url, wait: false)
    }

    private func enqueue(_ state: PlaybackState, to url: URL, wait: Bool) {
        lock.lock()
        revision += 1
        let revision = revision
        lock.unlock()
        let work = {
            self.lock.lock()
            let latest = self.revision
            self.lock.unlock()
            guard latest == revision else { return }
            try? JSONEncoder().encode(state).write(to: url, options: .atomic)
        }
        if wait { queue.sync(execute: work) } else { queue.async(execute: work) }
    }
}
