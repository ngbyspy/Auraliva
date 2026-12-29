import Foundation

/// The quality class of one file. Lossless files compare by their uncompressed
/// resolution; lossy Dolby profiles compare above other lossy containers.
/// Equal-quality copies deliberately share a class: Auraliva hides only files
/// that are strictly lower quality, never one of two equal-quality copies.
struct TrackQuality: Hashable, Comparable, Sendable {
    let isLossless: Bool
    let lossyRank: Int
    let bitDepth: Int
    let sampleRate: Double

    init(_ track: Track) {
        let lossless = track.isLosslessSource
        isLossless = lossless
        bitDepth = max(0, track.bitDepth)
        let rate = track.sampleRate
        sampleRate = rate.isFinite && rate > 0 ? rate : 0
        if lossless {
            lossyRank = 0
        } else {
            switch track.codec ?? "" {
            case "atmos": lossyRank = 4
            case "digitalPlus": lossyRank = 3
            case "digital": lossyRank = 2
            default: lossyRank = 1
            }
        }
    }

    static func < (lhs: TrackQuality, rhs: TrackQuality) -> Bool {
        if lhs.isLossless != rhs.isLossless { return !lhs.isLossless }
        if lhs.isLossless {
            if lhs.sampleRate != rhs.sampleRate { return lhs.sampleRate < rhs.sampleRate }
            return lhs.bitDepth < rhs.bitDepth
        }
        if lhs.lossyRank != rhs.lossyRank { return lhs.lossyRank < rhs.lossyRank }
        if lhs.sampleRate != rhs.sampleRate { return lhs.sampleRate < rhs.sampleRate }
        return lhs.bitDepth < rhs.bitDepth
    }

    /// Stable key used by the quality popup and the per-recording preference.
    var key: String {
        let rate = Int(sampleRate.rounded())
        if isLossless { return "lossless-\(rate)-\(bitDepth)" }
        return "lossy-\(lossyRank)-\(rate)-\(bitDepth)"
    }
}

extension Track {
    var versionQuality: TrackQuality { TrackQuality(self) }

    /// The recording identity from embedded tags. ISRC wins because it names
    /// the recording independently of release, album, folder and filename.
    var versionStrongKey: String? {
        if let isrc, let normalized = AudioTags.normalizedISRC(isrc) {
            return "isrc:" + normalized
        }
        if let recording = musicBrainzRecordingMBID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recording.isEmpty {
            return "mbid:" + recording.lowercased()
        }
        return nil
    }

    var versionDisplayTitle: String { formatName }

    /// Compact suffix under a version's title in the quality popup.
    var versionDisplayDetail: String {
        let rate = sampleRate > 0 ? String(format: "%.1f kHz", sampleRate / 1000) : appText("未知")
        switch codec ?? "" {
        case "atmos", "digitalPlus": return "E-AC-3 · \(rate)"
        case "digital": return "AC-3 · \(rate)"
        default: break
        }
        if isLosslessSource {
            let depth = bitDepth > 0 ? "\(bitDepth)-bit" : appText("未知")
            return "\(depth) / \(rate)"
        }
        return rate
    }
}

struct TrackVersionChoice: Identifiable, Equatable, Sendable {
    var quality: TrackQuality
    var track: Track
    var isBest: Bool
    var id: String { quality.key }
}

struct TrackVersionSelection: Equatable, Sendable {
    var anchor: Track
    var source: Track
    var variantID: UUID?
    var qualityKey: String { source.versionQuality.key }
}

private struct TrackVersionFallback: Hashable {
    let title: String
    let artist: String
}

private struct RawVersionGroup {
    let id: String
    var memberIndices: [Int]
}

/// Groups files of one recording while preserving the files themselves.
/// Visible files are the playable best-quality class; lower-quality versions
/// and unavailable copies are hidden while any playable copy exists. Equal
/// quality copies are all kept visible, as agreed for the library UI.
struct TrackVersionIndex: Sendable {
    private struct Variant: Sendable {
        let position: Int
        let quality: TrackQuality
        let key: String
    }

    private struct Group: Sendable {
        let id: String
        let baseID: UUID
        let lower: [Variant]
    }

    private struct Location: Sendable {
        let group: Int
        let position: Int
        let visiblePosition: Int?
    }

    private let groups: [Group]
    private let locations: [UUID: Location]
    private let transfers: [(hidden: Int, base: Int)]
    var hasHiddenTracks: Bool { !transfers.isEmpty }

    // Positions address the current snapshot, never a copy of the original
    // Track values. Rebuild if order or any input to identity/quality changes.
    static func canReuse(from old: [Track], to new: [Track]) -> Bool {
        guard old.count == new.count else { return false }
        for i in old.indices {
            let a = old[i], b = new[i]
            guard a.id == b.id, a.available == b.available,
                  a.isrc == b.isrc, a.musicBrainzRecordingMBID == b.musicBrainzRecordingMBID,
                  a.hasEmbeddedSongIdentity == b.hasEmbeddedSongIdentity,
                  a.title == b.title, a.artist == b.artist, a.artists == b.artists,
                  a.duration == b.duration, a.sampleRate == b.sampleRate,
                  a.bitDepth == b.bitDepth, a.codec == b.codec, a.filename == b.filename else { return false }
        }
        return true
    }

    init(tracks: [Track], normalize: (String) -> String? = ReleaseMatching.normalizedKnown) {
        let rawGroups = Self.rawGroups(tracks, normalize: normalize)
        var groups: [Group] = []
        groups.reserveCapacity(rawGroups.count)
        var membership = Array(repeating: (group: 0, hidden: false), count: tracks.count)
        var transfers: [(hidden: Int, base: Int)] = []
        for raw in rawGroups {
            if raw.memberIndices.count == 1, let i = raw.memberIndices.first {
                membership[i].group = groups.count
                groups.append(Group(id: raw.id, baseID: tracks[i].id, lower: []))
                continue
            }
            // Weak matches may have been appended out of catalog order.
            let indices = raw.memberIndices.sorted()
            var best: TrackQuality?
            var base = indices[0]
            let qualities: [TrackQuality?] = indices.map { i in
                guard tracks[i].available else { return nil }
                let quality = tracks[i].versionQuality
                // Only a strictly better file can displace the first best copy.
                if best.map({ quality > $0 }) ?? true {
                    best = quality
                    base = i
                }
                return quality
            }
            var lower: [Variant] = []
            var seen = Set<String>()
            for (i, quality) in zip(indices, qualities) {
                let hide = quality != best
                membership[i] = (groups.count, hide)
                guard hide else { continue }
                transfers.append((i, base))
                guard let quality else { continue }
                let key = quality.key
                if seen.insert(key).inserted, key != best?.key {
                    lower.append(Variant(position: i, quality: quality, key: key))
                }
            }
            lower.sort { $0.quality > $1.quality }
            groups.append(Group(id: raw.id, baseID: tracks[base].id, lower: lower))
        }
        var locations: [UUID: Location] = [:]
        locations.reserveCapacity(tracks.count)
        var visible = 0
        for (i, member) in membership.enumerated() {
            let id = tracks[i].id
            if locations[id] == nil {
                locations[id] = Location(group: member.group, position: i,
                                         visiblePosition: member.hidden ? nil : visible)
            }
            if !member.hidden { visible += 1 }
        }
        self.groups = groups
        self.locations = locations
        self.transfers = transfers
    }

    func visibleTracks(in tracks: [Track]) -> [Track] {
        hasHiddenTracks ? tracks.filter { !isHidden($0.id) } : tracks
    }

    func position(for id: UUID) -> Int? { locations[id]?.position }
    func visiblePosition(for id: UUID) -> Int? { locations[id]?.visiblePosition }

    func visibleID(for id: UUID) -> UUID? {
        guard let location = locations[id] else { return nil }
        return location.visiblePosition == nil ? groups[location.group].baseID : id
    }

    func forEachVisibleID<S: Sequence>(from ids: S, _ visit: (UUID) -> Void) where S.Element == UUID {
        var seen = Set<UUID>()
        for id in ids {
            guard let mapped = visibleID(for: id), seen.insert(mapped).inserted else { continue }
            visit(mapped)
        }
    }

    func visibleIDs<S: Sequence>(from ids: S, including include: (UUID) -> Bool = { _ in true }) -> [UUID] where S.Element == UUID {
        var result: [UUID] = []
        forEachVisibleID(from: ids) { id in
            if include(id) { result.append(id) }
        }
        return result
    }

    func isHidden(_ id: UUID) -> Bool {
        guard let location = locations[id] else { return false }
        return location.visiblePosition == nil
    }

    func groupID(containing id: UUID) -> String? {
        locations[id].map { groups[$0.group].id }
    }

    func hasAlternatives(for id: UUID) -> Bool {
        guard let location = locations[id] else { return false }
        return !groups[location.group].lower.isEmpty
    }

    /// Keep equal best copies distinct. Only lower qualities share a representative.
    func choices(for anchor: Track, in tracks: [Track]) -> [TrackVersionChoice] {
        guard let location = locations[anchor.id] else {
            return [TrackVersionChoice(quality: anchor.versionQuality, track: anchor, isBest: true)]
        }
        let group = groups[location.group]
        let best = tracks[location.position]
        guard best.available else { return [] }
        var result = [TrackVersionChoice(quality: best.versionQuality, track: best, isBest: true)]
        for variant in group.lower {
            result.append(TrackVersionChoice(quality: variant.quality, track: tracks[variant.position], isBest: false))
        }
        return result
    }

    /// The caller resolves the visible anchor from the latest library first.
    func selection(for anchor: Track, qualityKey: String?, in tracks: [Track]) -> TrackVersionSelection {
        guard let qualityKey, let location = locations[anchor.id],
              let variant = groups[location.group].lower.first(where: { $0.key == qualityKey }) else {
            return TrackVersionSelection(anchor: anchor, source: anchor, variantID: nil)
        }
        let source = tracks[variant.position]
        return TrackVersionSelection(anchor: anchor, source: source, variantID: source.id)
    }

    func normalizingUserState(_ tracks: [Track]) -> [Track]? {
        guard hasHiddenTracks else { return nil }
        var result = tracks
        var changed = false
        for (index, base) in transfers {
            let hidden = tracks[index]
            guard hidden.isPinned || hidden.isFavorite || hidden.playCount > 0 || hidden.lastPlayed != nil else { continue }
            if let date = hidden.favoriteAddedAt {
                result[base].favoriteAddedAt = max(date, result[base].favoriteAddedAt ?? .distantPast)
                result[index].favoriteAddedAt = nil
            }
            if hidden.isPinned {
                result[base].isPinned = true
                result[index].isPinned = false
            }
            if hidden.playCount > 0 {
                result[base].playCount += hidden.playCount
                result[index].playCount = 0
            }
            if let played = hidden.lastPlayed {
                if played > (result[base].lastPlayed ?? .distantPast) { result[base].lastPlayed = played }
                result[index].lastPlayed = nil
            }
            changed = true
        }
        return changed ? result : nil
    }

    private static func rawGroups(_ tracks: [Track], normalize: (String) -> String?) -> [RawVersionGroup] {
        var groups: [RawVersionGroup] = []
        var strongGroup: [String: Int] = [:]
        var assigned = [Bool](repeating: false, count: tracks.count)
        var weak: [TrackVersionFallback: [Int]] = [:]
        var unassigned = 0
        for (index, track) in tracks.enumerated() {
            guard let key = track.versionStrongKey else {
                unassigned += 1
                if let fallback = fallbackKey(for: track, normalize: normalize) {
                    weak[fallback, default: []].append(index)
                }
                continue
            }
            if let group = strongGroup[key] {
                groups[group].memberIndices.append(index)
            } else {
                strongGroup[key] = groups.count
                groups.append(RawVersionGroup(id: key, memberIndices: [index]))
            }
            assigned[index] = true
        }
        guard unassigned > 0 else { return groups }

        struct Candidate {
            let group: Int
            let duration: Double
        }
        var strongFallbacks: [TrackVersionFallback: [Candidate]] = [:]
        if !weak.isEmpty {
            for (groupIndex, group) in groups.enumerated() {
                for index in group.memberIndices {
                    guard let key = fallbackKey(for: tracks[index], normalize: normalize),
                          weak[key] != nil else { continue }
                    strongFallbacks[key, default: []].append(Candidate(group: groupIndex, duration: tracks[index].duration))
                }
            }
        }

        var usedWeakIDs = Set<String>()
        for (key, pending) in weak {
            let candidates = (strongFallbacks[key] ?? []).sorted { $0.duration < $1.duration }
            let sorted = pending.sorted {
                let left = tracks[$0].duration
                let right = tracks[$1].duration
                if left != right { return left < right }
                return $0 < $1
            }
            var cluster: [Int] = []
            var anchorDuration = 0.0
            func flushCluster() {
                guard !cluster.isEmpty else { return }
                let bucket = Int(tracks[cluster[0]].duration.rounded())
                let base = "weak:\(key.title)|\(key.artist)|\(bucket)"
                var id = base
                var suffix = 2
                while !usedWeakIDs.insert(id).inserted {
                    id = "\(base)#\(suffix)"
                    suffix += 1
                }
                groups.append(RawVersionGroup(id: id, memberIndices: cluster))
                for index in cluster { assigned[index] = true }
                cluster = []
            }
            // In duration order, matching candidates form a contiguous range.
            // Both cursors only advance. A second distinct recording in range
            // leaves the weak item unassigned, even if the first has many copies.
            var first = 0
            var nextGroup = 0
            for index in sorted {
                let duration = tracks[index].duration
                while first < candidates.count, candidates[first].duration < duration,
                      !durationsMatch(candidates[first].duration, duration) {
                    first += 1
                }
                if first < candidates.count, durationsMatch(candidates[first].duration, duration) {
                    let match = candidates[first].group
                    nextGroup = max(first + 1, nextGroup)
                    while nextGroup < candidates.count, candidates[nextGroup].group == match {
                        nextGroup += 1
                    }
                    if nextGroup < candidates.count, durationsMatch(candidates[nextGroup].duration, duration) {
                        continue
                    }
                    groups[match].memberIndices.append(index)
                    assigned[index] = true
                    continue
                }
                if cluster.isEmpty {
                    cluster = [index]
                    anchorDuration = duration
                } else if durationsMatch(anchorDuration, duration) {
                    cluster.append(index)
                } else {
                    flushCluster()
                    cluster = [index]
                    anchorDuration = duration
                }
            }
            flushCluster()
        }

        for (index, _) in tracks.enumerated() where !assigned[index] {
            groups.append(RawVersionGroup(id: "track:" + tracks[index].id.uuidString, memberIndices: [index]))
        }
        return groups
    }

    private static func fallbackKey(for track: Track, normalize: (String) -> String?) -> TrackVersionFallback? {
        guard track.hasEmbeddedSongIdentity, validDuration(track.duration) != nil,
              let title = normalize(track.title), let artist = normalize(track.primaryArtist) else { return nil }
        return TrackVersionFallback(title: title, artist: artist)
    }

    private static func validDuration(_ value: Double) -> Double? {
        value.isFinite && value > 0 ? value : nil
    }

    /// Exact ISRC groups never need duration matching. Without an embedded
    /// recording ID, allow the small padding difference between two encodes
    /// (Idol is about 1.2 s apart) while keeping different lengths separate.
    private static func durationsMatch(_ a: Double, _ b: Double) -> Bool {
        guard let left = validDuration(a), let right = validDuration(b) else { return false }
        let tolerance = max(1.0, min(2.0, 0.01 * max(left, right)))
        return abs(left - right) <= tolerance + 0.000_001
    }
}
