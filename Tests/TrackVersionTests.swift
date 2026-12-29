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
        pinned: Bool = false, playCount: Int = 0, lastPlayed: Date? = nil, missing: Bool? = nil
    ) -> Track {
        var track = Track(id: id, filename: filename, title: title, artist: artist, album: album,
                          duration: duration, sampleRate: sampleRate, bitDepth: bitDepth)
        track.codec = codec
        track.isrc = isrc
        track.hasEmbeddedSongIdentity = embedded
        track.isPinned = pinned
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

    func testIndexBuiltOnceAndReusedForUserEditsAndLatestHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let high = alac(filename: "best.m4a")
        var low = atmos()
        low.isPinned = true
        low.playCount = 3
        var snapshot = LibrarySnapshot()
        snapshot.tracks = [low, high]
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        var builds = 0
        let library = LibraryStore(root: root, makeVersionIndex: { tracks in
            builds += 1
            return TrackVersionIndex(tracks: tracks)
        })
        XCTAssertEqual(builds, 1)
        XCTAssertTrue(library.preferredVersionSelection(for: low).anchor.isPinned)
        let list = try XCTUnwrap(library.createPlaylist("Before"))
        library.add([low, high], to: list)
        library.rename(list, to: "After")
        XCTAssertEqual(library.catalogRevision, 0)
        library.togglePin(high)
        XCTAssertEqual(library.catalogRevision, 1)
        library.recordPlay(id: high.id)
        library.flushPlayHistory()
        let recent = try XCTUnwrap(library.track(high.id))
        XCTAssertEqual(recent.playCount, 4)
        XCTAssertNotNil(recent.lastPlayed)
        XCTAssertFalse(recent.isPinned)
        XCTAssertEqual(library.tracks.first, recent)
        XCTAssertEqual(library.versionChoices(for: low).first?.track, recent)
        XCTAssertEqual(library.preferredVersionSelection(for: high).source, recent)
        XCTAssertEqual(library.versionSelection(for: low, qualityKey: low.versionQuality.key).anchor, recent)
        XCTAssertEqual(library.catalogRevision, 1)
        XCTAssertEqual(builds, 1)
        try Data().write(to: library.url(for: low))
        library.remove(low)
        XCTAssertEqual(builds, 2)
        XCTAssertEqual(library.catalogRevision, 2)
        XCTAssertEqual(library.versionChoices(for: high).map(\.track), [recent])
    }

    func testFailedCatalogWriteKeepsVisibleIndexAndPreference() throws {
        let (root, library, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        library.rememberVersion(low.versionQuality.key, for: high)
        let file = root.appendingPathComponent("library.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        try Data().write(to: file.appendingPathComponent("block-replacement"))
        let revision = library.versionRevision
        library.remove(low)
        XCTAssertNotNil(library.errorMessage)
        XCTAssertEqual(library.catalogRevision, 0)
        XCTAssertEqual(library.versionRevision, revision)
        XCTAssertEqual(library.visibleTrackID(for: low.id), high.id)
        XCTAssertEqual(library.preferredVersionSelection(for: high).source.id, low.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.url(for: low).path))
    }

    func testIndexInvalidationChecksOrderAvailabilityIdentityAndQuality() {
        let original = alac(filename: "high.m4a")
        let other = atmos()
        XCTAssertFalse(TrackVersionIndex.canReuse(from: [original, other], to: [other, original]))
        var updated = original
        updated.isPinned = true
        updated.artworkFilename = "cover.jpg"
        updated.playCount += 1
        XCTAssertTrue(TrackVersionIndex.canReuse(from: [original], to: [updated]))
        updated.missing = true
        XCTAssertFalse(TrackVersionIndex.canReuse(from: [original], to: [updated]))
        updated = original
        updated.isrc = nil
        XCTAssertFalse(TrackVersionIndex.canReuse(from: [original], to: [updated]))
        updated = original
        updated.bitDepth = 16
        XCTAssertFalse(TrackVersionIndex.canReuse(from: [original], to: [updated]))
    }

    func testFallbackWorkSkipsStrongOnlyAndPreservesAmbiguousRecordings() {
        var calls = 0
        func normalize(_ text: String) -> String? {
            calls += 1
            return ReleaseMatching.normalizedKnown(text)
        }
        let first = alac(filename: "first.m4a")
        var second = first
        second.id = UUID()
        second.isrc = nil
        second.musicBrainzRecordingMBID = "other"
        let weak = makeTrack(filename: "weak.m4a", duration: 212, sampleRate: 48_000,
                             bitDepth: 0, codec: "atmos")
        _ = TrackVersionIndex(tracks: [first, second], normalize: normalize)
        XCTAssertEqual(calls, 0)
        let mixed = TrackVersionIndex(tracks: [first, second, weak], normalize: normalize)
        XCTAssertEqual(calls, 6)
        XCTAssertEqual(mixed.groupID(containing: weak.id), "track:" + weak.id.uuidString)
        let duplicate = alac(filename: "duplicate.m4a")
        let unique = TrackVersionIndex(tracks: [first, duplicate, weak])
        XCTAssertEqual(unique.visibleID(for: weak.id), first.id)
        var unknown = weak
        unknown.artist = "Unknown Artist"
        let ignored = TrackVersionIndex(tracks: [first, unknown], normalize: normalize)
        XCTAssertEqual(calls, 8)
        XCTAssertEqual(ignored.visibleID(for: unknown.id), unknown.id)
    }

    func testIndependentWeakKeysKeepPreferenceNamesAndOrder() {
        let songs = (0..<1_000).map { i in
            makeTrack(filename: "file.m4a", title: "Song \(i)", duration: 185.4,
                      sampleRate: 44_100, bitDepth: 16)
        }
        let index = TrackVersionIndex(tracks: songs)
        XCTAssertEqual(index.visibleTracks(in: songs), songs)
        for (i, song) in songs.enumerated() {
            XCTAssertEqual(index.groupID(containing: song.id), "weak:song \(i)|yoasobi|185")
        }
        XCTAssertNil(index.normalizingUserState(songs))
    }

    func testSameNameWindowDistinguishesCopiesAmbiguityAndDurationBoundaries() {
        let strong = [("a", 99.0), ("a", 100.0), ("b", 101.0), ("a", 102.0), ("c", 200.0)]
        let candidates = strong.map { pair -> Track in
            var track = makeTrack(filename: "file.m4a", duration: pair.1, sampleRate: 96_000, bitDepth: 24)
            track.musicBrainzRecordingMBID = pair.0
            return track
        }
        let queries = [202.000002, 202, 198, 197.999998, 103, 101, 100, 99, 98, 97.999998].map {
            makeTrack(filename: "file.m4a", duration: $0, sampleRate: 44_100, bitDepth: 16)
        }
        let index = TrackVersionIndex(tracks: queries + Array(candidates.reversed()))
        for query in queries {
            let matches = Set(strong.filter { item in
                let tolerance = max(1.0, min(2.0, 0.01 * max(item.1, query.duration)))
                return abs(item.1 - query.duration) <= tolerance + 0.000_001
            }.map { $0.0 })
            let id = index.groupID(containing: query.id)
            if matches.count == 1, let match = matches.first {
                XCTAssertEqual(id, "mbid:" + match)
            } else if matches.isEmpty {
                XCTAssertTrue(id?.hasPrefix("weak:") == true)
            } else {
                XCTAssertEqual(id, "track:" + query.id.uuidString)
            }
        }
    }

    func testSameISRCKeepsTopCopiesAndHidesOnlyStrictlyLowerVersion() {
        let first = alac(filename: "library/01. Idol.m4a", album: "Playlist")
        let second = alac(filename: "another-folder/Idol ALAC.m4a", album: "Favorite Songs")
        let dolby = atmos()
        let tracks = [first, second, dolby]
        let index = TrackVersionIndex(tracks: tracks)

        XCTAssertEqual(index.visibleTracks(in: tracks).map(\.id), [first.id, second.id])
        XCTAssertTrue(index.isHidden(dolby.id))
        XCTAssertEqual(index.visibleID(for: dolby.id), Optional(first.id))
        XCTAssertEqual(index.groupID(containing: first.id), "isrc:" + idolISRC)

        let firstChoices = index.choices(for: first, in: tracks)
        XCTAssertEqual(firstChoices.map(\.quality.key), [first.versionQuality.key, dolby.versionQuality.key])
        XCTAssertEqual(firstChoices.map(\.track.id), [first.id, dolby.id])
        XCTAssertTrue(firstChoices[0].isBest)
        XCTAssertFalse(firstChoices[1].isBest)
        XCTAssertEqual(firstChoices[0].track.versionDisplayTitle, "ALAC")
        XCTAssertTrue(firstChoices[0].track.versionDisplayDetail.contains("24-bit"))
        XCTAssertEqual(firstChoices[1].track.versionDisplayTitle, "Dolby Atmos")
        XCTAssertTrue(firstChoices[1].track.versionDisplayDetail.contains("E-AC-3"))
        XCTAssertEqual(index.choices(for: second, in: tracks).first?.track.id, second.id)

        let lower = index.selection(for: first, qualityKey: dolby.versionQuality.key, in: tracks)
        XCTAssertEqual(lower.anchor.id, first.id)
        XCTAssertEqual(lower.source.id, dolby.id)
        XCTAssertEqual(lower.variantID, Optional(dolby.id))
        XCTAssertEqual(index.selection(for: first, qualityKey: first.versionQuality.key, in: tracks).source.id, first.id)
        XCTAssertEqual(index.selection(for: first, qualityKey: nil, in: tracks).source.id, first.id)
        XCTAssertEqual(index.selection(for: second, qualityKey: dolby.versionQuality.key, in: tracks).anchor.id, second.id)
    }

    func testDifferentISRCsAreNotMergedBySimilarMetadata() {
        var first = makeTrack(filename: "one.m4a", duration: 166.37, sampleRate: 44_100,
                              bitDepth: 16, codec: "alac", isrc: "TCAJH2571943")
        var second = makeTrack(filename: "two.m4a", duration: 166.37, sampleRate: 44_100,
                               bitDepth: 16, codec: "alac", isrc: "JP92N2323458")
        first.album = second.album
        let tracks = [first, second]
        let index = TrackVersionIndex(tracks: tracks)
        XCTAssertEqual(index.visibleTracks(in: tracks).count, 2)
        XCTAssertFalse(index.isHidden(first.id))
        XCTAssertFalse(index.isHidden(second.id))
        XCTAssertNotEqual(index.groupID(containing: first.id), index.groupID(containing: second.id))
    }

    func testFallbackUsesEmbeddedTitleArtistAndCloseDurationNotFilename() {
        let high = makeTrack(filename: "folder-a/01. Idol.m4a", duration: 213.23,
                             sampleRate: 96_000, bitDepth: 24, codec: "alac", embedded: true)
        let low = makeTrack(filename: "folder-b/completely-different-name.m4a", duration: 212.04,
                            sampleRate: 44_100, bitDepth: 16, codec: "alac", embedded: true)
        let tracks = [high, low]
        let index = TrackVersionIndex(tracks: tracks)
        XCTAssertEqual(index.visibleTracks(in: tracks).map(\.id), [high.id])
        XCTAssertTrue(index.isHidden(low.id))
        XCTAssertEqual(index.choices(for: high, in: tracks).count, 2)

        let unnamedLow = makeTrack(filename: "folder-b/completely-different-name.m4a", duration: 212.04,
                                   sampleRate: 44_100, bitDepth: 16, codec: "alac", embedded: false)
        let imagesTracks = [high, unnamedLow]
        let images = TrackVersionIndex(tracks: imagesTracks)
        XCTAssertEqual(images.visibleTracks(in: imagesTracks).count, 2)
        XCTAssertFalse(images.isHidden(unnamedLow.id))
        XCTAssertEqual(images.choices(for: high, in: imagesTracks).count, 1)

        let distant = makeTrack(filename: "folder-c/Idol.m4a", duration: 216.0,
                                sampleRate: 44_100, bitDepth: 16, codec: "alac", embedded: true)
        let distinctTracks = [high, distant]
        let distinct = TrackVersionIndex(tracks: distinctTracks)
        XCTAssertEqual(distinct.visibleTracks(in: distinctTracks).count, 2)
        XCTAssertEqual(distinct.choices(for: high, in: distinctTracks).count, 1)
    }

    func testPlayableLowerCopyStaysVisibleWhenBetterCopyIsMissing() {
        var high = alac(filename: "high.m4a")
        high.missing = true
        let low = makeTrack(filename: "low.m4a", duration: 213.23, sampleRate: 44_100,
                            bitDepth: 16, codec: "alac", isrc: idolISRC)
        let tracks = [high, low]
        let index = TrackVersionIndex(tracks: tracks)
        XCTAssertEqual(index.visibleTracks(in: tracks).map(\.id), [low.id])
        XCTAssertTrue(index.isHidden(high.id))
        XCTAssertEqual(index.choices(for: low, in: tracks).count, 1)
    }

    func testHiddenVersionUserStateMovesToVisibleBase() throws {
        let high = alac(filename: "high.m4a")
        let playedAt = Date(timeIntervalSince1970: 10_000)
        var low = makeTrack(filename: "low.m4a", duration: 213.23, sampleRate: 44_100,
                            bitDepth: 16, codec: "alac", isrc: idolISRC,
                            pinned: true, playCount: 4, lastPlayed: playedAt)
        low.favoriteAddedAt = playedAt
        let index = TrackVersionIndex(tracks: [high, low])
        let normalized = try XCTUnwrap(index.normalizingUserState([high, low]))
        let base = try XCTUnwrap(normalized.first { $0.id == high.id })
        let hidden = try XCTUnwrap(normalized.first { $0.id == low.id })
        XCTAssertTrue(base.isPinned)
        XCTAssertEqual(base.favoriteAddedAt, playedAt)
        XCTAssertNil(hidden.favoriteAddedAt)
        XCTAssertEqual(base.playCount, 4)
        XCTAssertEqual(base.lastPlayed, playedAt)
        XCTAssertFalse(hidden.isPinned)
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
        high.isPinned = false
        low.isPinned = false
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

        library.add([low, high], to: library.favoriteSongsPlaylist)
        XCTAssertEqual(library.favoriteSongIDs, [high.id])
        library.rememberVersion(low.versionQuality.key, for: high)
        XCTAssertEqual(library.rememberedVersionQualityKey(for: high), low.versionQuality.key)
        XCTAssertEqual(library.preferredVersionSelection(for: high).source.id, low.id)
        XCTAssertEqual(library.preferredVersionSelection(for: low).source.id, low.id)

        let reloaded = LibraryStore(root: root)
        XCTAssertEqual(reloaded.preferredVersionSelection(for: high).source.id, low.id)
        XCTAssertEqual(reloaded.favoriteSongIDs, [high.id])
        reloaded.toggleFavorite(low)
        XCTAssertTrue(reloaded.favoriteSongIDs.isEmpty)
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
                            bitDepth: 16, codec: "alac", isrc: idolISRC, pinned: true)
        var snapshot = LibrarySnapshot()
        snapshot.tracks = [high, low]
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        let library = LibraryStore(root: root)
        XCTAssertEqual(library.tracks.first?.isPinned, true)
        XCTAssertEqual(library.allTracks.first { $0.id == low.id }?.isPinned, false)
    }

    func testPlaylistPreviewBatchAndImportUseVisibleOrderWithoutRegrouping() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let high = alac(filename: "high.m4a")
        let equal = alac(filename: "equal.m4a")
        let low = atmos()
        var other = (0..<5).map { i in
            makeTrack(filename: "\(i).wav", title: "Piece \(i)", duration: 5,
                      sampleRate: 48_000, bitDepth: 16, embedded: false)
        }
        other[4].artworkFilename = "later.jpg"
        var playlist = Playlist(name: "Mixed")
        playlist.trackIDs = [low.id, UUID(), high.id]
        var snapshot = LibrarySnapshot()
        snapshot.tracks = [low, high, equal] + other
        snapshot.playlists = [playlist]
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        var builds = 0
        let library = LibraryStore(root: root, makeVersionIndex: { tracks in
            builds += 1
            return TrackVersionIndex(tracks: tracks)
        })
        library.add([equal, low, equal, high] + other + other, to: playlist)
        let updated = try XCTUnwrap(library.snapshot.playlists.first)
        XCTAssertEqual(updated.trackIDs, playlist.trackIDs + [equal.id] + other.map(\.id))
        let preview = library.playlistPreview(for: updated)
        XCTAssertEqual(preview.count, 7)
        XCTAssertEqual(preview.tiles.map(\.id), [high.id, equal.id, other[0].id, other[1].id])
        XCTAssertEqual(preview.cover?.id, other[4].id)
        let url = root.appendingPathComponent("mix.m3u8")
        try PlaylistExchange.render([low, high, equal, low]).write(to: url, atomically: true, encoding: .utf8)
        library.startImportPlaylists([url])
        XCTAssertEqual(library.snapshot.playlists.last?.trackIDs, [high.id, equal.id])
        XCTAssertEqual(builds, 1)
        XCTAssertEqual(library.catalogRevision, 0)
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

    func testQueueTailAndPreloadReuseVisibleIDsAndReadFreshHistory() throws {
        let (root, fixture, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var snapshot = fixture.snapshot
        var missing = high
        missing.id = UUID()
        missing.isrc = nil
        missing.hasEmbeddedSongIdentity = false
        missing.missing = true
        let otherFile = root.appendingPathComponent("other.wav")
        try FileManager.default.copyItem(at: fixture.url(for: high), to: otherFile)
        let others = (0..<999).map { i in
            makeTrack(filename: otherFile.lastPathComponent, title: "Song \(i)", duration: 5,
                      sampleRate: 48_000, bitDepth: 16, embedded: false)
        }
        snapshot.tracks += others + [missing]
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        var builds = 0
        let library = LibraryStore(root: root, makeVersionIndex: { tracks in
            builds += 1
            return TrackVersionIndex(tracks: tracks)
        })
        XCTAssertEqual(builds, 1)
        let playlist = try XCTUnwrap(library.createPlaylist("Thousand"))
        library.add(others + [low, high], to: playlist)
        XCTAssertEqual(library.snapshot.playlists.first?.trackIDs.count, 1_000)
        XCTAssertEqual(builds, 1)
        let player = PlayerStore(library: library)
        defer { player.pause() }
        let tail = try XCTUnwrap(others.last)
        let start = player.queueMappingPasses
        player.load(tail, autoplay: false, context: others + [missing, low, high, low])
        XCTAssertEqual(player.queueIDs, others.map(\.id) + [high.id])
        XCTAssertEqual(player.queueMappingPasses, start + 1)
        library.togglePin(high)
        player.reconcileLibrary()
        XCTAssertEqual(player.queueMappingPasses, start + 1)
        library.recordPlay(id: high.id)
        library.flushPlayHistory()
        library.rememberVersion(low.versionQuality.key, for: high)
        let next = try XCTUnwrap(player.nextPreloadSelection())
        XCTAssertEqual(next.anchor, library.track(high.id))
        XCTAssertEqual(next.anchor.playCount, 1)
        XCTAssertNotNil(next.anchor.lastPlayed)
        XCTAssertEqual(next.source.id, low.id)
        player.repeatMode = .one
        XCTAssertNil(player.nextPreloadSelection())
        player.repeatMode = .off
        player.skip()
        XCTAssertEqual(player.current, next.anchor)
        XCTAssertEqual(player.currentAudio?.id, low.id)
        XCTAssertNil(player.nextPreloadSelection())
        XCTAssertFalse(player.playing)
        player.repeatMode = .all
        XCTAssertEqual(player.nextPreloadSelection()?.anchor.id, others.first?.id)
        player.skip(backwards: true)
        XCTAssertEqual(player.current?.id, tail.id)
        XCTAssertEqual(player.queueMappingPasses, start + 1)
        player.toggleShuffle()
        player.toggleShuffle()
        XCTAssertEqual(player.queueIDs, others.map(\.id) + [high.id])
        library.remove(high)
        XCTAssertEqual(player.queuedTracks.map(\.id), others.map(\.id))
        player.reconcileLibrary()
        XCTAssertEqual(player.contextIDs, others.map(\.id))
        XCTAssertEqual(player.queueIDs, player.contextIDs)
    }

    #if canImport(FrontAMPlayer)
    func testFrontQualitySkipsVersionRowsAfterLastAlternativeIsRemoved() throws {
        let (root, library, high, low) = try audioFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PlayerStore(library: library)
        defer { store.pause() }
        store.load(high, autoplay: false)
        let session = FrontPlayerSession(library: library, store: store)
        let song = try XCTUnwrap(session.player.currentTrack)
        let actions = session.services.actions
        XCTAssertEqual(actions.audioQuality(for: song)?.versions.count, 2)
        library.remove(low)
        let quality = try XCTUnwrap(actions.audioQuality(for: song))
        XCTAssertTrue(quality.versions.isEmpty)
        XCTAssertEqual(quality.currentVersionID, high.versionQuality.key)
        XCTAssertEqual(quality.detail, high.losslessSpecification + "\n" + (try XCTUnwrap(store.pathAssessment)).detail)
    }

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
