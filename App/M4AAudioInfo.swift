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

    /// `.other` means the sample description parsed but contains no ALAC or
    /// Dolby entry. `.unknown` means the container could not be inspected;
    /// callers should keep their previous metadata instead of guessing.
    static func read(_ url: URL) throws -> Codec {
        guard url.pathExtension.lowercased() == "m4a" else { return .other }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let fileEnd = try file.seekToEnd()
        var offset: UInt64 = 0
        var count = 0
        while offset < fileEnd {
            try Task.checkCancellation()
            guard let box = try readBox(file, at: offset, limit: fileEnd) else { return .unknown }
            count += 1
            guard count <= 128 else { return .unknown }
            if box.type == "moov" {
                var sawDescription = false
                let result = try findCodec(file, start: box.contentStart, end: box.end,
                                           depth: 0, sawDescription: &sawDescription)
                if let result { return result }
                return sawDescription ? .other : .unknown
            }
            offset = box.end
        }
        return .unknown
    }

    private static func findCodec(_ file: FileHandle, start: UInt64, end: UInt64,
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

    private static func sampleDescription(_ file: FileHandle, _ box: Box) throws -> Codec? {
        let length = box.end - box.contentStart
        guard length >= 8, length <= 1_048_576 else { return nil }
        try file.seek(toOffset: box.contentStart)
        guard let data = try file.read(upToCount: Int(length)), data.count == Int(length) else { return nil }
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

    private static func readBox(_ file: FileHandle, at offset: UInt64, limit: UInt64) throws -> Box? {
        guard offset <= limit, limit - offset >= 8 else { return nil }
        try file.seek(toOffset: offset)
        guard let header = try file.read(upToCount: 8), header.count == 8 else { return nil }
        var size = UInt64(uint32(header, 0))
        let type = String(data: header.subdata(in: 4..<8), encoding: .ascii) ?? ""
        var headerSize: UInt64 = 8
        if size == 1 {
            guard limit - offset >= 16,
                  let extended = try file.read(upToCount: 8), extended.count == 8 else { return nil }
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

    /// Reads the first embedded ISRC tag without loading the audio payload.
    /// The caller validates and normalizes the text. M4A stores it as an
    /// iTunes freeform tag (`----`) whose child `name` is `ISRC`.
    static func readISRC(_ url: URL) throws -> String? {
        guard url.pathExtension.lowercased() == "m4a" else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let fileEnd = try file.seekToEnd()
        var offset: UInt64 = 0
        var count = 0
        while offset < fileEnd {
            try Task.checkCancellation()
            guard let box = try readBox(file, at: offset, limit: fileEnd) else { return nil }
            count += 1
            guard count <= 128 else { return nil }
            if box.type == "moov" {
                return try findISRC(file, start: box.contentStart, end: box.end, depth: 0)
            }
            offset = box.end
        }
        return nil
    }

    private static func findISRC(_ file: FileHandle, start: UInt64, end: UInt64,
                                 depth: Int) throws -> String? {
        guard depth <= 8 else { return nil }
        var offset = start
        var count = 0
        while offset < end {
            try Task.checkCancellation()
            guard let box = try readBox(file, at: offset, limit: end) else { return nil }
            count += 1
            guard count <= 4096 else { return nil }
            switch box.type {
            case "udta", "moov":
                if let value = try findISRC(file, start: box.contentStart, end: box.end, depth: depth + 1) {
                    return value
                }
            case "meta":
                // ISO full box: version/flags precede the child boxes.
                if box.end >= box.contentStart + 4,
                   let value = try findISRC(file, start: box.contentStart + 4, end: box.end, depth: depth + 1) {
                    return value
                }
            case "ilst":
                if let value = try readISRCList(file, box) { return value }
            default:
                break
            }
            offset = box.end
        }
        return nil
    }

    private static func readISRCList(_ file: FileHandle, _ box: Box) throws -> String? {
        let length = box.end - box.contentStart
        guard length >= 8, length <= 4 * 1024 * 1024 else { return nil }
        try file.seek(toOffset: box.contentStart)
        guard let data = try file.read(upToCount: Int(length)), data.count == Int(length) else { return nil }
        var offset = 0
        while offset + 8 <= data.count {
            let size = Int(uint32(data, offset))
            guard size >= 8, offset + size <= data.count else { return nil }
            let type = atomType(data, offset + 4)
            if type == "----",
               let value = isrcItem(data, start: offset + 8, end: offset + size) {
                return value
            }
            offset += size
        }
        return nil
    }

    private static func isrcItem(_ data: Data, start: Int, end: Int) -> String? {
        var offset = start
        var name: String?
        var value: String?
        while offset + 8 <= end {
            let size = Int(uint32(data, offset))
            guard size >= 8, offset + size <= end else { return nil }
            let type = atomType(data, offset + 4)
            let content = offset + 8
            let itemEnd = offset + size
            switch type {
            case "mean":
                break
            case "name":
                if content + 4 <= itemEnd {
                    name = decodedText(data, start: content + 4, end: itemEnd)
                }
            case "data":
                value = dataText(data, content: content, end: itemEnd)
            default:
                break
            }
            offset = itemEnd
        }
        guard name?.caseInsensitiveCompare("ISRC") == .orderedSame else { return nil }
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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

    private static func atomType(_ data: Data, _ offset: Int) -> String {
        guard offset >= 0, offset + 4 <= data.count else { return "" }
        return String(data: data.subdata(in: offset..<offset + 4), encoding: .ascii) ?? ""
    }
}
