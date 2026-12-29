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
    struct Group: Sendable {
        let id: String
        let memberIDs: [UUID]
        let bestQuality: TrackQuality
        let baseID: UUID
        let hiddenIDs: Set<UUID>
    }

    let groups: [Group]
    let visibleTracks: [Track]
    private let tracksByID: [UUID: Track]
    private let qualities: [UUID: TrackQuality]
    private let groupByID: [UUID: Int]
    private let hiddenIDs: Set<UUID>

    init(tracks: [Track]) {
        var byID: [UUID: Track] = [:]
        var qualityByID: [UUID: TrackQuality] = [:]
        for track in tracks where byID[track.id] == nil {
            byID[track.id] = track
            qualityByID[track.id] = TrackQuality(track)
        }
        let rawGroups = Self.rawGroups(tracks)
        var finalGroups: [Group] = []
        var groupIndexByID: [UUID: Int] = [:]
        var hidden = Set<UUID>()
        for raw in rawGroups {
            let memberIDs = raw.memberIndices.sorted().map { tracks[$0].id }
            let members = memberIDs.compactMap { byID[$0] }
            guard !members.isEmpty else { continue }
            let available = members.filter(\.available)
            let basePool = available.isEmpty ? members : available
            let best = basePool.compactMap { qualityByID[$0.id] }.max()
                ?? qualityByID[members[0].id] ?? TrackQuality(members[0])
            let groupHidden: Set<UUID>
            if available.isEmpty {
                groupHidden = []
            } else {
                // A still-playable better or equal copy makes lower-quality and
                // unavailable duplicates of this recording redundant.
                groupHidden = Set(members.filter {
                    !$0.available || (qualityByID[$0.id] ?? best) != best
                }.map(\.id))
            }
            let base = basePool.first { (qualityByID[$0.id] ?? best) == best } ?? members[0]
            let group = Group(id: raw.id, memberIDs: memberIDs, bestQuality: best,
                              baseID: base.id, hiddenIDs: groupHidden)
            let groupIndex = finalGroups.count
            finalGroups.append(group)
            for id in memberIDs { groupIndexByID[id] = groupIndex }
            hidden.formUnion(groupHidden)
        }
        groups = finalGroups
        tracksByID = byID
        qualities = qualityByID
        groupByID = groupIndexByID
        hiddenIDs = hidden
        visibleTracks = tracks.filter { !hidden.contains($0.id) }
    }

    /// Public only through this file's helpers. A missing value means the ID
    /// is not part of the current library index.
    func visibleID(for id: UUID) -> UUID? {
        guard tracksByID[id] != nil else { return nil }
        guard let groupIndex = groupByID[id] else { return id }
        let group = groups[groupIndex]
        return group.hiddenIDs.contains(id) ? group.baseID : id
    }

    /// Maps ids to visible anchors in order, removing duplicates caused by
    /// several hidden versions pointing at the same visible song.
    func visibleIDs(from ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.compactMap { id in
            guard let mapped = visibleID(for: id), seen.insert(mapped).inserted else { return nil }
            return mapped
        }
    }

    var visibleTrackIDs: Set<UUID> { Set(visibleTracks.map(\.id)) }

    func isHidden(_ id: UUID) -> Bool { hiddenIDs.contains(id) }

    func groupID(containing id: UUID) -> String? {
        groupByID[id].map { groups[$0].id }
    }

    func bestQualityKey(containing id: UUID) -> String? {
        groupByID[id].map { groups[$0].bestQuality.key }
    }

    /// Version choices for the quality popup. The best class prefers the
    /// currently selected visible copy so switching away and back returns to
    /// the same file when equal-quality copies exist.
    func choices(for anchor: Track) -> [TrackVersionChoice] {
        let visibleAnchorID = visibleID(for: anchor.id) ?? anchor.id
        let resolvedAnchor = tracksByID[visibleAnchorID] ?? anchor
        guard let groupIndex = groupByID[resolvedAnchor.id] else {
            return [TrackVersionChoice(quality: resolvedAnchor.versionQuality,
                                       track: resolvedAnchor, isBest: true)]
        }
        let group = groups[groupIndex]
        let available = group.memberIDs.compactMap { tracksByID[$0] }.filter(\.available)
        guard !available.isEmpty else { return [] }

        var representative: [String: Track] = [:]
        var keyOrder: [String] = []
        for member in available {
            let key = member.versionQuality.key
            if representative[key] == nil {
                representative[key] = member
                keyOrder.append(key)
            }
        }
        if resolvedAnchor.available, representative[resolvedAnchor.versionQuality.key] != nil {
            representative[resolvedAnchor.versionQuality.key] = resolvedAnchor
        }
        let choices = keyOrder.compactMap { key -> TrackVersionChoice? in
            guard let track = representative[key] else { return nil }
            return TrackVersionChoice(quality: track.versionQuality, track: track,
                                      isBest: key == group.bestQuality.key)
        }.sorted { $0.quality > $1.quality }
        return choices
    }

    /// Resolves a remembered or requested quality class against a visible
    /// anchor. A nil or unavailable class falls back to the anchor.
    func selection(for anchor: Track, qualityKey: String?) -> TrackVersionSelection {
        let visibleAnchorID = visibleID(for: anchor.id) ?? anchor.id
        let resolvedAnchor = tracksByID[visibleAnchorID] ?? anchor
        let fallback = TrackVersionSelection(anchor: resolvedAnchor, source: resolvedAnchor, variantID: nil)
        guard let qualityKey, let choice = choices(for: resolvedAnchor).first(where: { $0.quality.key == qualityKey }) else {
            return fallback
        }
        if choice.quality.key == resolvedAnchor.versionQuality.key {
            return fallback
        }
        return TrackVersionSelection(anchor: resolvedAnchor, source: choice.track,
                                     variantID: choice.track.id == resolvedAnchor.id ? nil : choice.track.id)
    }

    /// Moves user state that belonged to now-hidden versions onto the visible
    /// base of the same recording. This keeps favorites, play counts and recent
    /// plays reachable after a lower-quality file becomes a hidden version.
    func normalizingUserState(_ tracks: [Track]) -> [Track]? {
        var positions: [UUID: Int] = [:]
        for (index, track) in tracks.enumerated() where positions[track.id] == nil {
            positions[track.id] = index
        }
        var result = tracks
        var changed = false
        for group in groups where !group.hiddenIDs.isEmpty {
            guard let baseIndex = positions[group.baseID] else { continue }
            var base = result[baseIndex]
            for id in group.memberIDs where group.hiddenIDs.contains(id) {
                guard let index = positions[id] else { continue }
                var hidden = result[index]
                if hidden.favorite {
                    base.favorite = true
                    hidden.favorite = false
                    changed = true
                }
                if hidden.playCount > 0 {
                    base.playCount += hidden.playCount
                    hidden.playCount = 0
                    changed = true
                }
                if let played = hidden.lastPlayed {
                    if played > (base.lastPlayed ?? .distantPast) { base.lastPlayed = played }
                    hidden.lastPlayed = nil
                    changed = true
                }
                result[index] = hidden
            }
            if base != result[baseIndex] {
                result[baseIndex] = base
                changed = true
            }
        }
        return changed ? result : nil
    }

    private static func rawGroups(_ tracks: [Track]) -> [RawVersionGroup] {
        var groups: [RawVersionGroup] = []
        var strongGroup: [String: Int] = [:]
        var assigned = [Bool](repeating: false, count: tracks.count)

        for (index, track) in tracks.enumerated() {
            guard let key = track.versionStrongKey else { continue }
            if let group = strongGroup[key] {
                groups[group].memberIndices.append(index)
            } else {
                strongGroup[key] = groups.count
                groups.append(RawVersionGroup(id: key, memberIndices: [index]))
            }
            assigned[index] = true
        }

        var fallbackCache: [Int: TrackVersionFallback] = [:]
        func cachedFallbackKey(_ index: Int) -> TrackVersionFallback? {
            if let cached = fallbackCache[index] { return cached }
            guard let key = fallbackKey(for: tracks[index]) else { return nil }
            fallbackCache[index] = key
            return key
        }

        struct Candidate {
            let group: Int
            let duration: Double
        }
        var strongFallbacks: [TrackVersionFallback: [Candidate]] = [:]
        for (groupIndex, group) in groups.enumerated() {
            for index in group.memberIndices {
                guard let key = cachedFallbackKey(index), let duration = validDuration(tracks[index].duration) else { continue }
                strongFallbacks[key, default: []].append(Candidate(group: groupIndex, duration: duration))
            }
        }

        var weakGroups: [TrackVersionFallback: [Int]] = [:]
        for (index, _) in tracks.enumerated() where !assigned[index] {
            guard let key = cachedFallbackKey(index), let duration = validDuration(tracks[index].duration) else { continue }
            let candidates = (strongFallbacks[key] ?? []).filter { durationsMatch($0.duration, duration) }
            let groupIndices = Set(candidates.map(\.group))
            if groupIndices.count == 1, let group = groupIndices.first {
                groups[group].memberIndices.append(index)
                assigned[index] = true
            } else if groupIndices.isEmpty {
                weakGroups[key, default: []].append(index)
            }
        }

        for (key, indices) in weakGroups {
            let sorted = indices.sorted {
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
                while groups.contains(where: { $0.id == id }) {
                    id = "\(base)#\(suffix)"
                    suffix += 1
                }
                groups.append(RawVersionGroup(id: id, memberIndices: cluster))
                for index in cluster { assigned[index] = true }
                cluster.removeAll()
            }
            for index in sorted {
                let duration = tracks[index].duration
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

    private static func fallbackKey(for track: Track) -> TrackVersionFallback? {
        guard track.hasEmbeddedSongIdentity,
              ReleaseMatching.known(track.title), ReleaseMatching.known(track.primaryArtist),
              validDuration(track.duration) != nil else { return nil }
        let title = ReleaseMatching.normalized(track.title)
        let artist = ReleaseMatching.normalized(track.primaryArtist)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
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
