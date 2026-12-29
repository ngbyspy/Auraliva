import Foundation

/// Reads the audio sample description of an MP4/M4A container without loading
/// the audio payload. AVAudioFile doesn't expose the ALAC bit depth for a
/// compressed `.m4a`; the ALAC sample entry stores it. Dolby E-AC-3 stores its
/// JOC (Dolby Atmos) flag in the `dec3` box. Do not guess from the extension:
/// M4A can hold AAC, ALAC or Dolby audio.
enum M4AAudioInfo {
    struct ALAC: Equatable, Sendable {
        var bitDepth: Int
        var sampleRate: Double
        var channels: Int
    }

    struct Dolby: Equatable, Sendable {
        enum Profile: String, Equatable, Sendable {
            case atmos
            case digitalPlus
            case digital
        }

        var profile: Profile
        var sampleRate: Double?
    }

    enum Codec: Equatable, Sendable {
        case alac(ALAC)
        case dolby(Dolby)
        case other
        case unknown
    }

    private struct Box {
        var type: String
        var contentStart: UInt64
        var end: UInt64
    }

    private struct BitReader {
        let data: Data
        var position = 0

        var remaining: Int { data.count * 8 - position }

        mutating func read(_ count: Int) -> Int? {
            guard count >= 0, count <= remaining else { return nil }
            var value = 0
            for _ in 0..<count {
                let index = position / 8
                let bit = (data[data.startIndex + index] >> (7 - position % 8)) & 1
                value = (value << 1) | Int(bit)
                position += 1
            }
            return value
        }

        mutating func skip(_ count: Int) -> Bool { read(count) != nil }
    }

    private final class Reader {
        private let handle: FileHandle
        private let onRead: ((Int) -> Void)?
        private var position: UInt64?

        init(handle: FileHandle, onRead: ((Int) -> Void)?) {
            self.handle = handle
            self.onRead = onRead
        }

        func read(at offset: UInt64, count: Int) throws -> Data? {
            try Task.checkCancellation()
            // Adjacent headers and their payloads are already at the cursor.
            // After an incomplete or throwing read, force a seek on the next attempt.
            let needsSeek = position != offset
            position = nil
            if needsSeek { try handle.seek(toOffset: offset) }
            onRead?(count)
            guard let data = try handle.read(upToCount: count), data.count == count else { return nil }
            position = offset + UInt64(count)
            return data
        }
    }

    static func read(_ url: URL) throws -> Codec {
        try readMetadata(url).codec
    }

    static func readISRC(_ url: URL) throws -> String? {
        try readMetadata(url).isrc
    }

    /// Share the file and the movie location, but keep the two results independent.
    /// The optional observer counts logical byte requests for scanner tests.
    static func readMetadata(_ url: URL, onRead: ((Int) -> Void)? = nil) throws -> (codec: Codec, isrc: String?) {
        guard url.pathExtension.lowercased() == "m4a" else { return (.other, nil) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileEnd = try handle.seekToEnd()
        let file = Reader(handle: handle, onRead: onRead)
        var offset: UInt64 = 0
        for _ in 0..<128 {
            guard let box = try readBox(file, at: offset, limit: fileEnd) else { break }
            offset = box.end
            guard box.type == "moov" else { continue }
            let codec: Codec
            do {
                var sawDescription = false
                let result = try findCodec(file, start: box.contentStart, end: box.end,
                                           depth: 0, sawDescription: &sawDescription)
                codec = result ?? (sawDescription ? .other : .unknown)
            } catch is CancellationError { throw CancellationError() }
            catch { codec = .unknown }
            do {
                var remaining = 4096
                let isrc = try findISRC(file, start: box.contentStart, end: box.end, depth: 0, remaining: &remaining)
                return (codec, isrc)
            } catch is CancellationError { throw CancellationError() }
            catch { return (codec, nil) }
        }
        return (.unknown, nil)
    }

    private static func findCodec(_ file: Reader, start: UInt64, end: UInt64,
                                  depth: Int, sawDescription: inout Bool) throws -> Codec? {
        guard depth <= 8 else { return nil }
        var offset = start
        var count = 0
        while offset < end {
            try Task.checkCancellation()
            guard let box = try readBox(file, at: offset, limit: end) else { return nil }
            count += 1
            guard count <= 4096 else { return nil }
            switch box.type {
            case "trak", "mdia", "minf", "stbl":
                if let result = try findCodec(file, start: box.contentStart, end: box.end,
                                              depth: depth + 1, sawDescription: &sawDescription) {
                    return result
                }
            case "stsd":
                sawDescription = true
                if let result = try sampleDescription(file, box) { return result }
            default:
                break
            }
            offset = box.end
        }
        return nil
    }

    private static func sampleDescription(_ file: Reader, _ box: Box) throws -> Codec? {
        let length = box.end - box.contentStart
        guard length >= 8, length <= 1_048_576 else { return nil }
        guard let data = try file.read(at: box.contentStart, count: Int(length)) else { return nil }
        let entries = Int(uint32(data, 4))
        var offset = 8
        for _ in 0..<min(entries, 16) {
            guard offset + 8 <= data.count else { return nil }
            let size = Int(uint32(data, offset))
            guard size >= 8, offset + size <= data.count else { return nil }
            let type = String(data: data.subdata(in: offset + 4..<offset + 8), encoding: .ascii) ?? ""
            if type == "alac",
               let alac = alacEntry(data, start: offset, end: offset + size) {
                return .alac(alac)
            }
            if type == "ec-3" {
                return .dolby(eac3Entry(data, start: offset, end: offset + size))
            }
            if type == "ac-3" {
                return .dolby(ac3Entry(data, start: offset, end: offset + size))
            }
            offset += size
        }
        return nil
    }

    private static func alacEntry(_ data: Data, start: Int, end: Int) -> ALAC? {
        guard let children = childrenStart(data, start: start, end: end),
              let child = findChild(data, start: children, end: end, type: "alac") else { return nil }
        return alacConfig(data, start: child.start, end: child.end, entryStart: start)
    }

    private static func ac3Entry(_ data: Data, start: Int, end: Int) -> Dolby {
        Dolby(profile: .digital, sampleRate: entrySampleRate(data, start: start, end: end))
    }

    private static func eac3Entry(_ data: Data, start: Int, end: Int) -> Dolby {
        let fallback = entrySampleRate(data, start: start, end: end)
        guard let children = childrenStart(data, start: start, end: end),
              let dec3 = findChild(data, start: children, end: end, type: "dec3") else {
            return Dolby(profile: .digitalPlus, sampleRate: fallback)
        }
        let payload = data.subdata(in: dec3.start + 8..<dec3.end)
        var bits = BitReader(data: payload)
        guard bits.skip(13), let numInd = bits.read(3), numInd <= 7 else {
            return Dolby(profile: .digitalPlus, sampleRate: fallback)
        }
        var decodedRate: Double?
        for _ in 0...numInd {
            guard let fscod = bits.read(2), bits.skip(5), bits.skip(1), bits.skip(1),
                  bits.skip(3), bits.skip(3), bits.skip(1), bits.skip(3),
                  let numDep = bits.read(4) else {
                return Dolby(profile: .digitalPlus, sampleRate: decodedRate ?? fallback)
            }
            if numDep > 0 {
                guard bits.skip(9) else {
                    return Dolby(profile: .digitalPlus, sampleRate: decodedRate ?? fallback)
                }
            } else {
                guard bits.skip(1) else {
                    return Dolby(profile: .digitalPlus, sampleRate: decodedRate ?? fallback)
                }
            }
            if decodedRate == nil {
                switch fscod {
                case 0: decodedRate = 48_000
                case 1: decodedRate = 44_100
                case 2: decodedRate = 32_000
                default: break
                }
            }
        }
        // ETSI TS 102 366 Annex F: after the independent substreams, the
        // optional JOC extension is reserved(7), flag_ec3_extension_type_a(1),
        // then complexity_index_type_a(8). 1...16 is the valid JOC range.
        var profile = Dolby.Profile.digitalPlus
        if bits.remaining >= 8, bits.skip(7), let flag = bits.read(1) {
            if flag == 1, bits.remaining >= 8, let complexity = bits.read(8),
               (1...16).contains(complexity) {
                profile = .atmos
            }
        }
        return Dolby(profile: profile, sampleRate: decodedRate ?? fallback)
    }

    private static func entrySampleRate(_ data: Data, start: Int, end: Int) -> Double? {
        guard end - start >= 36 else { return nil }
        let rate = Double(uint32(data, start + 32)) / 65536
        return rate > 0 ? rate : nil
    }

    private static func childrenStart(_ data: Data, start: Int, end: Int) -> Int? {
        guard end - start >= 36 else { return nil }
        let version = (UInt16(data[start + 16]) << 8) | UInt16(data[start + 17])
        let children: Int
        switch version {
        case 0: children = start + 36
        case 1: children = start + 52
        case 2: children = start + 72
        default: return nil
        }
        return children <= end ? children : nil
    }

    private static func findChild(_ data: Data, start: Int, end: Int,
                                  type: String, depth: Int = 0) -> (start: Int, end: Int)? {
        guard depth <= 2 else { return nil }
        var offset = start
        while offset + 8 <= end {
            let size = Int(uint32(data, offset))
            guard size >= 8, offset + size <= end else { return nil }
            let name = String(data: data.subdata(in: offset + 4..<offset + 8), encoding: .ascii) ?? ""
            if name == type { return (offset, offset + size) }
            if name == "wave",
               let found = findChild(data, start: offset + 8, end: offset + size,
                                     type: type, depth: depth + 1) {
                return found
            }
            offset += size
        }
        return nil
    }

    private static func alacConfig(_ data: Data, start: Int, end: Int, entryStart: Int) -> ALAC? {
        let payload = start + 8
        guard payload + 28 <= end else { return nil }
        let bitDepth = Int(data[payload + 9])
        let channels = Int(data[payload + 13])
        var sampleRate = Double(uint32(data, payload + 24))
        if sampleRate <= 0 {
            sampleRate = Double(uint32(data, entryStart + 32)) / 65536
        }
        guard (1...32).contains(bitDepth), sampleRate > 0 else { return nil }
        return ALAC(bitDepth: bitDepth, sampleRate: sampleRate, channels: channels)
    }

    private static func readBox(_ file: Reader, at offset: UInt64, limit: UInt64) throws -> Box? {
        guard offset <= limit, limit - offset >= 8 else { return nil }
        guard let header = try file.read(at: offset, count: 8) else { return nil }
        var size = UInt64(uint32(header, 0))
        let type = String(data: header.subdata(in: 4..<8), encoding: .ascii) ?? ""
        var headerSize: UInt64 = 8
        if size == 1 {
            guard limit - offset >= 16,
                  let extended = try file.read(at: offset + 8, count: 8) else { return nil }
            size = uint64(extended, 0)
            headerSize = 16
        } else if size == 0 {
            size = limit - offset
        }
        guard size >= headerSize, size <= limit - offset else { return nil }
        return Box(type: type, contentStart: offset + headerSize, end: offset + size)
    }

    private static func uint32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }

    private static func uint64(_ data: Data, _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else { return 0 }
        return (UInt64(uint32(data, offset)) << 32) | UInt64(uint32(data, offset + 4))
    }

    private static func findISRC(_ file: Reader, start: UInt64, end: UInt64,
                                 depth: Int, remaining: inout Int) throws -> String? {
        guard depth <= 8 else { return nil }
        var offset = start
        while offset < end, remaining > 0 {
            remaining -= 1
            guard let box = try readBox(file, at: offset, limit: end) else { return nil }
            offset = box.end
            switch box.type {
            case "udta", "moov", "meta":
                // ISO meta is a full box with four version/flag bytes.
                let skip: UInt64 = box.type == "meta" ? 4 : 0
                guard box.end - box.contentStart >= skip else { continue }
                if let value = try findISRC(file, start: box.contentStart + skip, end: box.end,
                                            depth: depth + 1, remaining: &remaining) { return value }
            case "ilst":
                if let value = try readISRCList(file, box, remaining: &remaining) { return value }
            default: break
            }
        }
        return nil
    }

    /// Skip artwork and other unrelated payloads regardless of their size.
    private static func readISRCList(_ file: Reader, _ list: Box, remaining: inout Int) throws -> String? {
        var offset = list.contentStart
        while offset < list.end, remaining > 0 {
            remaining -= 1
            guard let item = try readBox(file, at: offset, limit: list.end) else { return nil }
            offset = item.end
            if item.type == "----", let value = try isrcItem(file, item, remaining: &remaining) { return value }
        }
        return nil
    }

    private static func isrcItem(_ file: Reader, _ item: Box, remaining: inout Int) throws -> String? {
        var offset = item.contentStart
        var matches = false
        var value: Box?
        while offset < item.end {
            guard remaining > 0, let field = try readBox(file, at: offset, limit: item.end) else { return nil }
            remaining -= 1
            offset = field.end
            switch field.type {
            case "name":
                // Full-box prefix plus exactly four ASCII letters.
                guard field.end - field.contentStart == 8,
                      let name = try file.read(at: field.contentStart + 4, count: 4) else { return nil }
                matches = String(data: name, encoding: .ascii)?.caseInsensitiveCompare("ISRC") == .orderedSame
            case "data":
                // Some encoders put data before name. Save the range, not the bytes.
                value = field
            default: break
            }
        }
        guard matches, let value else { return nil }
        let length = value.end - value.contentStart
        guard length > 8, length <= 1024,
              let data = try file.read(at: value.contentStart, count: Int(length)),
              let text = dataText(data, content: 0, end: data.count) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func dataText(_ data: Data, content: Int, end: Int) -> String? {
        guard content + 8 <= end else { return nil }
        let kind = uint32(data, content)
        let payload = content + 8
        switch kind {
        case 1, 0:
            return decodedText(data, start: payload, end: end)
        case 2:
            guard payload <= end else { return nil }
            return String(data: data.subdata(in: payload..<end), encoding: .utf16BigEndian)
        default:
            return nil
        }
    }

    private static func decodedText(_ data: Data, start: Int, end: Int) -> String? {
        guard start >= 0, start <= end, end <= data.count else { return nil }
        return String(data: data.subdata(in: start..<end), encoding: .utf8)
    }
}
