import QuartzCore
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
    private weak var returningTo: HomeDock?
    private var sawTravel = false

    static func observe(_ animator: UIViewPropertyAnimator, artwork: UIView, panel: UIView?) {
        track(animator, artwork: artwork, panel: panel, returningTo: nil)
    }

    static func track(_ animator: UIViewPropertyAnimator, artwork: UIView, panel: UIView?, returningTo: HomeDock?) {
        let landing = HomeLanding()
        landing.animator = animator
        landing.artwork = artwork
        landing.panel = panel
        landing.returningTo = returningTo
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
        // Only a live, forward spring may hand off its artwork.
        guard let animator, animator.state == .active, animator.isRunning, !animator.isReversed,
              let artwork, artwork.window != nil else { link.invalidate(); return }
        let panelAtTarget: Bool
        if let panel {
            guard let frame = panel.layer.presentation()?.frame else { return }
            panelAtTarget = Self.isAtTarget(frame, target: panel.layer.frame)
        } else {
            panelAtTarget = true
        }
        let frame = artwork.layer.presentation()?.frame
        let landed = shouldFinish(artwork: frame, target: artwork.layer.frame, panelAtTarget: panelAtTarget)
        if sawTravel, !landed, let frame {
            returningTo?.followIncomingCover(artwork, frame: frame)
        }
        guard landed else { return }
        #if AURALIVA_DIAGNOSTICS
        if returningTo != nil { AnimationDiagnostics.shared.frontHomeEvent(.earlyFinish) }
        #endif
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
    @ObservationIgnored private(set) var animator: UIViewPropertyAnimator?
    @ObservationIgnored private var waitingForDestination = false
    @ObservationIgnored private var needsHomeLayout = false
    @ObservationIgnored private var front = false
    @ObservationIgnored private var lastCircle: CGRect = .zero
    @ObservationIgnored private var departingMini: CGRect?
    @ObservationIgnored private var legacyArtwork: CGRect?
    @ObservationIgnored private var lastImage: UIImage?

    #if AURALIVA_DIAGNOSTICS
    @ObservationIgnored private var isolatedRoundTrip = false
    @ObservationIgnored private var revealDeadline: CFTimeInterval?
    private var isolatesBar: Bool { front && isolatedRoundTrip }
    #else
    private var isolatesBar: Bool { false }
    #endif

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
        if bar !== view || barImage !== artwork {
            finish()
            setSource?(nil)
            bar = view
        }
        barImage = artwork
        if let host = view.window { connect(host) }
        setSource = source
        source(anchor)
        if !isTravelling { showBar(!atHome) }
        else if isolatesBar, flight != nil { showBar(false) }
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
            let frame = restingFrame(of: view, in: host)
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
        #if AURALIVA_DIAGNOSTICS
        // Change groups only at the resting mini. A reversal and the next
        // departure from Home must use the same visibility mechanism.
        if front, next, !isTravelling, !expanded {
            isolatedRoundTrip = AnimationDiagnostics.shared.isolateHomeBar
        }
        #endif
        if !front, let window, next { bar = PlayerZoomAnchor.accessory(in: window) }
        if let circle, let host = circle.window, !next {
            lastCircle = restingFrame(of: circle, in: host)
            lastImage = circle.image
        }
        // A second tab selection starts at the actual in-flight pixels.
        if let image = flight, let layer = image.layer.presentation() {
            // Once the real control has taken over, reverse from its actual
            // pixels even if the invisible image has advanced another frame.
            let returning = front && atHome && image.alpha == 0
            #if AURALIVA_DIAGNOSTICS
            if front, animator != nil {
                if atHome && !returning {
                    AnimationDiagnostics.shared.frontTabEvent(.beforeRing, isolated: isolatesBar)
                } else if !atHome, let revealDeadline, CACurrentMediaTime() < revealDeadline {
                    AnimationDiagnostics.shared.frontTabEvent(.beforeReveal, isolated: isolatesBar)
                }
            }
            #endif
            let live = returning && departingCircle?.window === image.window ? departingCircle : nil
            let frame = live.map { $0.convert($0.bounds, to: image.superview) } ?? layer.frame
            let radius = live == nil ? layer.cornerRadius : frame.width / 2
            settleMotion()
            if front {
                // Keep only the cover's geometry. A sampled opacity on the
                // bar cannot restore both the glass and its content.
                UIView.performWithoutAnimation {
                    if !isolatesBar { bar?.transform = .identity }
                    showBar(false)
                    if returning {
                        setInFlight(departingCircle, true)
                        if let cover = live?.image { image.image = cover }
                        image.alpha = 1
                    }
                }
            }
            image.frame = frame
            image.layer.cornerRadius = radius
        } else if front && isTravelling {
            // Still waiting for Home layout, or no frame has been displayed.
            // Don't launch a return trip from a destination we never reached.
            atHome = next
            setSource?(anchor)
            finish()
            return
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
        if isolatesBar {
            UIView.performWithoutAnimation { bar.isHidden = !visible }
        } else {
            bar.alpha = visible ? 1 : 0
        }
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

    private func restingFrame(of artwork: UIImageView, in host: UIWindow) -> CGRect {
        // A UIKit refresh during arrival must not mistake the moving control
        // for a change in Home's layout. Its untransformed center stays put.
        if front, let disc = artwork.superview as? HomeSongs.Disc, !disc.transform.isIdentity,
           let field = disc.superview {
            let rect = CGRect(x: disc.center.x - disc.bounds.midX, y: disc.center.y - disc.bounds.midY,
                              width: disc.bounds.width, height: disc.bounds.height)
            return field.convert(rect, to: host)
        }
        return artwork.convert(artwork.bounds, to: host)
    }

    static func canHandOff(_ frame: CGRect, to target: CGRect) -> Bool {
        // Both centers must be tappable inside the moving disc. On a short
        // trip, wait for the mini artwork to grow to nearly bubble size too.
        guard !frame.isEmpty, !target.isEmpty else { return false }
        let distance = hypot(frame.midX - target.midX, frame.midY - target.midY)
        return distance <= min(frame.width, target.width) / 2 && frame.width >= target.width * 0.8
    }

    /// The window image crosses the tab boundary. The real button carries
    /// the last part of the spring, including its border, badge and hit target.
    func followIncomingCover(_ image: UIView, frame: CGRect) {
        guard front, atHome, !expanded, flight === image, !frame.isEmpty,
              let host = window, image.window === host,
              let artwork = departingCircle, artwork === circle, artwork.window === host,
              let disc = artwork.superview as? HomeSongs.Disc, let field = disc.superview else { return }
        let handoff = disc.inFlight
        if handoff && !Self.canHandOff(frame, to: lastCircle) { return }
        let rect = field.convert(frame, from: host)
        UIView.performWithoutAnimation {
            if handoff {
                // Keep the image animating as a geometry source only.
                image.alpha = 0
                setInFlight(artwork, false)
            }
            disc.followCover(in: rect)
        }
        #if AURALIVA_DIAGNOSTICS
        if handoff && AnimationDiagnostics.shared.recording {
            let hit = host.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil)
            AnimationDiagnostics.shared.frontHomeEvent(.handoff(hit: hit === disc))
        }
        #endif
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
        if !isolatesBar { barImage?.alpha = 0 }
        let motion = UIViewPropertyAnimator(duration: 0.5, dampingRatio: 1)
        animator = motion
        motion.addAnimations {
            image.frame = target
            image.layer.cornerRadius = entering ? target.width / 2 : target.width * 0.18
        }
        let revealDelay: CGFloat = 0.35
        if isolatesBar {
            // Keep the real bar in place until the window image takes over.
            // Only the image participates in the spring, in either direction.
            showBar(false)
        } else if front, let bar, !entering || !reversing {
            // Reversing back to Home leaves the cancelled reveal hidden. When
            // reversing back to the mini, open it immediately from its closed pose.
            let shrink = CGAffineTransform(translationX: mini.midX - bar.convert(bar.bounds, to: host).midX, y: 0)
                .scaledBy(x: min(1, mini.width / max(1, bar.bounds.width)), y: 0.7)
            UIView.performWithoutAnimation {
                bar.transform = entering ? .identity : shrink
                bar.alpha = entering ? 1 : 0
            }
            bar.isUserInteractionEnabled = !entering
            bar.accessibilityElementsHidden = entering
            motion.addAnimations({
                bar.transform = entering ? shrink : .identity
                bar.alpha = entering ? 0 : 1
            }, delayFactor: entering || reversing ? 0 : revealDelay)
        }
        motion.addCompletion { [weak self, weak motion] _ in
            guard let self, let motion, self.animator === motion else { return }
            self.animator = nil
            self.finish()
        }
        if front && entering {
            motion.isUserInteractionEnabled = true
            #if AURALIVA_DIAGNOSTICS
            AnimationDiagnostics.shared.frontHomeEvent(.started)
            #endif
            HomeLanding.track(motion, artwork: image, panel: nil, returningTo: self)
        }
        #if AURALIVA_DIAGNOSTICS
        if front {
            AnimationDiagnostics.shared.frontTabEvent(.started, isolated: isolatesBar)
            // Keep the control group's nominal reveal window in both groups.
            revealDeadline = !entering && !reversing ? CACurrentMediaTime() + motion.duration * Double(revealDelay) : nil
        }
        #endif
        motion.startAnimation()
    }

    private func setInFlight(_ view: UIImageView?, _ flying: Bool) {
        view?.isHidden = flying
        if let disc = view?.superview as? HomeSongs.Disc {
            if front {
                disc.transform = .identity
                disc.isUserInteractionEnabled = !flying
                disc.isAccessibilityElement = !flying
            }
            disc.inFlight = flying
        }
    }

    private func settleMotion() {
        guard let motion = animator else { return }
        // Detach first: finishing runs completions synchronously. The old
        // completion must not remove a cover we're about to send back.
        animator = nil
        guard front else { motion.stopAnimation(true); return }
        if motion.state == .active { motion.stopAnimation(false) }
        if motion.state == .stopped { motion.finishAnimation(at: .end) }
    }

    func finish() {
        waitingForDestination = false
        needsHomeLayout = false
        legacyCoverInFlight = false
        departingMini = nil
        settleMotion()
        if front {
            UIView.performWithoutAnimation {
                restoreArtwork()
                showBar(!atHome)
            }
        } else {
            restoreArtwork()
        }
    }

    private func restoreArtwork() {
        guard let flight else { return }
        flight.removeFromSuperview()
        self.flight = nil
        setInFlight(departingCircle, false)
        departingCircle = nil
        guard !isolatesBar else { return }
        barImage?.alpha = 1
        if front { bar?.transform = .identity }
    }
}
