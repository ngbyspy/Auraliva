"""Replay normalized geometry from the supplied 30 fps clips, without media or iOS."""
import csv
from pathlib import Path
import tempfile
import unittest

import frontam

ROOT = Path(__file__).resolve().parents[1]


class FrontMotionTests(unittest.TestCase):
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
                self.assertIn('CGRectGetMaxY(window.bounds) - MAX(CGRectGetMaxY(source), CGRectGetMaxY(target))', added)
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
