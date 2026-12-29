import AVFoundation
import XCTest
#if canImport(FrontAMPlayer)
import FrontAMPlayer
import Observation
#endif
@testable import Auraliva

@MainActor
final class TrackVersionTests: XCTestCase {
    private let idolISRC = "JPP302300157"

    private func makeTrack(
        id: UUID = UUID(), filename: String, title: String = "Idol", artist: String = "YOASOBI",
        album: String = "Single", duration: Double, sampleRate: Double, bitDepth: Int,
        codec: String? = nil, isrc: String? = nil, embedded: Bool = true,
        favorite: Bool = false, playCount: Int = 0, lastPlayed: Date? = nil, missing: Bool? = nil
    ) -> Track {
        var track = Track(id: id, filename: filename, title: title, artist: artist, album: album,
                          duration: duration, sampleRate: sampleRate, bitDepth: bitDepth)
        track.codec = codec
        track.isrc = isrc
        track.hasEmbeddedSongIdentity = embedded
        track.favorite = favorite
        track.playCount = playCount
        track.lastPlayed = lastPlayed
        track.missing = missing
        return track
    }

    private func alac(
        filename: String, duration: Double = 213.23, sampleRate: Double = 96_000,
        bitDepth: Int = 24, album: String = "Single", embedded: Bool = true
    ) -> Track {
        makeTrack(filename: filename, album: album, duration: duration, sampleRate: sampleRate,
                  bitDepth: bitDepth, codec: "alac", isrc: idolISRC, embedded: embedded)
    }

    private func atmos(filename: String = "atmos.m4a", duration: Double = 212.04,
                       album: String = "Idol - Single") -> Track {
        makeTrack(filename: filename, album: album, duration: duration, sampleRate: 48_000,
                  bitDepth: 0, codec: "atmos", isrc: idolISRC)
    }

    func testSameISRCKeepsTopCopiesAndHidesOnlyStrictlyLowerVersion() {
        let first = alac(filename: "library/01. Idol.m4a", album: "Playlist")
        let second = alac(filename: "another-folder/Idol ALAC.m4a", album: "Favorite Songs")
        let dolby = atmos()
        let index = TrackVersionIndex(tracks: [first, second, dolby])

        XCTAssertEqual(index.visibleTracks.map(\.id), [first.id, second.id])
        XCTAssertTrue(index.isHidden(dolby.id))
        XCTAssertEqual(index.visibleID(for: dolby.id), Optional(first.id))
        XCTAssertEqual(index.groupID(containing: first.id), "isrc:" + idolISRC)

        let firstChoices = index.choices(for: first)
        XCTAssertEqual(firstChoices.map(\.quality.key), [first.versionQuality.key, dolby.versionQuality.key])
        XCTAssertEqual(firstChoices.map(\.track.id), [first.id, dolby.id])
        XCTAssertTrue(firstChoices[0].isBest)
        XCTAssertFalse(firstChoices[1].isBest)
        XCTAssertEqual(firstChoices[0].track.versionDisplayTitle, "ALAC")
        XCTAssertTrue(firstChoices[0].track.versionDisplayDetail.contains("24-bit"))
        XCTAssertEqual(firstChoices[1].track.versionDisplayTitle, "Dolby Atmos")
        XCTAssertTrue(firstChoices[1].track.versionDisplayDetail.contains("E-AC-3"))
        XCTAssertEqual(index.choices(for: second).first?.track.id, second.id)

        let lower = index.selection(for: first, qualityKey: dolby.versionQuality.key)
        XCTAssertEqual(lower.anchor.id, first.id)
        XCTAssertEqual(lower.source.id, dolby.id)
        XCTAssertEqual(lower.variantID, Optional(dolby.id))
        XCTAssertEqual(index.selection(for: first, qualityKey: first.versionQuality.key).source.id, first.id)
        XCTAssertEqual(index.selection(for: first, qualityKey: nil).source.id, first.id)
        XCTAssertEqual(index.selection(for: second, qualityKey: dolby.versionQuality.key).anchor.id, second.id)
    }

    func testDifferentISRCsAreNotMergedBySimilarMetadata() {
        var first = makeTrack(filename: "one.m4a", duration: 166.37, sampleRate: 44_100,
                              bitDepth: 16, codec: "alac", isrc: "TCAJH2571943")
        var second = makeTrack(filename: "two.m4a", duration: 166.37, sampleRate: 44_100,
                               bitDepth: 16, codec: "alac", isrc: "JP92N2323458")
        first.album = second.album
        let index = TrackVersionIndex(tracks: [first, second])
        XCTAssertEqual(index.visibleTracks.count, 2)
        XCTAssertFalse(index.isHidden(first.id))
        XCTAssertFalse(index.isHidden(second.id))
        XCTAssertNotEqual(index.groupID(containing: first.id), index.groupID(containing: second.id))
    }

    func testFallbackUsesEmbeddedTitleArtistAndCloseDurationNotFilename() {
        let high = makeTrack(filename: "folder-a/01. Idol.m4a", duration: 213.23,
                             sampleRate: 96_000, bitDepth: 24, codec: "alac", embedded: true)
        let low = makeTrack(filename: "folder-b/completely-different-name.m4a", duration: 212.04,
                            sampleRate: 44_100, bitDepth: 16, codec: "alac", embedded: true)
        let index = TrackVersionIndex(tracks: [high, low])
        XCTAssertEqual(index.visibleTracks.map(\.id), [high.id])
        XCTAssertTrue(index.isHidden(low.id))
        XCTAssertEqual(index.choices(for: high).count, 2)

        let unnamedLow = makeTrack(filename: "folder-b/completely-different-name.m4a", duration: 212.04,
                                   sampleRate: 44_100, bitDepth: 16, codec: "alac", embedded: false)
        let images = TrackVersionIndex(tracks: [high, unnamedLow])
        XCTAssertEqual(images.visibleTracks.count, 2)
        XCTAssertFalse(images.isHidden(unnamedLow.id))
        XCTAssertEqual(images.choices(for: high).count, 1)

        let distant = makeTrack(filename: "folder-c/Idol.m4a", duration: 216.0,
                                sampleRate: 44_100, bitDepth: 16, codec: "alac", embedded: true)
        let distinct = TrackVersionIndex(tracks: [high, distant])
        XCTAssertEqual(distinct.visibleTracks.count, 2)
        XCTAssertEqual(distinct.choices(for: high).count, 1)
    }

    func testPlayableLowerCopyStaysVisibleWhenBetterCopyIsMissing() {
        var high = alac(filename: "high.m4a")
        high.missing = true
        let low = makeTrack(filename: "low.m4a", duration: 213.23, sampleRate: 44_100,
                            bitDepth: 16, codec: "alac", isrc: idolISRC)
        let index = TrackVersionIndex(tracks: [high, low])
        XCTAssertEqual(index.visibleTracks.map(\.id), [low.id])
        XCTAssertTrue(index.isHidden(high.id))
        XCTAssertEqual(index.choices(for: low).count, 1)
    }

    func testHiddenVersionUserStateMovesToVisibleBase() throws {
        let high = alac(filename: "high.m4a")
        let playedAt = Date(timeIntervalSince1970: 10_000)
        let low = makeTrack(filename: "low.m4a", duration: 213.23, sampleRate: 44_100,
                            bitDepth: 16, codec: "alac", isrc: idolISRC,
                            favorite: true, playCount: 4, lastPlayed: playedAt)
        let index = TrackVersionIndex(tracks: [high, low])
        let normalized = try XCTUnwrap(index.normalizingUserState([high, low]))
        let base = try XCTUnwrap(normalized.first { $0.id == high.id })
        let hidden = try XCTUnwrap(normalized.first { $0.id == low.id })
        XCTAssertTrue(base.favorite)
        XCTAssertEqual(base.playCount, 4)
        XCTAssertEqual(base.lastPlayed, playedAt)
        XCTAssertFalse(hidden.favorite)
        XCTAssertEqual(hidden.playCount, 0)
        XCTAssertNil(hidden.lastPlayed)
    }

    func testLibraryPrefsPlaylistMappingAndReload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var high = alac(filename: "high.m4a")
        var low = makeTrack(filename: "low.m4a", duration: 213.23, sampleRate: 44_100,
                            bitDepth: 16, codec: "alac", isrc: idolISRC)
        high.favorite = false
        low.favorite = false
        var playlist = Playlist(name: "Mixed")
        playlist.trackIDs = [low.id, high.id]
        var snapshot = LibrarySnapshot()
        snapshot.tracks = [high, low]
        snapshot.playlists = [playlist]
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))

        let library = LibraryStore(root: root)
        XCTAssertEqual(library.tracks.map(\.id), [high.id])
        XCTAssertEqual(library.allTracks.count, 2)
        XCTAssertEqual(library.tracks(for: playlist.trackIDs).map(\.id), [high.id])
        XCTAssertEqual(library.versionChoices(for: high).count, 2)
        XCTAssertEqual(library.preferredVersionSelection(for: high).source.id, high.id)

        library.rememberVersion(low.versionQuality.key, for: high)
        XCTAssertEqual(library.rememberedVersionQualityKey(for: high), low.versionQuality.key)
        XCTAssertEqual(library.preferredVersionSelection(for: high).source.id, low.id)
        XCTAssertEqual(library.preferredVersionSelection(for: low).source.id, low.id)

        let reloaded = LibraryStore(root: root)
        XCTAssertEqual(reloaded.preferredVersionSelection(for: high).source.id, low.id)
        XCTAssertEqual(reloaded.rememberedVersionQualityKey(for: high), low.versionQuality.key)

        reloaded.rememberVersion(high.versionQuality.key, for: high)
        XCTAssertNil(reloaded.rememberedVersionQualityKey(for: high))
        let savedPlaylist = try XCTUnwrap(reloaded.snapshot.playlists.first)
        reloaded.removeFromPlaylist(high, playlist: savedPlaylist)
        XCTAssertTrue(reloaded.snapshot.playlists.first?.trackIDs.isEmpty == true)
    }

    func testLibraryMovesFavoriteFromHiddenVersionToVisibleSong() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let high = alac(filename: "high.m4a")
        let low = makeTrack(filename: "low.m4a", duration: 213.23, sampleRate: 44_100,
                            bitDepth: 16, codec: "alac", isrc: idolISRC, favorite: true)
        var snapshot = LibrarySnapshot()
        snapshot.tracks = [high, low]
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        let library = LibraryStore(root: root)
        XCTAssertEqual(library.tracks.first?.favorite, true)
        XCTAssertEqual(library.allTracks.first { $0.id == low.id }?.favorite, false)
    }

    func testPausedSwitchKeepsSongAndQueueWhileChangingAudio() throws {
        let (root, library, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let player = PlayerStore(library: library)
        defer { player.pause() }
        player.load(high, autoplay: false)
        XCTAssertEqual(player.current?.id, high.id)
        XCTAssertEqual(player.currentAudio?.id, high.id)
        XCTAssertEqual(player.queueIDs, [high.id])

        player.switchVersion(to: low.versionQuality.key)
        XCTAssertEqual(player.current?.id, high.id)
        XCTAssertEqual(player.currentAudio?.id, low.id)
        XCTAssertFalse(player.playing)
        XCTAssertEqual(player.queueIDs, [high.id])
        XCTAssertEqual(library.rememberedVersionQualityKey(for: high), low.versionQuality.key)

        player.switchVersion(to: high.versionQuality.key)
        XCTAssertEqual(player.current?.id, high.id)
        XCTAssertEqual(player.currentAudio?.id, high.id)
        XCTAssertNil(library.rememberedVersionQualityKey(for: high))
    }

    #if canImport(FrontAMPlayer)
    func testFrontQualityNotifiesOpenDialogWhenOnlyTheFileChanges() async throws {
        let (root, library, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause() }
        store.load(high, autoplay: false)
        let session = FrontPlayerSession(library: library, store: store)
        let song = try XCTUnwrap(session.player.currentTrack)
        let actions = session.services.actions

        for (from, to) in [(high, low), (low, high)] {
            // Observe exactly what FrontAM reads. A manual refresh or a second
            // lookup alone would hide a stale badge on a paused, unchanged song.
            let changed = expectation(description: "FrontAM received the loaded version")
            let before = withObservationTracking {
                actions.audioQuality(for: song)
            } onChange: {
                changed.fulfill()
            }
            let previous = try XCTUnwrap(before)
            XCTAssertEqual(previous.currentVersionID, from.versionQuality.key)
            actions.selectAudioQualityVersion(trackID: song.id, versionID: to.versionQuality.key)
            await fulfillment(of: [changed], timeout: 2)
            let after = try XCTUnwrap(actions.audioQuality(for: song))
            XCTAssertEqual(session.player.currentTrack?.id, song.id)
            XCTAssertEqual(store.currentAudio?.id, to.id)
            XCTAssertEqual(after.currentVersionID, to.versionQuality.key)
            let path = try XCTUnwrap(store.pathAssessment).detail
            XCTAssertEqual(after.detail, to.losslessSpecification + "\n" + path)
            XCTAssertEqual(after.versions.map(\.id), previous.versions.map(\.id))
            XCTAssertFalse(store.playing)
        }
    }

    func testFrontQualityKeepsLoadedVersionWhenTargetCannotOpen() throws {
        let (root, library, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause() }
        store.load(high, autoplay: false)
        let session = FrontPlayerSession(library: library, store: store)
        let song = try XCTUnwrap(session.player.currentTrack)
        let actions = session.services.actions
        try FileManager.default.removeItem(at: library.url(for: low))
        actions.selectAudioQualityVersion(trackID: song.id, versionID: low.versionQuality.key)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(store.currentAudio?.id, high.id)
        XCTAssertNil(library.rememberedVersionQualityKey(for: high))
        XCTAssertEqual(actions.audioQuality(for: song)?.currentVersionID, high.versionQuality.key)
    }
    #endif

    func testRememberedVersionIsUsedForNextPlayback() throws {
        let (root, library, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        library.rememberVersion(low.versionQuality.key, for: high)
        let player = PlayerStore(library: library)
        defer { player.pause() }
        player.load(high, autoplay: false)
        XCTAssertEqual(player.current?.id, high.id)
        XCTAssertEqual(player.currentAudio?.id, low.id)
        XCTAssertFalse(player.playing)
    }

    func testSwitchWhilePlayingKeepsTransportState() throws {
        let (root, library, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let player = PlayerStore(library: library)
        defer { player.pause() }
        player.load(high, autoplay: false)
        let queue = player.queueIDs
        player.resume()
        waitUntil("playback starts") { player.playing }
        player.switchVersion(to: low.versionQuality.key)
        waitUntil("lower version loads") { player.currentAudio?.id == low.id && !player.isLoading }
        XCTAssertTrue(player.playing)
        XCTAssertEqual(player.current?.id, high.id)
        XCTAssertEqual(player.queueIDs, queue)
    }

    func testAudioTagHelpers() {
        XCTAssertEqual(AudioTags.normalizedISRC("jpp30-2300157"), idolISRC)
        XCTAssertNil(AudioTags.normalizedISRC("too-short"))
        XCTAssertEqual(AudioTags.role(for: "itsk/----:com.apple.iTunes:ISRC"), AudioTags.Role.isrc)
        XCTAssertEqual(AudioTags.role(for: "TSRC"), AudioTags.Role.isrc)
        XCTAssertNil(AudioTags.role(for: "itsk/----:com.apple.iTunes:COMMENT"))
    }

    private func audioFixture() throws -> (root: URL, library: LibraryStore, high: Track, low: Track) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let highURL = root.appendingPathComponent("high.wav")
        let lowURL = root.appendingPathComponent("low.wav")
        try writeTone(highURL, sampleRate: 48_000)
        try writeTone(lowURL, sampleRate: 44_100)
        let high = makeTrack(filename: "high.wav", duration: 5, sampleRate: 48_000,
                             bitDepth: 16, isrc: idolISRC)
        let low = makeTrack(filename: "low.wav", duration: 5, sampleRate: 44_100,
                            bitDepth: 16, isrc: idolISRC)
        var snapshot = LibrarySnapshot()
        snapshot.tracks = [high, low]
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        return (root, LibraryStore(root: root), high, low)
    }

    private func writeTone(_ url: URL, sampleRate: Double) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let frames = AVAudioFrameCount(sampleRate * 5)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<2 {
            for frame in 0..<Int(frames) { buffer.floatChannelData![channel][frame] = 0 }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    private func waitUntil(_ description: String, timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
        let done = expectation(description: description)
        func poll() {
            if condition() {
                done.fulfill()
            } else {
                DispatchQueue.main.async(execute: poll)
            }
        }
        DispatchQueue.main.async(execute: poll)
        wait(for: [done], timeout: timeout)
    }
}
