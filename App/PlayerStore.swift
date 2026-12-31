import AVFoundation
import MediaPlayer
import Combine
import UIKit

@MainActor
final class PlaybackClock: ObservableObject {
    @Published private(set) var position: Double = 0
    func set(_ value: Double) {
        let next = value.isFinite ? max(0, value) : 0
        if next != position { position = next }
    }
}

@MainActor
final class PlayerStore: NSObject, ObservableObject {
    /// The logical library song, including its visible title and queue identity.
    @Published private(set) var current: Track?
    /// The loaded file has its own ID. Switching versions leaves the logical
    /// song and its queue ID in `current` unchanged.
    @Published private(set) var currentAudio: Track?
    private var activeVariantID: UUID?
    @Published private(set) var playing = false
    /// Drives the now-playing slider only. Library screens do not observe this clock.
    let clock = PlaybackClock()
    var position: Double {
        get { clock.position }
        set { clock.set(newValue) }
    }
    @Published private(set) var output = ""
    /// End-to-end judgement of the current playback chain, refreshed
    /// whenever the track, route, app volume or actual session rate changes.
    @Published private(set) var pathAssessment: AudioPathAssessment?
    private var outputSampleRate: Double = 0
    private var outputRoute: AudioRouteKind = .other
    @Published private(set) var shuffle = false
    @Published var repeatMode: RepeatMode = .all {
        didSet {
            if playbackReady, oldValue != repeatMode {
                invalidatePreload(.repeatChange)
                library.rememberTransport(shuffle: shuffle, repeatMode: repeatMode)
            }
        }
    }
    @Published private(set) var queueIDs: [UUID] = []
    private var accessRoot: URL?
    private var nextAccessRoot: URL?
    private var interruptedWhilePlaying = false
    private var ordering = QueueOrdering()
    private var playbackReady = false
    private var queueRevision: UInt64 = 0
    private(set) var queueMappingPasses: UInt64 = 0

    private func playableIDs<S: Sequence>(_ ids: S) -> [UUID] where S.Element == UUID {
        queueMappingPasses &+= 1
        return library.versionIndex.visibleIDs(from: ids) { library.track($0)?.available == true }
    }

    // A catalog change may precede the SwiftUI reconciliation callback.
    private var playableQueueIDs: [UUID] {
        queueRevision == library.versionRevision ? queueIDs : playableIDs(queueIDs)
    }

    var queuedTracks: [Track] { playableQueueIDs.compactMap { library.track($0) } }
    /// The list the user started, in its pre-shuffle order.
    var contextIDs: [UUID] { ordering.context }
    @Published var errorMessage: String?
    private let library: LibraryStore
    let appVolume: AppVolume
    private let engine: EnginePlayer
    var isLoading: Bool { engine.isLoading }
    /// Only populated while the engine is fading out the previous file.
    /// current and playbackGeneration still describe the last successful load.
    @Published private(set) var pendingQueueSelection: (track: Track, autoplay: Bool)?
    /// Visual handoff while the previous audio file is still fading out.
    var presentedSong: Track? { pendingQueueSelection?.track ?? current }

    private struct PendingPreload {
        var anchor: Track
        var source: Track
        var variantID: UUID?
    }
    private var pendingPreload: PendingPreload?

    private func clearPendingSelection() {
        if pendingQueueSelection != nil { pendingQueueSelection = nil }
    }
    var loadedDuration: Double { engine.duration }
    private(set) var playbackGeneration: UInt64 = 0
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var ticks = 0

    init(library: LibraryStore, volumeDefaults: UserDefaults = .standard,
         audioEngine: AVAudioEngine = AVAudioEngine()) {
        self.library = library
        let volume = AppVolume(defaults: volumeDefaults)
        appVolume = volume
        engine = EnginePlayer(engine: audioEngine, gain: volume.gain)
        super.init()
        volume.onGainChange = { [weak self] gain in
            self?.engine.setOutputGain(gain)
            self?.updatePathAssessment()
        }
        let saved = library.playback
        ordering.queue = playableIDs(saved.queueIDs)
        ordering.context = saved.contextOrder == saved.queueIDs ? ordering.queue : playableIDs(saved.contextOrder)
        if ordering.context.isEmpty { ordering.context = ordering.queue }
        ordering.shuffle = saved.shuffle
        queueRevision = library.versionRevision
        queueIDs = ordering.queue
        shuffle = saved.shuffle
        repeatMode = saved.repeatMode
        engine.onFinish = { [weak self] in
            guard let self else { return }
            if self.repeatMode == .one { self.seek(0); self.resume() } else { self.skip() }
        }
        engine.onAdvance = { [weak self] id in
            self?.advancePreloadedTrack(id)
        }
        configureRemote()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                guard let type = type.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) else { return }
                self?.handleInterruption(type, options: AVAudioSession.InterruptionOptions(rawValue: options))
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.engine.pause() }
                self?.invalidatePreload(.routeChange)
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
                self?.updateOutput()
            }
        })
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        playbackReady = true
        if let track = saved.currentID.flatMap({ library.visibleTrack(for: $0) }), track.available {
            load(track, autoplay: false, at: saved.position, keepTransport: true)
        }
        updateOutput()
    }

    deinit {
        accessRoot?.stopAccessingSecurityScopedResource()
        nextAccessRoot?.stopAccessingSecurityScopedResource()
        timer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        remoteTargets.forEach { $0.0.removeTarget($0.1) }
    }

    func load(_ track: Track, autoplay: Bool = true, at time: Double = 0, context: [Track]? = nil, keepTransport: Bool = false) {
        loadVersionSelection(library.preferredVersionSelection(for: track), autoplay: autoplay, at: time,
                             context: context, keepTransport: keepTransport, recordPlay: true)
    }

    /// Switches only the audio version of the loaded song. Queue identity, play
    /// order and the recording's user state stay with `current`; transport is
    /// preserved and a manual choice is remembered after the new file loads.
    func switchVersion(to qualityKey: String) {
        guard let anchor = current, !isLoading, pendingQueueSelection == nil else { return }
        let selection = library.versionSelection(for: anchor, qualityKey: qualityKey)
        guard selection.anchor.id == anchor.id, selection.qualityKey == qualityKey else { return }
        let currentQuality = (currentAudio ?? anchor).versionQuality.key
        if selection.qualityKey == currentQuality {
            library.rememberVersion(qualityKey, for: anchor)
            return
        }
        let time = engine.currentTime.isFinite ? engine.currentTime : position
        loadVersionSelection(selection, autoplay: playing, at: time, context: nil,
                             keepTransport: true, recordPlay: false) { [weak self] in
            self?.library.rememberVersion(qualityKey, for: selection.anchor)
        }
    }

    private func loadVersionSelection(_ selection: TrackVersionSelection, autoplay: Bool, at time: Double,
                                      context: [Track]?, keepTransport: Bool, recordPlay: Bool,
                                      onSuccess: (() -> Void)? = nil) {
        let anchor = selection.anchor
        let source = selection.source
        guard anchor.available, source.available else {
            errorMessage = appText("文件已移动或删除，请重新扫描文件夹")
            return
        }
        let switching = current != nil
        pendingPreload = nil
        pause(discardingPreload: false)
        engine.prepareForLoad { [self] in
            defer { clearPendingSelection() }
            do {
                let newAccess: URL?
                if let id = source.folderID {
                    guard let folder = library.snapshot.folders.first(where: { $0.id == id }) else {
                        throw CocoaError(.fileReadNoPermission)
                    }
                    newAccess = try library.resolve(folder)
                } else { newAccess = nil }
                let scoped = newAccess?.startAccessingSecurityScopedResource() == true
                var accepted = false
                defer { if scoped && !accepted { newAccess?.stopAccessingSecurityScopedResource() } }
                // Wired outputs can follow the source rate before connection.
                // Wireless outputs retain their system-selected rate across tracks.
                // The request is only a preference; `updateOutput` re-reads the
                // actual rate afterwards and the path assessment judges that.
                if autoplay { try prepareSession(for: source, activate: true) }
                else { prepareSessionPassively(for: source) }
                try engine.load(url: library.url(for: source), at: time)
                releaseNextAccess()
                accessRoot?.stopAccessingSecurityScopedResource()
                accessRoot = scoped ? newAccess : nil
                accepted = true
                if !keepTransport {
                    if let context {
                        shuffle = false
                        setQueue(context.lazy.map(\.id))
                    } else if !queueIDs.contains(anchor.id) {
                        shuffle = false
                        setQueue(library.tracks.lazy.map(\.id))
                    }
                }
                engine.enablePreloadForLoadedTrack()
                playbackGeneration &+= 1
                current = anchor
                currentAudio = source
                activeVariantID = selection.variantID
                position = min(max(0, time), engine.duration)
                if switching { library.checkpointPlayback(id: anchor.id, position: position) }
                else { library.remember(id: anchor.id, position: position) }
                updateOutput()
                updateNowPlaying()
                onSuccess?()
                if autoplay {
                    resume()
                    if playing && recordPlay { recordCurrentPlay() }
                }
            } catch {
                invalidatePreload(.trackChange)
                errorMessage = appText("播放失败：%@", "\(error.localizedDescription)")
            }
        }
    }

    /// Resumes only what the interruption itself paused, and only when the
    /// system says so. A later begin while already paused keeps that intent.
    func handleInterruption(_ type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions) {
        switch type {
        case .began:
            if playing { interruptedWhilePlaying = true }
            engine.pause()
            invalidatePreload(.interruption)
            pause(discardingPreload: true)
        case .ended:
            let shouldResume = interruptedWhilePlaying && options.contains(.shouldResume)
            interruptedWhilePlaying = false
            if shouldResume { resume() }
        @unknown default:
            break
        }
    }

    func toggle() {
        if playing { pause() }
        else if engine.hasFile { resume() }
        else if let first = library.tracks.firstPlayable() { load(first) }
    }

    /// Plays `tracks` in list order, or shuffled. Shuffle on remembers the list order so it can be restored.
    func play(_ tracks: [Track], shuffled: Bool) {
        let ordered = playableIDs(tracks.lazy.filter(\.available).map(\.id))
        guard !ordered.isEmpty else { return }
        var queue = ordered
        if shuffled { queue.shuffle() }
        ordering.applyPlay(orderedIDs: ordered, queue: queue, shuffle: shuffled)
        shuffle = ordering.shuffle
        saveQueue()
        guard let firstID = queue.first, let first = library.track(firstID) else { return }
        load(first, keepTransport: true)
    }

    func resume() {
        interruptedWhilePlaying = false
        guard engine.hasFile else { return }
        do {
            if let audio = currentAudio ?? current { try prepareSession(for: audio, activate: true) }
            playing = try engine.play()
            if !playing { errorMessage = appText("音频设备无法开始播放") }
            updateOutput()
            updateNowPlaying()
            if playing { preloadNextTrack() }
        } catch { errorMessage = appText("音频会话启动失败：%@", "\(error.localizedDescription)") }
    }

    /// Requests the source rate on wired outputs. With `activate` the
    /// session is (re)activated so the preference can take effect; the
    /// passive variant only records the preference, so restoring a paused
    /// track at launch does not interrupt other apps' audio.
    private func prepareSession(for track: Track, activate: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .default {
            try session.setCategory(.playback, mode: .default)
        }
        let route = session.currentRoute.outputs.first.map { AudioRouteKind.from($0.portType) } ?? .other
        if let rate = AudioSessionRatePolicy.preference(sourceRate: track.sampleRate, route: route,
                                                       currentPreference: session.preferredSampleRate) {
            try session.setPreferredSampleRate(rate)
        }
        if activate { try session.setActive(true) }
    }

    private func prepareSessionPassively(for track: Track) {
        try? prepareSession(for: track, activate: false)
    }

    func pause() {
        interruptedWhilePlaying = false
        pause(discardingPreload: true)
    }

    private func pause(discardingPreload: Bool) {
        position = engine.hasFile ? engine.currentTime : position
        engine.pause()
        clearPendingSelection()
        if discardingPreload { invalidatePreload(.pause) }
        playing = false
        if let current {
            if discardingPreload { library.remember(id: current.id, position: position) }
            else { library.checkpointPlayback(id: current.id, position: position) }
        }
        updateNowPlaying()
    }

    func stopIfCurrent(_ track: Track) {
        guard current?.id == track.id else { return }
        engine.stop()
        clearPendingSelection()
        releaseNextAccess()
        playing = false
        accessRoot?.stopAccessingSecurityScopedResource(); accessRoot = nil
        current = nil
        currentAudio = nil
        activeVariantID = nil
        position = 0
        pathAssessment = nil
        library.remember(id: nil, position: 0)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func seek(_ time: Double) {
        guard engine.hasFile, time.isFinite else { return }
        position = min(max(0, time), engine.duration)
        engine.seek(to: position)
        clearPendingSelection()
        releaseNextAccess()
        library.remember(id: current?.id, position: position)
        updateNowPlaying()
    }

    /// Selecting a timed lyric always starts playback, including from pause.
    func playLyric(in track: Track, at time: Double) {
        guard time.isFinite else { return }
        if current?.id == track.id {
            guard engine.hasFile else { return }
            seek(time)
            if !playing { resume() }
        } else {
            load(track, at: time, keepTransport: queueIDs.contains(track.id))
        }
    }

    func setQueue<S: Sequence>(_ ids: S, replacingContext: Bool = true) where S.Element == UUID {
        if !replacingContext { refreshOrderingIfNeeded() }
        installQueue(playableIDs(ids), replacingContext: replacingContext)
    }

    private func refreshOrderingIfNeeded() {
        guard queueRevision != library.versionRevision else { return }
        let mapped = playableIDs(queueIDs)
        ordering.context = ordering.context == queueIDs ? mapped : playableIDs(ordering.context)
        ordering.queue = mapped
    }

    private func installQueue(_ filtered: [UUID], replacingContext: Bool) {
        // An unchanged queue must not cancel the segment we just appended.
        if filtered != queueIDs { invalidatePreload(.queueChange) }
        ordering.queue = filtered
        if replacingContext {
            ordering.context = filtered
        } else if ordering.context != filtered {
            let keep = Set(filtered)
            ordering.context.removeAll { !keep.contains($0) }
        }
        saveQueue()
    }

    private func saveQueue() {
        queueRevision = library.versionRevision
        queueIDs = ordering.queue
        library.rememberQueue(queueIDs, contextOrder: ordering.context, shuffle: shuffle)
    }

    func cycleRepeat() { repeatMode = repeatMode.cycled }

    func toggleShuffle() {
        invalidatePreload(.queueChange)
        refreshOrderingIfNeeded()
        ordering.shuffle = shuffle
        ordering.toggleShuffle(current: current?.id)
        shuffle = ordering.shuffle
        saveQueue()
    }

    func enqueue(_ track: Track, next: Bool) {
        enqueue([track], next: next)
    }

    /// Play Next inserts after the current track. Add to Queue appends.
    /// With nothing loaded, Play Next starts in list order and Add to Queue pauses on the first track.
    /// Both of those idle cases turn shuffle off so the new queue order is the order the user asked for.
    func enqueue(_ tracks: [Track], next: Bool) {
        let chosen = playableIDs(tracks.lazy.map(\.id)).filter { $0 != current?.id }
        guard !chosen.isEmpty else { return }
        invalidatePreload(.queueChange)
        if current == nil {
            ordering.applyPlay(orderedIDs: chosen, queue: chosen, shuffle: false)
            shuffle = ordering.shuffle
            saveQueue()
            if let first = library.track(chosen.first) { load(first, autoplay: next, keepTransport: true) }
            return
        }
        refreshOrderingIfNeeded()
        ordering.shuffle = shuffle
        ordering.insert(chosen, after: current?.id, next: next)
        saveQueue()
    }

    private func upcomingStart(in ids: [UUID]) -> Int {
        guard let id = current?.id, let index = ids.firstIndex(of: id) else { return 0 }
        return index + 1
    }

    var upcomingTracks: [Track] {
        let ids = playableQueueIDs
        return ids.dropFirst(upcomingStart(in: ids)).compactMap { library.track($0) }
    }

    func removeUpcoming(at offsets: IndexSet) {
        let start = upcomingStart(in: playableQueueIDs)
        removeQueue(at: IndexSet(offsets.map { $0 + start }))
    }

    func moveUpcoming(from offsets: IndexSet, to destination: Int) {
        let start = upcomingStart(in: playableQueueIDs)
        moveQueue(from: IndexSet(offsets.map { $0 + start }), to: destination + start)
    }

    func removeQueue(at offsets: IndexSet) {
        refreshOrderingIfNeeded()
        var ids = ordering.queue
        for index in offsets.sorted(by: >) where ids.indices.contains(index) { ids.remove(at: index) }
        installQueue(ids, replacingContext: false)
    }

    func moveQueue(from offsets: IndexSet, to destination: Int) {
        refreshOrderingIfNeeded()
        var ids = ordering.queue
        let moving = offsets.sorted().compactMap { ids.indices.contains($0) ? ids[$0] : nil }
        for index in offsets.sorted(by: >) where ids.indices.contains(index) { ids.remove(at: index) }
        let insertion = destination - offsets.filter { $0 < destination }.count
        let clamped = min(max(0, insertion), ids.count)
        ids.insert(contentsOf: moving, at: clamped)
        if !shuffle { ordering.context = ids }
        installQueue(ids, replacingContext: false)
    }

    func reconcileLibrary() {
        if queueRevision != library.versionRevision {
            refreshOrderingIfNeeded()
            installQueue(ordering.queue, replacingContext: false)
        }
        if let old = current {
            if old.available,
               let mappedID = library.visibleTrackID(for: old.id), mappedID != old.id,
               let mapped = library.track(mappedID), mapped.available {
                // The playing file became a hidden lower-quality version after
                // a scan. Keep its audio uninterrupted while the queue and
                // labels move to the newly visible best version.
                current = mapped
                if activeVariantID == nil { activeVariantID = old.id }
            } else if let track = library.track(old.id) {
                current = track
                if !track.available { pause() }
            } else { stopIfCurrent(old) }
        }
        guard let current else {
            currentAudio = nil
            activeVariantID = nil
            return
        }
        if let variantID = activeVariantID, let variant = library.track(variantID), variant.available {
            currentAudio = variant
        } else {
            currentAudio = current
            activeVariantID = nil
        }
    }

    /// A new choice uses the ordinary load policy, including today's queue
    /// and shuffle rules. Tapping the current artwork is presentation-only.
    @discardableResult
    func selectFromHome(_ track: Track) -> Bool {
        guard track.available else { return false }
        if presentedSong?.id == track.id { return true }
        load(track)
        if isLoading { pendingQueueSelection = (track, true) }
        return pendingQueueSelection?.track.id == track.id || current?.id == track.id
    }

    func selectQueueTrack(_ track: Track) {
        guard track.available else { return }
        // load temporarily pauses the old file. A second swipe during the fade
        // should inherit the user's intent, not that temporary pause.
        let autoplay = pendingQueueSelection?.autoplay ?? playing
        load(track, autoplay: autoplay, keepTransport: true)
        if isLoading { pendingQueueSelection = (track, autoplay) }
    }

    func skip(backwards: Bool = false) {
        if backwards && position > 3 { seek(0); return }
        let id = PlaybackQueue(ids: playableQueueIDs, repeatAll: repeatMode != .off)
            .next(after: current?.id, backwards: backwards)
        // Skipping keeps the transport state: playing stays playing, paused stays paused.
        if let track = library.track(id), track.available { load(track, autoplay: playing, keepTransport: true) }
        else { pause(); seek(0) }
    }

    private func invalidatePreload(_ reason: GaplessQueueState.Invalidation) {
        engine.invalidatePreload(reason)
        if !isLoading { clearPendingSelection() }
        releaseNextAccess()
    }

    private func releaseNextAccess() {
        nextAccessRoot?.stopAccessingSecurityScopedResource()
        nextAccessRoot = nil
        pendingPreload = nil
    }

    func nextPreloadSelection() -> TrackVersionSelection? {
        guard let current, repeatMode != .one else { return nil }
        let id = GaplessQueueState.nextTrack(in: playableQueueIDs, after: current.id, repeatMode: repeatMode)
        guard let track = library.track(id), track.available else { return nil }
        return library.preferredVersionSelection(for: track)
    }

    /// Resolve scoped files before appending, and keep the next scope alive
    /// until it is either cancelled or becomes the current track's scope.
    /// The preloaded file may be a remembered non-default quality version;
    /// its queue identity is still the visible song anchor.
    private func preloadNextTrack() {
        guard let selection = nextPreloadSelection() else { return }
        let track = selection.anchor
        let source = selection.source
        guard source.available else { return }
        do {
            var root: URL?
            if let folderID = source.folderID {
                guard let folder = library.snapshot.folders.first(where: { $0.id == folderID }) else { return }
                root = try library.resolve(folder)
            }
            let scoped = root?.startAccessingSecurityScopedResource() == true
            var accepted = false
            defer { if scoped && !accepted { root?.stopAccessingSecurityScopedResource() } }
            if try engine.preload(url: library.url(for: source), id: track.id) {
                nextAccessRoot = scoped ? root : nil
                pendingPreload = PendingPreload(anchor: track, source: source, variantID: selection.variantID)
                accepted = true
            }
        } catch {
            // Opening/format failures use the existing load path at the boundary.
        }
    }

    private func recordCurrentPlay() {
        guard let id = current?.id else { return }
        library.recordPlay(id: id)
        // A play no longer triggers a whole-library reconciliation.
        if let updated = library.track(id) {
            current = updated
            if activeVariantID == nil { currentAudio = updated }
        }
    }

    private func advancePreloadedTrack(_ id: UUID) {
        guard let track = library.track(id), track.available else {
            invalidatePreload(.trackChange)
            skip()
            return
        }
        let selection: TrackVersionSelection
        if let pendingPreload, pendingPreload.anchor.id == id {
            let loaded = library.track(pendingPreload.source.id) ?? pendingPreload.source
            selection = TrackVersionSelection(anchor: track, source: loaded,
                                              variantID: pendingPreload.variantID)
        } else {
            selection = library.preferredVersionSelection(for: track)
        }
        pendingPreload = nil
        accessRoot?.stopAccessingSecurityScopedResource()
        accessRoot = nextAccessRoot
        nextAccessRoot = nil
        playbackGeneration &+= 1
        current = track
        currentAudio = selection.source
        activeVariantID = selection.variantID
        position = engine.currentTime
        library.checkpointPlayback(id: id, position: position)
        recordCurrentPlay()
        updateOutput()
        updateNowPlaying()
        preloadNextTrack()
    }

    private func tick() {
        guard playing else { return }
        position = engine.currentTime
        ticks += 1
        // Every 5 seconds. The checkpoint writes off the main thread, and
        // updateOutput assigns only when the route string or the path
        // judgement actually changes — assigning @Published unconditionally
        // invalidated every library list while a song was playing.
        if ticks % 10 == 0 {
            library.checkpointPlayback(id: current?.id, position: position)
            updateOutput()
        }
    }

    private func updateOutput() {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        let names = outputs.map(\.portName).joined(separator: ", ")
        outputSampleRate = session.sampleRate
        outputRoute = outputs.first.map { AudioRouteKind.from($0.portType) } ?? .other
        let nextOutput = "\(names.isEmpty ? appText("系统输出") : names) · \(String(format: "%.1f", outputSampleRate / 1000)) kHz"
        if output != nextOutput { output = nextOutput }
        updatePathAssessment()
    }

    private func updatePathAssessment() {
        guard let current = currentAudio ?? current else { return }
        let assessment = outputAssessment(for: current)
        if pathAssessment != assessment { pathAssessment = assessment }
    }

    /// Measure alternate descriptions against the same route as the loaded
    /// source, without querying the audio session from SwiftUI layout.
    func outputAssessment(for track: Track) -> AudioPathAssessment {
        return AudioPathAssessment.assess(
            isLosslessSource: track.isLosslessSource,
            sourceSampleRate: track.sampleRate,
            sessionSampleRate: outputSampleRate,
            route: outputRoute,
            digitalVolume: appVolume.gain)
    }

    private func updateNowPlaying() {
        guard let current else { return }
        let audio = currentAudio ?? current
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: current.title,
            MPMediaItemPropertyArtist: current.artist,
            MPMediaItemPropertyAlbumTitle: current.albumTitle,
            MPMediaItemPropertyPlaybackDuration: audio.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
        let trackID = current.id
        if let name = current.artworkFilename {
            let url = library.root.appendingPathComponent(name)
            if let image = ArtworkCache.shared.cachedImage(at: url, maxPixel: 700) {
                info[MPMediaItemPropertyArtwork] = Self.nowPlayingArtwork(image)
            } else {
                if let preview = ArtworkCache.shared.bestCachedImage(at: url, maxPixel: 700) {
                    info[MPMediaItemPropertyArtwork] = Self.nowPlayingArtwork(preview)
                }
                Task { @MainActor in
                    let image = await ArtworkCache.shared.load(at: url, maxPixel: 700)
                    guard self.current?.id == trackID, let image else { return }
                    var updated = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    updated[MPMediaItemPropertyArtwork] = Self.nowPlayingArtwork(image)
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = updated
                }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private static func nowPlayingArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func configureRemote() {
        let center = MPRemoteCommandCenter.shared()
        func register(_ command: MPRemoteCommand, action: @escaping @MainActor () -> Void) {
            let target = command.addTarget { _ in
                Task { @MainActor in action() }
                return .success
            }
            remoteTargets.append((command, target))
        }
        register(center.playCommand) { [weak self] in self?.resume() }
        register(center.pauseCommand) { [weak self] in self?.pause() }
        register(center.togglePlayPauseCommand) { [weak self] in self?.toggle() }
        register(center.nextTrackCommand) { [weak self] in self?.skip() }
        register(center.previousTrackCommand) { [weak self] in self?.skip(backwards: true) }
        let target = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor [weak self] in self?.seek(time) }
            return .success
        }
        remoteTargets.append((center.changePlaybackPositionCommand, target))
    }
}
