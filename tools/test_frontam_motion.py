"""Replay normalized geometry from the supplied 30 fps clips, without media or iOS."""
import csv
from pathlib import Path
import tempfile
import unittest

import frontam

ROOT = Path(__file__).resolve().parents[1]


class FrontMotionTests(unittest.TestCase):
    def test_home_endpoint_changes_both_frames_only_in_its_own_window(self):
        name = 'home-anchor.patch'
        patch = (frontam.CONFIG / name).read_text(encoding='utf8')
        self.assertGreater(list(frontam.PATCHES).index(name), list(frontam.PATCHES).index('artwork-close.patch'))
        files = {section.splitlines()[0] for section in patch.split('+++ b/')[1:]}
        self.assertEqual(files, frontam.PATCHES[name])
        self.assertIn('home.window == popupContentView.window', patch)
        # The native dismiss pan requests an animated close even if SwiftUI
        # disabled its transitions. Its endpoint must still be the Home disc.
        self.assertIn('if(CGRectIntersectsRect(frame, home.window.bounds))', patch)
        self.assertNotIn('UIAccessibilityIsReduceMotionEnabled()', patch)
        dock = (ROOT / 'App/HomeDock.swift').read_text(encoding='utf8')
        self.assertIn('guard !UIAccessibility.isReduceMotionEnabled', dock)
        self.assertIn('image = self.homeSource.image;', patch)
        self.assertIn('self.homeSource.alpha = 1;', patch)
        self.assertNotIn('setTargetFrameUpdatingTransform:', patch)
        self.assertNotIn('LNPopupController.mm', patch)
        self.assertNotIn('UISpringTimingParameters', patch)
        for direction in ('Open', 'Close'):
            path = frontam.ANIMATORS + f'_LNPopupTransition{direction}Animator.m'
            section = patch.split('+++ b/' + path + '\n')[1].split('--- a/')[0]
            self.assertIn('if(self.homeSource) { return self.homeFrame; }', section)
            self.assertIn('convertRect:self.homeFrame fromView:self.popupContentView.window', section)
            self.assertIn('if(self.homeSource) { return self.homeCorners; }', section)
            if direction == 'Close':
                self.assertIn('if(self.homeSource) { return; }', section)

    def test_home_close_masks_the_whole_portal_outside_the_paused_scale(self):
        patch = (frontam.CONFIG / 'home-anchor.patch').read_text(encoding='utf8')
        close = patch.split('+++ b/' + frontam.ANIMATORS + '_LNPopupTransitionCloseAnimator.m\n')[1].split('--- a/')[0]
        # An inner image radius is scaled with the paused artwork. The portal
        # contains both that artwork and LNPopupImageView's continuous corners.
        self.assertIn('self.transitionView.layer.cornerCurve = kCACornerCurveCircular;', close)
        self.assertIn('self.transitionView.clipsToBounds = YES;', close)
        self.assertIn('CGFloat radius = CGRectGetWidth(self.homeFrame) * 0.5;', close)
        self.assertIn('self.transitionView.layer.cornerRadius = radius;', close)
        generic = patch.split('+++ b/' + frontam.ANIMATORS + '_LNPopupTransitionGenericCloseAnimator.m\n')[1]
        self.assertIn('if(self.homeSource) { return; }', generic)
        self.assertNotIn('dispatch_after', close)

    def test_both_front_home_arrivals_finish_through_the_native_completion(self):
        patch = (frontam.CONFIG / 'home-anchor.patch').read_text(encoding='utf8')
        self.assertIn('if(self.homeSource && self.transitionView && self.popupBar.auralivaHomeClose)', patch)
        self.assertIn('auralivaHomeClose(animator, self.transitionView, self.contentTransitionWrapperView)', patch)
        self.assertIn('observeHomeClose?(animator, artwork, panel)', patch)
        host = (ROOT / 'App/FrontPlayback.swift').read_text(encoding='utf8')
        self.assertIn('observeHomeClose: HomeLanding.observe', host)
        dock = (ROOT / 'App/HomeDock.swift').read_text(encoding='utf8')
        incoming = dock.split('if front && entering {')[1].split('motion.startAnimation()')[0]
        self.assertIn('HomeLanding.track(motion, artwork: image, panel: nil, returningTo: self)', incoming)
        self.assertIn('track(animator, artwork: artwork, panel: panel, returningTo: nil)', dock)
        landing = dock.split('class HomeLanding: NSObject {')[1].split('class HomeDock')[0]
        for view in ('artwork', 'panel'):
            self.assertIn(f'{view}.layer.presentation()?.frame', landing)
        self.assertIn('!animator.isReversed', landing)
        self.assertRegex(landing, r'animator.stopAnimation\(false\)\s+animator.finishAnimation\(at: \.end\)')
        self.assertNotRegex(landing, r'asyncAfter|sleep|expanded\s*=|isUserInteractionEnabled\s*=')

    def test_front_tab_return_exposes_the_actual_control_during_the_spring(self):
        dock = (ROOT / 'App/HomeDock.swift').read_text(encoding='utf8')
        songs = (ROOT / 'App/HomeSongs.swift').read_text(encoding='utf8')
        self.assertIn('if sawTravel, !landed, let frame {', dock)
        self.assertIn('returningTo?.followIncomingCover(artwork, frame: frame)', dock)
        handoff = dock.partition('func followIncomingCover(')[2].partition('private func startIfReady')[0]
        self.assertIn('guard front, atHome, !expanded, flight === image', handoff)
        self.assertIn('artwork === circle, artwork.window === host', handoff)
        self.assertIn('UIView.performWithoutAnimation', handoff)
        self.assertLess(handoff.index('image.alpha = 0'), handoff.index('setInFlight(artwork, false)'))
        self.assertIn('disc.followCover(in: rect)', handoff)
        self.assertIn('host.hitTest(', handoff)
        self.assertNotRegex(handoff, r'finish\(\)|asyncAfter|addSubview|addGestureRecognizer')
        self.assertIn('image.isUserInteractionEnabled = false', dock)
        self.assertRegex(dock, r'if front \{\s+disc\.transform = \.identity\s+'
                               r'disc\.isUserInteractionEnabled = !flying\s+disc\.isAccessibilityElement = !flying')
        self.assertIn('transform = CGAffineTransform(translationX: rect.midX - center.x', songs)
        self.assertIn('caption.center = selected.convert(point, to: self)', songs)

    def test_front_return_before_the_ring_settles_the_interrupted_glass(self):
        dock = (ROOT / 'App/HomeDock.swift').read_text(encoding='utf8')
        move = dock.split('func move(toHome next:')[1].split('private func showBar')[0]
        # The visible artwork can be sampled. The bar's layer opacity cannot
        # describe both the glass and the controls inside its effect view.
        self.assertNotIn('bar?.layer.presentation()?.opacity', move)
        self.assertIn('image.layer.presentation()', move)
        self.assertIn('settleMotion()', move)
        self.assertIn('else if front && isTravelling', move)
        settle = dock.split('private func settleMotion()')[1].split('func finish()')[0]
        self.assertLess(settle.index('animator = nil'), settle.index('motion.stopAnimation(false)'))
        self.assertLess(settle.index('motion.stopAnimation(false)'), settle.index('motion.finishAnimation(at: .end)'))
        self.assertIn('self.animator === motion', dock)
        self.assertIn('settleMotion()', dock.split('func finish()')[1])

    def test_front_reentry_does_not_replay_the_delayed_bar_reveal(self):
        dock = (ROOT / 'App/HomeDock.swift').read_text(encoding='utf8')
        start = dock.split('private func startIfReady()')[1].split('motion.addCompletion')[0]
        # When the reveal is cancelled before its delay expires, only the
        # image should move back. The next departure starts from hidden.
        self.assertNotRegex(start, r'if !reversing \{\s+bar\.transform')
        self.assertIn('showBar(false)', dock.split('func move(toHome next:')[1].split('private func showBar')[0])
        self.assertIn('if front, let bar, !entering || !reversing', start)
        self.assertIn('bar.alpha = entering ? 1 : 0', start)
        self.assertIn('bar.alpha = entering ? 0 : 1', start)
        self.assertIn('let revealDelay: CGFloat = 0.35', start)
        self.assertIn('delayFactor: entering || reversing ? 0 : revealDelay', start)
        self.assertNotRegex(start, r'asyncAfter|removeAllAnimations|sleep')

    def test_dev_home_isolation_keeps_native_bar_and_artwork_out_of_the_spring(self):
        dock = (ROOT / 'App/HomeDock.swift').read_text(encoding='utf8')
        self.assertIn('isolatedRoundTrip = AnimationDiagnostics.shared.isolateHomeBar', dock)
        show = dock.split('private func showBar(')[1].split('private func miniFrame')[0]
        self.assertRegex(show, r'if isolatesBar \{\s+UIView.performWithoutAnimation \{ bar.isHidden = !visible \}'
                               r'\s+\} else \{\s+bar.alpha = visible \? 1 : 0')
        self.assertIn('bar.isUserInteractionEnabled = visible', show)
        self.assertIn('bar.accessibilityElementsHidden = !visible', show)
        start = dock.split('private func startIfReady()')[1].split('motion.addCompletion')[0]
        self.assertIn('if !isolatesBar { barImage?.alpha = 0 }', start)
        self.assertLess(start.index('image.frame = target'), start.index('if isolatesBar {'))
        self.assertRegex(start, r'if isolatesBar \{(?:\s+//[^\n]*)*\s+showBar\(false\)\s+\} else if front, let bar,')
        self.assertIn('if !isolatesBar { bar?.transform = .identity }', dock)
        self.assertIn('guard !isolatesBar else { return }', dock.split('private func restoreArtwork')[1])

    def test_dev_home_comparison_is_opt_in_and_counts_both_reversal_windows(self):
        diagnostics = (ROOT / 'App/AnimationDiagnostics.swift').read_text(encoding='utf8')
        self.assertTrue(diagnostics.startswith('#if AURALIVA_DIAGNOSTICS'))
        self.assertIn('@Published var isolateHomeBar = false', diagnostics)
        self.assertIn('isOn: $monitor.isolateHomeBar', diagnostics)
        self.assertNotRegex(diagnostics, r'UserDefaults|@AppStorage')
        dock = (ROOT / 'App/HomeDock.swift').read_text(encoding='utf8')
        self.assertIn('if front, next, !isTravelling', dock)
        self.assertIn('frontTabEvent(.beforeRing', dock)
        self.assertIn('frontTabEvent(.beforeReveal', dock)
        self.assertIn('CACurrentMediaTime() < revealDeadline', dock)
        self.assertIn('UIViewPropertyAnimator(duration: 0.5, dampingRatio: 1)', dock)
        self.assertIn('!entering && !reversing ? CACurrentMediaTime() + motion.duration * Double(revealDelay) : nil', dock)

    def test_home_does_not_expose_the_hidden_empty_popup_to_voiceover(self):
        patch = (frontam.CONFIG / 'home-anchor.patch').read_text(encoding='utf8')
        added = '\n'.join(line[1:].strip() for line in patch.splitlines() if line.startswith('+'))
        self.assertIn('let announceEmpty = empty && !homeVisible', added)
        self.assertIn('bar.isAccessibilityElement = announceEmpty', added)
        self.assertIn('bar.accessibilityIdentifier = announceEmpty ? "mini.empty" : nil', added)
        self.assertIn('bar.accessibilityLabel = announceEmpty ?', added)
        self.assertIn('bar.accessibilityTraits = announceEmpty ?', added)

    def test_samples_for_core_animation(self):
        samples = frontam.close_samples()
        self.assertEqual(len(samples), 61)
        self.assertEqual(samples[0], (0, 0, 0, 0))
        self.assertEqual(samples[-1], (1, 0, 1, 0))
        for i in (0, 2):
            progress = [row[i] for row in samples]
            drop = [row[i+1] for row in samples]
            self.assertEqual(sorted(progress), progress)
            self.assertEqual(max(drop), 1)
            peak = drop.index(1)
            self.assertEqual(drop[:peak], sorted(drop[:peak]))
            self.assertEqual(drop[peak:], sorted(drop[peak:], reverse=True))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / '_AuralivaCloseSamples.h'
            frontam.write_close_samples(path)
            rows = path.read_text(encoding='utf8').splitlines()[1:-1]
            self.assertEqual(len(rows), len(samples))
            for line, values in zip(rows, samples):
                parsed = [float(n) for n in line.strip()[1:-2].split(',')]
                # Only the two vertical residuals may enter the device animation.
                self.assertEqual(parsed, [round(values[1], 9), round(values[3], 9)])

    def test_reference_model_fits_four_recorded_closes(self):
        # Calibration only. Actual size and horizontal motion are controlled by LNPopup.
        with (ROOT / 'docs/artwork-close-tracks.csv').open(encoding='utf8') as file:
            tracks = list(csv.DictReader(file))
        self.assertEqual(len(tracks), 120)
        for take in ('AM1a', 'AM1b', 'AM2a', 'AM2b'):
            with self.subTest(take=take):
                # The last full-sized frame precedes the first shrinking frame.
                frames = [[float(row[k]) for k in ('center_x_px', 'center_y_px', 'side_px')]
                          for row in tracks if row['take'] == take]
                self.assertEqual(len(frames), 20)
                source, target = frames[4], frames[-1]
                # No touch trace is available. Use the fastest of four preceding intervals.
                speed = max(b[1] - a[1] for a, b in zip(frames[:4], frames[1:5])) * 30 / 578
                peak = min(.116 * 578, .4 * (source[2] - target[2])) * min(1, 1.44 * speed / (speed + 1.76))
                travel = (target[1] - source[1]) / (source[2] - target[2])
                mix = max(0, min(1, (travel - .70) / .33))
                mix = mix * mix * (3 - 2 * mix)
                errors = []
                centers = []
                for (p, d, far_p, far_d), measured in zip(frontam.close_samples()[::4], frames[4:]):
                    p += (far_p - p) * mix
                    d += (far_d - d) * mix
                    predicted = [a + (b - a) * p for a, b in zip(source, target)]
                    predicted[1] += peak * d
                    self.assertLessEqual(predicted[1] + predicted[2] / 2, 642)
                    centers.append(predicted[1])
                    errors.append([a - b for a, b in zip(predicted, measured)])
                self.assertGreater(max(centers), target[1] + 12)
                self.assertEqual(len(errors), 16)
                for values in zip(*errors):
                    rms = (sum(x*x for x in values) / len(values)) ** 0.5
                    self.assertLess(rms, 1.5 if take.startswith('AM2') else 3.5)

    def test_inline_uses_the_same_drop_without_capping_it_at_the_final_gap(self):
        samples = frontam.close_samples()
        with (ROOT / 'docs/artwork-close-tracks.csv').open(encoding='utf8') as file:
            tracks = list(csv.DictReader(file))
        # Replay the native bottom edge at two release heights, moving only the endpoint.
        for take in ('Neoa', 'Neob'):
            bottoms = [float(r['center_y_px']) + float(r['side_px']) / 2
                       for r in tracks if r['take'] == take and int(r['step']) >= 0]
            self.assertEqual(len(bottoms), 16)
            source_room = 642 - bottoms[0]
            progress = [(y - bottoms[0]) / (bottoms[-1] - bottoms[0]) for y in bottoms]
            for inline, target_room in ((False, 77), (False, 18), (True, 18)):
                for blend in (0, 0.5, 1):
                    with self.subTest(take=take, inline=inline, gap=target_room, blend=blend):
                        drops = [(1 - blend) * d + blend * far for _, d, _, far in samples]
                        peak = min(56, source_room if inline else min(source_room, target_room))
                        for i, drop in enumerate(drops):
                            if inline and target_room < peak and drop > 0:
                                remaining = max(0, 1 - 1.5 * i / (len(samples) - 1))
                                room = target_room + (source_room - target_room) * remaining**3
                                peak = min(peak, room / drop)
                        offsets = [peak * d for d in drops]
                        self.assertEqual((offsets[0], offsets[-1]), (0, 0))
                        if target_room == 77:
                            self.assertEqual(offsets, [56 * d for d in drops])
                        elif not inline:
                            self.assertEqual(offsets, [18 * d for d in drops])
                        else:
                            self.assertGreater(max(offsets), target_room * 1.8)
                        for p, offset in zip(progress, offsets[::4]):
                            self.assertLessEqual(offset, source_room * (1 - p) + target_room * p)

    def test_expanded_swipe_keeps_native_motion_and_excludes_lyrics_body(self):
        diff = (frontam.CONFIG / 'track-swipe.patch').read_text(encoding='utf8')
        changes = [line[1:] for line in diff.splitlines() if line.startswith('+')]
        added = '\n'.join(changes)
        self.assertIn('static let deadZone: CGFloat = 20', added)
        self.assertIn('deadZone + min(90, slot * 0.30)', added)
        self.assertIn('fullScreen ? min(trigger, TrackSwipeThresholds.commitDistance(for: slot)) : trigger', added)
        self.assertIn('abs(translation) > deadZone && translation.sign == velocity.sign', added)
        self.assertIn('abs(translation + velocity * 0.2) >= deadZone + distance * 0.50', added)
        self.assertIn('page == .lyrics && lyricsArtworkFrame.contains(point)', added)
        self.assertIn('page == .lyrics && splitTitleFrame.contains(point)', added)
        self.assertIn('if page == .lyrics { return false }', added)
        self.assertNotRegex(diff, r'fullScreenVisualGain|startSpring|resolveCommit|addGestureRecognizer|\.overlay')
        geometry = (frontam.CONFIG / 'lyrics-header.patch').read_text(encoding='utf8')
        self.assertEqual(geometry.count('lyricsArtworkFrame:'), 4)
        self.assertIn('width: NowPlayingSongHeader.referenceHeight', geometry)
        self.assertIn('splitTitleFrame: trackSwipeController.splitTitleFrame', geometry)

    def test_queue_header_prioritizes_dismissal_only_inside_visible_song_row(self):
        patch = (frontam.CONFIG / 'lyrics-header.patch').read_text(encoding='utf8')
        added = '\n'.join(line[1:] for line in patch.splitlines() if line.startswith('+'))
        self.assertIn('page == .lyrics || (page == .queue && !queueHeaderOffset.isReordering', added)
        self.assertIn('!queueHeaderOffset.hasLiftedRow', added)
        for visible in ('showsSharedSongHeader', 'isPortraitSubpage', 'header.opacity > 0'):
            self.assertIn(f'prioritizesHeaderDismissal && {visible}, isQueue: page == .queue', added)
        self.assertIn('region?.top = frame.minY', added)
        self.assertIn('region?.bottom = frame.maxY', added)
        self.assertIn('!lyricsHeader.isQueue || y >= lyricsHeader.top', added)
        self.assertIn('if beganInLyricsHeader && lyricsHeader.isQueue', added)
        self.assertRegex(added, r'queuePanAllowedToDismiss = nil\s+return true\s+\}\s+return shouldReceiveTouch')
        self.assertIn('otherGestureRecognizer.name isEqualToString:@"FullScreenPlayer.QueueScroll"', added)
        self.assertNotIn('isScrollEnabled = false', added)

    def test_motion_stays_on_original_portal_and_pan(self):
        for name in ('lyrics-header.patch', 'artwork-close.patch'):
            diff = (frontam.CONFIG / name).read_text(encoding='utf8')
            for prefix in ('--- a/', '+++ b/'):
                self.assertCountEqual([line[len(prefix):] for line in diff.splitlines() if line.startswith(prefix)],
                                      frontam.PATCHES[name])
            added = '\n'.join(line[1:] for line in diff.splitlines() if line.startswith('+'))
            self.assertNotRegex(added, r'\.overlay\b|addSubview|snapshotView|UIImageView|CADisplayLink|addGestureRecognizer')
            if name == 'lyrics-header.patch':
                self.assertIn('lyricsHeader.enabled && y >= 0 && y < lyricsHeader.bottom', added)
                self.assertIn('otherGestureRecognizer.name != PlayerInteraction.trackSwipeGestureName', added)
                self.assertIn('direction.y > 0', added)
                self.assertIn('shouldBeRequiredToFailByGestureRecognizer:', added)
            else:
                self.assertIn('animated && triggeredByGesture ? velocity.y : 0', added)
                self.assertIn('UIAccessibilityIsReduceMotionEnabled()', added)
                self.assertIn('artwork.layer addAnimation:arc', added)
                self.assertIn('popupBarEnvironment == LNPopupBarEnvironmentInline', added)
                self.assertIn('isInline ? sourceRoom : MIN(sourceRoom, targetRoom)', added)
                self.assertIn('if(isInline && targetRoom < peak && drops[i] > 0)', added)
                self.assertIn('peak = MIN(peak, clearance)', added)
                self.assertIn('targetRoom + (sourceRoom - targetRoom) * remaining * remaining * remaining', added)
                self.assertIn('peak = MIN(peak, room / drops[i])', added)
                self.assertIn('[offsets addObject:@(peak * drops[i])]', added)
                self.assertNotIn('MIN(peak, targetRoom)', added)
                self.assertIn('removeAnimationForKey:@"Auraliva.artworkDrop"', added)

    def test_close_cannot_override_the_native_portal_scale(self):
        patch = (frontam.CONFIG / 'artwork-close.patch').read_text(encoding='utf8')
        animator = patch.split('+++ b/' + frontam.ANIMATORS + '_LNPopupTransitionCloseAnimator.m\n')[1]
        self.assertNotRegex(animator, r'(?m)^-(?!--)')
        self.assertNotIn('GenericCloseAnimator', patch)
        self.assertNotIn('PreferredCloseAnimator', patch)
        self.assertNotRegex(animator, r'\.(?:center|transform|bounds|frame|cornerRadius)\s*=|CATransform3D|CGAffineTransform')
        self.assertEqual(animator.count('animationWithKeyPath:'), 1)
        self.assertIn('animationWithKeyPath:@"position.y"', animator)
        self.assertIn('arc.additive = YES', animator)
        self.assertIn('source.size.width <= 3 * target.size.width', animator)

    def test_staging_rejects_conditional_resize(self):
        with tempfile.TemporaryDirectory() as tmp:
            package = Path(tmp)
            path = package / frontam.ANIMATORS / '_LNPopupTransitionCloseAnimator.m'
            path.parent.mkdir(parents=True)
            template = """- (void)performAdditionalAnimations
{
    [super performAdditionalAnimations];
    CGRect source = self.transitionView.frame;
    [self.transitionView setTargetFrameUpdatingTransform:self.targetFrame];
    [self addArtworkDropFromFrame:source];
    self.crossfadeView.cornerRadius = self.popupBar.imageView.cornerRadius;
}
"""
            path.write_text(template, encoding='utf8')
            frontam.verify_native_close(package)
            path.write_text(template.replace('[self.transitionView', 'if(!customArc) [self.transitionView'),
                            encoding='utf8')
            with self.assertRaisesRegex(ValueError, 'always resize'):
                frontam.verify_native_close(package)
