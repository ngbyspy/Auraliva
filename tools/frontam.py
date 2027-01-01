"""Stage FrontAM's player, popup and navigation, including its own LNPopup dependencies."""
from math import exp
from pathlib import Path
import shutil
import subprocess
import tempfile

REVISION = '967500f61747bb9fd3527be5b793ec68f91830a2'
MELISMA_REVISION = 'a8313e30cb41cde2d37487edbbe121c6defaf6fc'
UPSTREAM = 'https://github.com/Fab1e2000/FrontAM.git'
CONFIG = Path(__file__).resolve().parents[1] / 'Integration/FrontAM'
LOCAL_ADAPTATIONS = {
    'Sources/FrontAMPlayer/Shared/PlayerContracts.swift',
    'Sources/FrontAMPlayer/NowPlaying/NowPlayingLyricsPage.swift',
    'Sources/FrontAMPlayer/NowPlaying/NowPlayingAirPlayButton.swift',
    'Sources/FrontAMPlayer/NowPlaying/NowPlayingQueuePage.swift',
}


PRIVATE = 'Vendor/LNPopupController/LNPopupController/LNPopupController/Private/'
ANIMATORS = PRIVATE + 'TransitionAnimators/'
PATCHES = {
    'search-host.patch': {'Sources/FrontAMNavigation/FrontAMNavigationChrome.swift'},
    'player.patch': LOCAL_ADAPTATIONS,
    'lyrics-header.patch': {
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingContent.swift',
        'Sources/FrontAMPopup/FrontAMPlayerPopup.swift',
        PRIVATE + 'GestureRecognizers/LNPopupInteractionPanGestureRecognizer.m',
    },
    'track-swipe.patch': {
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingTrackSwipe.swift',
    },
    'lossless-icon.patch': {
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift',
    },
    'dolby-icon.patch': {
        'Sources/FrontAMPlayer/Shared/PlayerActions.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift',
    },
    'language.patch': {
        'Sources/FrontAMCore/Localization.swift',
        'Sources/FrontAMPlayer/Localization.swift',
        'Sources/FrontAMPopup/Localization.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingArtistButton.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingSongActions.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingQueueList.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingQueuePage.swift',
        'Sources/FrontAMPlayer/Shared/PlayerActions.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingControls.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingContent.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingLyricsPage.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingAirPlayButton.swift',
    },
    'quality-versions.patch': {
        'Sources/FrontAMPlayer/Shared/PlayerActions.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingControls.swift',
    },
    'pin-menu.patch': {
        'Sources/FrontAMPlayer/Shared/PlayerActions.swift',
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingQueuePage.swift',
    },
    'lossless-badge-symbol.patch': {
        'Sources/FrontAMPlayer/NowPlaying/NowPlayingAudioQuality.swift',
    },
    'artwork-close.patch': {
        PRIVATE + 'LNPopupController.mm',
        ANIMATORS + '_LNPopupTransitionCloseAnimator.h',
        ANIMATORS + '_LNPopupTransitionCloseAnimator.m',
    },
    'home-anchor.patch': {
        'Sources/FrontAMPopup/FrontAMPlayerPopup.swift',
        'Vendor/LNPopupController/LNPopupController/include/LNPopupController/LNPopupBar.h',
        ANIMATORS + '_LNPopupTransitionAnimator.h',
        ANIMATORS + '_LNPopupTransitionAnimator.mm',
        ANIMATORS + '_LNPopupTransitionOpenAnimator.m',
        ANIMATORS + '_LNPopupTransitionCloseAnimator.m',
        ANIMATORS + '_LNPopupTransitionPreferredCloseAnimator.mm',
        ANIMATORS + '_LNPopupTransitionGenericCloseAnimator.m',
    },
}

# Vertical residual after subtracting the straight path at each measured size.
# 15 intervals over 0.5 s. See docs/artwork-close-tracks.csv, AM2a and AM2b.
_DROP = (0.0, .76, 1.0, .97, .84, .666, .493, .341, .234, .152, .09, .046, .025, .014, .009, 0.0)


# Higher release with a longer vertical trip in AM1a. These are ratios of
# the measured horizontal / size progress and the peak vertical residual.
_FAR_PROGRESS = (0, .063, .193, .44, .609, .744, .847, .906, .942, .964, .977, .982, .99, .995, .998, 1)
_FAR_DROP = (0, .58, .8, .97, 1, .92, .75, .586, .435, .293, .197, .154, .084, .041, .023, 0)


def _interpolate(values, i, u):
    """Monotone Hermite interpolation keeps the turning point on the measured sample."""
    def slope(j):
        if j == 0:
            return max(0, (3 * values[1] - values[2]) / 2)
        if j == len(values) - 1:
            return 0
        a = values[j] - values[j - 1]
        b = values[j + 1] - values[j]
        return 2 * a * b / (a + b) if a * b > 0 else 0

    blend = u * u * (3 - 2 * u)
    return ((1 - blend) * values[i] + blend * values[i + 1]
            + u * (1 - u) * ((1 - u) * slope(i) - u * slope(i + 1)))


def close_samples():
    """Reconstruct the reference motion. Only vertical offsets ship in the app."""
    def progress(time):
        return 1 - (1 + 9.3 * time) * exp(-9.3 * time)

    result = []
    for i in range(len(_DROP) - 1):
        for quarter in range(4):
            u = quarter / 4
            t = (i + u) / (len(_DROP) - 1)
            result.append((progress(t) / progress(1), _interpolate(_DROP, i, u),
                           _interpolate(_FAR_PROGRESS, i, u), _interpolate(_FAR_DROP, i, u)))
    return result + [(1.0, 0.0, 1.0, 0.0)]


def write_close_samples(path):
    rows = [f'    {{{drop:.9f}, {far_drop:.9f}}},' for _, drop, _, far_drop in close_samples()]
    path.write_text('static const struct { CGFloat drop, farDrop; } '
                    'AuralivaCloseSamples[] = {\n' + '\n'.join(rows) + '\n};\n',
                    encoding='utf8', newline='\n')


def verify_native_close(package):
    """Reject a conditional or out-of-order handoff even if the fitted samples are valid."""
    animator = package / ANIMATORS / '_LNPopupTransitionCloseAnimator.m'
    source = animator.read_text(encoding='utf8')
    body = source.partition('- (void)performAdditionalAnimations\n{')[2].partition('\n}')[0]
    prefix = [line.strip() for line in body.splitlines() if line.strip()]
    expected = [
        '[super performAdditionalAnimations];',
        'CGRect source = self.transitionView.frame;',
        '[self.transitionView setTargetFrameUpdatingTransform:self.targetFrame];',
        '[self addArtworkDropFromFrame:source];',
        'self.crossfadeView.cornerRadius = self.popupBar.imageView.cornerRadius;',
    ]
    if prefix[:len(expected)] != expected:
        raise ValueError('The popup must always resize the matched artwork before applying the vertical offset')


def update_melisma_notice(text):
    """Keep the packaged MelismaKit notice in step with the pinned release."""
    replacements = [
        ('789f87a938ec155f43f879278bd81441ac66d8bc', MELISMA_REVISION),
        ('`MelismaKit` 1.2.0', '`MelismaKit` 1.3.0'),
        ('1.2.0, AGPL-3.0-only', '1.3.0, AGPL-3.0-only'),
        ('MelismaKit (`MelismaControls`)',
         'MelismaKit (`MelismaControls`, `MelismaFormats`, `MelismaModel`)'),
    ]
    for before, after in replacements:
        if before not in text:
            raise ValueError(f'FrontAM notice is missing {before!r}')
        text = text.replace(before, after)
    marker = 'Upstream notice from `MelismaKit`:'
    if marker not in text:
        raise ValueError('FrontAM notice is missing the MelismaKit notice')
    note = ('Auraliva also links the `MelismaFormats` and `MelismaModel` products '
            'of `MelismaKit` 1.3.0 for word-timed lyrics.\n\n')
    return text.replace(marker, note + marker, 1)


def stage_picker_search(checkout, package):
    """Expose the original AddPlaylistMusicView navigation behavior without its data model."""
    picker = checkout / 'Sources/FrontAMPages/Library/AddPlaylistMusicView.swift'
    source = picker.read_text(encoding='utf8')
    start = source.index('private extension View {\n    func navigationBarBehavior(')
    bridge = source[start:].replace('private extension View', 'public extension View', 1)
    if 'private struct NavigationBarBehaviorBridge:' not in bridge:
        raise ValueError('FrontAM picker navigation behavior missing')
    target = package / 'Sources/FrontAMNavigation/AddPlaylistMusicNavigation.swift'
    target.write_text('import SwiftUI\nimport UIKit\n\n' + bridge, encoding='utf8', newline='\n')


def stage_song_controls(checkout, package):
    """Use the same mark and menu as NeoMusic, without its online library dependencies."""
    library = checkout / 'Sources/FrontAMPages/Library'
    components = (library / 'LibraryComponents.swift').read_text(encoding='utf8')
    menus = (library / 'CollectionMenu.swift').read_text(encoding='utf8')
    mark = components[components.index('public struct FavoriteMark:'):components.index('public struct TitleSection<')]
    items = menus[menus.index('public struct LibraryMenuItem:'):menus.index('public func libraryQueueMenuItems(')]
    contents = menus[menus.index('public struct LibraryMenuContents:'):menus.index('private func favoriteItem(')]
    if 'ControlGroup {' not in contents or 'Image(systemName: "star.fill")' not in mark:
        raise ValueError('FrontAM library song controls changed')
    target = package / 'Sources/FrontAMCore/LibrarySongControls.swift'
    target.write_text('import SwiftUI\nimport UIKit\n\n' + mark + items + contents, encoding='utf8', newline='\n')


def stage(checkout, package):
    """Only touch the generated package, never the upstream working copy."""
    actual = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=checkout, text=True).strip()
    if actual != REVISION:
        raise ValueError(f'FrontAM revision mismatch: {actual}')
    package.mkdir(parents=True, exist_ok=False)
    for name in ('FrontAMCore', 'FrontAMPlayer', 'FrontAMPopup', 'FrontAMNavigation'):
        shutil.copytree(checkout / 'Sources' / name, package / 'Sources' / name)
    shutil.copytree(CONFIG / 'FrontAMMedia.xcassets',
                    package / 'Sources/FrontAMPlayer/Resources/FrontAMMedia.xcassets')
    stage_picker_search(checkout, package)
    stage_song_controls(checkout, package)
    shutil.copytree(checkout / 'Vendor', package / 'Vendor', symlinks=True)
    shutil.copyfile(CONFIG / 'Package.swift', package / 'Package.swift')
    resources = package / 'Sources/FrontAMPlayer/Resources'
    for src, dst in ((checkout / 'LICENSE', 'FrontAM-LICENSE.txt'),
                     (checkout / 'THIRD_PARTY_NOTICES.md', 'FrontAM-ThirdParty.txt'),
                     (checkout / 'Vendor/LNPopupUI/LICENSE', 'LNPopupUI-LICENSE.txt'),
                     (checkout / 'Vendor/LNPopupController/LICENSE', 'LNPopupController-LICENSE.txt'),
                     (CONFIG / 'README.md', 'Auraliva-FrontAM.txt')):
        shutil.copyfile(src, resources / dst)
    notice = resources / 'FrontAM-ThirdParty.txt'
    notice.write_text(update_melisma_notice(notice.read_text(encoding='utf8')),
                      encoding='utf8', newline='\n')
    # The reference checkout on Windows may use CRLF. The pinned Git blobs use LF.
    for name, expected in PATCHES.items():
        patch = (CONFIG / name).read_text(encoding='utf8')
        for prefix in ('--- a/', '+++ b/'):
            paths = [line.removeprefix(prefix) for line in patch.splitlines() if line.startswith(prefix)]
            if sorted(paths) != sorted(expected):
                raise ValueError(f'Unexpected FrontAM patch scope: {name}')
        for path in expected:
            source = package / path
            source.write_bytes(source.read_bytes().replace(b'\r\n', b'\n'))
        subprocess.run(['git', '-c', 'core.autocrlf=false', 'apply', '--no-index', '--unidiff-zero', '-'],
                       cwd=package, input=patch.encode('utf8'), check=True)
    verify_native_close(package)
    write_close_samples(package / ANIMATORS / '_AuralivaCloseSamples.h')


def prepare(root):
    build = root / 'build'
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=build) as temp:
        checkout = Path(temp) / 'checkout'
        subprocess.run(['git', 'init', '-q', str(checkout)], check=True)
        subprocess.run(['git', 'fetch', '--depth=1', '--no-tags', UPSTREAM, REVISION],
                       cwd=checkout, check=True, timeout=120)
        subprocess.run(['git', 'checkout', '--detach', REVISION], cwd=checkout, check=True)
        package = Path(temp) / 'FrontAM'
        stage(checkout, package)
        destination = build / 'FrontAM'
        if destination.exists():
            shutil.rmtree(destination)
        package.rename(destination)
