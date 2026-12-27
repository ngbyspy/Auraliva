import UIKit

/// Geometry is in the transition container, independent of the tab bar's current placement.
/// p runs from mini (0) to expanded (1). A closing pull starts at its live offset.
struct PlayerMorph {
    let mini: CGRect
    let full: CGRect
    let thumbnail: CGRect
    let artwork: CGRect
    let closing: Bool

    static func progress(_ fraction: CGFloat) -> CGFloat {
        // Normalised critically damped step, with a finite end and no overshoot.
        let span = 8.0
        let u = Double(min(1, max(0, fraction))) * span
        let end = 1 - (1 + span) * exp(-span)
        return CGFloat((1 - (1 + u) * exp(-u)) / end)
    }

    func cover(at p: CGFloat) -> CGRect {
        let side = thumbnail.width + (artwork.width - thumbnail.width) * p
        let x = thumbnail.midX + (artwork.midX - thumbnail.midX) * p
        let travel = thumbnail.midY - artwork.midY
        // Move down ahead of the horizontal return. A short pull has less room to bow.
        let bow = min(closing ? 78 : 28, max(0, travel) * (closing ? 0.24 : 0.065))
        let y = thumbnail.midY - travel * p + 4 * p * (1 - p) * bow
        return CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
    }

    func card(at p: CGFloat) -> CGRect {
        let x = mini.minX + (full.minX - mini.minX) * p
        let width = mini.width + (full.width - mini.width) * p
        let top = mini.minY + (full.minY - mini.minY) * p
        // The bottom edge reaches the window sill earlier than the top edge.
        let bottom = mini.maxY + (full.maxY - mini.maxY) * (1 - (1 - p) * (1 - p))
        return CGRect(x: x, y: top, width: width, height: bottom - top)
    }
}

/// The pull-down on the player card, as in Music: the full-width card moves
/// straight down with the finger and never shrinks while held. Releasing far
/// or fast enough closes it into the mini; otherwise it springs back.
/// It owns the pan and its delegate, so the presentation's coordinator only
/// presents and dismisses.
@MainActor final class PlayerCardDrag: NSObject, UIGestureRecognizerDelegate {
    /// Rounded top corners while the card is lifted off the screen edge.
    static let cornerRadius: CGFloat = 40

    static func closes(offset: CGFloat, velocity: CGFloat, height: CGFloat) -> Bool {
        if velocity > 900 { return true }
        if velocity < -300 { return false }
        return offset > height * 0.25
    }

    private weak var card: UIView?
    private weak var scrollAtTop: UIPanGestureRecognizer?
    var respectsScrollViews = false

    /// Decide at touch-down. A pan that merely scrolls back to the top must not
    /// change ownership midway through the drag.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard respectsScrollViews else { return true }
        return acceptsPull(from: touch.view)
    }

    func acceptsPull(from hit: UIView?) -> Bool {
        scrollAtTop = nil
        var view = hit
        while let current = view, current !== card {
            if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
               scroll.alwaysBounceVertical || scroll.contentSize.height > scroll.bounds.height {
                guard scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 0.5 else { return false }
                scrollAtTop = scroll.panGestureRecognizer
                return true
            }
            if current is UIControl && !(current is UIButton) { return false }
            view = current.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === scrollAtTop
    }

    /// Asked to close the card after a release that should close it.
    private var onClose: () -> Void = {}

    init(card: UIView) {
        self.card = card
    }

    /// Lets a mostly downward pull on the card move it; `onClose` runs when
    /// the release should close it.
    func attach(onClose: @escaping () -> Void) {
        self.onClose = onClose
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pulled(_:)))
        pan.delegate = self
        card?.addGestureRecognizer(pan)
    }

    @objc private func pulled(_ pan: UIPanGestureRecognizer) {
        let space = card?.superview
        let translation = pan.translation(in: space).y
        switch pan.state {
        case .changed:
            update(translation: translation)
        case .ended:
            if end(translation: translation, velocity: pan.velocity(in: space).y) { onClose() }
        case .cancelled, .failed:
            _ = end(translation: 0, velocity: 0)
        default:
            break
        }
    }

    /// Only a mostly downward pull moves the card; sideways drags stay with
    /// the artwork's skip swipe.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: pan.view)
        return PlayerDismissPan.shouldBegin(velocity: CGVector(dx: velocity.x, dy: velocity.y))
    }

    /// Follows the finger 1:1, never above the resting position.
    func update(translation: CGFloat) {
        guard let card else { return }
        let offset = max(0, translation)
        card.transform = CGAffineTransform(translationX: 0, y: offset)
        card.layer.cornerRadius = offset > 0 ? Self.cornerRadius : 0
        card.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        card.layer.masksToBounds = offset > 0
    }

    /// True when the release should close the card. Otherwise it springs back.
    func end(translation: CGFloat, velocity: CGFloat) -> Bool {
        guard let card else { return false }
        let offset = max(0, translation)
        if Self.closes(offset: offset, velocity: velocity, height: card.bounds.height) { return true }
        UIView.animate(springDuration: 0.4, bounce: 0.15, initialSpringVelocity: 0) {
            card.transform = .identity
        } completion: { _ in
            card.layer.cornerRadius = 0
            card.layer.masksToBounds = false
        }
        return false
    }
}

/// Opens the player by growing the card out of the mini and closes it by
/// shrinking the card back into the mini, cross-fading the mini's content.
/// A close that starts from a pull continues from where the finger left the
/// card. With Reduce Motion both directions cross-fade in place.
@MainActor final class PlayerCardTransition: NSObject, UIViewControllerTransitioningDelegate,
    UIViewControllerAnimatedTransitioning {
    /// The mini to grow from and shrink into, or nil when it is not on screen.
    var source: () -> UIView? = { nil }
    weak var anchor: PlayerZoomAnchor?
    var cover: () -> UIImage? = { nil }
    private var presenting = true

    func animationController(forPresented presented: UIViewController, presenting: UIViewController,
                             source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        self.presenting = true
        return self
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        presenting = false
        return self
    }

    nonisolated func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.45
    }

    nonisolated func animateTransition(using context: UIViewControllerContextTransitioning) {
        MainActor.assumeIsolated { run(context) }
    }

    private func run(_ context: UIViewControllerContextTransitioning) {
        #if AURALIVA_DIAGNOSTICS
        let started = CACurrentMediaTime()
        let opening = presenting
        #endif
        let container = context.containerView
        let key: UITransitionContextViewKey = presenting ? .to : .from
        guard let player = context.view(forKey: key) else {
            context.completeTransition(!context.transitionWasCancelled)
            return
        }
        let full = container.bounds
        // A pull leaves the card translated; the close continues from there.
        let pulled = presenting ? 0 : player.transform.ty
        player.transform = .identity
        player.layer.cornerRadius = 0
        player.layer.masksToBounds = false

        let mini = source()
        let target = mini.flatMap { view -> CGRect? in
            let frame = view.convert(view.bounds, to: container)
            return frame.width > 0 && frame.height > 0 && frame.intersects(full) ? frame : nil
        }
        guard let target, !UIAccessibility.isReduceMotionEnabled else {
            fade(player, in: container, context: context)
            return
        }
        if let anchor, let mini {
            morph(context, anchor: anchor, mini: mini, player: player, target: target, pulled: pulled)
            return
        }

        // The card clips the player, which scales by the width ratio so its
        // content shrinks evenly while the card's height follows the mini.
        let card = UIView(frame: full)
        card.clipsToBounds = true
        card.layer.cornerCurve = .continuous
        container.addSubview(card)
        player.frame = full
        card.addSubview(player)
        let snapshot = mini?.snapshotView(afterScreenUpdates: false)
        if let snapshot {
            snapshot.frame = CGRect(origin: .zero, size: target.size)
            card.addSubview(snapshot)
        }
        mini?.alpha = 0

        let scale = target.width / full.width
        let shrunk = CGAffineTransform(translationX: -full.width * (1 - scale) / 2,
                                       y: -full.height * (1 - scale) / 2).scaledBy(x: scale, y: scale)
        let open = {
            card.frame = full
            card.layer.cornerRadius = 0
            player.transform = .identity
            player.alpha = 1
            // Scaled up to the card's width, pinned to its top-left corner.
            let grow = 1 / scale
            snapshot?.transform = CGAffineTransform(translationX: target.width * (grow - 1) / 2,
                                                    y: target.height * (grow - 1) / 2).scaledBy(x: grow, y: grow)
            snapshot?.alpha = 0
        }
        let closed = {
            card.frame = target
            card.layer.cornerRadius = target.height / 2
            player.transform = shrunk
            player.alpha = 0
            snapshot?.transform = .identity
            snapshot?.alpha = 1
        }
        if presenting {
            closed()
        } else {
            open()
            card.frame = full.offsetBy(dx: 0, dy: pulled)
            card.layer.cornerRadius = pulled > 0 ? PlayerCardDrag.cornerRadius : 0
        }
        UIView.animate(springDuration: transitionDuration(using: context), bounce: 0) {
            if self.presenting { open() } else { closed() }
        } completion: { _ in
            let finished = !context.transitionWasCancelled
            mini?.alpha = 1
            snapshot?.removeFromSuperview()
            player.transform = .identity
            player.alpha = 1
            if self.presenting && finished {
                player.frame = context.finalFrame(for: context.viewController(forKey: .to)!)
                container.addSubview(player)
            }
            card.removeFromSuperview()
            #if AURALIVA_DIAGNOSTICS
            if finished { AnimationDiagnostics.shared.completedTransition(opening: opening, started: started) }
            #endif
            context.completeTransition(finished)
        }
    }

    /// A single travelling image bridges the native bottom accessory and the live
    /// SwiftUI page. The mini snapshot has a hole for the cover and the destination
    /// image is suppressed until the handoff finishes. Layout is sampled only once.
    private func morph(_ context: UIViewControllerContextTransitioning, anchor: PlayerZoomAnchor,
                       mini: UIView, player: UIView, target: CGRect, pulled: CGFloat) {
        let start = CACurrentMediaTime()
        let opening = presenting
        let container = context.containerView
        let full = container.bounds
        let card = UIView(frame: full)
        card.clipsToBounds = true
        card.layer.cornerCurve = .continuous
        container.addSubview(card)
        let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        material.frame = card.bounds
        if UIAccessibility.isReduceTransparencyEnabled { material.backgroundColor = .secondarySystemBackground }
        card.addSubview(material)
        let originalMask = player.autoresizingMask
        player.autoresizingMask = []
        player.frame = card.bounds
        card.addSubview(player)
        player.setNeedsLayout()
        player.layoutIfNeeded()

        let small = mini.bounds.height < 48 ? CGFloat(24) : CGFloat(32)
        let local = anchor.miniLayout?.frame(in: mini.bounds)
            ?? CGRect(x: mini.bounds.minX + 12, y: mini.bounds.midY - small / 2, width: small, height: small)
        let thumbnail = mini.convert(local, to: container)
        let snapshot = mini.snapshotView(afterScreenUpdates: false)
        if let snapshot {
            snapshot.frame = CGRect(origin: .zero, size: target.size)
            card.addSubview(snapshot)
        }

        var traveller: UIView?
        var destination = thumbnail
        if let marker = anchor.largeCover, marker.isDescendant(of: player) {
            let rect = marker.convert(marker.bounds, to: container)
            if rect.width > 0, rect.height > 0, rect.intersects(full) {
                let side = min(rect.width, rect.height)
                destination = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2 + pulled,
                                     width: side, height: side)
                if let image = cover() {
                    let view = UIImageView(image: image)
                    view.contentMode = .scaleAspectFill
                    traveller = view
                } else {
                    traveller = mini.resizableSnapshotView(from: local, afterScreenUpdates: false,
                                                           withCapInsets: .zero)
                }
            }
        }
        if let traveller {
            traveller.clipsToBounds = true
            traveller.layer.cornerCurve = .continuous
            traveller.isUserInteractionEnabled = false
            container.addSubview(traveller)
            if let snapshot {
                let mask = CAShapeLayer()
                mask.frame = snapshot.bounds
                let path = UIBezierPath(rect: snapshot.bounds)
                let cutout = thumbnail.offsetBy(dx: -target.minX, dy: -target.minY)
                path.append(UIBezierPath(rect: cutout.insetBy(dx: -1, dy: -1)))
                mask.fillRule = .evenOdd
                mask.path = path.cgPath
                snapshot.layer.mask = mask
            }
            anchor.artworkInFlight = true
        }
        let oldAlpha = mini.alpha
        mini.alpha = 0
        let geometry = PlayerMorph(mini: target, full: full.offsetBy(dx: 0, dy: pulled),
                                   thumbnail: thumbnail, artwork: destination, closing: !opening)
        let expandedRadius = pulled > 0 ? PlayerCardDrag.cornerRadius : CGFloat(0)
        func apply(_ p: CGFloat) {
            card.frame = geometry.card(at: p)
            card.layer.cornerRadius = target.height / 2 * (1 - p) + expandedRadius * p
            let reveal = min(1, max(0, (p - 0.18) / 0.54))
            player.alpha = reveal
            snapshot?.alpha = 1 - reveal
            traveller?.frame = geometry.cover(at: p)
            traveller?.layer.cornerRadius = 5 + 8 * p
        }

        apply(opening ? 0 : 1)
        // UIKit interpolates on the render server. No CADisplayLink or SwiftUI
        // view invalidation is required for each drag-settling frame.
        let samples = 24
        UIView.animateKeyframes(withDuration: transitionDuration(using: context), delay: 0,
                                options: [.calculationModeLinear]) {
            for step in 1...samples {
                let fraction = CGFloat(step) / CGFloat(samples)
                let progress = PlayerMorph.progress(fraction)
                UIView.addKeyframe(withRelativeStartTime: Double(step - 1) / Double(samples),
                                   relativeDuration: 1 / Double(samples)) {
                    apply(opening ? progress : 1 - progress)
                }
            }
        } completion: { _ in
            let finished = !context.transitionWasCancelled
            let keepPlayer = opening == finished
            UIView.performWithoutAnimation {
                anchor.artworkInFlight = false
                player.alpha = 1
                player.transform = .identity
                player.autoresizingMask = originalMask
                if keepPlayer {
                    container.addSubview(player)
                    player.frame = container.bounds
                    player.setNeedsLayout()
                    player.layoutIfNeeded()
                }
                mini.alpha = oldAlpha
                traveller?.removeFromSuperview()
                card.removeFromSuperview()
            }
            #if AURALIVA_DIAGNOSTICS
            if finished {
                AnimationDiagnostics.shared.completedTransition(opening: opening, started: start,
                                                                 matchedCover: traveller != nil)
            }
            #endif
            context.completeTransition(finished)
        }
    }

    private func fade(_ player: UIView, in container: UIView, context: UIViewControllerContextTransitioning) {
        #if AURALIVA_DIAGNOSTICS
        let started = CACurrentMediaTime()
        let opening = presenting
        #endif
        if presenting {
            player.frame = context.finalFrame(for: context.viewController(forKey: .to)!)
            player.alpha = 0
            container.addSubview(player)
        }
        UIView.animate(withDuration: 0.25) {
            player.alpha = self.presenting ? 1 : 0
        } completion: { _ in
            player.alpha = 1
            #if AURALIVA_DIAGNOSTICS
            if !context.transitionWasCancelled {
                AnimationDiagnostics.shared.completedTransition(opening: opening, started: started)
            }
            #endif
            context.completeTransition(!context.transitionWasCancelled)
        }
    }
}
