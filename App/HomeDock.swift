import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var presentHomePlayer: @MainActor (Bool) -> Void = { _ in }
    @Entry var legacyHomeDock: HomeDock? = nil
}

/// End the invisible tail of a Home-bound spring through UIKit's normal
/// completion path. The cover and the panel may travel different distances.
@MainActor final class HomeLanding: NSObject {
    private weak var animator: UIViewPropertyAnimator?
    private weak var artwork: UIView?
    private weak var panel: UIView?
    private var sawTravel = false

    static func observe(_ animator: UIViewPropertyAnimator, artwork: UIView, panel: UIView?) {
        let landing = HomeLanding()
        landing.animator = animator
        landing.artwork = artwork
        landing.panel = panel
        let link = CADisplayLink(target: landing, selector: #selector(HomeLanding.tick(_:)))
        animator.addCompletion { [weak link] _ in link?.invalidate() }
        link.add(to: .main, forMode: .common)
    }

    static func isAtTarget(_ frame: CGRect, target: CGRect) -> Bool {
        guard !frame.isEmpty, !target.isEmpty else { return false }
        return max(abs(frame.minX - target.minX), abs(frame.maxX - target.maxX),
                   abs(frame.minY - target.minY), abs(frame.maxY - target.maxY)) <= 2
    }

    func shouldFinish(artwork frame: CGRect?, target: CGRect, panelAtTarget: Bool) -> Bool {
        // An initial sample may still describe the model layer. Require an
        // observed approach before accepting a near-target frame.
        guard let frame, !frame.isEmpty, !target.isEmpty else { return false }
        if !Self.isAtTarget(frame, target: target) {
            sawTravel = true
            return false
        }
        return sawTravel && panelAtTarget
    }

    @objc private func tick(_ link: CADisplayLink) {
        // A reversed tab switch can stop its old animator without completions.
        guard let animator, animator.state == .active, animator.isRunning, !animator.isReversed,
              let artwork, artwork.window != nil else { link.invalidate(); return }
        let panelAtTarget: Bool
        if let panel {
            guard let frame = panel.layer.presentation()?.frame else { return }
            panelAtTarget = Self.isAtTarget(frame, target: panel.layer.frame)
        } else {
            panelAtTarget = true
        }
        guard shouldFinish(artwork: artwork.layer.presentation()?.frame, target: artwork.layer.frame,
                           panelAtTarget: panelAtTarget) else { return }
        link.invalidate()
        animator.stopAnimation(false)
        animator.finishAnimation(at: .end)
    }
}

/// One dock per window. The popup stays mounted while Home supplies its closed endpoint.
/// Motion between tabs uses only a temporary image, never another player or hit-test layer.
@MainActor @Observable final class HomeDock {
    private(set) var atHome = true
    private(set) var legacyCoverInFlight = false
    var expanded = false
    var deck = HomeDeck()
    @ObservationIgnored var driftTime: TimeInterval = 0
    @ObservationIgnored private weak var bar: UIView?
    @ObservationIgnored private weak var barImage: UIView?
    @ObservationIgnored private weak var circle: UIImageView?
    @ObservationIgnored private weak var window: UIWindow?
    @ObservationIgnored private var setSource: (@MainActor (UIImageView?) -> Void)?
    @ObservationIgnored private var flight: UIImageView?
    @ObservationIgnored private weak var departingCircle: UIImageView?
    @ObservationIgnored private var animator: UIViewPropertyAnimator?
    @ObservationIgnored private var waitingForDestination = false
    @ObservationIgnored private var needsHomeLayout = false
    @ObservationIgnored private var front = false
    @ObservationIgnored private var lastCircle: CGRect = .zero
    @ObservationIgnored private var departingMini: CGRect?
    @ObservationIgnored private var legacyArtwork: CGRect?
    @ObservationIgnored private var lastImage: UIImage?

    var anchor: UIImageView? { atHome ? circle : nil }
    var isTravelling: Bool { flight != nil || waitingForDestination }
    var hidesSelectedDisc: Bool { front && expanded }

    func connect(_ host: UIWindow) {
        if let window, window !== host { finish() }
        window = host
    }

    func useFrontPlayer(_ enabled: Bool) {
        guard front != enabled else { return }
        finish()
        setSource?(nil)
        setSource = nil
        bar = nil
        barImage = nil
        legacyArtwork = nil
        front = enabled
        expanded = false
    }

    func attach(_ view: UIView, artwork: UIView, source: @escaping @MainActor (UIImageView?) -> Void) {
        front = true
        if bar !== view {
            finish()
            bar = view
        }
        barImage = artwork
        if let host = view.window { connect(host) }
        setSource = source
        source(anchor)
        if !isTravelling { showBar(!atHome) }
        startIfReady()
    }

    func updateCircle(_ view: UIImageView?) {
        // The tab can be detached and re-created before its new layout arrives.
        // A replacement view is a valid destination for a reversed flight.
        if animator != nil && circle !== view { finish() }
        circle = view
        setSource?(anchor)
        if let view, let host = view.window, !view.bounds.isEmpty {
            connect(host)
            let frame = view.convert(view.bounds, to: host)
            if animator != nil && (frame.size != lastCircle.size ||
                abs(frame.midX - lastCircle.midX) > 1 || abs(frame.midY - lastCircle.midY) > 1) { finish() }
            needsHomeLayout = false
            lastCircle = frame
            lastImage = view.image
        } else if view == nil && atHome {
            lastCircle = .zero
            lastImage = nil
            finish()
        }
        startIfReady()
    }

    func legacyBarAppeared(artwork: CGRect) {
        guard !front, !atHome, let window else { return }
        legacyArtwork = artwork
        bar = PlayerZoomAnchor.accessory(in: window)
        startIfReady()
    }

    func focusAfterClose() {
        if atHome, UIAccessibility.isVoiceOverRunning, let button = circle?.superview {
            UIAccessibility.post(notification: .layoutChanged, argument: button)
        }
    }

    func move(toHome next: Bool) {
        guard next != atHome else { return }
        if let host = bar?.window { connect(host) }
        if !front, let window, next { bar = PlayerZoomAnchor.accessory(in: window) }
        if let circle, let host = circle.window, !next {
            lastCircle = circle.convert(circle.bounds, to: host)
            lastImage = circle.image
        }
        let interruptedAlpha = bar?.layer.presentation()?.opacity
        // A second tab selection starts at the actual in-flight pixels.
        if let image = flight, let layer = image.layer.presentation() {
            let frame = layer.frame
            let radius = layer.cornerRadius
            animator?.stopAnimation(true)
            animator = nil
            if front { bar?.transform = .identity }
            image.frame = frame
            image.layer.cornerRadius = radius
            if let interruptedAlpha, front { bar?.alpha = CGFloat(interruptedAlpha) }
        } else {
            finish()
        }
        atHome = next
        setSource?(anchor)
        guard !UIAccessibility.isReduceMotionEnabled, !expanded, window != nil,
              next || !lastCircle.isEmpty else { finish(); return }
        waitingForDestination = true
        needsHomeLayout = next
        // The system removes the legacy accessory when the new tab is selected.
        // Retain its artwork frame, never its controller or a guessed screen point.
        departingMini = next ? miniFrame() : nil
        if next {
            guard departingMini != nil else { finish(); return }
            // A retained tab can still have the previous song. Wait for Home's
            // first layout before taking the current image and position.
            if front {
                bar?.isUserInteractionEnabled = false
                bar?.accessibilityElementsHidden = true
            }
        } else if front {
            guard miniFrame() != nil else { finish(); return }
            startIfReady()
        }
    }

    private func showBar(_ visible: Bool) {
        guard front, let bar else { return }
        bar.alpha = visible ? 1 : 0
        bar.isUserInteractionEnabled = visible
        bar.accessibilityElementsHidden = !visible
        // FrontAM restores the empty announcement off Home in its customizer.
        if !visible { bar.isAccessibilityElement = false }
    }

    private func miniFrame() -> CGRect? {
        guard let bar, let host = bar.window, host === window else { return nil }
        if front {
            guard let barImage, barImage.window === host else { return nil }
            return barImage.convert(barImage.bounds, to: host)
        }
        guard let legacyArtwork else { return nil }
        return bar.convert(legacyArtwork, to: host)
    }

    private func startIfReady() {
        guard waitingForDestination, !needsHomeLayout, let host = window,
              let mini = departingMini ?? miniFrame() else { return }
        if atHome && circle?.window !== host { return }
        guard !mini.isEmpty, !lastCircle.isEmpty, let cover = lastImage,
              host.bounds.intersects(mini), host.bounds.intersects(lastCircle) else {
            finish()
            return
        }
        waitingForDestination = false
        departingMini = nil
        let entering = atHome
        let target = entering ? lastCircle : mini
        if !front && !entering { legacyCoverInFlight = true }
        let image = flight ?? UIImageView(image: cover)
        let reversing = flight != nil
        if !reversing {
            image.frame = entering ? mini : lastCircle
            image.layer.cornerRadius = entering ? mini.width * 0.18 : lastCircle.width / 2
            image.contentMode = .scaleAspectFill
            image.clipsToBounds = true
            image.isUserInteractionEnabled = false
            image.accessibilityElementsHidden = true
            host.addSubview(image)
            flight = image
        }
        if departingCircle !== circle { setInFlight(departingCircle, false) }
        departingCircle = circle
        setInFlight(departingCircle, true)
        barImage?.alpha = 0
        let motion = UIViewPropertyAnimator(duration: 0.5, dampingRatio: 1)
        animator = motion
        motion.addAnimations {
            image.frame = target
            image.layer.cornerRadius = entering ? target.width / 2 : target.width * 0.18
        }
        if front, let bar {
            let shrink = CGAffineTransform(translationX: mini.midX - bar.convert(bar.bounds, to: host).midX, y: 0)
                .scaledBy(x: min(1, mini.width / max(1, bar.bounds.width)), y: 0.7)
            if !reversing {
                bar.transform = entering ? .identity : shrink
                bar.alpha = entering ? 1 : 0
            }
            bar.isUserInteractionEnabled = !entering
            bar.accessibilityElementsHidden = entering
            motion.addAnimations({
                bar.transform = entering ? shrink : .identity
                bar.alpha = entering ? 0 : 1
            }, delayFactor: entering || reversing ? 0 : 0.35)
        }
        motion.addCompletion { [weak self, weak motion] _ in
            guard let self, self.animator === motion else { return }
            self.animator = nil
            self.finish()
        }
        if front && entering { HomeLanding.observe(motion, artwork: image, panel: nil) }
        motion.startAnimation()
    }

    private func setInFlight(_ view: UIImageView?, _ flying: Bool) {
        view?.isHidden = flying
        (view?.superview as? HomeSongs.Disc)?.inFlight = flying
    }

    func finish() {
        waitingForDestination = false
        needsHomeLayout = false
        legacyCoverInFlight = false
        departingMini = nil
        animator?.stopAnimation(true)
        animator = nil
        if flight != nil {
            flight?.removeFromSuperview()
            flight = nil
            setInFlight(departingCircle, false)
            departingCircle = nil
            barImage?.alpha = 1
            if front { bar?.transform = .identity }
        }
        showBar(!atHome)
    }
}
