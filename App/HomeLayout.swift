import Foundation

/// Retain slots across redraws, tab switches, cover loads and edits to favorites.
/// Only vacancies trigger a draw. Recording identities are local to this
/// draw and never collapse equal-quality copies in the library or playback queue.
struct HomeDeck {
    private(set) var ids: [UUID] = []
    private var previous: UUID?
    private var revision: UInt64?
    private var visibleLimit = HomeLayout.capacity

    mutating func reconcile<R: RandomNumberGenerator>(tracks: [Track], revision: UInt64, current: Track?,
                                                       limit: Int = HomeLayout.capacity,
                                                       recording: (Track) -> String = { $0.versionStrongKey ?? $0.id.uuidString },
                                                       lookup: (UUID) -> Track?, using rng: inout R) {
        let capacity = HomeLayout.capacity
        let catalogChanged = self.revision != revision
        guard catalogChanged || previous != current?.id || visibleLimit != limit else { return }
        visibleLimit = limit
        self.revision = revision
        var slots = ids.map { id -> Track? in
            guard let track = lookup(id), track.available else { return nil }
            return track
        }
        if let current, current.available {
            let key = recording(current)
            let matching = slots.firstIndex { $0?.id == current.id }
                ?? slots.firstIndex { $0.map(recording) == key }
            let prior = previous.flatMap { ids.prefix(limit).firstIndex(of: $0) } ?? 0
            if let matching {
                slots[matching] = current
                // A track from the hidden part of a compact layout takes over
                // the playing slot. Keep that placement when the next song starts.
                if limit > 0 && matching >= limit { slots.swapAt(matching, prior) }
            } else if slots.isEmpty {
                slots.append(current)
            } else {
                slots[prior] = current
            }
        }
        previous = current?.id
        if catalogChanged || slots.contains(where: { $0 == nil }) {
            var used = Set<String>()
            func key(_ song: Track) -> String { recording(song) }
            let currentSlot = slots.firstIndex { $0 != nil && $0?.id == current?.id }
            if let current, current.available { used.insert(key(current)) }
            for i in slots.indices {
                if let song = slots[i], i != currentSlot, !used.insert(key(song)).inserted { slots[i] = nil }
            }
            if slots.count < capacity || slots.contains(where: { $0 == nil }) {
                var visitors = Set(slots.compactMap { $0?.artist })
                var releases = Set(slots.compactMap { $0?.album })
                // Shuffle light indices, not several copies of the entire catalog.
                var pool = tracks.indices.filter { tracks[$0].available && !used.contains(key(tracks[$0])) }
                pool.shuffle(using: &rng)
                let cutoff = Date().addingTimeInterval(-7 * 86_400)
                let favorites = pool.filter { tracks[$0].isFavorite }
                let familiar = pool.filter { tracks[$0].playCount > 1 && (tracks[$0].lastPlayed ?? .distantPast) < cutoff }
                let discoveries = pool.filter { tracks[$0].playCount <= 1 }
                func accept(_ song: Track) {
                    used.insert(key(song))
                    visitors.insert(song.artist)
                    releases.insert(song.album)
                    if let index = slots.firstIndex(where: { $0 == nil }) { slots[index] = song }
                    else { slots.append(song) }
                }
                for group in [favorites, familiar, discoveries] + Array(repeating: pool, count: capacity) {
                    guard slots.count < capacity || slots.contains(where: { $0 == nil }) else { break }
                    let diverse = group.first { index in
                        let song = tracks[index]
                        return !visitors.contains(song.artist) && !releases.contains(song.album) && !used.contains(key(song))
                    }
                    if let index = diverse ?? group.first(where: { !used.contains(key(tracks[$0])) }) {
                        accept(tracks[index])
                    }
                }
            }
        }
        ids = slots.compactMap { $0?.id }
    }

    func visible(limit: Int, current: UUID?) -> [UUID] {
        var result = Array(ids.prefix(limit))
        if let current, result.isEmpty, limit > 0 { return [current] }
        if let current, !result.contains(current), !result.isEmpty {
            let prior = previous.flatMap { result.firstIndex(of: $0) }
            result[prior ?? 0] = current
        }
        return result
    }
}

struct HomeLayout: Equatable {
    static let capacity = 6
    struct Spot: Equatable {
        let center: CGPoint
        let side: CGFloat
        let drift: CGFloat
        let phase: Double

        func point(at time: TimeInterval) -> CGPoint {
            CGPoint(x: center.x + drift * CGFloat(sin(time * 0.44 + phase)),
                    y: center.y + drift * CGFloat(cos(time * 0.36 + 2 * phase)))
        }

        // Reserve space for the active ring, the full drift and its status mark.
        var envelope: CGRect {
            let radius = side / 2 + drift + 6
            return CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
        }
    }

    let profile: CGRect
    let avatar: CGFloat
    let spots: [Spot]

    func caption(at index: Int, in size: CGSize) -> CGRect? {
        guard spots.indices.contains(index) else { return nil }
        let spot = spots[index]
        let width = min(158, spot.side + 52)
        let frame = CGRect(x: spot.center.x - width / 2, y: spot.center.y + spot.side / 2 + 8,
                           width: width, height: 22)
        let expanded = frame.insetBy(dx: -spot.drift, dy: -spot.drift)
        guard CGRect(origin: .zero, size: size).contains(expanded), !expanded.intersects(profile),
              !spots.indices.contains(where: { $0 != index && spots[$0].envelope.intersects(expanded) })
        else { return nil }
        return frame
    }

    init(size: CGSize, nameHeight: CGFloat) {
        let w = max(1, size.width), h = max(1, size.height)
        let compact = w < 520 || h < 390
        let limit = min(w, h)
        let face = min(222, max(48, min(limit * (w < h ? 0.35 : 0.265), h - nameHeight - 36)))
        let title = min(nameHeight, max(30, h - face - 8))
        let height = face + title + 12
        let width = min(w * 0.6, max(face + 16, min(260, w * 0.46)))
        let middle = max(height / 2, min(h - height / 2, h * 0.46))
        let reserve = CGRect(x: (w - width) / 2, y: middle - height / 2, width: width, height: height)
        avatar = face
        profile = reserve
        var placed = [Spot]()
        let drift = min(13, max(3, limit * 0.015))
        let available = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
        let diameter = min(138, max(50, limit * (w < h ? 0.21 : 0.16)))
        let wide = w >= h
        let positions: [(CGFloat, CGFloat, CGFloat)] = wide
            ? [(0.26, 0.76, 1.08), (0.76, 0.22, 1), (0.22, 0.19, 0.83),
               (0.73, 0.81, 0.9), (0.10, 0.48, 0.70), (0.90, 0.50, 0.78)]
            : [(0.23, 0.78, 1.1), (0.77, 0.16, 1), (0.19, 0.18, 0.8),
               (0.78, 0.73, 0.93), (0.12, 0.51, 0.72), (0.88, 0.44, 0.80)]
        let count = compact ? 4 : Self.capacity
        let extras: [(CGFloat, CGFloat, CGFloat)] = [(0.1, 0.86, 0.7), (0.9, 0.13, 0.7),
            (0.1, 0.13, 0.7), (0.9, 0.86, 0.7), (0.5, 0.9, 0.7), (0.5, 0.1, 0.7)]
        for (x, y, scale) in positions + extras where placed.count < count {
            // Preserve the quadrant of each slot. A larger name or shorter
            // window should move a song outwards before displacing it.
            let preferred = max(44, (diameter * scale).rounded())
            let edgeX: CGFloat = x < 0.5 ? 0.08 : 0.92
            let edgeY: CGFloat = y < 0.5 ? 0.09 : 0.91
            let choices = [(x, y, preferred), (edgeX, y, preferred), (x, edgeY, preferred),
                           (edgeX, edgeY, max(44, preferred * 0.8)), (edgeX, edgeY, 44)]
            for (u, v, side) in choices {
                let inset = side / 2 + drift + 13
                let center = CGPoint(x: min(w - inset, max(inset, w * u)),
                                     y: min(h - inset, max(inset, h * v)))
                let spot = Spot(center: center, side: side, drift: drift, phase: Double(placed.count) * 2.31)
                guard available.contains(spot.envelope), !reserve.intersects(spot.envelope),
                      !placed.contains(where: { $0.envelope.intersects(spot.envelope) }) else { continue }
                placed.append(spot)
                break
            }
        }
        spots = placed
    }
}
