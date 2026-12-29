import XCTest
@testable import Auraliva

final class M4AAudioInfoTests: XCTestCase {
    func testReadsALACBitDepthAndSampleRateFromSampleEntry() throws {
        let data = container(entry: "alac", child: alacAtom(bitDepth: 24, sampleRate: 96_000, channels: 2))
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .alac(let info) = try M4AAudioInfo.read(url) else {
            return XCTFail("Expected an ALAC sample description")
        }
        XCTAssertEqual(info.bitDepth, 24)
        XCTAssertEqual(info.sampleRate, 96_000)
        XCTAssertEqual(info.channels, 2)
    }

    func testAACSampleEntryIsNotALAC() throws {
        let data = container(entry: "mp4a", child: Data())
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try M4AAudioInfo.read(url), M4AAudioInfo.Codec.other)
    }

    func testReadsDolbyAtmosFromEAC3JOC() throws {
        // Idol.m4a: E-AC-3 with the JOC extension and complexity index 16.
        let dec3 = Data([0x18, 0x00, 0x20, 0x0f, 0x00, 0x01, 0x10])
        let data = container(entry: "ec-3", child: box("dec3", dec3), sampleRate: 48_000)
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .dolby(let dolby) = try M4AAudioInfo.read(url) else {
            return XCTFail("Expected a Dolby sample description")
        }
        XCTAssertEqual(dolby.profile, .atmos)
        XCTAssertEqual(dolby.sampleRate ?? 0, 48_000)
    }

    func testReadsDolbyDigitalPlusWithoutJOC() throws {
        let dec3 = Data([0x18, 0x00, 0x20, 0x0f, 0x00])
        let data = container(entry: "ec-3", child: box("dec3", dec3), sampleRate: 48_000)
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .dolby(let dolby) = try M4AAudioInfo.read(url) else {
            return XCTFail("Expected a Dolby sample description")
        }
        XCTAssertEqual(dolby.profile, .digitalPlus)
        XCTAssertEqual(dolby.sampleRate ?? 0, 48_000)
    }

    func testInvalidJOCComplexityIsNotAtmos() throws {
        let dec3 = Data([0x18, 0x00, 0x20, 0x0f, 0x00, 0x01, 0x00])
        let data = container(entry: "ec-3", child: box("dec3", dec3), sampleRate: 48_000)
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .dolby(let dolby) = try M4AAudioInfo.read(url) else {
            return XCTFail("Expected a Dolby sample description")
        }
        XCTAssertEqual(dolby.profile, .digitalPlus)
    }

    func testReadsDolbyDigitalFromAC3SampleEntry() throws {
        let data = container(entry: "ac-3", child: Data(), sampleRate: 48_000)
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .dolby(let dolby) = try M4AAudioInfo.read(url) else {
            return XCTFail("Expected a Dolby sample description")
        }
        XCTAssertEqual(dolby.profile, .digital)
        XCTAssertEqual(dolby.sampleRate ?? 0, 48_000)
    }

    func testMissingMovieIsUnknown() throws {
        let data = box("ftyp", concat([Data("M4A ".utf8), Data(count: 4)]))
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try M4AAudioInfo.read(url), M4AAudioInfo.Codec.unknown)
    }

    func testReadsISRCFromFreeformTag() throws {
        let ilst = box("ilst", freeformISRC("JPP302300157"))
        let meta = box("meta", concat([uint32(0), ilst]))
        let data = concat([
            box("ftyp", concat([Data("M4A ".utf8), Data(count: 4)])),
            box("moov", box("udta", meta)),
        ])
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try M4AAudioInfo.readISRC(url), "JPP302300157")
    }

    func testUnrelatedFreeformTagIsNotISRC() throws {
        let ilst = box("ilst", freeformTag("COMMENT", value: "JPP302300157"))
        let meta = box("meta", concat([uint32(0), ilst]))
        let data = concat([
            box("ftyp", concat([Data("M4A ".utf8), Data(count: 4)])),
            box("moov", box("udta", meta)),
        ])
        let url = try temporary(data)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(try M4AAudioInfo.readISRC(url))
    }

    func testTrackISRCAndEmbeddedIdentitySurviveCodableRoundTrip() throws {
        var track = Track(id: UUID(), filename: "song.m4a", title: "Song", artist: "Artist",
                          album: "Album", duration: 1, sampleRate: 48_000, bitDepth: 0,
                          codec: "atmos")
        track.isrc = "JPP302300157"
        track.hasEmbeddedSongIdentity = true
        let data = try JSONEncoder().encode(track)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(decoded.isrc, "JPP302300157")
        XCTAssertTrue(decoded.hasEmbeddedSongIdentity)
    }

    func testTrackQualityLabelsUseALACFacts() {
        let alac = Track(id: UUID(), filename: "song.m4a", title: "Song", artist: "Artist",
                         album: "Album", duration: 1, sampleRate: 44_100, bitDepth: 16)
        XCTAssertTrue(alac.isLosslessSource)
        XCTAssertEqual(alac.qualityBadge, "Lossless")
        XCTAssertEqual(alac.formatName, "ALAC")
        XCTAssertTrue(alac.losslessSpecification.hasPrefix("ALAC"))
        XCTAssertTrue(alac.losslessSpecification.contains("16-bit"))
        XCTAssertTrue(alac.losslessSpecification.contains("44.1"))

        let aac = Track(id: UUID(), filename: "song.m4a", title: "Song", artist: "Artist",
                        album: "Album", duration: 1, sampleRate: 44_100, bitDepth: 0)
        XCTAssertFalse(aac.isLosslessSource)
        XCTAssertEqual(aac.qualityBadge, "M4A")
        XCTAssertEqual(aac.formatName, "M4A")
    }

    func testTrackCodecSurvivesCodableRoundTrip() throws {
        let track = Track(id: UUID(), filename: "song.m4a", title: "Song", artist: "Artist",
                          album: "Album", duration: 1, sampleRate: 48_000, bitDepth: 0, codec: "atmos")
        let data = try JSONEncoder().encode(track)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(decoded.codec, "atmos")
        XCTAssertEqual(decoded.qualityBadge, "Dolby Atmos")
    }

    func testTrackQualityLabelsUseDolbyFacts() {
        let atmos = Track(id: UUID(), filename: "song.m4a", title: "Song", artist: "Artist",
                          album: "Album", duration: 1, sampleRate: 48_000, bitDepth: 0, codec: "atmos")
        XCTAssertFalse(atmos.isLosslessSource)
        XCTAssertEqual(atmos.qualityBadge, "Dolby Atmos")
        XCTAssertEqual(atmos.formatName, "Dolby Atmos")
        XCTAssertTrue(atmos.dolbySpecification?.hasPrefix("Dolby Atmos · E-AC-3") == true)
        XCTAssertTrue(atmos.dolbySpecification?.contains("48.0") == true)

        let digitalPlus = Track(id: UUID(), filename: "song.m4a", title: "Song", artist: "Artist",
                                album: "Album", duration: 1, sampleRate: 48_000, bitDepth: 0,
                                codec: "digitalPlus")
        XCTAssertEqual(digitalPlus.qualityBadge, "Dolby Digital Plus")

        let digital = Track(id: UUID(), filename: "song.m4a", title: "Song", artist: "Artist",
                            album: "Album", duration: 1, sampleRate: 48_000, bitDepth: 0,
                            codec: "digital")
        XCTAssertEqual(digital.qualityBadge, "Dolby Digital")
    }

    private func container(entry type: String, child: Data, sampleRate: UInt32 = 44_100) -> Data {
        let entry = sampleEntry(type: type, child: child, sampleRate: sampleRate)
        var stsd = Data()
        stsd.append(uint32(0))
        stsd.append(uint32(1))
        stsd.append(entry)
        return concat([
            box("ftyp", concat([Data("M4A ".utf8), Data(count: 4)])),
            box("moov", box("trak", box("mdia", box("minf", box("stbl", box("stsd", stsd)))))),
        ])
    }

    private func sampleEntry(type: String, child: Data, sampleRate: UInt32 = 44_100) -> Data {
        var entry = Data()
        entry.append(uint32(UInt32(36 + child.count)))
        entry.append(contentsOf: type.utf8)
        entry.append(Data(count: 6))
        entry.append(uint16(1))
        entry.append(uint16(0))
        entry.append(uint16(0))
        entry.append(uint32(0))
        entry.append(uint16(2))
        entry.append(uint16(16))
        entry.append(uint16(0))
        entry.append(uint16(0))
        entry.append(uint32(sampleRate << 16))
        entry.append(child)
        return entry
    }

    private func alacAtom(bitDepth: UInt8, sampleRate: UInt32, channels: UInt8) -> Data {
        var payload = Data()
        payload.append(uint32(0))
        payload.append(uint32(4096))
        payload.append(contentsOf: [0, bitDepth, 40, 10, 14, channels])
        payload.append(uint16(255))
        payload.append(uint32(16_388))
        payload.append(uint32(1_411_200))
        payload.append(uint32(sampleRate))
        return box("alac", payload)
    }

    private func box(_ type: String, _ payload: Data) -> Data {
        var data = uint32(UInt32(payload.count + 8))
        data.append(contentsOf: type.utf8)
        data.append(payload)
        return data
    }

    private func freeformISRC(_ value: String) -> Data {
        freeformTag("ISRC", value: value)
    }

    private func freeformTag(_ name: String, value: String) -> Data {
        let mean = box("mean", concat([uint32(0), Data("com.apple.iTunes".utf8)]))
        let tagName = box("name", concat([uint32(0), Data(name.utf8)]))
        let data = box("data", concat([uint32(1), uint32(0), Data(value.utf8)]))
        return box("----", concat([mean, tagName, data]))
    }

    private func concat(_ parts: [Data]) -> Data {
        var data = Data()
        for part in parts { data.append(part) }
        return data
    }

    private func uint16(_ value: UInt16) -> Data {
        var result = Data()
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { result.append(contentsOf: $0) }
        return result
    }

    private func uint32(_ value: UInt32) -> Data {
        var result = Data()
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { result.append(contentsOf: $0) }
        return result
    }

    private func temporary(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try data.write(to: url)
        return url
    }
}
