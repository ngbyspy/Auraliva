import Foundation

/// Reads the audio sample description of an MP4/M4A container without loading
/// the audio payload. AVAudioFile doesn't expose the ALAC bit depth for a
/// compressed `.m4a`; the ALAC sample entry stores it. Do not guess from the
/// extension: M4A can hold either AAC or ALAC.
enum M4AAudioInfo {
    struct ALAC: Equatable, Sendable {
        var bitDepth: Int
        var sampleRate: Double
        var channels: Int
    }

    enum Codec: Equatable, Sendable {
        case alac(ALAC)
        case other
        case unknown
    }

    private struct Box {
        var type: String
        var contentStart: UInt64
        var end: UInt64
    }

    /// `.other` means the sample description parsed but contains no ALAC entry.
    /// `.unknown` means the container could not be inspected; callers should
    /// keep their previous metadata instead of guessing.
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
                let result = try findALAC(file, start: box.contentStart, end: box.end,
                                          depth: 0, sawDescription: &sawDescription)
                if let result { return .alac(result) }
                return sawDescription ? .other : .unknown
            }
            offset = box.end
        }
        return .unknown
    }

    private static func findALAC(_ file: FileHandle, start: UInt64, end: UInt64,
                                 depth: Int, sawDescription: inout Bool) throws -> ALAC? {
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
                if let result = try findALAC(file, start: box.contentStart, end: box.end,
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

    private static func sampleDescription(_ file: FileHandle, _ box: Box) throws -> ALAC? {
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
                return alac
            }
            offset += size
        }
        return nil
    }

    private static func alacEntry(_ data: Data, start: Int, end: Int) -> ALAC? {
        guard end - start >= 36 else { return nil }
        let version = (UInt16(data[start + 16]) << 8) | UInt16(data[start + 17])
        let children: Int
        switch version {
        case 0: children = start + 36
        case 1: children = start + 52
        case 2: children = start + 72
        default: return nil
        }
        guard children <= end else { return nil }
        return findALACChild(data, start: children, end: end, entryStart: start, depth: 0)
    }

    private static func findALACChild(_ data: Data, start: Int, end: Int,
                                      entryStart: Int, depth: Int) -> ALAC? {
        guard depth <= 2 else { return nil }
        var offset = start
        while offset + 8 <= end {
            let size = Int(uint32(data, offset))
            guard size >= 8, offset + size <= end else { return nil }
            let type = String(data: data.subdata(in: offset + 4..<offset + 8), encoding: .ascii) ?? ""
            if type == "alac" {
                if let alac = alacConfig(data, start: offset, end: offset + size, entryStart: entryStart) {
                    return alac
                }
            } else if type == "wave" {
                if let alac = findALACChild(data, start: offset + 8, end: offset + size,
                                            entryStart: entryStart, depth: depth + 1) {
                    return alac
                }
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
}
