import AVFoundation
import SwiftUI
import XCTest
#if canImport(FrontAMPlayer)
import FrontAMPlayer
#endif
@testable import Auraliva

/// The native bottom accessory replaces its mini whenever the view that
/// applies `tabViewBottomAccessory` re-runs its body, and a tap landing
/// during the swap is lost (cold-launch mini taps that never opened the
/// player). Run 43708252094 traced the app root re-running at launch and
/// right as the first touch arrived. Every update below must reach the
/// mounted mini without replacing it.
@MainActor
final class MiniAccessoryStabilityTests: XCTestCase {
    func testHomeSelectionKeepsPausedSongAndUsesOrdinaryQueuePolicy() throws {
        let (root, library, tracks) = try fixture(swipeSeries: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let player = PlayerStore(library: library)
        defer { player.pause(); library.flushPlayHistory() }
        player.load(tracks[0], autoplay: false, at: 3, context: [tracks[0], tracks[2]])
        let generation = player.playbackGeneration
        let queue = player.queueIDs
        let time = player.position
        XCTAssertTrue(player.selectFromHome(tracks[0]))
        XCTAssertFalse(player.playing)
        XCTAssertEqual(player.position, time)
        XCTAssertEqual(player.playbackGeneration, generation)
        XCTAssertEqual(player.queueIDs, queue)
        XCTAssertEqual(library.track(tracks[0].id)?.playCount, 0)
        XCTAssertTrue(player.selectFromHome(tracks[2]))
        waitUntil("queued Home song opens") { player.current?.id == tracks[2].id }
        XCTAssertEqual(player.queueIDs, queue)
        player.toggleShuffle()
        XCTAssertTrue(player.shuffle)
        XCTAssertTrue(player.selectFromHome(tracks[1]))
        waitUntil("unqueued Home song opens") { player.current?.id == tracks[1].id }
        XCTAssertFalse(player.shuffle)
        XCTAssertEqual(player.queueIDs, library.tracks.map(\.id))
    }

    func testHomeFirstChoiceAndFailedFileLeaveOneRealSelection() throws {
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause(); library.flushPlayHistory() }
        XCTAssertNil(store.current)
        try FileManager.default.removeItem(at: library.url(for: tracks[1]))
        XCTAssertFalse(store.selectFromHome(tracks[1]))
        XCTAssertNil(store.pendingQueueSelection)
        XCTAssertNil(store.current)
        XCTAssertTrue(store.selectFromHome(tracks[0]))
        waitUntil("first valid selection loads") { store.current?.id == tracks[0].id }
        XCTAssertTrue(store.playing)
    }

    #if canImport(FrontAMPlayer)
    func testHomePublishesFirstSongAndLatestFadeSelectionBeforeOpening() throws {
        let (root, library, tracks) = try fixture(swipeSeries: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause(); library.flushPlayHistory() }
        let session = FrontPlayerSession(library: library, store: store)
        session.presentFromHome { XCTFail("No popup without a track") }
        var presented = [String]()
        func select(_ index: Int) {
            XCTAssertTrue(store.selectFromHome(tracks[index]))
            session.presentFromHome {
                presented.append(session.player.presentedTrack?.id ?? "")
                XCTAssertEqual(session.player.presentedTrack?.id, tracks[index].id.uuidString)
                XCTAssertEqual(store.presentedSong?.id, tracks[index].id)
            }
        }
        select(0)
        waitUntil("audio advances") { store.playing && store.position > 0 }
        let queue = store.queueIDs
        select(1)
        select(2)
        XCTAssertEqual(presented, tracks.prefix(3).map { $0.id.uuidString })
        waitUntil("last Home selection wins") { !store.isLoading && store.current?.id == tracks[2].id }
        XCTAssertEqual(store.queueIDs, queue)
        XCTAssertEqual(library.track(tracks[1].id)?.playCount, 0)
        XCTAssertEqual(library.track(tracks[2].id)?.playCount, 1)
    }

    func testFrontWindowKeepsOnePlayerAcrossPlaybackAndNavigation() throws {
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause() }
        store.load(tracks[0], autoplay: false, context: tracks)
        let session = FrontPlayerSession(library: library, store: store)
        let player = session.player
        let track = try XCTUnwrap(session.source.currentTrack)
        let generation = session.source.playbackGeneration
        XCTAssertFalse(player.isPlaying)
        player.togglePlayback()
        session.source.refresh()
        XCTAssertTrue(player.isPlaying)
        player.togglePlayback()
        session.source.refresh()
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(session.source.playbackGeneration, generation)
        XCTAssertTrue(session.player === player)

        let actions = session.services.actions
        actions.openAlbum(track)
        guard case .page(let route) = session.takeDestination() else { return XCTFail("Missing album") }
        XCTAssertEqual(route, .album(tracks[0].albumID))
        XCTAssertNil(session.takeDestination())
        actions.addToPlaylist(track)
        guard case .playlist(let batch) = session.takeDestination() else { return XCTFail("Missing playlist request") }
        XCTAssertEqual(batch.tracks.map(\.id), [tracks[0].id])
        XCTAssertNil(session.takeDestination())
    }

    func testFrontArtworkKeepsWholeImageFromMiniToFullScreen() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer {
            ArtworkCache.shared.remove(at: [url])
            try? FileManager.default.removeItem(at: url)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 840, height: 420)
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try data.write(to: url)
        let provider = FrontPlayerSession.artwork()
        let mini = PlayerArtworkRequest(url: url, pixelWidth: 160, pixelHeight: 160)
        let full = PlayerArtworkRequest(url: url, pixelWidth: 700, pixelHeight: 700, fits: true)
        let thumbnail = try await provider.load(mini)
        XCTAssertEqual(thumbnail.size.width / thumbnail.size.height, 2, accuracy: 0.01)
        XCTAssertTrue(provider.displayFallback(full) === thumbnail)
        let large = try await provider.load(full)
        XCTAssertEqual(large.size.width / large.size.height, 2, accuracy: 0.01)
        XCTAssertGreaterThan(large.size.width, thumbnail.size.width)
        XCTAssertTrue(provider.cached(mini) === thumbnail)
    }

    /// Sample synchronous work separately from the audio envelope. Only the first
    /// two queue entries are opened. Use the same data and calls for both builds.
    func testQueueSwitchMainActorWork() throws {
        let (root, _, samples) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var catalog = LibrarySnapshot()
        for index in 0..<1000 {
            var track = samples[index % samples.count]
            track.id = UUID()
            track.title = "Song \(index)"
            track.artist = "Artist \(index / 10)"
            track.album = "Album \(index / 5)"
            track.lyrics = String(repeating: "A line of text\n", count: 40)
            catalog.tracks.append(track)
        }
        try JSONEncoder().encode(catalog).write(to: root.appendingPathComponent("library.json"))
        let library = LibraryStore(root: root)
        let store = PlayerStore(library: library)
        defer { store.pause() }
        store.load(catalog.tracks[0], autoplay: false, context: catalog.tracks)
        let source = FrontPlayback(store: store, library: library)
        XCTAssertEqual(source.tracks.count, 1000)
        var switches = [Double]()
        var records = [Double]()
        for round in 0...7 {
            let target = (round + 1) % 2
            let started = CACurrentMediaTime()
            source.skip(toQueueIndex: target)
            let selected = CACurrentMediaTime()
            XCTAssertEqual(source.currentQueueIndex, target, "The swipe callback must publish its target before refresh")
            source.refresh()
            XCTAssertEqual(source.currentQueueIndex, target)
            XCTAssertEqual(store.current?.id, catalog.tracks[target].id)
            let recording = CACurrentMediaTime()
            library.recordPlay(id: catalog.tracks[target].id)
            let recorded = CACurrentMediaTime()
            source.refresh()
            if round > 0 {
                switches.append((selected - started) * 1000)
                records.append((recorded - recording) * 1000)
            }
        }
        library.flushPlayHistory()
        XCTAssertEqual(library.track(catalog.tracks[1].id)?.playCount, 4)
        XCTAssertEqual(library.track(catalog.tracks[0].id)?.playCount, 4)
        print("AURALIVA_PERF tracks=1000 samples=7 pausedSkipMedianMS=\(switches.sorted()[3]) recordPlayMedianMS=\(records.sorted()[3])")
    }

    func testPlayHistoryKeepsTheNextSwipeValidAndRealEditsInvalidateIt() throws {
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause(); library.flushPlayHistory() }
        store.load(tracks[0], autoplay: false, context: tracks)
        let source = FrontPlayback(store: store, library: library)
        library.recordPlay(id: tracks[0].id)
        // No refresh between a history update and panEnded selecting the visible neighbor.
        source.skip(toQueueIndex: 1)
        XCTAssertEqual(store.current?.id, tracks[1].id)
        XCTAssertEqual(library.playback.currentID, tracks[1].id)
        source.refresh()
        library.togglePin(tracks[2])
        source.skip(toQueueIndex: 2)
        XCTAssertEqual(store.current?.id, tracks[1].id)
        source.refresh()
        XCTAssertTrue(source.pins.contains(tracks[2].id))
        XCTAssertFalse(source.favorites.contains(tracks[2].id))
        library.toggleFavorite(tracks[2])
        source.refresh()
        XCTAssertTrue(source.favorites.contains(tracks[2].id))
        XCTAssertTrue(source.pins.contains(tracks[2].id))
        source.skip(toQueueIndex: 2)
        XCTAssertEqual(store.current?.id, tracks[2].id)
        store.seek(0.25)
        let restored = LibraryStore(root: root)
        XCTAssertEqual(restored.playback.currentID, tracks[2].id)
        XCTAssertEqual(restored.playback.position, 0.25, accuracy: 0.001)
        XCTAssertEqual(restored.playback.queueIDs, tracks.map(\.id))
    }

    // The clip shows three left swipes, then the reverse. Check exactly what
    // FrontAM reads after panEnded, before refresh() or another main-actor turn.
    func testPausedSwipeShowsDestinationAndBothNeighborsOnReturn() throws {
        let (root, library, tracks) = try fixture(swipeSeries: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause() }
        store.load(tracks[0], autoplay: false, context: tracks)
        store.repeatMode = .off
        let session = FrontPlayerSession(library: library, store: store)
        let player = session.player
        for index in [1, 2, 3, 2, 1, 0] {
            let outgoing = try XCTUnwrap(player.presentedTrack)
            let neighbor = index > player.currentQueueIndex ? player.nextInOrder : player.previousInOrder
            let incoming = try XCTUnwrap(neighbor)
            XCTAssertEqual(incoming.index, index)
            player.skip(toQueueIndex: incoming.index)
            XCTAssertNotEqual(player.presentedTrack, outgoing)
            XCTAssertEqual(player.presentedTrack, incoming.track)
            XCTAssertEqual(player.currentQueueIndex, index)
            XCTAssertEqual(player.presentedTrack?.id, tracks[index].id.uuidString)
            XCTAssertEqual(player.presentedTrack?.artists, tracks[index].artist)
            XCTAssertEqual(player.previousInOrder?.track, index > 0 ? player.tracks[index - 1] : nil)
            XCTAssertEqual(player.nextInOrder?.track, index + 1 < tracks.count ? player.tracks[index + 1] : nil)
            XCTAssertEqual(player.upcoming.map(\.index), Array((index + 1)..<tracks.count))
            XCTAssertEqual(player.upcomingQueueEntries.map(\.queueIndex), player.upcoming.map(\.index))
            XCTAssertFalse(player.isPlaying)
            XCTAssertEqual(player.progress, 0)
            XCTAssertEqual(player.playbackGeneration, store.playbackGeneration)
        }
        let key = player.currentTrackTransitionKey
        flushMainQueue()
        XCTAssertEqual(player.currentTrackTransitionKey, key)
    }

    func testSwipeDuringFadeKeepsNewestDestinationAndPlaybackIntent() throws {
        let (root, library, tracks) = try fixture(swipeSeries: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause(); library.flushPlayHistory() }
        store.load(tracks[0], context: tracks)
        let session = FrontPlayerSession(library: library, store: store)
        let player = session.player
        waitUntil("render clock advances before switching") { store.playing && store.position > 0 }
        player.skip(toQueueIndex: 1)
        XCTAssertTrue(store.isLoading)
        XCTAssertEqual(store.current?.id, tracks[0].id)
        XCTAssertEqual(player.presentedTrack?.id, tracks[1].id.uuidString)
        XCTAssertEqual(player.progress, 0)
        XCTAssertEqual(player.duration, tracks[1].duration)
        XCTAssertTrue(player.isPlaying)
        session.source.refresh() // an unrelated update must not restore the outgoing song
        XCTAssertEqual(player.presentedTrack?.id, tracks[1].id.uuidString)
        for index in [2, 1, 2] {
            player.skip(toQueueIndex: index)
            XCTAssertEqual(player.currentQueueIndex, index)
            XCTAssertEqual(player.presentedTrack?.id, tracks[index].id.uuidString)
            XCTAssertEqual(player.previousInOrder?.track.id, tracks[index - 1].id.uuidString)
            XCTAssertTrue(player.isPlaying)
        }
        let key = player.currentTrackTransitionKey
        waitUntil("last selection loads") { !player.isLoading && store.current?.id == tracks[2].id }
        XCTAssertTrue(store.playing)
        XCTAssertEqual(player.currentTrackTransitionKey, key)
        XCTAssertEqual(library.track(tracks[1].id)?.playCount, 0)
        XCTAssertEqual(library.track(tracks[2].id)?.playCount, 1)
    }

    func testCancelledSwipeLoadRestoresTheLoadedTrack() throws {
        let (root, library, tracks) = try fixture(swipeSeries: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause(); library.flushPlayHistory() }
        store.load(tracks[0], context: tracks)
        let player = FrontPlayerSession(library: library, store: store).player
        waitUntil("render clock advances before switching") { store.playing && store.position > 0 }
        let key = player.currentTrackTransitionKey
        player.skip(toQueueIndex: 1)
        XCTAssertEqual(player.presentedTrack?.id, tracks[1].id.uuidString)
        XCTAssertTrue(store.isLoading)
        store.pause() // transport interruption replaces the queued load
        flushMainQueue()
        XCTAssertEqual(player.currentTrackTransitionKey, key)
        XCTAssertFalse(player.isLoading)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(library.track(tracks[1].id)?.playCount, 0)
    }

    func testSwipeFailureKeepsPlayableTrackAndAllowsAnotherSelection() throws {
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause() }
        store.load(tracks[0], autoplay: false, context: tracks)
        store.repeatMode = .all
        let player = FrontPlayerSession(library: library, store: store).player
        let key = player.currentTrackTransitionKey
        try FileManager.default.removeItem(at: library.url(for: tracks[1]))
        player.skip(toQueueIndex: 1)
        XCTAssertEqual(player.currentTrackTransitionKey, key)
        XCTAssertNotNil(player.issue)
        XCTAssertFalse(player.isLoading)
        player.skip(toQueueIndex: try XCTUnwrap(player.previousInOrder).index)
        XCTAssertEqual(player.presentedTrack?.id, tracks[2].id.uuidString)
        XCTAssertEqual(player.nextInOrder?.track.id, tracks[0].id.uuidString)
    }

    func testFrontPlayerUsesUpcomingOffsetsAndRejectsStaleAbsoluteIndices() throws {
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let player = PlayerStore(library: library)
        defer { player.pause() }
        player.load(tracks[0], autoplay: false, context: tracks)
        let source = FrontPlayback(store: player, library: library)
        XCTAssertEqual(source.currentQueueIndex, 0)
        let generation = source.playbackGeneration
        source.moveUpcomingQueueItems(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        XCTAssertEqual(player.queueIDs, [tracks[0].id, tracks[2].id, tracks[1].id])
        source.removeFromQueue(at: 1)
        XCTAssertEqual(player.queueIDs.count, 3, "Do not act on a stale visible row")
        source.refresh()
        source.removeFromQueue(at: 1)
        XCTAssertEqual(player.queueIDs, [tracks[0].id, tracks[1].id])
        source.seek(to: 0.5)
        XCTAssertFalse(player.playing)
        source.playLyric(trackID: tracks[0].id.uuidString, generation: generation + 1, at: 0)
        XCTAssertEqual(player.position, 0.5, accuracy: 0.001)
        XCTAssertFalse(player.playing)
        XCTAssertEqual(player.playbackGeneration, generation)
    }

    func testFrontLyricsUseRealLineTimesOnly() async throws {
        let plain = try await FrontPlayerSession.lyrics("First\nSecond")
        XCTAssertFalse(plain.isTimed)
        XCTAssertEqual(plain.plainText, "First\nSecond")
        let timed = try await FrontPlayerSession.lyrics("[offset:+500]\n[00:10.00]First")
        XCTAssertEqual(timed.lines.map(\.time), [9.5])
        XCTAssertTrue(timed.lines.allSatisfy { $0.words.isEmpty })
    }
    #endif

    func testStoreUpdatesKeepTheMountedAccessoryMini() throws {
        try assertMiniSurvives(.storeUpdate)
    }

    func testParentReRenderKeepsTheMountedAccessoryMini() throws {
        try assertMiniSurvives(.reRender)
    }

    func testParentEnvironmentChangeKeepsTheMountedAccessoryMini() throws {
        try assertMiniSurvives(.environment)
    }

    func testScenePhaseChangeKeepsTheMountedAccessoryMini() throws {
        try assertMiniSurvives(.scenePhase)
    }

    func testKeyWindowChangeKeepsTheMountedAccessoryMini() throws {
        try assertMiniSurvives(.keyWindow)
    }

    /// A mini from another window, like an earlier test's while it tears
    /// down, can still report after `reset()`. Run 43811026418 counted one
    /// against the mini under test and failed with nothing replaced.
    func testProbeIgnoresTheMiniOfAnotherPlayer() throws {
        guard #available(iOS 26.1, *) else { throw XCTSkip("Native bottom accessory only") }
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let earlier = PlayerStore(library: library)
        defer { earlier.pause() }
        earlier.load(tracks[2], autoplay: false, context: tracks)
        let earlierWindow = try show(LibraryView(library: library, player: earlier, initialTab: .library))
        let originalKey = displacedKey
        waitUntil("earlier mini shows its track") { MiniAccessoryProbe.trackID(for: earlier) == tracks[2].id }

        MiniAccessoryProbe.reset()
        let player = PlayerStore(library: library)
        defer { player.pause() }
        player.load(tracks[0], autoplay: false, context: tracks)
        let window = try show(LibraryView(library: library, player: player, initialTab: .library))
        waitUntil("mini shows the first track") { MiniAccessoryProbe.trackID(for: player) == tracks[0].id }
        earlier.load(tracks[1], autoplay: false, context: tracks)
        waitUntil("earlier mini shows its next track") { MiniAccessoryProbe.trackID(for: earlier) == tracks[1].id }
        flushMainQueue()

        XCTAssertEqual(MiniAccessoryProbe.trackID(for: player), tracks[0].id)
        XCTAssertEqual(MiniAccessoryProbe.instances(for: player).count, 1)
        hide(window)
        displacedKey = originalKey
        hide(earlierWindow)
    }

    /// The shell is compared byte by byte, gaps included, and a gap holds
    /// leftover data: a Bool stored ahead of a reference re-ran the shell on
    /// updates that changed nothing, in about half of all runs (8 of 8 with an
    /// extra state in LibraryView), replacing the mini each time.
    func testShellStoresItsFieldsWithoutGaps() {
        XCTAssertEqual(LibraryTabsLayout.unusedBytes, 0)
    }

    /// The player zooms from the native accessory, found from UIKit, since
    /// nothing inside the accessory may be a UIKit view.
    func testPlayerZoomSourceIsTheNativeAccessory() throws {
        guard #available(iOS 26.1, *) else { throw XCTSkip("Native bottom accessory only") }
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let player = PlayerStore(library: library)
        defer { player.pause() }
        player.load(tracks[0], autoplay: false, context: tracks)
        MiniAccessoryProbe.reset()

        let window = try show(LibraryView(library: library, player: player, initialTab: .library))
        defer { hide(window) }
        waitUntil("mini shows the first track") { MiniAccessoryProbe.trackID(for: player) == tracks[0].id }
        flushMainQueue()
        let source = try XCTUnwrap(PlayerZoomAnchor().source(in: window), "No native accessory to zoom from")
        XCTAssertTrue(source.window === window)
        let frame = source.convert(source.bounds, to: window)
        XCTAssertFalse(frame.isEmpty)
        XCTAssertTrue(window.bounds.contains(frame), "\(frame) is outside the window \(window.bounds)")
        XCTAssertGreaterThan(frame.minY, window.bounds.midY, "\(frame) is not at the bottom of the window")
    }

    private func assertMiniSurvives(_ trigger: ParentTrigger, file: StaticString = #filePath,
                                    line: UInt = #line) throws {
        guard #available(iOS 26.1, *) else { throw XCTSkip("Native bottom accessory only") }
        let (root, library, tracks) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let player = PlayerStore(library: library)
        defer { player.pause() }
        player.load(tracks[0], autoplay: false, context: tracks)
        MiniAccessoryProbe.reset()
        let parent = ParentProbe()

        let window = try show(ParentHarness(probe: parent, trigger: trigger, library: library, player: player))
        defer { hide(window) }
        waitUntil("mini shows the first track") { MiniAccessoryProbe.trackID(for: player) == tracks[0].id }
        flushMainQueue()
        XCTAssertEqual(MiniAccessoryProbe.instances(for: player).count, 1, "Launch layout replaced the mini", file: file, line: line)

        for round in 1...2 {
            switch trigger {
            case .storeUpdate:
                // A library change the shell observes, then a playback change
                // the mini itself shows.
                library.togglePin(tracks[2])
                let next = tracks[round % 2]
                player.load(next, autoplay: false, context: tracks)
                waitUntil("mini shows the next track") { MiniAccessoryProbe.trackID(for: player) == next.id }
            case .keyWindow:
                let other = UIWindow(windowScene: try XCTUnwrap(window.windowScene))
                other.makeKeyAndVisible()
                flushMainQueue()
                other.isHidden = true
                window.makeKeyAndVisible()
            case .reRender, .environment, .scenePhase:
                let seen = parent.evaluations
                parent.tick += 1
                waitUntil("parent re-ran") { parent.evaluations > seen }
            }
            flushMainQueue()
        }
        XCTAssertEqual(MiniAccessoryProbe.instances(for: player).count, 1, "\(trigger) replaced the mini", file: file, line: line)
    }

    private func fixture(swipeSeries: Bool = false) throws -> (URL, LibraryStore, [Track]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000))
        buffer.frameLength = 8000
        for frame in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][frame] = 0 }
        var tracks: [Track] = []
        let names = swipeSeries ? ["Gunjou", "夜に駆ける", "Tori No Uta", "Leave It to Fate"] : ["First", "Second", "Third"]
        let artists = ["YOASOBI", "YOASOBI", "Lia & VISUAL ARTS / Key", "Kobaryo"]
        for (index, name) in names.enumerated() {
            let seconds = swipeSeries ? 10 - index : 1
            let artist = swipeSeries ? artists[index] : "Artist"
            let filename = name + ".wav"
            do {
                let file = try AVAudioFile(forWriting: root.appendingPathComponent(filename), settings: format.settings)
                for _ in 0..<seconds { try file.write(from: buffer) }
            }
            tracks.append(Track(id: UUID(), filename: filename, title: name, artist: artist, album: "Album",
                                duration: Double(seconds), sampleRate: 8000, bitDepth: 16))
        }
        var snapshot = LibrarySnapshot()
        snapshot.tracks = tracks
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        return (root, LibraryStore(root: root), tracks)
    }

    private var displacedKey: UIWindow?

    private func show<Content: View>(_ root: Content) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        displacedKey = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let controller = UIHostingController(rootView: root)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        return window
    }

    private func hide(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
        displacedKey?.makeKeyAndVisible()
        displacedKey = nil
    }

    /// Runs the main queue, where SwiftUI commits, until `condition` holds.
    /// The timeout only bounds a failure; it is not the pass condition.
    private func waitUntil(_ description: String, _ condition: @escaping () -> Bool) {
        let done = expectation(description: description)
        func poll() {
            if condition() { done.fulfill() } else { DispatchQueue.main.async(execute: poll) }
        }
        DispatchQueue.main.async(execute: poll)
        wait(for: [done], timeout: 5)
    }

    /// One more main-queue turn, so a replacement mounted in the same commit
    /// as the update has also run its `onAppear`.
    private func flushMainQueue() {
        let turned = expectation(description: "main queue turned")
        DispatchQueue.main.async { DispatchQueue.main.async { turned.fulfill() } }
        wait(for: [turned], timeout: 5)
    }
}

private enum ParentTrigger { case storeUpdate, reRender, environment, scenePhase, keyWindow }

private final class ParentProbe: ObservableObject {
    @Published var tick = 0
    var evaluations = 0
}

private struct ParentTickKey: EnvironmentKey { static let defaultValue = 0 }

private extension EnvironmentValues {
    var parentTick: Int {
        get { self[ParentTickKey.self] }
        set { self[ParentTickKey.self] = newValue }
    }
}

/// Stands in for the App body above LibraryView.
private struct ParentHarness: View {
    @ObservedObject var probe: ParentProbe
    let trigger: ParentTrigger
    let library: LibraryStore
    let player: PlayerStore

    var body: some View {
        let _ = probe.evaluations += 1
        let tick = probe.tick
        switch trigger {
        case .environment:
            LibraryView(library: library, player: player, initialTab: .library).environment(\.parentTick, tick)
        case .scenePhase:
            LibraryView(library: library, player: player, initialTab: .library).environment(\.scenePhase, tick % 2 == 1 ? .inactive : .active)
        case .storeUpdate, .reRender, .keyWindow:
            LibraryView(library: library, player: player, initialTab: .library)
        }
    }
}
