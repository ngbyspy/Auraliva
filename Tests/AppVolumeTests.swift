import AVFoundation
import XCTest
@testable import Auraliva

@MainActor
final class AppVolumeTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testStartsOffAndKeepsLastLevelWhileDisabled() throws {
        let defaults = try makeDefaults()
        let volume = AppVolume(defaults: defaults)
        XCTAssertFalse(volume.isEnabled)
        XCTAssertEqual(volume.percent, 100)
        XCTAssertEqual(volume.gain, 1)
        volume.isEnabled = true
        XCTAssertEqual(volume.gain, 1)
        volume.setPercent(32)
        XCTAssertEqual(volume.gain, 0.32, accuracy: 0.0001)
        volume.isEnabled = false
        volume.setPercent(75)
        XCTAssertEqual(volume.gain, 1)
        let restored = AppVolume(defaults: defaults)
        XCTAssertFalse(restored.isEnabled)
        XCTAssertEqual(restored.percent, 32)
        restored.isEnabled = true
        XCTAssertEqual(restored.gain, 0.32, accuracy: 0.0001)
        restored.setPercent(110)
        XCTAssertEqual(restored.percent, 100)
        XCTAssertEqual(restored.gain, 1)
    }

    func testMuteRestoresBeforeLoadAndChangesUpdateMixerAndPathInPlace() throws {
        let defaults = try makeDefaults()
        let previous = AppVolume(defaults: defaults)
        previous.isEnabled = true
        previous.setPercent(-1)
        XCTAssertEqual(previous.percent, 0)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var snapshot = LibrarySnapshot()
        for rate in [44_100, 48_000] {
            let name = "\(rate).wav"
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
            buffer.frameLength = buffer.frameCapacity
            for frame in 0..<rate { buffer.floatChannelData![0][frame] = 0 }
            try AVAudioFile(forWriting: root.appendingPathComponent(name), settings: format.settings).write(from: buffer)
            snapshot.tracks.append(Track(id: UUID(), filename: name, title: name, artist: "Artist", album: "Album",
                                         duration: 1, sampleRate: Double(rate), bitDepth: 16))
        }
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))
        let engine = AVAudioEngine()
        let player = PlayerStore(library: LibraryStore(root: root), volumeDefaults: defaults, audioEngine: engine)
        let volume = player.appVolume
        XCTAssertTrue(volume.isEnabled)
        XCTAssertEqual(volume.percent, 0)
        XCTAssertEqual(engine.mainMixerNode.outputVolume, 0)
        let tracks = snapshot.tracks
        player.load(tracks[0], autoplay: false, at: 0.25, context: tracks)
        XCTAssertEqual(player.current?.id, tracks[0].id)
        XCTAssertEqual(engine.mainMixerNode.outputVolume, 0)
        let generation = player.playbackGeneration
        let queue = player.queueIDs
        let wireless = player.pathAssessment?.level == .wireless
        volume.setPercent(35)
        XCTAssertEqual(engine.mainMixerNode.outputVolume, 0.35, accuracy: 0.0001)
        XCTAssertEqual(player.pathAssessment?.level, wireless ? .wireless : .digitalVolume)
        XCTAssertEqual(player.outputAssessment(for: tracks[1]).level, wireless ? .wireless : .digitalVolume)
        volume.isEnabled = false
        XCTAssertEqual(engine.mainMixerNode.outputVolume, 1)
        XCTAssertNotEqual(player.pathAssessment?.level, .digitalVolume)
        volume.isEnabled = true
        XCTAssertEqual(player.pathAssessment?.level, wireless ? .wireless : .digitalVolume)
        XCTAssertEqual(player.playbackGeneration, generation)
        XCTAssertEqual(player.queueIDs, queue)
        XCTAssertEqual(player.position, 0.25, accuracy: 0.001)
        XCTAssertFalse(player.playing)
        player.load(tracks[1], autoplay: false)
        XCTAssertEqual(player.current?.id, tracks[1].id)
        XCTAssertEqual(engine.mainMixerNode.outputVolume, 0.35, accuracy: 0.0001)
        volume.setPercent(100)
        XCTAssertEqual(engine.mainMixerNode.outputVolume, 1)
        XCTAssertNotEqual(player.pathAssessment?.level, .digitalVolume)
    }
}
