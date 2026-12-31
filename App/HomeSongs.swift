import SwiftUI
import UIKit

/// UIKit moves the actual controls. Their frames are also the hit targets and
/// transition endpoints, including on the exact frame where a finger lands.
struct HomeSongs: UIViewRepresentable {
    typealias Selection = @MainActor (UUID, UIImageView) -> Void

    let layout: HomeLayout
    let size: CGSize
    let tracks: [Track]
    let root: URL
    let current: UUID?
    let playing: Bool
    let atHome: Bool
    let expanded: Bool
    let accent: Color
    let moving: Bool
    let dock: HomeDock
    let choose: Selection

    func makeUIView(context: Context) -> Field { Field() }

    func updateUIView(_ field: Field, context: Context) {
        field.update(self)
    }

    static func dismantleUIView(_ field: Field, coordinator: ()) {
        field.stop()
    }

    final class Field: UIView {
        private var discs: [Disc] = []
        private let caption = UILabel()
        private var captionOffset: CGFloat?
        private var spots: [HomeLayout.Spot] = []
        private var motion = false
        private var link: CADisplayLink?
        private weak var dock: HomeDock?
        private weak var selected: Disc?
        private var time: TimeInterval = 0
        private var previous: CFTimeInterval?

        func update(_ value: HomeSongs) {
            if dock !== value.dock { time = value.dock.driftTime }
            dock = value.dock
            if let window { value.dock.connect(window) }
            spots = value.layout.spots
            motion = value.moving && spots.contains { $0.drift > 0 }
            if caption.superview == nil {
                caption.isAccessibilityElement = false
                caption.textAlignment = .center
                caption.textColor = .label
                addSubview(caption)
            }
            caption.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
            captionOffset = nil
            while discs.count > value.tracks.count { discs.removeLast().removeFromSuperview() }
            selected = nil
            for (index, track) in value.tracks.enumerated() {
                if index == discs.count {
                    let disc = Disc(frame: .zero)
                    addSubview(disc)
                    discs.append(disc)
                }
                let active = track.id == value.current
                let disc = discs[index]
                disc.update(track, root: value.root, active: active, playing: value.playing, accent: value.accent,
                            moving: value.moving, index: index, side: spots[index].side, choose: value.choose)
                disc.alpha = active && value.expanded && value.dock.hidesSelectedDisc ? 0 : 1
                if active {
                    selected = disc
                    if let box = value.layout.caption(at: index, in: value.size,
                                                      height: max(22, ceil(caption.font.lineHeight))) {
                        caption.frame = box
                        captionOffset = box.midY - spots[index].center.y
                        caption.text = track.title
                    }
                }
            }
            place()
            sync()
            if window != nil && value.atHome { value.dock.updateCircle(selected?.artwork) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { dock?.connect(window); setNeedsLayout() }
            sync()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            place()
            if window != nil, let dock, dock.atHome { dock.updateCircle(selected?.artwork) }
        }

        func stop() {
            if link != nil { dock?.driftTime = time }
            link?.invalidate()
            link = nil
            previous = nil
        }

        private func sync() {
            guard motion, window != nil, !discs.isEmpty else { stop(); return }
            guard link == nil else { return }
            let timer = CADisplayLink(target: self, selector: #selector(tick(_:)))
            timer.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            timer.add(to: .main, forMode: .common)
            link = timer
        }

        @objc private func tick(_ timer: CADisplayLink) {
            defer { previous = timer.timestamp }
            guard let previous, dock?.isTravelling != true, dock?.expanded != true,
                  !discs.contains(where: { $0.isTracking }) else { return }
            time += min(timer.timestamp - previous, 1.0 / 15)
            place()
        }

        fileprivate func place() {
            for (spot, disc) in zip(spots, discs) {
                disc.center = spot.point(at: time)
            }
            placeCaption()
        }

        fileprivate func placeCaption() {
            caption.isHidden = captionOffset == nil || selected?.alpha == 0 || selected?.inFlight == true
            if let selected, let captionOffset {
                if selected.transform.isIdentity {
                    caption.center = CGPoint(x: selected.center.x, y: selected.center.y + captionOffset)
                } else {
                    let point = CGPoint(x: selected.bounds.midX, y: selected.bounds.midY + captionOffset)
                    caption.center = selected.convert(point, to: self)
                }
            }
        }
    }

    final class Disc: UIControl {
        let artwork = UIImageView()
        private let badge = UIImageView()
        private var task: Task<Void, Never>?
        private var songID: UUID?
        private var url: URL?
        private var tier: CGFloat = 0
        private var action: Selection?
        private var animatingBadge = false
        var inFlight = false {
            didSet {
                badge.alpha = inFlight ? 0 : 1
                layer.shadowOpacity = inFlight ? 0 : 0.21
                (superview as? Field)?.place()
            }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            artwork.contentMode = .scaleAspectFill
            artwork.clipsToBounds = true
            artwork.backgroundColor = .secondarySystemBackground
            addSubview(artwork)
            badge.tintColor = .white
            badge.backgroundColor = UIColor.black.withAlphaComponent(0.65)
            badge.contentMode = .center
            addSubview(badge)
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.21
            layer.shadowOffset = CGSize(width: 0, height: 5)
            layer.shadowRadius = 9
            addTarget(self, action: #selector(tapped), for: .touchUpInside)
        }

        required init?(coder: NSCoder) { nil }
        deinit { task?.cancel() }

        func followCover(in rect: CGRect) {
            guard !bounds.isEmpty else { return }
            transform = CGAffineTransform(translationX: rect.midX - center.x, y: rect.midY - center.y)
                .scaledBy(x: rect.width / bounds.width, y: rect.height / bounds.height)
            (superview as? Field)?.placeCaption()
        }

        @objc private func tapped() {
            if let songID { action?(songID, artwork) }
        }

        override func accessibilityActivate() -> Bool {
            tapped()
            return true
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            hypot(point.x - bounds.midX, point.y - bounds.midY) <= bounds.width / 2
        }

        func update(_ track: Track, root: URL, active: Bool, playing: Bool, accent: Color, moving: Bool, index: Int,
                    side: CGFloat, choose: @escaping Selection) {
            action = choose
            if songID != track.id && isTracking { cancelTracking(with: nil) }
            bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
            artwork.frame = bounds
            artwork.layer.cornerRadius = side / 2
            artwork.layer.borderWidth = active ? 2.5 : 0.7
            artwork.layer.borderColor = active ? UIColor(accent.mix(with: .white, by: 0.68)).cgColor
                : UIColor.white.withAlphaComponent(0.46).cgColor
            layer.shadowColor = active ? UIColor(accent).cgColor : UIColor.black.cgColor
            layer.shadowRadius = active ? 16 : 9
            let mark = min(31, max(20, side * 0.29))
            badge.frame = CGRect(x: side - mark, y: side - mark, width: mark, height: mark)
            badge.layer.cornerRadius = mark / 2
            badge.image = UIImage(systemName: playing ? "waveform" : "pause.fill",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: mark * 0.51, weight: .semibold))
            badge.isHidden = !active
            let pulse = active && playing && moving
            if animatingBadge != pulse {
                animatingBadge = pulse
                if pulse {
                    badge.addSymbolEffect(.variableColor.iterative, options: .repeating)
                } else {
                    badge.removeAllSymbolEffects()
                }
            }
            accessibilityIdentifier = active ? "home.current" : "home.song.\(index)"
            accessibilityTraits = .button
            accessibilityLabel = track.title + ", " + displayedArtist(track.artist)
            accessibilityValue = active ? appText(playing ? "正在播放" : "已暂停") : nil
            accessibilityHint = appText(active ? "展开播放器" : "播放并展开播放器")

            let next = track.artworkFilename.map { root.appendingPathComponent($0) }
            let pixel = ArtworkCache.displayTier(points: side, scale: traitCollection.displayScale)
            guard songID != track.id || next != url || pixel != tier else { return }
            task?.cancel()
            songID = track.id
            url = next
            tier = pixel
            let cache = ArtworkCache.shared
            artwork.image = next.flatMap { cache.bestCachedImage(at: $0, maxPixel: pixel) }
                ?? Self.placeholder(track)
            guard let next, cache.cachedImage(at: next, maxPixel: pixel) == nil else { return }
            task = Task { @MainActor [weak self] in
                guard let image = await cache.load(at: next, maxPixel: pixel), !Task.isCancelled,
                      self?.url == next else { return }
                self?.artwork.image = image
            }
        }

        private static func placeholder(_ track: Track) -> UIImage {
            let size = CGSize(width: 128, height: 128)
            let hue = CGFloat(track.id.uuid.0) / 255
            return UIGraphicsImageRenderer(size: size).image { context in
                UIColor(hue: hue, saturation: 0.49, brightness: 0.65, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let initials = String(track.title.prefix(2)) as NSString
                let style: [NSAttributedString.Key: Any] = [
                    .foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 38, weight: .semibold)
                ]
                let text = initials.size(withAttributes: style)
                initials.draw(at: CGPoint(x: (128 - text.width) / 2, y: (128 - text.height) / 2),
                              withAttributes: style)
            }
        }
    }
}
